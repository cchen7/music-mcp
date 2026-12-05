import Foundation
import MCP
import MCPCore
@testable import Music
import Transport
import XCTest

private final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(initial: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.current = initial
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }
}

private actor PromptCounter {
    private(set) var promptsSeen: [ConsentPromptRequest] = []

    func record(_ prompt: ConsentPromptRequest?) {
        guard let prompt else { return }
        if !promptsSeen.contains(where: { $0.id == prompt.id }) {
            promptsSeen.append(prompt)
        }
    }
}

final class PermissionAndLibraryTests: XCTestCase {
    private func makeTempFileURL() throws -> (dir: URL, file: URL) {
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("adj-perm-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir, dir.appendingPathComponent("privacy.json"))
    }

    func testA6DeclineDedup30SecondsAndRePromptAfterCooldown() async throws {
        let (dir, storage) = try makeTempFileURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let clock = MutableClock()
        let promptCounter = PromptCounter()
        let service = FakeMusicService()

        let coordinator = PermissionCoordinator(
            storageFileURL: storage,
            consentTimeoutSeconds: 5.0,
            declineCooldownSeconds: 30.0,
            presenterAttached: true,
            clock: { clock.now() }
        )

        await coordinator.setStateObserver(presenterAttached: true) { snap in
            if let active = snap.activePrompt {
                Task {
                    await promptCounter.record(active)
                    // User clicks "以后再说"
                    await coordinator.resolveActivePrompt(id: active.id, decision: .decline)
                }
            }
        }

        // 1. Initial T1 call from Antigravity triggers consent prompt -> declined -> SHARING_OFF
        let first = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "history_recent", arguments: [:]),
            service: service,
            permissionCoordinator: coordinator,
            clientInfo: Client.Info(name: "antigravity-client", version: "1.0.0")
        )
        XCTAssertEqual(first.isError, true)
        if case .text(let txt, _, _) = first.content.first {
            XCTAssertTrue(txt.contains("SHARING_OFF"))
        }
        let seenAfterFirst = await promptCounter.promptsSeen
        XCTAssertEqual(seenAfterFirst.count, 1)
        XCTAssertEqual(seenAfterFirst.first?.clientName, "Antigravity")
        XCTAssertEqual(seenAfterFirst.first?.tier, .t1)

