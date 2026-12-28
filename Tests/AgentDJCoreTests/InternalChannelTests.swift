import Foundation
import MCP
import MCPCore
import Music
@testable import Transport
import XCTest

final class InternalChannelTests: XCTestCase {
    func testMissingHomePodReplyOnlyWarnsAboutRequestedChanges() throws {
        func failure(_ name: String, _ args: [String: Value]) -> AgentDJToolError? {
            ResidentAutoLauncher.homePodChannelFailure(.init(name: name, arguments: args))
        }
        let read = try XCTUnwrap(failure("homepod_volume", ["speaker": .string("Studio")]))
        XCTAssertEqual(read.code, .appUnavailable)
        XCTAssertTrue(read.message.contains("read"))
        XCTAssertEqual(failure("homepod_volume", ["delta": .int(-1)]), .unconfirmedHomePodVolume)
        XCTAssertEqual(failure("homepod_volume", ["volume": .int(0)]), .unconfirmedHomePodVolume)
        let combined = try XCTUnwrap(failure("homepod_play", ["volume": .int(50)]))
        XCTAssertTrue(combined.message.contains("volume and playback"))
        XCTAssertEqual(failure("homepod_play", [:]), .unconfirmedHomePod)
        XCTAssertNil(failure("queue_play", [:]))
    }

    private func makeShortTempDir() throws -> URL {
        let base = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("adj-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    func testNewBridgeDoesNotForwardRemoteRequestsToOlderResident() async throws {
        let dir = try makeShortTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = FakeMusicService()
        let server = try InternalChannelServer(directoryURL: dir, service: service)
        try server.start()
        defer { server.stop() }
        let client = InternalChannelClient(directoryURL: dir)
        let current = try client.readStateFile()
        let old = ChannelStateFile(socketPath: current.socketPath, pid: current.pid, version: "1.0.0",
                                   executablePath: current.executablePath, token: current.token)
        try JSONEncoder().encode(old).write(to: server.stateFileURL)
        let launcher = ResidentAutoLauncher(directoryURL: dir) { XCTFail("Do not start a second resident") }
        let before = try await service.playerStatus()
        let ids: Value = .array([.string("fake-song-001")])
        let cases: [(String, [String: Value], String)] = [
            ("homepod_play", ["song_ids": ids, "speaker": .string("Studio")], "APP_UNAVAILABLE"),
            ("homepod_pause", ["use_default": .bool(true)], "APP_UNAVAILABLE"),
            ("homepod_volume", ["speaker": .string("Studio"), "delta": .int(-1)], "APP_UNAVAILABLE"),
            ("homepod_play", ["song_ids": ids, "speaker": .string("Studio"), "volume": .int(50)], "APP_UNAVAILABLE"),
            ("queue_play", ["song_ids": ids, "volume": .int(50)], "INVALID_ARGUMENTS"),
            ("queue_play", ["song_ids": ids, "replace_playing": .bool(true)], "INVALID_ARGUMENTS"),
            ("queue_play", ["song_ids": ids, "speaker": .string("Studio")], "INVALID_ARGUMENTS"),
            ("player_control", ["action": .string("pause"), "use_default": .bool(true)], "INVALID_ARGUMENTS")
        ]
        for (name, args, expected) in cases {
            let response = await launcher.ensureRunningAndCall(params: .init(name: name, arguments: args), clientInfo: nil)
            XCTAssertEqual(response.isError, true)
            guard case .text(let text, _, _) = response.content.first else { return XCTFail("Missing error") }
            XCTAssertTrue(text.contains(expected))
            if expected == "APP_UNAVAILABLE" { XCTAssertTrue(text.contains("Quit")) }
        }
        let calls = await server.recentHandshakesSnapshot()
        XCTAssertTrue(calls.isEmpty)
        let after = try await service.playerStatus()
        XCTAssertEqual(after, before)
        let status = await launcher.ensureRunningAndCall(params: .init(name: "player_status"), clientInfo: nil)
        XCTAssertEqual(status.isError, false)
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

        let padding = String(repeating: "extended-remaster-edition-", count: 60)
        let largeSongs: [TrackSummary] = (1...25).map { idx in
            TrackSummary(
                id: "14226565\(String(format: "%02d", idx))",
                kind: "song",
                title: "Quiet Nights Jazz Track \(idx)",
                artist: "Stan Getz & João Gilberto Quartet",
                album: "Collector Vault \(idx) \(padding)",
                duration_s: 320 + idx,
                url: "https://music.apple.com/cn/album/\(padding)/1422655717?i=14226565\(String(format: "%02d", idx))",
                playable: true,
                explicit: false
            )
        }
        let fakeService = FakeMusicService(tracks: largeSongs)
        let server = try InternalChannelServer(directoryURL: dir, service: fakeService)
        try server.start()
        defer { server.stop() }

        let client = InternalChannelClient(directoryURL: dir)
        let state = try client.readStateFile()
        let queries = (1...10).map { Value.string("爵士查询\($0)") }
        let rawReply = try client.sendRaw(
            socketPath: state.socketPath,
            request: IPCRequest(
                token: state.token,
                kind: .callTool,
                clientName: "LargePayloadClient",
                clientVersion: "1.0.0",
                toolName: "catalog_search",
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
            )
        )
        let wireBytes = try JSONEncoder().encode(rawReply).count
        XCTAssertGreaterThan(wireBytes, 1_048_576, "Wire IPCResponse must genuinely exceed 1 MiB to guard chunked 16 MiB limit")
        let result = try XCTUnwrap(rawReply.toolResult)
        XCTAssertEqual(result.isError, false)
        guard case .text(let json, _, _) = result.content.first else {
            return XCTFail("Expected text JSON")
        }
        let decoded = try JSONDecoder().decode(CatalogSearchResponse.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.results.count, 10)
        XCTAssertEqual(decoded.results.first?.items.filter { $0.kind == "song" }.count, 25)
    }
}
