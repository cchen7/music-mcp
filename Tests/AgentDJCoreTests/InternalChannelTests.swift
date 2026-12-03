import Foundation
import MCP
import MCPCore
import Music
import Transport
import XCTest

final class InternalChannelTests: XCTestCase {
    private func makeShortTempDir() throws -> URL {
        let base = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("adj-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    func testConstantTimeTokenComparison() throws {
        let token = try ConstantTime.generateToken256Hex()
        XCTAssertEqual(token.count, 64, "256-bit hex token must be 64 hex chars")
        XCTAssertTrue(ConstantTime.equals(token, token))
        XCTAssertFalse(ConstantTime.equals(token, ""))
        XCTAssertFalse(ConstantTime.equals("", ""))
        let flipped = (token.first == "a" ? "b" : "a") + token.dropFirst()
        XCTAssertFalse(ConstantTime.equals(token, String(flipped)))
    }

    func testUnixDomainSocketAuthRejectsUnauthenticatedAndAllowsValidClient() async throws {
        let dir = try makeShortTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fakeService = FakeMusicService()
        let server = try InternalChannelServer(directoryURL: dir, service: fakeService)
        try server.start()
        defer { server.stop() }

        let fm = FileManager.default
        let dirPerm = (try fm.attributesOfItem(atPath: dir.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0
        let statePerm = (try fm.attributesOfItem(atPath: server.stateFileURL.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(dirPerm & 0o777, 0o700)
        XCTAssertEqual(statePerm & 0o777, 0o600)

        let client = InternalChannelClient(directoryURL: dir)
        let state = try client.readStateFile()
        XCTAssertTrue(String(describing: state).contains("<redacted>"))
        XCTAssertFalse(String(describing: state).contains(state.token))

        // Counterexample 1: empty token must be rejected
        let emptyAuth = try client.sendRaw(
            socketPath: state.socketPath,
            request: IPCRequest(token: "", kind: .callTool, toolName: "player_status")
        )
        XCTAssertFalse(emptyAuth.ok)
        XCTAssertEqual(emptyAuth.errorCode, "UNAUTHORIZED")

        // Counterexample 2: forged 256-bit token must be rejected
        let wrongToken = String(repeating: "f", count: 64)
        let wrongAuth = try client.sendRaw(
            socketPath: state.socketPath,
            request: IPCRequest(token: wrongToken, kind: .callTool, toolName: "player_status")
        )
        XCTAssertFalse(wrongAuth.ok)
        XCTAssertEqual(wrongAuth.errorCode, "UNAUTHORIZED")

        // Valid token succeeds and records clientInfo
        let result = try client.callTool(
            params: CallTool.Parameters(name: "player_control", arguments: ["action": .string("play")]),
            clientInfo: Client.Info(name: "AuthTestClient", version: "2.3.4")
        )
        XCTAssertEqual(result.isError, false)

        let handshakesRes = try client.sendRaw(
            socketPath: state.socketPath,
            request: IPCRequest(token: state.token, kind: .recentHandshakes)
        )
        XCTAssertEqual(handshakesRes.handshakes?.last?.clientName, "AuthTestClient")
        XCTAssertEqual(handshakesRes.handshakes?.last?.clientVersion, "2.3.4")
    }

    func testAutoLauncherWaitsForResidentAndForwardsCall() async throws {
        let dir = try makeShortTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fakeService = FakeMusicService()
        nonisolated(unsafe) var heldServer: InternalChannelServer?
        defer { heldServer?.stop() }

        let launcher = ResidentAutoLauncher(directoryURL: dir) {
            let srv = try InternalChannelServer(directoryURL: dir, service: fakeService)
            try srv.start()
            heldServer = srv
        }

        let res = await launcher.ensureRunningAndCall(
            params: CallTool.Parameters(name: "player_status", arguments: [:]),
            clientInfo: Client.Info(name: "LazyBridgeTest", version: "0.1.0")
        )
        XCTAssertEqual(res.isError, false)
    }
}
