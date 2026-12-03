#!/usr/bin/env python3
"""End-to-end process-level verification of F-ARCH-03/04/05/06 and F-SEC-02."""

import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DERIVED = Path(os.environ.get("AGENTDJ_DERIVED_DATA", "build/DerivedData"))
if not DERIVED.is_absolute():
    DERIVED = ROOT / DERIVED
APP_BIN = DERIVED / "Build" / "Products" / "Debug" / "AgentDJ.app" / "Contents" / "MacOS" / "AgentDJ"


def rpc(proc: subprocess.Popen, payload: dict) -> dict:
    assert proc.stdin is not None and proc.stdout is not None
    proc.stdin.write(json.dumps(payload) + "\n")
    proc.stdin.flush()
    line = proc.stdout.readline()
    if not line:
        stderr = proc.stderr.read() if proc.stderr else ""
        raise RuntimeError(f"Unexpected EOF waiting for {payload.get('method')}; stderr={stderr}")
    return json.loads(line)


def send_ipc(sock_path: str, req: dict) -> dict:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.connect(sock_path)
        s.sendall((json.dumps(req) + "\n").encode("utf-8"))
        buf = b""
        while not buf.endswith(b"\n"):
            chunk = s.recv(4096)
            if not chunk:
                break
            buf += chunk
        return json.loads(buf.decode("utf-8"))


def main() -> int:
    if not APP_BIN.is_file():
        print(f"Missing built executable: {APP_BIN}", file=sys.stderr)
        return 1

    ipc_name = f"smoke-{os.getpid()}"
    resolved = subprocess.check_output(
        [str(APP_BIN), "--print-ipc-dir", "--ipc-name", ipc_name],
        text=True,
    ).strip()
    ipc_dir = Path(resolved)
    shutil.rmtree(ipc_dir, ignore_errors=True)
    state_file = ipc_dir / "state.json"

    proc = subprocess.Popen(
        [str(APP_BIN), "--stdio", "--fake-music", "--ipc-name", ipc_name],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    resident_pid = None
    try:
        # 1. initialize -> must NOT launch resident instance (F-ARCH-03)
        init_res = rpc(
            proc,
            {
                "jsonrpc": "2.0",
                "id": 1,
                "method": "initialize",
                "params": {
                    "protocolVersion": "2025-03-26",
                    "capabilities": {},
                    "clientInfo": {"name": "smoke-test", "version": "1.0.0"},
                },
            },
        )
        assert init_res["result"]["serverInfo"]["name"] == "agentdj", init_res
        assert not state_file.exists(), "F-ARCH-03 violated: resident started during initialize"

        proc.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}) + "\n")
        proc.stdin.flush()

        # 2. tools/list -> must NOT launch resident instance (F-ARCH-03)
        tools_res = rpc(proc, {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}})
        tools = {t["name"]: t for t in tools_res["result"]["tools"]}
        assert set(tools.keys()) == {"player_status", "player_control"}, tools
        assert tools["player_status"]["annotations"]["readOnlyHint"] is True
        assert tools["player_control"]["annotations"]["readOnlyHint"] is False
        assert tools["player_control"]["annotations"]["destructiveHint"] is False
        assert not state_file.exists(), "F-ARCH-03 violated: resident started during tools/list"

        # 3. tools/call -> auto-launches resident instance and executes over authenticated socket (F-ARCH-04/05)
        call_res = rpc(
            proc,
            {
                "jsonrpc": "2.0",
                "id": 3,
                "method": "tools/call",
                "params": {"name": "player_control", "arguments": {"action": "play"}},
            },
        )
        if call_res["result"].get("isError") is not False:
            if proc.stdin:
                proc.stdin.close()
                proc.stdin = None
            err_out = proc.stderr.read() if proc.stderr else ""
            raise AssertionError(f"tools/call failed: {call_res} | stderr={err_out}")
        text_payload = json.loads(call_res["result"]["content"][0]["text"])
        assert text_payload["state"] == "playing", text_payload
        assert state_file.is_file(), "Expected resident state.json after tools/call"

        state = json.loads(state_file.read_text(encoding="utf-8"))
        resident_pid = int(state["pid"])
        sock_path = state["socketPath"]

        # 4. Verify unauthenticated connection to socket is rejected (F-SEC-02)
        unauth = send_ipc(sock_path, {"token": "invalid", "kind": "ping"})
        assert unauth["ok"] is False and unauth["errorCode"] == "UNAUTHORIZED", unauth

        # 5. Close bridge stdin -> bridge exits, resident stays alive (F-ARCH-06)
        proc.stdin.close()
        proc.stdin = None
        proc.wait(timeout=5)
        time.sleep(0.1)
        os.kill(resident_pid, 0)  # raises OSError if resident died

        # 6. Verify clientInfo was recorded on resident and shut down test resident cleanly
        hs = send_ipc(sock_path, {"token": state["token"], "kind": "recent_handshakes"})
        assert hs["ok"] is True and hs["handshakes"][-1]["clientName"] == "smoke-test", hs
        send_ipc(sock_path, {"token": state["token"], "kind": "shutdown"})
    finally:
        if proc.stdin:
            proc.stdin.close()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
        if resident_pid is not None:
            for _ in range(20):
                try:
                    os.kill(resident_pid, 0)
                    time.sleep(0.05)
                except OSError:
                    break
            else:
                try:
                    os.kill(resident_pid, 9)
                except OSError:
                    pass
        shutil.rmtree(ipc_dir, ignore_errors=True)

    print("stdio + lazy resident IPC smoke check passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
