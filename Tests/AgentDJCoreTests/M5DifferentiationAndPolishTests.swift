import Foundation
import MCP
import MCPCore
import Music
import Transport
import XCTest

final class M5DifferentiationAndPolishTests: XCTestCase {
    private func makeShortTempDir() throws -> URL {
        let base = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("adj-m5-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    func testFocusSessionQueuesSufficientDurationAndArmsSleepTimerInOneCall() async throws {
        let service = FakeMusicService()

        let result = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "focus_session",
                arguments: [
                    "duration_minutes": .int(50),
                    "mood": .string("爵士 专注")
                ]
            ),
            service: service,
            clientInfo: Client.Info(name: "codex-mcp-client", version: "0.172.0")
        )
        XCTAssertEqual(result.isError, false)

        let text = result.content.compactMap { item -> String? in
            if case .text(let s, _, _) = item { return s }
            return nil
        }.first ?? "{}"
        let payload = try JSONDecoder().decode(FocusSessionResponse.self, from: Data(text.utf8))

        XCTAssertEqual(payload.status.state, "playing")
        XCTAssertEqual(payload.target_duration_s, 3000)
        XCTAssertGreaterThanOrEqual(payload.total_duration_s, 3000, "focus_session must accumulate >= 50 min of music")
        XCTAssertEqual(payload.sleep_timer_remaining_s, 3000)
        XCTAssertTrue(payload.set_title.contains("专注"))

