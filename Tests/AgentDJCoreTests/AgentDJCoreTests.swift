import Foundation
import MCP
import MCPCore
import Music
import Transport
import XCTest

private actor Counter {
    private(set) var count = 0
    private(set) var recordedClientName: String?

    func increment(clientName: String?) {
        count += 1
        recordedClientName = clientName
    }
}

final class AgentDJCoreTests: XCTestCase {
    func testToolAnnotationsFollowPRDSection543() {
        let toolsByName = Dictionary(uniqueKeysWithValues: ToolCatalog.allTools.map { ($0.name, $0) })
        XCTAssertEqual(
            Set(toolsByName.keys),
            ["catalog_search", "queue_play", "player_status", "player_control"]
        )

        let searchTool = try! XCTUnwrap(toolsByName["catalog_search"])
        XCTAssertEqual(searchTool.annotations.readOnlyHint, true)
        XCTAssertEqual(searchTool.annotations.destructiveHint, false)

        let queuePlayTool = try! XCTUnwrap(toolsByName["queue_play"])
        XCTAssertEqual(queuePlayTool.annotations.readOnlyHint, false)
        XCTAssertEqual(queuePlayTool.annotations.destructiveHint, false)

        let statusTool = try! XCTUnwrap(toolsByName["player_status"])
        XCTAssertEqual(statusTool.annotations.readOnlyHint, true)
        XCTAssertEqual(statusTool.annotations.destructiveHint, false)

        let controlTool = try! XCTUnwrap(toolsByName["player_control"])
        XCTAssertEqual(controlTool.annotations.readOnlyHint, false)
        XCTAssertEqual(controlTool.annotations.destructiveHint, false)

        for name in toolsByName.keys {
            XCTAssertNotNil(ToolCatalog.permissionTiers[name], "Every tool must declare a PermissionTier (F-PERM-06)")
            XCTAssertFalse(name.contains("delete"))
            XCTAssertFalse(name.contains("remove_library"))
            XCTAssertFalse(name.contains("rename"))
        }

        XCTAssertEqual(ClientDisplayName.format("codex-mcp-client"), "Codex")
        XCTAssertEqual(ClientDisplayName.format("antigravity-client"), "Antigravity")
    }

    func testInitializeAndListToolsDoNotConnectBackendUntilCallTool() async throws {
        let (clientTransport, serverTransport) = await InMemoryTransport.createConnectedPair()
        let counter = Counter()
        let fakeService = FakeMusicService()
        let recorder = ClientHandshakeRecorder()

        let server = await MCPServerFactory.makeServer(recorder: recorder) { params, clientInfo in
            await counter.increment(clientName: clientInfo?.name)
            return await ToolDispatcher.execute(params: params, service: fakeService, clientInfo: clientInfo)
        }

        try await server.start(transport: serverTransport) { clientInfo, _ in
            await recorder.record(clientInfo)
        }

        let client = Client(name: "UnitTestClient", version: "0.1.0")
        _ = try await client.connect(transport: clientTransport)
        let afterInit = await counter.count
        XCTAssertEqual(afterInit, 0, "initialize must not trigger resident backend connection (F-ARCH-03)")

        let (tools, _) = try await client.listTools()
        XCTAssertEqual(tools.count, 4)
        let afterList = await counter.count
        XCTAssertEqual(afterList, 0, "tools/list must not trigger resident backend connection (F-ARCH-03)")

        let (content, isError) = try await client.callTool(name: "player_status", arguments: [:])
        XCTAssertEqual(isError, false)
        let afterCall = await counter.count
        let seenClient = await counter.recordedClientName
        XCTAssertEqual(afterCall, 1)
        XCTAssertEqual(seenClient, "UnitTestClient")

        guard case .text(let json, _, _) = content.first else {
            return XCTFail("Expected text tool output")
        }
        let decoded = try JSONDecoder().decode(PlayerStatusSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.state, "paused")
        XCTAssertEqual(decoded.current_track?.title, "Blue in Green")

        await client.disconnect()
        await server.stop()
    }