        // 2. Immediate retry 5 seconds later (< 30s) returns SHARING_OFF WITHOUT opening a second prompt!
        clock.advance(seconds: 5.0)
        let retry = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "library_playlists", arguments: [:]),
            service: service,
            permissionCoordinator: coordinator,
            clientInfo: Client.Info(name: "antigravity-client", version: "1.0.0")
        )
        XCTAssertEqual(retry.isError, true)
        if case .text(let txt, _, _) = retry.content.first {
            XCTAssertTrue(txt.contains("SHARING_OFF"))
        }
        let seenAfterRetry = await promptCounter.promptsSeen
        XCTAssertEqual(seenAfterRetry.count, 1, "30s cooldown must suppress duplicate consent prompts (F-PERM-04)")

        // 3. After 31 seconds total (>= 30s), a new request prompts again!
        clock.advance(seconds: 26.0)
        let afterCooldown = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "history_recent", arguments: [:]),
            service: service,
            permissionCoordinator: coordinator,
            clientInfo: Client.Info(name: "antigravity-client", version: "1.0.0")
        )
        XCTAssertEqual(afterCooldown.isError, true)
        let seenAfterCooldown = await promptCounter.promptsSeen
        XCTAssertEqual(seenAfterCooldown.count, 2, "After 30s cooldown expires, a new request may prompt again")
    }

    func testA7AllowContinuesInFlightT2PlaylistCreateAndPersistsToggles() async throws {
        let (dir, storage) = try makeTempFileURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = FakeMusicService()
        let coordinator = PermissionCoordinator(
            storageFileURL: storage,
            consentTimeoutSeconds: 5.0,
            declineCooldownSeconds: 30.0,
            presenterAttached: true
        )

        await coordinator.setStateObserver(presenterAttached: true) { snap in
            if let active = snap.activePrompt {
                Task {
                    // User clicks "允许修改" / "开启共享"
                    await coordinator.resolveActivePrompt(id: active.id, decision: .allow)
                }
            }
        }

        // 1. T2 playlist_create while switch is OFF -> prompts -> user clicks Allow -> executes and creates playlist!
        let createdRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "playlist_create",
                arguments: [
                    "name": .string("周五深夜"),
                    "description": .string("专注器乐精选"),
                    "song_ids": .array([.string("fake-song-001"), .string("fake-song-002")])
                ]
            ),
            service: service,
            permissionCoordinator: coordinator,
            clientInfo: Client.Info(name: "codex-mcp-client", version: "0.172.0")
        )
        XCTAssertEqual(createdRes.isError, false)
        guard case .text(let createJSON, _, _) = createdRes.content.first else {
            return XCTFail("Expected PlaylistWriteResponse JSON")
        }
        let created = try JSONDecoder().decode(PlaylistWriteResponse.self, from: Data(createJSON.utf8))
        XCTAssertEqual(created.name, "周五深夜")
        XCTAssertEqual(created.added_track_count, 2)
        XCTAssertTrue(created.playlist_id.hasPrefix("p."))

        // 2. Append another song to the newly created playlist (T2 already ON -> immediate success)
        let appendRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "playlist_append",
                arguments: [
                    "playlist_id": .string(created.playlist_id),
                    "song_ids": .array([.string("fake-song-003")])
                ]
            ),
            service: service,
            permissionCoordinator: coordinator,
            clientInfo: Client.Info(name: "codex-mcp-client", version: "0.172.0")
        )
        XCTAssertEqual(appendRes.isError, false)

        // 3. Reject appending to editorial 'pl.*' playlist
        let badEditorial = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "playlist_append",
                arguments: [
                    "playlist_id": .string("pl.fake001"),
                    "song_ids": .array([.string("fake-song-001")])
                ]
            ),
            service: service,
            permissionCoordinator: coordinator
        )
        XCTAssertEqual(badEditorial.isError, true)
        if case .text(let errTxt, _, _) = badEditorial.content.first {
            XCTAssertTrue(errTxt.contains("INVALID_ARGUMENTS"))
        }

        // 4. Test library_add and song_rate, plus playing the newly created personal 'p.*' playlist via collection_play
        let addRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "library_add",
                arguments: ["item_ids": .array([.string("fake-song-003")])]
            ),
            service: service,
            permissionCoordinator: coordinator
        )
        XCTAssertEqual(addRes.isError, false)

        let rateRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "song_rate",
                arguments: ["song_id": .string("fake-song-001"), "rating": .string("love")]
            ),
            service: service,
            permissionCoordinator: coordinator
        )
        XCTAssertEqual(rateRes.isError, false)
        let recordedRating = await service.rating(forSongID: "fake-song-001")
        XCTAssertEqual(recordedRating, .love)

        let playPersonal = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "collection_play",
                arguments: [
                    "id": .string(created.playlist_id),
                    "kind": .string("playlist")
                ]
            ),
            service: service,
            permissionCoordinator: coordinator,
            clientInfo: Client.Info(name: "codex-mcp-client", version: "0.172.0")
        )
        XCTAssertEqual(playPersonal.isError, false)
        if case .text(let playJSON, _, _) = playPersonal.content.first {
            let playDecoded = try JSONDecoder().decode(CollectionPlayResponse.self, from: Data(playJSON.utf8))
            XCTAssertEqual(playDecoded.enqueued_count, 3)
            XCTAssertEqual(playDecoded.status.set_title, "周五深夜")
        }

        // 5. Verify persistence reload from disk
        let reloaded = PermissionCoordinator(storageFileURL: storage)
        let snap = await reloaded.snapshot()
        XCTAssertTrue(snap.sharingEnabled)
        XCTAssertTrue(snap.changesEnabled)
    }

    func testConsentTimeoutReturnsConsentPendingAndAuditNeverStoresLibraryContent() async throws {
        let (dir, storage) = try makeTempFileURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = FakeMusicService()
        let coordinator = PermissionCoordinator(
            storageFileURL: storage,
            consentTimeoutSeconds: 0.08,
            declineCooldownSeconds: 30.0,
            presenterAttached: true
        )

        // 1. Do not resolve prompt -> expires after 80ms -> returns CONSENT_PENDING
        let timedOutRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "library_search",
                arguments: ["text": .string("ULTRA_SECRET_PERSONAL_QUERY_999")]
            ),
            service: service,
            permissionCoordinator: coordinator,
            clientInfo: Client.Info(name: "codex-mcp-client", version: "0.172.0")
        )
        XCTAssertEqual(timedOutRes.isError, true)
        if case .text(let txt, _, _) = timedOutRes.content.first {
            XCTAssertTrue(txt.contains("CONSENT_PENDING"), "Expected CONSENT_PENDING, got \(txt)")
        }

        // 2. Enable T1 & T2 and run 55 requests with sensitive strings to verify 50-item cap & zero content leakage (F-PERM-07 / S5)
        await coordinator.setSharingEnabled(true)
        await coordinator.setChangesEnabled(true)

        for idx in 1...55 {
            _ = await ToolDispatcher.execute(
                params: CallTool.Parameters(
                    name: "playlist_create",
                    arguments: [
                        "name": .string("PRIVATE_PLAYLIST_SECRET_\(idx)"),
                        "song_ids": .array([.string("fake-song-001")])
                    ]
                ),
                service: service,
                permissionCoordinator: coordinator,
                clientInfo: Client.Info(name: "codex-mcp-client", version: "0.172.0")
            )
        }

        let snap = await coordinator.snapshot()
        XCTAssertEqual(snap.recentRequests.count, 50, "Audit log must be capped at 50 entries")

        let diskRaw = try String(contentsOf: storage, encoding: .utf8)
        XCTAssertFalse(diskRaw.contains("ULTRA_SECRET_PERSONAL_QUERY_999"), "Audit log must never persist library search queries")
        XCTAssertFalse(diskRaw.contains("PRIVATE_PLAYLIST_SECRET_"), "Audit log must never persist user playlist names")

        let perms = (try FileManager.default.attributesOfItem(atPath: storage.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(perms & 0o777, 0o600)

        await coordinator.clearRecentRequests()
        let cleared = await coordinator.snapshot()
        XCTAssertTrue(cleared.recentRequests.isEmpty)
    }

    func testAppleMusicWebCodecMapsLibrarySongsAndPlaylistsAccurately() throws {
        let sampleJSON = Data(
            #"""
            {
              "data": [
                {
                  "id": "i.localTrack123",
                  "type": "library-songs",
                  "attributes": {
                    "name": "Corcovado",
                    "artistName": "Stan Getz & Astrud Gilberto",
                    "albumName": "Getz/Gilberto",
                    "durationInMillis": 260400,
                    "artwork": {
                      "url": "https://is1-ssl.mzstatic.com/image/thumb/{w}x{h}bb.jpg"
                    },
                    "playParams": {
                      "id": "i.localTrack123",
                      "kind": "song",
                      "isLibrary": true,
                      "catalogId": "1422656591"
                    }
                  }
                }
              ]
            }
            """#.utf8
        )
        let decoded = try JSONDecoder().decode(AppleMusicWebCodec.DataEnvelope.self, from: sampleJSON)
        let mapped = AppleMusicWebCodec.mapSongOrItem(try XCTUnwrap(decoded.data.first))
        XCTAssertEqual(mapped.summary.id, "1422656591", "Library songs with catalogId must expose directly playable catalog store ID")
        XCTAssertEqual(mapped.catalogStoreID, "1422656591")
        XCTAssertEqual(mapped.summary.kind, "song")
        XCTAssertEqual(mapped.summary.duration_s, 260)
        XCTAssertEqual(mapped.artworkURL?.absoluteString, "https://is1-ssl.mzstatic.com/image/thumb/224x224bb.jpg")

        let playlistJSON = Data(
            #"""
            {
              "data": [
                {
                  "id": "p.abc123XYZ",
                  "type": "library-playlists",
                  "attributes": {
                    "name": "深夜专注",
                    "canEdit": true,
                    "description": { "standard": "写代码专用" }
                  }
                }
              ]
            }
            """#.utf8
        )
        let plEnv = try JSONDecoder().decode(AppleMusicWebCodec.DataEnvelope.self, from: playlistJSON)
        let pl = AppleMusicWebCodec.mapLibraryPlaylist(try XCTUnwrap(plEnv.data.first))
        XCTAssertEqual(pl.id, "p.abc123XYZ")
        XCTAssertEqual(pl.title, "深夜专注")
        XCTAssertEqual(pl.description, "写代码专用")
        XCTAssertTrue(pl.can_edit)

        // Unmatched uploaded local song ('i.*' without catalogId) must report playable=false;
        // library-albums ('l.*') with catalog relationship map to numeric catalog ID
        let mixedJSON = Data(
            #"""
            {
              "data": [
                {
                  "id": "i.uploadedOnly",
                  "type": "library-songs",
                  "attributes": {
                    "name": "Home Demo",
                    "artistName": "Local Artist",
                    "durationInMillis": 120000,
                    "playParams": { "id": "i.uploadedOnly", "kind": "song", "isLibrary": true }
                  }
                },
                {
                  "id": "l.qrRWYhq",
                  "type": "library-albums",
                  "attributes": {
                    "name": "Kind of Blue",
                    "artistName": "Miles Davis"
                  },
                  "relationships": {
                    "catalog": {
                      "data": [{ "id": "268443092", "type": "albums" }]
                    }
                  }
                }
              ]
            }
            """#.utf8
        )
        let mixedEnv = try JSONDecoder().decode(AppleMusicWebCodec.DataEnvelope.self, from: mixedJSON)
        let uploadedMapped = AppleMusicWebCodec.mapSongOrItem(mixedEnv.data[0])
        XCTAssertEqual(uploadedMapped.summary.id, "i.uploadedOnly")
        XCTAssertFalse(uploadedMapped.summary.playable, "Uploaded song without catalogId cannot be enqueued via store queue")

        let libAlbumMapped = AppleMusicWebCodec.mapSongOrItem(mixedEnv.data[1])
        XCTAssertEqual(libAlbumMapped.summary.id, "268443092", "Library album with catalog relation maps to catalog album ID")
        XCTAssertTrue(libAlbumMapped.summary.playable)

        XCTAssertFalse(MusicKitMusicService.isSafeLibraryIdentifier("."))
        XCTAssertFalse(MusicKitMusicService.isSafeLibraryIdentifier(".."))
        XCTAssertFalse(MusicKitMusicService.isSafeLibraryIdentifier("p..evil"))
        XCTAssertTrue(MusicKitMusicService.isSafeLibraryIdentifier("p.abc123XYZ"))
    }

    func testLibraryAlbumAndArtistT1ChainAndCoalescedAuditEntries() async throws {
        let service = FakeMusicService()
        let coordinator = PermissionCoordinator(
            consentTimeoutSeconds: 5.0,
            declineCooldownSeconds: 30.0,
            presenterAttached: true
        )

        // Without T1 enabled, l.* album_tracks must prompt/fail when declined; when allowed, two concurrent T1 calls both succeed & log
        Task {
            try? await Task.sleep(nanoseconds: 30_000_000)
            await coordinator.resolveActivePrompt(decision: .allow)
        }

        async let searchCall = ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "library_search",
                arguments: [
                    "text": .string("Miles"),
                    "types": .array([.string("album"), .string("artist")])
                ]
            ),
            service: service,
            permissionCoordinator: coordinator,
            clientInfo: Client.Info(name: "codex-mcp-client", version: "0.172.0")
        )
        async let recentCall = ToolDispatcher.execute(
            params: CallTool.Parameters(name: "history_recent", arguments: [:]),
            service: service,
            permissionCoordinator: coordinator,
            clientInfo: Client.Info(name: "codex-mcp-client", version: "0.172.0")
        )

        let (searchRes, recentRes) = await (searchCall, recentCall)
        XCTAssertEqual(searchRes.isError, false)
        XCTAssertEqual(recentRes.isError, false)

        let snap = await coordinator.snapshot()
        XCTAssertEqual(snap.recentRequests.count, 2, "Both coalesced T1 calls must record an audit entry")

        // Follow-up album_tracks('l.*') and artist_details('r.*' & 'artist:...') succeed seamlessly
        let lAlbumRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "album_tracks", arguments: ["album_id": .string("l.fake-lib-album-001")]),
            service: service,
            permissionCoordinator: coordinator
        )
        XCTAssertEqual(lAlbumRes.isError, false)

        let rArtistRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "artist_details", arguments: ["artist_id": .string("r.fake-lib-artist-001")]),
            service: service,
            permissionCoordinator: coordinator
        )
        XCTAssertEqual(rArtistRes.isError, false)

        let synthArtistRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "artist_details", arguments: ["artist_id": .string("artist:Miles Davis")]),
            service: service,
            permissionCoordinator: coordinator
        )
        XCTAssertEqual(synthArtistRes.isError, false)
    }
}
