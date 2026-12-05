import Foundation
import MCP
import MCPCore
import Music
import Transport
import XCTest

final class ConnectionExperienceTests: XCTestCase {
    private func makeShortTempDir() throws -> URL {
        let base = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("adj-conn-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    func testAppendixPromptAndManualCommandsMatchSpecAndEscapeSpecialPaths() throws {
        let standardPath = "/Applications/AgentDJ.app/Contents/MacOS/AgentDJ"

        let codexCmd = SupportedMCPClient.codexCLI.addCommand(executablePath: standardPath)
        let agyCmd = SupportedMCPClient.antigravityCLI.addCommand(executablePath: standardPath)
        XCTAssertEqual(
            codexCmd,
            "codex mcp add agentdj -- '/Applications/AgentDJ.app/Contents/MacOS/AgentDJ' --stdio"
        )
        XCTAssertEqual(
            agyCmd,
            "agy mcp add agentdj -- '/Applications/AgentDJ.app/Contents/MacOS/AgentDJ' --stdio"
        )

        let prompt = ConnectionTemplates.setupPrompt(executablePath: standardPath)
        XCTAssertTrue(prompt.contains("transport: stdio"))
        XCTAssertTrue(prompt.contains("command: \(standardPath)"))
        XCTAssertTrue(prompt.contains("args: [\"--stdio\"]"))
        XCTAssertTrue(prompt.contains(codexCmd))
        XCTAssertTrue(prompt.contains(agyCmd))
        XCTAssertTrue(prompt.contains("No token or environment variable is needed."))
        XCTAssertTrue(prompt.contains("Verify by calling the tool \"player_status\""))

        // S4 / D-6 red line: zero HTTP URLs, ports, or bearer tokens in setup templates
        for forbidden in ["http://", "https://", "127.0.0.1", "localhost:", "Bearer "] {
            XCTAssertFalse(prompt.contains(forbidden), "Setup prompt must not contain \(forbidden)")
            XCTAssertFalse(codexCmd.contains(forbidden))
            XCTAssertFalse(agyCmd.contains(forbidden))
        }

        // POSIX shell single-quote escaping with spaces, quotes, and $expansion characters
        let trickyPath = "/Volumes/External Disk/O'Brien's Apps/$HOME/AgentDJ.app/Contents/MacOS/AgentDJ"
        let quoted = ConnectionTemplates.shellSingleQuoted(trickyPath)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-c", "printf '%s' \(quoted)"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)
        let echoed = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
        XCTAssertEqual(echoed, trickyPath, "Shell-quoted path must round-trip identically without expansion")
    }

    func testPathChangeTriggersReconnectAndClearsOnAcknowledgeOrMatchingBridgeCall() async throws {
        let dir = try makeShortTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let storageURL = InternalChannelPaths.connectionStateFileURL(in: dir)
        let firstPath = "/Volumes/DownloadsStaging/AgentDJ.app/Contents/MacOS/AgentDJ"
        let movedPath = "/Applications/AgentDJ.app/Contents/MacOS/AgentDJ"
        let thirdPath = "/Volumes/SSD/AgentDJ.app/Contents/MacOS/AgentDJ"

        let coord1 = ConnectionCoordinator(
            storageFileURL: storageURL,
            currentExecutablePath: firstPath
        )
        let snap1 = await coord1.snapshot()
        XCTAssertFalse(snap1.needsReconnect)
        XCTAssertFalse(snap1.hasCompletedOnboarding)
        XCTAssertTrue(String(describing: snap1).contains("<redacted>"))
        XCTAssertFalse(String(describing: snap1).contains(firstPath))
        XCTAssertTrue(String(reflecting: Optional(snap1)).contains("<redacted>"))
        XCTAssertFalse(String(reflecting: Optional(snap1)).contains(firstPath))

        let perm = (try FileManager.default.attributesOfItem(atPath: storageURL.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(perm & 0o777, 0o600)

        // Simulate user moving App to /Applications (A11 / F-CONN-05)
        let coordMoved = ConnectionCoordinator(
            storageFileURL: storageURL,
            currentExecutablePath: movedPath
        )
        let movedSnap = await coordMoved.snapshot()
        XCTAssertTrue(movedSnap.needsReconnect, "Moving executable path must enter S5 needsReconnect state")

        // A call arriving from an outdated bridge binary path must NOT clear needsReconnect
        await coordMoved.recordClientActivity(
            rawClientName: "codex-mcp-client",
            toolName: "player_status",
            bridgeExecutablePath: firstPath
        )
        let stillNeedsReconnect = await coordMoved.snapshot()
        XCTAssertTrue(stillNeedsReconnect.needsReconnect)
        XCTAssertEqual(stillNeedsReconnect.connectedClients.first?.displayName, "Codex")

        // User clicks "复制设置提示词" -> acknowledges current path and clears S5
        await coordMoved.acknowledgeCurrentExecutablePath()
        let clearedSnap = await coordMoved.snapshot()
        XCTAssertFalse(clearedSnap.needsReconnect)

        // Subsequent launch from /Applications starts clean
        let coordRelaunch = ConnectionCoordinator(
            storageFileURL: storageURL,
            currentExecutablePath: movedPath
        )
        let relaunchSnap = await coordRelaunch.snapshot()
        XCTAssertFalse(relaunchSnap.needsReconnect)

        // Move a second time -> cleared automatically when a bridge from the new path calls a tool
        let coordMoved2 = ConnectionCoordinator(
            storageFileURL: storageURL,
            currentExecutablePath: thirdPath
        )
        let moved2Initial = await coordMoved2.snapshot()
        XCTAssertTrue(moved2Initial.needsReconnect)
        await coordMoved2.recordClientActivity(
            rawClientName: "antigravity-client",
            toolName: "player_status",
            bridgeExecutablePath: thirdPath
        )
        let moved2Cleared = await coordMoved2.snapshot()
        XCTAssertFalse(moved2Cleared.needsReconnect)
    }

    func testConnectedClientsDeduplicationOrderingOnboardingAnd30DayRetention() async throws {
        let dir = try makeShortTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        final class ClockBox: @unchecked Sendable {
            var now: Date
            init(_ now: Date) { self.now = now }
        }
        let clock = ClockBox(Date(timeIntervalSince1970: 1_765_000_000))
        let storageURL = InternalChannelPaths.connectionStateFileURL(in: dir)

        let coord = ConnectionCoordinator(
            storageFileURL: storageURL,
            currentExecutablePath: "/Applications/AgentDJ.app/Contents/MacOS/AgentDJ",
            clock: { clock.now }
        )

        // Unknown / empty client names are ignored
        await coord.recordClientActivity(rawClientName: "unknown", toolName: "player_status")
        await coord.recordClientActivity(rawClientName: "   ", toolName: "player_status")
        let initialClients = await coord.snapshot().connectedClients
        XCTAssertTrue(initialClients.isEmpty)

        await coord.recordClientActivity(rawClientName: "codex-mcp-client", toolName: "catalog_search")
        clock.now.addTimeInterval(120)
        await coord.recordClientActivity(rawClientName: "antigravity-cli", toolName: "queue_play")
        clock.now.addTimeInterval(120)
        // Second Codex variant updates existing "Codex" entry and moves it to index 0
        await coord.recordClientActivity(rawClientName: "openai-codex", toolName: "player_status")
        await coord.markOnboardingCompleted()

        let snap = await coord.snapshot()
        XCTAssertTrue(snap.hasCompletedOnboarding)
        XCTAssertEqual(snap.connectedClients.map(\.displayName), ["Codex", "Antigravity"])
        XCTAssertEqual(snap.connectedClients.first?.lastToolName, "player_status")

        // Advance clock past 30 days -> stale entries expire cleanly
        clock.now.addTimeInterval(31 * 24 * 3600)
        let expiredSnap = await coord.snapshot()
        XCTAssertTrue(expiredSnap.connectedClients.isEmpty)
        XCTAssertTrue(expiredSnap.hasCompletedOnboarding)
    }

    func testIPCNotifyReopenAndConnectionTracking() async throws {
        let dir = try makeShortTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let execPath = "/Applications/AgentDJ.app/Contents/MacOS/AgentDJ"
        let conn = ConnectionCoordinator(
            storageFileURL: InternalChannelPaths.connectionStateFileURL(in: dir),
            currentExecutablePath: execPath
        )
        final class CounterBox: @unchecked Sendable {
            var count = 0
        }
        let box = CounterBox()

        let server = try InternalChannelServer(
            directoryURL: dir,
            service: FakeMusicService(),
            connectionCoordinator: conn,
            onReopenRequested: { box.count += 1 }
        )
        try server.start()
        defer { server.stop() }

        let client = InternalChannelClient(directoryURL: dir)
        let state = try client.readStateFile()

        let reopenRes = try client.sendRaw(
            socketPath: state.socketPath,
            request: IPCRequest(token: state.token, kind: .notifyReopen)
        )
        XCTAssertTrue(reopenRes.ok)
        XCTAssertEqual(reopenRes.reopenCount, 1)
        XCTAssertEqual(box.count, 1)

        _ = try client.sendRaw(
            socketPath: state.socketPath,
            request: IPCRequest(
                token: state.token,
                kind: .callTool,
                clientName: "codex-mcp-client",
                clientVersion: "0.1.0",
                bridgeExecutablePath: execPath,
                toolName: "player_status"
            )
        )

        let connStateRes = try client.sendRaw(
            socketPath: state.socketPath,
            request: IPCRequest(token: state.token, kind: .getConnectionState)
        )
        XCTAssertTrue(connStateRes.ok)
        XCTAssertEqual(connStateRes.reopenCount, 1)
        XCTAssertEqual(connStateRes.connectionSnapshot?.connectedClients.first?.displayName, "Codex")
    }
}
