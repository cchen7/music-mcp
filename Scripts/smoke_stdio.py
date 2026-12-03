#!/usr/bin/env python3
"""End-to-end stdio smoke check against the built AgentDJ.app executable."""

import json
import os
import subprocess
import sys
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


def main() -> int:
    if not APP_BIN.is_file():
        print(f"Missing built executable: {APP_BIN}", file=sys.stderr)
        return 1

    proc = subprocess.Popen(
        [str(APP_BIN), "--stdio", "--fake-music"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    try:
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

        proc.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}) + "\n")
        proc.stdin.flush()

        tools_res = rpc(proc, {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}})
        tools = {t["name"]: t for t in tools_res["result"]["tools"]}
        assert set(tools.keys()) == {"player_status", "player_control"}, tools
        assert tools["player_status"]["annotations"]["readOnlyHint"] is True
        assert tools["player_control"]["annotations"]["readOnlyHint"] is False
        assert tools["player_control"]["annotations"]["destructiveHint"] is False

        call_res = rpc(
            proc,
            {
                "jsonrpc": "2.0",
                "id": 3,
                "method": "tools/call",
                "params": {"name": "player_control", "arguments": {"action": "play"}},
            },
        )
        assert call_res["result"].get("isError") is False, call_res
        text_payload = json.loads(call_res["result"]["content"][0]["text"])
        assert text_payload["state"] == "playing", text_payload
    finally:
        if proc.stdin:
            proc.stdin.close()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()

    print("stdio smoke check passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
