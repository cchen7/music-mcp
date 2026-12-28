#!/usr/bin/env python3
"""End-to-end process-level verification of F-ARCH-03/04/05/06 and F-SEC-02."""

import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DERIVED = Path(os.environ.get("AGENTDJ_DERIVED_DATA", "build/DerivedData"))
if not DERIVED.is_absolute():
    DERIVED = ROOT / DERIVED
APP_BIN = DERIVED / "Build" / "Products" / "Debug" / "AgentDJ.app" / "Contents" / "MacOS" / "AgentDJ"


def rpc(proc: subprocess.Popen, payload: dict, notifications: list | None = None) -> dict:
    assert proc.stdin is not None and proc.stdout is not None
    proc.stdin.write(json.dumps(payload) + "\n")
    proc.stdin.flush()
    while True:
        line = proc.stdout.readline()
        if not line:
            stderr = proc.stderr.read() if proc.stderr else ""
            raise RuntimeError(f"Unexpected EOF waiting for {payload.get('method')}; stderr={stderr}")
        msg = json.loads(line)
        if "id" not in msg and "method" in msg:
            if notifications is not None:
                notifications.append(msg)
            continue
        return msg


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

        # 2. tools/list, prompts/list, prompts/get, resources/list, resources/subscribe -> must NOT launch resident (F-ARCH-03 / A3)
        tools_res = rpc(proc, {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}})
        tools = {t["name"]: t for t in tools_res["result"]["tools"]}
        expected_all_tools = {
            "catalog_search",
            "artist_details",
            "album_tracks",
            "top_charts",
            "playlist_tracks",
            "queue_play",
            "homepod_play",
            "homepod_pause",
            "homepod_volume",
            "collection_play",
            "focus_session",
            "player_status",
            "queue_get",
            "queue_edit",
            "player_control",
            "player_seek",
            "sleep_timer",
            "player_modes",
            "set_title",
            "history_recent",
            "history_top",
            "library_search",
            "library_playlists",
            "playlist_create",
            "playlist_append",
            "library_add",
            "song_rate",
        }
        assert set(tools.keys()) == expected_all_tools, tools.keys()
        assert len(tools) == 27
        for name in ("homepod_play", "homepod_pause", "homepod_volume"):
            schema = tools[name]["inputSchema"]
            assert schema["oneOf"] == [{"required": ["speaker"]}, {"required": ["use_default"]}]
            assert schema["additionalProperties"] is False
            assert schema["properties"]["use_default"]["enum"] == [True]
        for name in ("homepod_play", "homepod_volume"):
            level = tools[name]["inputSchema"]["properties"]["volume"]
            assert (level["type"], level["minimum"], level["maximum"]) == ("integer", 0, 100)
        assert tools["homepod_volume"]["annotations"]["idempotentHint"] is False
        assert tools["catalog_search"]["annotations"]["readOnlyHint"] is True
        assert tools["queue_get"]["annotations"]["readOnlyHint"] is True
        assert tools["history_recent"]["annotations"]["readOnlyHint"] is True
        assert tools["library_playlists"]["annotations"]["readOnlyHint"] is True
        assert tools["queue_play"]["annotations"]["readOnlyHint"] is False
        assert tools["focus_session"]["annotations"]["readOnlyHint"] is False
        assert tools["focus_session"]["annotations"]["destructiveHint"] is False
        assert tools["playlist_create"]["annotations"]["readOnlyHint"] is False
        assert tools["playlist_create"]["annotations"]["destructiveHint"] is False
        assert tools["queue_edit"]["annotations"]["destructiveHint"] is False
        assert tools["sleep_timer"]["annotations"]["destructiveHint"] is False

        prompts_res = rpc(proc, {"jsonrpc": "2.0", "id": 201, "method": "prompts/list", "params": {}})
        prompt_names = {p["name"] for p in prompts_res["result"]["prompts"]}
        assert prompt_names == {"dj_focus", "dj_wind_down", "dj_discover"}, prompt_names

        prompt_get_res = rpc(
            proc,
            {
                "jsonrpc": "2.0",
                "id": 202,
                "method": "prompts/get",
                "params": {"name": "dj_focus", "arguments": {"duration_minutes": "50", "mood": "器乐"}},
            },
        )
        assert "focus_session" in prompt_get_res["result"]["messages"][0]["content"]["text"], prompt_get_res

        resources_res = rpc(proc, {"jsonrpc": "2.0", "id": 203, "method": "resources/list", "params": {}})
        assert [r["uri"] for r in resources_res["result"]["resources"]] == ["agentdj://now-playing"], resources_res

        sub_res = rpc(
            proc,
            {"jsonrpc": "2.0", "id": 204, "method": "resources/subscribe", "params": {"uri": "agentdj://now-playing"}},
        )
        assert "result" in sub_res, sub_res
        assert not state_file.exists(), "F-ARCH-03 violated: resident started during tools/prompts/resources discovery"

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

        # Verify explicit remote routing without affecting the Mac player or its resource.
        def remote_call(request_id, name, arguments):
            return rpc(proc, {
                "jsonrpc": "2.0", "id": request_id, "method": "tools/call",
                "params": {"name": name, "arguments": arguments},
            })["result"]

        local_before = remote_call(901, "player_status", {})
        assert remote_call(902, "homepod_play", {"song_ids": song_ids})["isError"]
        assert remote_call(906, "queue_play", {"song_ids": song_ids, "replace_playing": True})["isError"]
        assert remote_call(907, "homepod_pause", {"speaker": "Test Speaker ", "use_default": True})["isError"]
        target = {"speaker": "Test Speaker"}
        assert remote_call(908, "homepod_volume", {**target, "delta": 1, "volume": 50})["isError"]
        assert remote_call(909, "queue_play", {"song_ids": song_ids, "volume": 50})["isError"]
        staged = remote_call(903, "homepod_play", {"song_ids": song_ids, **target, "volume": 50})
        assert not staged["isError"]
        assert staged["structuredContent"]["resolved_song_ids"] == song_ids
        assert staged["structuredContent"]["state"] == "playing"
        assert staged["structuredContent"]["volume"] == 50
        assert remote_call(910, "homepod_volume", {**target, "delta": -1})["structuredContent"]["volume"] == 49
        assert remote_call(911, "homepod_volume", target)["structuredContent"]["volume"] == 49
        assert remote_call(912, "homepod_volume", {**target, "volume": 50})["structuredContent"]["volume"] == 50
        paused = remote_call(904, "homepod_pause", {"speaker": "Test Speaker"})
        assert paused["structuredContent"]["state"] == "paused"
        assert remote_call(905, "player_status", {}) == local_before

        # 4. queue_play -> enqueues returned song_ids, sets set_title, starts playing & pushes resource notification
        received_notifications = []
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
            notifications=received_notifications,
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

        res_read = rpc(
            proc,
            {
                "jsonrpc": "2.0",
                "id": 401,
                "method": "resources/read",
                "params": {"uri": "agentdj://now-playing"},
            },
            notifications=received_notifications,
        )
        assert any(
            n.get("method") == "notifications/resources/updated"
            and n.get("params", {}).get("uri") == "agentdj://now-playing"
            for n in received_notifications
        ), received_notifications
        now_res_payload = json.loads(res_read["result"]["contents"][0]["text"])
        assert now_res_payload["status"]["state"] == "playing", now_res_payload
        assert now_res_payload["status"]["set_title"] == "轻松爵士", now_res_payload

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

            # 7b. Verify interactive T1/T2 consent + 30s decline dedup + allow continuation over live IPC (A6 & A7)
            # Note: In headless fallback mode (presenterAttached=false), initial T1 returns SHARING_OFF immediately;
            # in GUI app mode (presenterAttached=true), it creates activePrompt waiting for user decision.
            def resolve_when_prompted(decision: str) -> bool:
                for _ in range(30):
                    time.sleep(0.05)
                    st = send_ipc(sock_path, {"token": state["token"], "kind": "get_permission_state"})
                    snap = st.get("permissionSnapshot") or {}
                    if snap.get("activePrompt") is not None:
                        send_ipc(
                            sock_path,
                            {
                                "token": state["token"],
                                "kind": "resolve_active_consent",
                                "consentDecision": decision,
                            },
                        )
                        return True
                return False

            decliner = threading.Thread(target=resolve_when_prompted, args=("decline",), daemon=True)
            decliner.start()
            blocked_t1 = rpc(
                proc2,
                {
                    "jsonrpc": "2.0",
                    "id": 12,
                    "method": "tools/call",
                    "params": {"name": "history_recent", "arguments": {"limit": 2}},
                },
            )
            decliner.join(timeout=2.0)
            assert blocked_t1["result"].get("isError") is True, blocked_t1
            assert "SHARING_OFF" in blocked_t1["result"]["content"][0]["text"], blocked_t1

            # Immediate retry within 30s must return SHARING_OFF immediately without prompting!
            retry_t0 = time.monotonic()
            retry_t1 = rpc(
                proc2,
                {
                    "jsonrpc": "2.0",
                    "id": 13,
                    "method": "tools/call",
                    "params": {"name": "history_recent", "arguments": {"limit": 2}},
                },
            )
            assert (time.monotonic() - retry_t0) < 1.0, "30s dedup retry should not block"
            assert "SHARING_OFF" in retry_t1["result"]["content"][0]["text"], retry_t1

            # Enable T1 sharing + T2 changes (via allow consent on T2 or explicit toggle) and verify execution
            send_ipc(
                sock_path,
                {
                    "token": state["token"],
                    "kind": "set_permission_state",
                    "sharingEnabled": True,
                },
            )
            allowed_t1 = rpc(
                proc2,
                {
                    "jsonrpc": "2.0",
                    "id": 14,
                    "method": "tools/call",
                    "params": {"name": "history_recent", "arguments": {"limit": 2}},
                },
            )
            assert allowed_t1["result"].get("isError") is False, allowed_t1
            recent_payload = json.loads(allowed_t1["result"]["content"][0]["text"])
            assert recent_payload["count"] >= 1, recent_payload

            allower = threading.Thread(target=resolve_when_prompted, args=("allow",), daemon=True)
            allower.start()
            created_pl = rpc(
                proc2,
                {
                    "jsonrpc": "2.0",
                    "id": 15,
                    "method": "tools/call",
                    "params": {
                        "name": "playlist_create",
                        "arguments": {"name": "端到端测试歌单", "song_ids": song_ids},
                    },
                },
            )
            allower.join(timeout=2.0)
            if created_pl["result"].get("isError") is True:
                # Headless fallback (if NSWorkspace unavailable): enable T2 explicitly and re-run
                send_ipc(
                    sock_path,
                    {
                        "token": state["token"],
                        "kind": "set_permission_state",
                        "changesEnabled": True,
                    },
                )
                created_pl = rpc(
                    proc2,
                    {
                        "jsonrpc": "2.0",
                        "id": 16,
                        "method": "tools/call",
                        "params": {
                            "name": "playlist_create",
                            "arguments": {"name": "端到端测试歌单", "song_ids": song_ids},
                        },
                    },
                )
            assert created_pl["result"].get("isError") is False, created_pl
            pl_payload = json.loads(created_pl["result"]["content"][0]["text"])
            assert pl_payload["playlist_id"].startswith("p."), pl_payload
        finally:
            if proc2.stdin:
                proc2.stdin.close()
            proc2.wait(timeout=5)

        # 8. Verify clientInfo + M4 ConnectionCoordinator state & duplicate-launch single-instance protection (A11 & A12)
        hs = send_ipc(sock_path, {"token": state["token"], "kind": "recent_handshakes"})
        assert hs["ok"] is True and hs["handshakes"][-1]["clientName"] == "antigravity-client", hs

        conn_state = send_ipc(sock_path, {"token": state["token"], "kind": "get_connection_state"})
        assert conn_state["ok"] is True, conn_state
        conn_snap = conn_state["connectionSnapshot"]
        assert conn_snap["needsReconnect"] is False, conn_snap
        connected_names = [c["displayName"] for c in conn_snap["connectedClients"]]
        assert "Antigravity" in connected_names, connected_names

        # A12: Launching a second resident process on the same IPC channel notifies existing resident & exits 0 cleanly
        dup_proc = subprocess.run(
            [str(APP_BIN), "--resident-headless", "--fake-music", "--ipc-name", ipc_name],
            capture_output=True,
            text=True,
            timeout=5,
        )
        assert dup_proc.returncode == 0, dup_proc.stderr
        os.kill(resident_pid, 0)
        after_dup = send_ipc(sock_path, {"token": state["token"], "kind": "get_connection_state"})
        assert after_dup["reopenCount"] == 1 and after_dup["residentPID"] == resident_pid, after_dup

        send_ipc(sock_path, {"token": state["token"], "kind": "shutdown"})
        for _ in range(30):
            try:
                os.kill(resident_pid, 0)
                time.sleep(0.05)
            except OSError:
                break

        # A11: Relaunch resident on same ipc_dir with a simulated moved executable path -> enters S5 needsReconnect
        moved_env = os.environ.copy()
        moved_env["AGENTDJ_TEST_EXEC_PATH"] = "/Applications/AgentDJ.app/Contents/MacOS/AgentDJ"
        moved_resident = subprocess.Popen(
            [str(APP_BIN), "--resident-headless", "--fake-music", "--ipc-name", ipc_name],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            env=moved_env,
        )
        try:
            for _ in range(40):
                time.sleep(0.05)
                if state_file.exists():
                    st2 = json.loads(state_file.read_text(encoding="utf-8"))
                    if int(st2["pid"]) == moved_resident.pid:
                        break
            st2 = json.loads(state_file.read_text(encoding="utf-8"))
            resident_pid = int(st2["pid"])
            moved_conn = send_ipc(st2["socketPath"], {"token": st2["token"], "kind": "get_connection_state"})
            assert moved_conn["connectionSnapshot"]["needsReconnect"] is True, moved_conn

            acked_conn = send_ipc(st2["socketPath"], {"token": st2["token"], "kind": "acknowledge_connection_path"})
            assert acked_conn["connectionSnapshot"]["needsReconnect"] is False, acked_conn
            send_ipc(st2["socketPath"], {"token": st2["token"], "kind": "shutdown"})
        finally:
            try:
                moved_resident.wait(timeout=5)
            except subprocess.TimeoutExpired:
                moved_resident.kill()
                moved_resident.wait()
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