    func testPlaybackControlTransitionsAndInvalidActionError() async throws {
        let fakeService = FakeMusicService()

        let playResult = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "player_control", arguments: ["action": .string("play")]),
            service: fakeService
        )
        XCTAssertEqual(playResult.isError, false)
        XCTAssertNotNil(playResult.structuredContent)

        let nextResult = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "player_control", arguments: ["action": .string("next")]),
            service: fakeService
        )
        guard case .text(let nextJSON, _, _) = nextResult.content.first else {
            return XCTFail("Expected JSON text")
        }
        let nextSnapshot = try JSONDecoder().decode(PlayerStatusSnapshot.self, from: Data(nextJSON.utf8))
        XCTAssertEqual(nextSnapshot.state, "playing")
        XCTAssertEqual(nextSnapshot.current_track?.title, "Waltz for Debby")

        let invalidResult = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "player_control", arguments: ["action": .string("destroy")]),
            service: fakeService
        )
        XCTAssertEqual(invalidResult.isError, true)
        guard case .text(let errText, _, _) = invalidResult.content.first else {
            return XCTFail("Expected error text")
        }
        XCTAssertTrue(errText.contains("INVALID_ARGUMENTS"))
    }

    func testCodexInitializeWithObjectExperimentalCapabilitiesSucceeds() async throws {
        let (bridgeSide, serverSide) = await InMemoryTransport.createConnectedPair()
        let recorder = ClientHandshakeRecorder()
        let fakeService = FakeMusicService()
        let server = await MCPServerFactory.makeServer(recorder: recorder) { params, _ in
            await ToolDispatcher.execute(params: params, service: fakeService)
        }

        try await bridgeSide.connect()
        try await server.start(transport: serverSide) { clientInfo, _ in
            await recorder.record(clientInfo)
        }

        let codexRawInit = Data(
            #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{"experimental":{"codex/auth-change":{}},"elicitation":{"form":{},"url":{}}},"clientInfo":{"name":"codex-mcp-client","title":"Codex","version":"0.172.0"}}}"#
                .utf8
        )
        let normalized = MCPCompatNormalizer.normalizeIncomingFrame(codexRawInit)
        try await bridgeSide.send(normalized)

        var iterator = await bridgeSide.receive().makeAsyncIterator()
        let nextReply = try await iterator.next()
        let reply = try XCTUnwrap(nextReply)
        let replyObj = try XCTUnwrap(JSONSerialization.jsonObject(with: reply) as? [String: Any])
        XCTAssertNil(replyObj["error"], "Expected initialize success, got \(replyObj)")
        XCTAssertNotNil(replyObj["result"])

        let recorded = await recorder.lastClientInfo
        XCTAssertEqual(recorded?.name, "codex-mcp-client")
        XCTAssertEqual(recorded?.version, "0.172.0")

        await bridgeSide.disconnect()
        await server.stop()
    }

    func testCatalogStoreQueueBridgeIsAvailableOnMacOS() {
        XCTAssertTrue(
            CatalogStoreQueueBridge.isAvailable,
            "MPMusicPlayerStoreQueueDescriptor bridge must be available on macOS to avoid ITLibrary folder TCC prompts"
        )
        // Missing ivar lookup must return nil safely rather than throwing NSUnknownKeyException
        let dummy = NSObject()
        XCTAssertNil(CatalogStoreQueueBridge.safeObjectIvar(from: dummy, named: "_nonExistentPrivateIvar"))
    }

    func testCatalogSearchBatchTypesAndWorksWithoutSubscription() async throws {
        let noSubService = FakeMusicService(authorizationStatus: "authorized", hasSubscription: false)

        let searchResult = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "catalog_search",
                arguments: [
                    "queries": .array([.string("Miles Davis"), .string("柔和爵士")]),
                    "types": .array([.string("song"), .string("station")]),
                    "limit_per_type": .int(2)
                ]
            ),
            service: noSubService
        )
        XCTAssertEqual(searchResult.isError, false, "catalog_search must succeed even without subscription")
        guard case .text(let json, _, _) = searchResult.content.first else {
            return XCTFail("Expected text JSON")
        }
        let decoded = try JSONDecoder().decode(CatalogSearchResponse.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.results.count, 2)
        XCTAssertEqual(decoded.results[0].query, "Miles Davis")
        XCTAssertTrue(decoded.results[0].items.contains(where: { $0.kind == "song" && $0.id == "fake-song-001" }))
        XCTAssertTrue(decoded.results[1].items.contains(where: { $0.kind == "station" && $0.id == "fake-station-001" }))

        // Validation: > 10 queries rejected
        let tooMany = (1...11).map { Value.string("q\($0)") }
        let invalidMany = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "catalog_search", arguments: ["queries": .array(tooMany)]),
            service: noSubService
        )
        XCTAssertEqual(invalidMany.isError, true)

        // Playing without subscription returns NO_SUBSCRIPTION
        let playBlocked = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "queue_play",
                arguments: ["song_ids": .array([.string("fake-song-001")])]
            ),
            service: noSubService
        )
        XCTAssertEqual(playBlocked.isError, true)
        if case .text(let errMsg, _, _) = playBlocked.content.first {
            XCTAssertTrue(errMsg.contains("NO_SUBSCRIPTION"))
        } else {
            XCTFail("Expected NO_SUBSCRIPTION text")
        }
    }

    func testQueuePlayNowNextEndEquivalentMappingAndErrors() async throws {
        let service = FakeMusicService()

        // 1. Play now with foreign-region ID mapped via equivalents + set_title
        let playNow = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "queue_play",
                arguments: [
                    "song_ids": .array([.string("us-song-001"), .string("fake-song-002")]),
                    "position": .string("now"),
                    "set_title": .string("轻松爵士")
                ]
            ),
            service: service,
            clientInfo: Client.Info(name: "codex-mcp-client", version: "0.172.0")
        )
        XCTAssertEqual(playNow.isError, false)
        guard case .text(let nowJSON, _, _) = playNow.content.first else {
            return XCTFail("Expected QueuePlayResponse JSON")
        }
        let nowDecoded = try JSONDecoder().decode(QueuePlayResponse.self, from: Data(nowJSON.utf8))
        XCTAssertEqual(nowDecoded.resolved_song_ids, ["fake-song-001", "fake-song-002"])
        XCTAssertEqual(nowDecoded.status.state, "playing")
        XCTAssertEqual(nowDecoded.status.set_title, "轻松爵士")
        XCTAssertEqual(nowDecoded.status.queue_position, 1)
        XCTAssertEqual(nowDecoded.status.queue_count, 2)

        // 2. Insert next ('fake-song-003') right after track 1 -> skipping next lands on 'fake-song-003'
        let insertNext = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "queue_play",
                arguments: [
                    "song_ids": .array([.string("fake-song-003")]),
                    "position": .string("next")
                ]
            ),
            service: service,
            clientInfo: Client.Info(name: "antigravity-client", version: "1.0.0")
        )
        XCTAssertEqual(insertNext.isError, false)

        let skipped = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "player_control", arguments: ["action": .string("next")]),
            service: service
        )
        guard case .text(let skipJSON, _, _) = skipped.content.first else {
            return XCTFail("Expected status JSON")
        }
        let skipSnap = try JSONDecoder().decode(PlayerStatusSnapshot.self, from: Data(skipJSON.utf8))
        XCTAssertEqual(skipSnap.current_track?.id, "fake-song-003")
        XCTAssertEqual(skipSnap.queue_position, 2)
        XCTAssertEqual(skipSnap.queue_count, 3)
        XCTAssertEqual(skipSnap.set_title, "轻松爵士", "Omitting set_title on position=next must preserve active set_title")

        // 3. Unplayable song returns NOT_IN_REGION; nonexistent returns NOT_FOUND; >40 char set_title returns INVALID_ARGUMENTS
        let unplayableRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "queue_play",
                arguments: ["song_ids": .array([.string("fake-song-unplayable")])]
            ),
            service: service
        )
        XCTAssertEqual(unplayableRes.isError, true)
        if case .text(let txt, _, _) = unplayableRes.content.first {
            XCTAssertTrue(txt.contains("NOT_IN_REGION"))
        }

        let missingRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "queue_play",
                arguments: ["song_ids": .array([.string("nonexistent-999")])]
            ),
            service: service
        )
        XCTAssertEqual(missingRes.isError, true)
        if case .text(let txt, _, _) = missingRes.content.first {
            XCTAssertTrue(txt.contains("NOT_FOUND"))
        }

        let longTitle = String(repeating: "爵", count: 41)
        let badTitleRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "queue_play",
                arguments: [
                    "song_ids": .array([.string("fake-song-001")]),
                    "set_title": .string(longTitle)
                ]
            ),
            service: service
        )
        XCTAssertEqual(badTitleRes.isError, true)
        if case .text(let txt, _, _) = badTitleRes.content.first {
            XCTAssertTrue(txt.contains("INVALID_ARGUMENTS"))
        }

        // 4. Stopping playback then calling queue_play(position='end') restarts playback cleanly
        _ = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "player_control", arguments: ["action": .string("stop")]),
            service: service
        )
        let resumeOnEnd = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "queue_play",
                arguments: [
                    "song_ids": .array([.string("fake-song-002")]),
                    "position": .string("end"),
                    "set_title": .string("停止后恢复")
                ]
            ),
            service: service
        )
        XCTAssertEqual(resumeOnEnd.isError, false)
        if case .text(let resumeJSON, _, _) = resumeOnEnd.content.first {
            let resumeDecoded = try JSONDecoder().decode(QueuePlayResponse.self, from: Data(resumeJSON.utf8))
            XCTAssertEqual(resumeDecoded.status.state, "playing")
            XCTAssertEqual(resumeDecoded.status.current_track?.id, "fake-song-002")
        }
    }

    func testSetSessionBoundaryAndStoreSongIDValidation() {
        XCTAssertTrue(MusicKitMusicService.isValidCatalogStoreSongID("1422656591"))
        XCTAssertFalse(MusicKitMusicService.isValidCatalogStoreSongID(""))
        XCTAssertFalse(MusicKitMusicService.isValidCatalogStoreSongID("i.localLibraryID"))
        XCTAssertFalse(MusicKitMusicService.isValidCatalogStoreSongID("123/../../bad"))

        let t1 = TrackSummary(id: "1", title: "One", artist: "A", album: "B", duration_s: 100)
        let t2 = TrackSummary(id: "2", title: "Two", artist: "A", album: "B", duration_s: 100)
        var session = SetSession(entries: [SetEntry(track: t1), SetEntry(track: t2)], currentIndex: 0)

        // At index 0 with repeatAll=false, stepPrevious stays at index 0 rather than wrapping to tail
        XCTAssertEqual(session.stepPrevious(elapsedBeforeSkip: 0, repeatAll: false)?.track.id, "1")
        XCTAssertEqual(session.currentIndex, 0)

        // Advance to index 1; when elapsed > 3s, stepPrevious restarts current song rather than stepping back
        XCTAssertEqual(session.stepNext(repeatAll: false)?.track.id, "2")
        XCTAssertEqual(session.stepPrevious(elapsedBeforeSkip: 12.0, repeatAll: false)?.track.id, "2")
        XCTAssertEqual(session.currentIndex, 1)

        // At tail with repeatAll=false, stepNext clamps at tail; with repeatAll=true it wraps to 0
        XCTAssertEqual(session.stepNext(repeatAll: false)?.track.id, "2")
        XCTAssertEqual(session.stepNext(repeatAll: true)?.track.id, "1")
    }
}