        // Prior shuffle=true & repeat=one must be cleanly reset when focus_session defaults to shuffle=false
        _ = try await service.playerModes(shuffle: true, repeatMode: .one)
        let resetRes = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "focus_session",
                arguments: ["duration_minutes": .int(15), "mood": .string("爵士")]
            ),
            service: service
        )
        XCTAssertEqual(resetRes.isError, false)
        let resetText = resetRes.content.compactMap { if case .text(let s, _, _) = $0 { return s }; return nil }.first ?? "{}"
        let resetPayload = try JSONDecoder().decode(FocusSessionResponse.self, from: Data(resetText.utf8))
        XCTAssertEqual(resetPayload.status.shuffle, false)
        XCTAssertEqual(resetPayload.status.repeat_mode, "off")

        // Short (<60s) tracks: 10-minute session with 40s lo-fi beats must queue 15 tracks (600s >= 600s),
        // and a 60-minute session hitting the 50-song cap (2000s < 3600s) must enable repeat=all automatically.
        let shortTrackService = FakeMusicService(tracks: [
            TrackSummary(id: "lofi-1", title: "Rain Loop", artist: "LoFi", album: "Beats", duration_s: 40),
            TrackSummary(id: "lofi-2", title: "Night Loop", artist: "LoFi", album: "Beats", duration_s: 40)
        ])
        let short10 = try await shortTrackService.focusSession(
            queries: ["Loop"],
            durationMinutes: 10,
            setTitle: nil,
            shuffle: false,
            clientName: "Codex"
        )
        XCTAssertGreaterThanOrEqual(short10.total_duration_s, 600)
        XCTAssertEqual(short10.enqueued_count, 15)

        let long60 = try await shortTrackService.focusSession(
            queries: ["Loop"],
            durationMinutes: 60,
            setTitle: nil,
            shuffle: false,
            clientName: "Codex"
        )
        XCTAssertEqual(long60.enqueued_count, 50)
        XCTAssertEqual(long60.status.repeat_mode, "all")

        // Validation errors: out-of-range duration & missing mood/queries
        let invalidDuration = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "focus_session",
                arguments: ["duration_minutes": .int(0), "mood": .string("ambient")]
            ),
            service: service
        )
        XCTAssertEqual(invalidDuration.isError, true)

        let missingQuery = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "focus_session",
                arguments: ["duration_minutes": .int(25)]
            ),
            service: service
        )
        XCTAssertEqual(missingQuery.isError, true)
    }

    func testClientAttributionTracksLastModifierAndInsertedQueueEntries() async throws {
        let service = FakeMusicService()
        let search = try await service.catalogSearch(queries: ["爵士"], types: [.song], limitPerType: 3)
        let songs = search.results.first?.items ?? []
        XCTAssertGreaterThanOrEqual(songs.count, 2)

        _ = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "queue_play",
                arguments: [
                    "song_ids": .array([.string(songs[0].id), .string(songs[1].id)]),
                    "position": .string("now"),
                    "set_title": .string("深夜写代码")
                ]
            ),
            service: service,
            clientInfo: Client.Info(name: "antigravity-client", version: "1.0.0")
        )

        let ui1 = await service.uiState()
        XCTAssertEqual(ui1.lastClientName, "Antigravity")
        XCTAssertNotNil(ui1.lastModifiedAt)
        XCTAssertEqual(ui1.upNextEntries.first?.isInserted, false)

        // Codex inserts a track next -> updates lastClientName to Codex & marks only inserted row
        _ = await ToolDispatcher.execute(
            params: CallTool.Parameters(
                name: "queue_play",
                arguments: [
                    "song_ids": .array([.string(songs[0].id)]),
                    "position": .string("next")
                ]
            ),
            service: service,
            clientInfo: Client.Info(name: "codex-mcp-client", version: "0.172.0")
        )

        let ui2 = await service.uiState()
        XCTAssertEqual(ui2.lastClientName, "Codex")
        XCTAssertEqual(ui2.upNextEntries.count, 2)
        XCTAssertEqual(ui2.upNextEntries[0].isInserted, true)
        XCTAssertEqual(ui2.upNextEntries[0].sourceClient, "Codex")
        XCTAssertEqual(ui2.upNextEntries[1].isInserted, false)
    }

    func testPromptsAndResourceListDoNotWakeBackendAndSubscribedResourceReceivesUpdates() async throws {
        final class WakeCounter: @unchecked Sendable {
            var toolWakes = 0
            var resourceWakes = 0
        }
        let wakeCounter = WakeCounter()
        let fakeService = FakeMusicService()
        let recorder = ClientHandshakeRecorder()

        let server = await MCPServerFactory.makeServer(
            recorder: recorder,
            callHandler: { params, info in
                wakeCounter.toolWakes += 1
                return await ToolDispatcher.execute(params: params, service: fakeService, clientInfo: info)
            },
            readResourceHandler: { params, _ in
                wakeCounter.resourceWakes += 1
                let payload = await fakeService.nowPlayingResourcePayload()
                let data = try JSONEncoder().encode(payload)
                let json = String(data: data, encoding: .utf8) ?? "{}"
                return ReadResource.Result(
                    contents: [.text(json, uri: params.uri, mimeType: "application/json")]
                )
            }
        )

        let (clientSide, serverSide) = await InMemoryTransport.createConnectedPair()
        try await server.start(transport: serverSide) { clientInfo, _ in
            await recorder.record(clientInfo)
        }
        let client = Client(name: "codex-mcp-client", version: "1.0.0")
        _ = try await client.connect(transport: clientSide)

        // 1. prompts/list, prompts/get, resources/list, resources/subscribe must NOT wake backend (F-ARCH-03 / A3)
        let promptsRes = try await client.listPrompts()
        XCTAssertEqual(Set(promptsRes.prompts.map(\.name)), ["dj_focus", "dj_wind_down", "dj_discover"])

        let focusPrompt = try await client.getPrompt(
            name: "dj_focus",
            arguments: ["duration_minutes": "45", "mood": "后摇 器乐"]
        )
        XCTAssertEqual(focusPrompt.messages.count, 1)

        let resourcesRes = try await client.listResources()
        XCTAssertEqual(resourcesRes.resources.map(\.uri), ["agentdj://now-playing"])

        try await client.subscribeToResource(uri: "agentdj://now-playing")
        XCTAssertEqual(wakeCounter.toolWakes, 0)
        XCTAssertEqual(wakeCounter.resourceWakes, 0)

        // 2. Register notification listener on client, trigger focus_session, and verify ResourceUpdatedNotification
        final class NotificationFlag: @unchecked Sendable {
            var updatedURIs: [String] = []
        }
        let flag = NotificationFlag()
        await client.onNotification(ResourceUpdatedNotification.self) { message in
            flag.updatedURIs.append(message.params.uri)
        }

        _ = try await client.callTool(
            name: "focus_session",
            arguments: ["duration_minutes": .int(20), "mood": .string("爵士")]
        )
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(wakeCounter.toolWakes, 1)
        XCTAssertTrue(flag.updatedURIs.contains("agentdj://now-playing"))

        // 3. Read agentdj://now-playing resource and verify live payload
        let readContents = try await client.readResource(uri: "agentdj://now-playing")
        XCTAssertEqual(wakeCounter.resourceWakes, 1)
        let jsonText = readContents.first?.text ?? "{}"
        let decoded = try JSONDecoder().decode(NowPlayingResourcePayload.self, from: Data(jsonText.utf8))
        XCTAssertEqual(decoded.uri, "agentdj://now-playing")
        XCTAssertEqual(decoded.status.state, "playing")
        XCTAssertEqual(decoded.last_modified_client, "Codex")

        // 4. Semantic fingerprint must ignore ticking elapsed_s & sleep_timer_remaining_s seconds
        let subState = ResourceSubscriptionState()
        let baseSnap = NowPlayingResourcePayload(
            status: PlayerStatusSnapshot(
                state: "playing",
                authorization_status: "authorized",
                set_title: "专注",
                current_track: TrackSummary(id: "1", title: "A", artist: "B", album: "C", duration_s: 200),
                elapsed_s: 12.5,
                queue_position: 1,
                queue_count: 3,
                shuffle: false,
                repeat_mode: "off",
                sleep_timer_remaining_s: 1500
            ),
            last_modified_client: "Codex",
            last_modified_at: "2026-12-05T12:00:00Z",
            up_next: [],
            up_next_count: 2,
            up_next_duration_s: 400
        )
        let tickedSnap = NowPlayingResourcePayload(
            status: PlayerStatusSnapshot(
                state: "playing",
                authorization_status: "authorized",
                set_title: "专注",
                current_track: TrackSummary(id: "1", title: "A", artist: "B", album: "C", duration_s: 200),
                elapsed_s: 14.0,
                queue_position: 1,
                queue_count: 3,
                shuffle: false,
                repeat_mode: "off",
                sleep_timer_remaining_s: 1498
            ),
            last_modified_client: "Codex",
            last_modified_at: "2026-12-05T12:00:00Z",
            up_next: [],
            up_next_count: 2,
            up_next_duration_s: 400
        )
        let pausedSnap = NowPlayingResourcePayload(
            status: PlayerStatusSnapshot(
                state: "paused",
                authorization_status: "authorized",
                set_title: "专注",
                current_track: TrackSummary(id: "1", title: "A", artist: "B", album: "C", duration_s: 200),
                elapsed_s: 14.0,
                queue_position: 1,
                queue_count: 3,
                shuffle: false,
                repeat_mode: "off",
                sleep_timer_remaining_s: 1498
            ),
            last_modified_client: "Codex",
            last_modified_at: "2026-12-05T12:00:00Z",
            up_next: [],
            up_next_count: 2,
            up_next_duration_s: 400
        )
        let baseJSON = String(data: try JSONEncoder().encode(baseSnap), encoding: .utf8)
        let tickedJSON = String(data: try JSONEncoder().encode(tickedSnap), encoding: .utf8)
        let pausedJSON = String(data: try JSONEncoder().encode(pausedSnap), encoding: .utf8)

        await subState.syncFingerprint(fromJSON: baseJSON)
        let changedOnTick = await subState.recordObservedNowPlaying(tickedJSON)
        XCTAssertFalse(changedOnTick, "Ticking elapsed_s/countdown must NOT spam ResourceUpdatedNotification")
        let changedOnPause = await subState.recordObservedNowPlaying(pausedJSON)
        XCTAssertTrue(changedOnPause, "State change playing -> paused MUST trigger ResourceUpdatedNotification")

        await client.disconnect()
        await server.stop()
    }

    func testGeneralPreferencesPersistenceAndDiagnosticExportContainsZeroSecretsOrLibraryData() async throws {
        let dir = try makeShortTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let prefURL = InternalChannelPaths.generalPreferencesFileURL(in: dir)
        let prefs = GeneralPreferencesCoordinator(storageFileURL: prefURL)
        let initial = await prefs.snapshot()
        XCTAssertTrue(initial.launchAtLogin)
        XCTAssertTrue(initial.animateMenuBarIcon)
        XCTAssertEqual(initial.language, .system)
        XCTAssertEqual(initial.defaultSleepTimer, .thirtyMinutes)
        XCTAssertEqual(AppLanguagePreference.system.resolved(preferredLanguages: ["en-US", "zh-Hans"]), .english)
        XCTAssertEqual(AppLanguagePreference.system.resolved(preferredLanguages: ["zh-Hans-CN"]), .zhHans)

        await prefs.setLaunchAtLogin(false)
        await prefs.setAnimateMenuBarIcon(false)
        await prefs.setLanguage(.english)
        await prefs.setDefaultSleepTimer(.sixtyMinutes)

        let reloaded = GeneralPreferencesCoordinator(storageFileURL: prefURL)
        let snap = await reloaded.snapshot()
        XCTAssertFalse(snap.launchAtLogin)
        XCTAssertFalse(snap.animateMenuBarIcon)
        XCTAssertEqual(snap.language, .english)
        XCTAssertEqual(snap.defaultSleepTimer, .sixtyMinutes)

        // S5 Security & Privacy Check: Diagnostic export must strip >7d events and NEVER contain tokens, paths, or song/playlist titles
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        let secretSongTitle = "SUPER_SECRET_PRIVATE_SONG_TITLE_991"
        let secretSetTitle = "PRIVATE_SET_NAME_882"
        let secretExecPath = "/CustomHome/PrivatePerson/Downloads/AgentDJ.app/Contents/MacOS/AgentDJ"

        let uiState = ResidentUIState(
            authorizationStatus: "authorized",
            canPlayCatalog: true,
            playbackState: "playing",
            setTitle: secretSetTitle,
            lastClientName: "Codex",
            lastModifiedAt: now,
            currentTrack: TrackSummary(
                id: "12345",
                title: secretSongTitle,
                artist: "SecretArtistName",
                album: "SecretAlbumName",
                duration_s: 210
            ),
            currentArtworkURL: URL(string: "https://example.com/secret-art.jpg"),
            elapsedSeconds: 42,
            queuePosition: 1,
            queueCount: 5,
            shuffle: true,
            repeatMode: "all",
            sleepTimerRemainingSeconds: 1200
        )

        let permSnap = PermissionSnapshot(
            sharingEnabled: true,
            changesEnabled: false,
            activePrompt: nil,
            recentRequests: [
                ConsentAuditEntry(
                    timestamp: now.addingTimeInterval(-3600),
                    tier: .t1,
                    clientName: "Codex",
                    toolName: "history_recent",
                    actionSummary: secretSongTitle,
                    outcome: .allowed
                ),
                ConsentAuditEntry(
                    timestamp: now.addingTimeInterval(-9 * 86_400),
                    tier: .t2,
                    clientName: "Antigravity",
                    toolName: "playlist_create",
                    actionSummary: "old_event",
                    outcome: .declined
                )
            ]
        )

        let connSnap = ConnectionSnapshot(
            currentExecutablePath: secretExecPath,
            needsReconnect: false,
            hasCompletedOnboarding: true,
            connectedClients: [
                ConnectedClientRecord(
                    displayName: "Codex",
                    rawClientName: "codex-mcp-client",
                    lastSeenAt: now.addingTimeInterval(-600),
                    lastToolName: "focus_session"
                ),
                ConnectedClientRecord(
                    displayName: "Antigravity",
                    rawClientName: "antigravity-client",
                    lastSeenAt: now.addingTimeInterval(-10 * 86_400),
                    lastToolName: "player_status"
                )
            ]
        )

        let iso = ISO8601DateFormatter()
        let report = DiagnosticReportBuilder.build(
            now: now,
            macosVersion: "macOS 15.0",
            uiState: uiState,
            permissionSnapshot: permSnap,
            connectionSnapshot: connSnap,
            generalPreferences: snap,
            networkConstrained: true,
            recentIPCCalls: [
                (iso.string(from: now.addingTimeInterval(-120)), "codex-mcp-client", "focus_session"),
                (iso.string(from: now.addingTimeInterval(-60)), secretExecPath, "player_status"),
                ("not-an-iso-date", "codex-mcp-client", "player_status"),
                (iso.string(from: now.addingTimeInterval(-8 * 86_400)), "antigravity-client", "queue_play")
            ]
        )

        XCTAssertEqual(report.connected_clients_7d.count, 1)
        XCTAssertEqual(report.permission_events_7d.count, 1)
        XCTAssertEqual(report.recent_tool_calls_7d.count, 2)
        XCTAssertEqual(report.recent_tool_calls_7d[1].client_name, "Custom MCP Client")

        let jsonString = String(data: try DiagnosticReportBuilder.encodeJSON(report), encoding: .utf8) ?? ""
        for forbidden in [secretSongTitle, secretSetTitle, "SecretArtistName", "SecretAlbumName", secretExecPath, "PrivatePerson"] {
            XCTAssertFalse(jsonString.contains(forbidden), "Diagnostic report leaked sensitive value: \(forbidden)")
        }
    }
}
