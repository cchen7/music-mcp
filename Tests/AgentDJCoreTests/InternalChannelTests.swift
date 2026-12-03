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

    func testLargeCatalogSearchPayloadExceedingOneMegabyteRoundTripsOverSocket() async throws {
        let dir = try makeShortTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let largeSongs: [TrackSummary] = (1...25).map { idx in
            TrackSummary(
                id: "14226565\(String(format: "%02d", idx))",
                kind: "song",
                title: "夜色微风轻松爵士测试曲目第\(idx)首 · Quiet Nights of Quiet Stars Extended Live Recording",
                artist: "Stan Getz, Astrud Gilberto, Antônio Carlos Jobim & João Gilberto Quartet",
                album: "Getz/Gilberto Deluxe Remastered Collector Edition Vol. \(idx)",
                duration_s: 320 + idx,
                url: "https://music.apple.com/cn/album/%E5%A4%9C%E8%89%B2%E5%BE%AE%E9%A3%8E-%E8%BD%BB%E6%9D%BE%E7%88%B5%E5%A3%AB-\(idx)/1422655717?i=14226565\(String(format: "%02d", idx))",
                playable: true,
                explicit: false
            )
        }
        let fakeService = FakeMusicService(tracks: largeSongs)
        let server = try InternalChannelServer(directoryURL: dir, service: fakeService)
        try server.start()
        defer { server.stop() }

        let client = InternalChannelClient(directoryURL: dir)
        let queries = (1...10).map { Value.string("爵士查询\($0)") }
        let result = try client.callTool(
            params: CallTool.Parameters(
                name: "catalog_search",
                arguments: [
                    "queries": .array(queries),
                    "types": .array([
                        .string("song"),
                        .string("album"),
                        .string("artist"),
                        .string("playlist"),
                        .string("station")
                    ]),
                    "limit_per_type": .int(25)
                ]
            ),
            clientInfo: Client.Info(name: "LargePayloadClient", version: "1.0.0")
        )
        XCTAssertEqual(result.isError, false)
        guard case .text(let json, _, _) = result.content.first else {
            return XCTFail("Expected text JSON")
        }
        let decoded = try JSONDecoder().decode(CatalogSearchResponse.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.results.count, 10)
        XCTAssertEqual(decoded.results.first?.items.filter { $0.kind == "song" }.count, 25)
    }
}
