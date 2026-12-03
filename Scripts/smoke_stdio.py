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

        # 2. tools/list -> must NOT launch resident instance (F-ARCH-03) and must expose all 15 T0 tools
        tools_res = rpc(proc, {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}})
        tools = {t["name"]: t for t in tools_res["result"]["tools"]}
        expected_t0_tools = {
            "catalog_search",
            "artist_details",
            "album_tracks",
            "top_charts",
            "playlist_tracks",
            "queue_play",
            "collection_play",
            "player_status",
            "queue_get",
            "queue_edit",
            "player_control",
            "player_seek",
            "sleep_timer",
            "player_modes",
            "set_title",
        }
        assert set(tools.keys()) == expected_t0_tools, tools.keys()
        assert tools["catalog_search"]["annotations"]["readOnlyHint"] is True
        assert tools["queue_get"]["annotations"]["readOnlyHint"] is True
        assert tools["queue_play"]["annotations"]["readOnlyHint"] is False
        assert tools["queue_edit"]["annotations"]["destructiveHint"] is False
        assert tools["sleep_timer"]["annotations"]["destructiveHint"] is False
        assert not state_file.exists(), "F-ARCH-03 violated: resident started during tools/list"

        # 3. catalog_search -> auto-launches resident instance and returns concise song IDs
        search_res = rpc(
            proc,
            {
                "jsonrpc": "2.0",
                "id": 3,
                "method": "tools/call",
                "params": {
                    "name": "catalog_search",
                    "arguments": {"queries": ["轻松爵士"], "types": ["song"], "limit_per_type": 2},
                },
            },
        )
        assert search_res["result"].get("isError") is False, search_res
        search_payload = json.loads(search_res["result"]["content"][0]["text"])
        song_ids = [item["id"] for item in search_payload["results"][0]["items"]]
        assert len(song_ids) == 2, search_payload
        assert state_file.is_file(), "Expected resident state.json after first tools/call"

        # 4. queue_play -> enqueues returned song_ids, sets set_title, starts playing
        play_res = rpc(
            proc,
            {
                "jsonrpc": "2.0",
                "id": 4,
                "method": "tools/call",
                "params": {
                    "name": "queue_play",
                    "arguments": {
                        "song_ids": song_ids,
                        "position": "now",
                        "set_title": "轻松爵士",
                    },
                },
            },
        )
        if play_res["result"].get("isError") is not False:
            if proc.stdin:
                proc.stdin.close()
                proc.stdin = None
            err_out = proc.stderr.read() if proc.stderr else ""
            raise AssertionError(f"queue_play failed: {play_res} | stderr={err_out}")
        play_payload = json.loads(play_res["result"]["content"][0]["text"])
        assert play_payload["status"]["state"] == "playing", play_payload
        assert play_payload["status"]["set_title"] == "轻松爵士", play_payload
        assert play_payload["enqueued_count"] == 2, play_payload

        # 4b. Verify M2 queue_get + sleep_timer + player_modes over stdio
        qget_res = rpc(
            proc,
            {
                "jsonrpc": "2.0",
                "id": 5,
                "method": "tools/call",
                "params": {"name": "queue_get", "arguments": {}},
            },
        )
        qget_payload = json.loads(qget_res["result"]["content"][0]["text"])
        assert qget_payload["up_next_count"] == 1, qget_payload

        timer_res = rpc(
            proc,
            {
                "jsonrpc": "2.0",
                "id": 6,
                "method": "tools/call",
                "params": {"name": "sleep_timer", "arguments": {"minutes": 15}},
            },
        )
        timer_payload = json.loads(timer_res["result"]["content"][0]["text"])
        assert timer_payload["sleep_timer_remaining_s"] == 900, timer_payload

        state = json.loads(state_file.read_text(encoding="utf-8"))
        resident_pid = int(state["pid"])
        sock_path = state["socketPath"]

        # 5. Verify unauthenticated connection to socket is rejected (F-SEC-02)
        unauth = send_ipc(sock_path, {"token": "invalid", "kind": "ping"})
        assert unauth["ok"] is False and unauth["errorCode"] == "UNAUTHORIZED", unauth

        # 6. Close bridge stdin -> bridge exits, resident stays alive and keeps playing (F-ARCH-06 & F-PLAY-02)
        proc.stdin.close()
        proc.stdin = None
        proc.wait(timeout=5)
        time.sleep(0.1)
        os.kill(resident_pid, 0)  # raises OSError if resident died

        # 7. Connect a second short-lived bridge (simulating a second AI client) and verify playback persisted
        proc2 = subprocess.Popen(
            [str(APP_BIN), "--stdio", "--fake-music", "--ipc-name", ipc_name],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            rpc(
                proc2,
                {
                    "jsonrpc": "2.0",
                    "id": 10,
                    "method": "initialize",
                    "params": {
                        "protocolVersion": "2025-03-26",
                        "capabilities": {},
                        "clientInfo": {"name": "antigravity-client", "version": "1.0.0"},
                    },
                },
            )
            proc2.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}) + "\n")
            proc2.stdin.flush()
            status_res = rpc(
                proc2,
                {
                    "jsonrpc": "2.0",
                    "id": 11,
                    "method": "tools/call",
                    "params": {"name": "player_status", "arguments": {}},
                },
            )
            status_payload = json.loads(status_res["result"]["content"][0]["text"])
            assert status_payload["state"] == "playing", status_payload
            assert status_payload["set_title"] == "轻松爵士", status_payload
            assert status_payload["queue_position"] == 1 and status_payload["queue_count"] == 2, status_payload
        finally:
            if proc2.stdin:
                proc2.stdin.close()
            proc2.wait(timeout=5)

        # 8. Verify clientInfo was recorded on resident and shut down test resident cleanly
        hs = send_ipc(sock_path, {"token": state["token"], "kind": "recent_handshakes"})
        assert hs["ok"] is True and hs["handshakes"][-1]["clientName"] == "antigravity-client", hs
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
