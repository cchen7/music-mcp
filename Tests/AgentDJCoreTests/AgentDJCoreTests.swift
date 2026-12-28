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
        let expectedT0Tools: Set<String> = [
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
            "set_title"
        ]
        let expectedT1Tools: Set<String> = [
            "history_recent",
            "history_top",
            "library_search",
            "library_playlists"
        ]
        let expectedT2Tools: Set<String> = [
            "playlist_create",
            "playlist_append",
            "library_add",
            "song_rate"
        ]
        let expectedAll = expectedT0Tools.union(expectedT1Tools).union(expectedT2Tools)
        XCTAssertEqual(Set(toolsByName.keys), expectedAll)
        XCTAssertEqual(ToolCatalog.allTools.count, 27)

        let readOnlyTools: Set<String> = [
            "catalog_search",
            "artist_details",
            "album_tracks",
            "top_charts",
            "playlist_tracks",
            "player_status",
            "queue_get",
            "history_recent",
            "history_top",
            "library_search",
            "library_playlists"
        ]
        for (name, tool) in toolsByName {
            let expectedReadOnly = readOnlyTools.contains(name)
            XCTAssertEqual(tool.annotations.readOnlyHint, expectedReadOnly, "Mismatch readOnlyHint on \(name)")
            XCTAssertEqual(tool.annotations.destructiveHint, false, "Every tool must declare destructiveHint=false (\(name))")
            if expectedT0Tools.contains(name) {
                XCTAssertEqual(ToolCatalog.permissionTiers[name], .t0)
            } else if expectedT1Tools.contains(name) {
                XCTAssertEqual(ToolCatalog.permissionTiers[name], .t1)
            } else {
                XCTAssertEqual(ToolCatalog.permissionTiers[name], .t2)
            }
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
        XCTAssertEqual(tools.count, 27)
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

    func testExploreToolsAndCollectionPlayAcrossSubscriptionStates() async throws {
        let noSubService = FakeMusicService(authorizationStatus: "authorized", hasSubscription: false)

        // Read-only catalog exploration tools must succeed even without subscription
        let artistRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "artist_details",
                arguments: ["artist_name": .string("Miles Davis"), "limit_per_section": .int(2)]
            ),
            service: noSubService
        )
        XCTAssertEqual(artistRes.isError, false)
        if case .text(let json, _, _) = artistRes.content.first {
            let decoded = try JSONDecoder().decode(ArtistDetailsResponse.self, from: Data(json.utf8))
            XCTAssertEqual(decoded.artist.title, "Miles Davis")
            XCTAssertNotNil(decoded.top_songs)
            XCTAssertNotNil(decoded.station)
        }

        let albumRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "album_tracks", arguments: ["album_id": .string("fake-album-001")]),
            service: noSubService
        )
        XCTAssertEqual(albumRes.isError, false)

        let chartRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "top_charts",
                arguments: [
                    "kinds": .array([.string("most_played"), .string("city_top")]),
                    "types": .array([.string("song"), .string("playlist")]),
                    "limit": .int(3)
                ]
            ),
            service: noSubService
        )
        XCTAssertEqual(chartRes.isError, false)

        let editorialPl = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "playlist_tracks",
                arguments: ["playlist_id": .string("pl.fake001")].merging(["playlist_id": .string("fake-playlist-001")]) { _, new in new }
            ),
            service: noSubService
        )
        XCTAssertEqual(editorialPl.isError, false)

        // Personal library playlist ('p.*') must return SHARING_OFF when T1 sharing is disabled
        let personalPl = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "playlist_tracks",
                arguments: ["playlist_id": .string("p.myLibraryPlaylist")]
            ),
            service: noSubService
        )
        XCTAssertEqual(personalPl.isError, true)
        if case .text(let errTxt, _, _) = personalPl.content.first {
            XCTAssertTrue(errTxt.contains("SHARING_OFF"))
        }

        // collection_play without subscription returns NO_SUBSCRIPTION
        let blockedCollection = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "collection_play",
                arguments: ["id": .string("fake-album-001"), "kind": .string("album")]
            ),
            service: noSubService
        )
        XCTAssertEqual(blockedCollection.isError, true)
        if case .text(let errTxt, _, _) = blockedCollection.content.first {
            XCTAssertTrue(errTxt.contains("NO_SUBSCRIPTION"))
        }

        // With subscription, collection_play plays album and applies shuffle + custom set_title
        let subService = FakeMusicService()
        let okCollection = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "collection_play",
                arguments: [
                    "id": .string("fake-album-001"),
                    "kind": .string("album"),
                    "shuffle": .bool(true),
                    "set_title": .string("午夜蓝调特辑")
                ]
            ),
            service: subService
        )
        XCTAssertEqual(okCollection.isError, false)
        if case .text(let colJSON, _, _) = okCollection.content.first {
            let decoded = try JSONDecoder().decode(CollectionPlayResponse.self, from: Data(colJSON.utf8))
            XCTAssertEqual(decoded.status.state, "playing")
            XCTAssertEqual(decoded.status.shuffle, true)
            XCTAssertEqual(decoded.status.set_title, "午夜蓝调特辑")
            XCTAssertEqual(decoded.enqueued_count, 3)
        }
    }

    func testQueueGetQueueEditModesSeekSetTitleAndSleepTimer() async throws {
        let service = FakeMusicService()

        // Queue 3 tracks
        _ = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "queue_play",
                arguments: [
                    "song_ids": .array([
                        .string("fake-song-001"),
                        .string("fake-song-002"),
                        .string("fake-song-003")
                    ]),
                    "position": .string("now"),
                    "set_title": .string("初始组名")
                ]
            ),
            service: service
        )

        // queue_get returns 1 now_playing + 2 up_next entries with entry_id
        let qGet = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "queue_get", arguments: ["include_history": .bool(true)]),
            service: service
        )
        guard case .text(let qJSON, _, _) = qGet.content.first else { return XCTFail("Expected JSON") }
        let qDecoded = try JSONDecoder().decode(QueueGetResponse.self, from: Data(qJSON.utf8))
        XCTAssertEqual(qDecoded.now_playing?.song_id, "fake-song-001")
        XCTAssertEqual(qDecoded.up_next.map(\.song_id), ["fake-song-002", "fake-song-003"])
        let thirdEntryID = qDecoded.up_next[1].entry_id

        // Move 3rd song to play next (to_index = 0) and verify artwork + title preserved in uiState (A9 / F-PLAY-07)
        let moved = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "queue_edit",
                arguments: [
                    "action": .string("move"),
                    "entry_ids": .array([.string(thirdEntryID)]),
                    "to_index": .int(0)
                ]
            ),
            service: service
        )
        XCTAssertEqual(moved.isError, false)
        if case .text(let mJSON, _, _) = moved.content.first {
            let mDecoded = try JSONDecoder().decode(QueueEditResponse.self, from: Data(mJSON.utf8))
            XCTAssertEqual(mDecoded.queue.up_next.map(\.song_id), ["fake-song-003", "fake-song-002"])
        }
        let uiAfterMove = await service.uiState()
        XCTAssertEqual(uiAfterMove.upNextEntries.map(\.track.id), ["fake-song-003", "fake-song-002"])
        XCTAssertNotNil(uiAfterMove.upNextEntries.first?.artworkURL, "Artwork must be preserved after queue reorder (F-PLAY-07)")

        // Seek to 120s, toggle modes, rename set_title, and verify sleep_timer countdown + auto-pause (A5)
        let seeked = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "player_seek", arguments: ["seconds": .double(120)]),
            service: service
        )
        XCTAssertEqual(seeked.isError, false)

        let modesRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "player_modes",
                arguments: ["shuffle": .bool(true), "repeat": .string("all")]
            ),
            service: service
        )
        XCTAssertEqual(modesRes.isError, false)

        let renamedRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "set_title", arguments: ["title": .string("新歌单标题")]),
            service: service
        )
        XCTAssertEqual(renamedRes.isError, false)

        let timerArmed = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "sleep_timer", arguments: ["minutes": .int(1)]),
            service: service
        )
        guard case .text(let timerJSON, _, _) = timerArmed.content.first else { return XCTFail("Expected JSON") }
        let timerSnap = try JSONDecoder().decode(PlayerStatusSnapshot.self, from: Data(timerJSON.utf8))
        XCTAssertEqual(timerSnap.sleep_timer_remaining_s, 60)
        XCTAssertEqual(timerSnap.set_title, "新歌单标题")
        XCTAssertEqual(timerSnap.shuffle, true)
        XCTAssertEqual(timerSnap.repeat_mode, "all")

        await service.advanceSimulatedTime(seconds: 60)
        let afterTimer = try await service.playerStatus()
        XCTAssertEqual(afterTimer.state, "paused", "Sleep timer expiry must pause playback automatically (A5)")
        XCTAssertNil(afterTimer.sleep_timer_remaining_s)

        // Jump to entry and then clear queue
        let jumped = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "queue_edit",
                arguments: [
                    "action": .string("jump"),
                    "entry_ids": .array([.string(thirdEntryID)])
                ]
            ),
            service: service
        )
        XCTAssertEqual(jumped.isError, false)
        let afterJump = try await service.playerStatus()
        XCTAssertEqual(afterJump.current_track?.id, "fake-song-003")
        XCTAssertEqual(afterJump.state, "playing")

        let cleared = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "queue_edit", arguments: ["action": .string("clear")]),
            service: service
        )
        XCTAssertEqual(cleared.isError, false)
        let afterClear = try await service.playerStatus()
        XCTAssertEqual(afterClear.state, "stopped")
        XCTAssertNil(afterClear.current_track)
    }

    func testManagedShuffleCanonicalRestoreAndEndOfTrackSleepTimerEdgeCases() async throws {
        // 1. Canonical order restoration when shuffle is toggled on and back off
        let tracks = (1...6).map { idx in
            TrackSummary(id: "s-\(idx)", title: "Song \(idx)", artist: "Artist", album: "Album", duration_s: 200)
        }
        var session = SetSession(entries: tracks.map { SetEntry(track: $0) }, currentIndex: 0)
        XCTAssertTrue(session.setShuffle(true))
        XCTAssertEqual(session.currentEntry?.track.id, "s-1", "Current playing song must not change when enabling shuffle")
        XCTAssertTrue(session.setShuffle(false))
        XCTAssertEqual(session.upNextEntries.map(\.track.id), ["s-2", "s-3", "s-4", "s-5", "s-6"])

        // 2. End-of-track sleep timer: pausing does not consume remaining time, manual skip clears timer, station rejected
        let service = FakeMusicService()
        _ = try await service.queuePlay(
            songIDs: ["fake-song-001", "fake-song-002"],
            position: .now,
            setTitle: "定时边界测试",
            clientName: nil
        )
        let armed = try await service.sleepTimer(command: .endOfTrack)
        XCTAssertEqual(armed.sleep_timer_remaining_s, 337)

        // Pause for 500 wall-clock seconds -> timer must stay armed and NOT pause/expire prematurely on resume
        _ = try await service.playerControl(action: .pause)
        await service.advanceSimulatedTime(seconds: 500)
        let resumed = try await service.playerControl(action: .play)
        XCTAssertEqual(resumed.state, "playing")
        XCTAssertEqual(resumed.sleep_timer_remaining_s, 337)

        // Manual skip to next song clears end_of_track timer so the new track plays uninterrupted
        let skipped = try await service.playerControl(action: .next)
        XCTAssertEqual(skipped.current_track?.id, "fake-song-002")
        XCTAssertNil(skipped.sleep_timer_remaining_s)

        // Re-arm end_of_track on song 2 (419s) and let it finish naturally -> pauses automatically
        _ = try await service.sleepTimer(command: .endOfTrack)
        await service.advanceSimulatedTime(seconds: 420)
        let afterNaturalEnd = try await service.playerStatus()
        XCTAssertEqual(afterNaturalEnd.state, "paused")
        XCTAssertNil(afterNaturalEnd.sleep_timer_remaining_s)

        // Station must reject end_of_track with INVALID_ARGUMENTS
        _ = try await service.collectionPlay(
            id: "fake-station-001",
            kind: .station,
            shuffle: nil,
            setTitle: nil,
            clientName: nil
        )
        let stationEndRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "sleep_timer", arguments: ["end_of_track": .bool(true)]),
            service: service
        )
        XCTAssertEqual(stationEndRes.isError, true)
        if case .text(let errTxt, _, _) = stationEndRes.content.first {
            XCTAssertTrue(errTxt.contains("INVALID_ARGUMENTS"))
        }
    }
}
