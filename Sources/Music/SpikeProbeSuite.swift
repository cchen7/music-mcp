#if DEBUG
import AppKit
import ApplicationServices
import Foundation
import MediaPlayer
@preconcurrency import MusicKit
import Security

public enum SpikeProbeSuite {
    public static func run(probe: String) async -> String {
        let raw: String
        switch probe {
        case "homepod-discovery":
            raw = await probeHomePodDiscovery()

        case "homepod-music-access":
            raw = await probeMusicControlAccess()

        case "all-safe":
            var sections: [String] = []
            for name in [
                "sandbox-and-keychain",
                "musickit-auth-and-catalog",
                "charts-cn",
                "history-and-library-readonly",
                "library-write-compile-contract",
                "queue-and-station-contract",
                "now-playing-and-remote-commands",
                "app-nap-activity",
                "sound-settings-url"
            ] {
                let out = await run(probe: name)
                sections.append("=== \(name) ===\n\(out)")
            }
            raw = sections.joined(separator: "\n\n")

        case "sandbox-and-keychain":
            let containerID = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] ?? "(none)"
            let homePath = FileManager.default.homeDirectoryForCurrentUser.path
            let isContainerized = homePath.contains("/Library/Containers/")
            let keychainStatus = probeKeychainReadOnly()
            raw = """
            container_id=\(containerID)
            home_redacted=\(redactPaths(homePath))
            is_sandbox_container=\(isContainerized)
            keychain_copy_matching_osstatus=\(keychainStatus)
            """

        case "musickit-auth-and-catalog":
            let auth = MusicAuthorization.currentStatus
            var subStatus = "skipped (authorization=\(auth))"
            var searchStatus = "skipped (authorization=\(auth))"
            if auth == .authorized {
                do {
                    let sub = try await MusicSubscription.current
                    subStatus = "canPlayCatalogContent=\(sub.canPlayCatalogContent), canBecomeSubscriber=\(sub.canBecomeSubscriber)"
                } catch {
                    subStatus = "error: \(error)"
                }
                do {
                    var req = MusicCatalogSearchRequest(term: "Jazz", types: [Song.self])
                    req.limit = 2
                    let resp = try await req.response()
                    searchStatus = "songs_count=\(resp.songs.count)"
                } catch {
                    searchStatus = "error: \(error)"
                }
            }
            raw = """
            authorization_currentStatus=\(auth)
            subscription_probe=\(subStatus)
            catalog_search_probe=\(searchStatus)
            """

        case "charts-cn":
            let auth = MusicAuthorization.currentStatus
            var chartOutcome = "not_run (authorization=\(auth); requires H2/H3 MusicKit App Service + user auth)"
            if auth == .authorized {
                do {
                    var req = MusicCatalogChartsRequest(kinds: [.mostPlayed], types: [Song.self, Album.self, Playlist.self])
                    req.limit = 5
                    let res = try await req.response()
                    let songs = res.songCharts.first?.items ?? []
                    let samples = songs.prefix(3).map { "\($0.id.rawValue):\($0.title) - \($0.artistName)" }.joined(separator: " | ")
                    chartOutcome = "songCharts=\(res.songCharts.count)(items=\(songs.count)), albumCharts=\(res.albumCharts.count), playlistCharts=\(res.playlistCharts.count), public_samples=[\(samples)]"
                } catch {
                    chartOutcome = "error: \(error)"
                }
            }
            raw = """
            api_available_macos14=true (MusicCatalogChartsRequest kinds: mostPlayed/cityTop/dailyGlobalTop)
            runtime_result=\(chartOutcome)
            """

        case "history-and-library-readonly":
            let auth = MusicAuthorization.currentStatus
            let compileContract = verifyHistoryAndLibraryReadAPIsCompile()
            var runtimeNote = "not_run (authorization=\(auth))"
            var heavyRotNote = "not_run (authorization=\(auth))"
            var localLibraryNote = "not_run (authorization=\(auth))"
            if auth == .authorized {
                do {
                    var recentReq = MusicRecentlyPlayedRequest<Song>()
                    recentReq.limit = 1
                    let recentRes = try await recentReq.response()
                    runtimeNote = "recentlyPlayedSongs_accessible=true (sample_count=\(recentRes.items.count))"
                } catch {
                    runtimeNote = "recentlyPlayedSongs_error=\(error)"
                }
                do {
                    let hrURL = URL(string: "https://api.music.apple.com/v1/me/history/heavy-rotation?limit=1")!
                    let hrRes = try await MusicDataRequest(urlRequest: URLRequest(url: hrURL)).response()
                    heavyRotNote = "heavyRotation_http_status=\(hrRes.urlResponse.statusCode) (bytes=\(hrRes.data.count))"
                } catch {
                    heavyRotNote = "heavyRotation_error=\(error)"
                }
                do {
                    var libReq = MusicLibraryRequest<Song>()
                    libReq.limit = 1
                    let libRes = try await libReq.response()
                    localLibraryNote = "localLibrarySongs_accessible=true (has_at_least_one=\(!libRes.items.isEmpty))"
                } catch {
                    localLibraryNote = "localLibrarySongs_error=\(error)"
                }
            }
            raw = """
            \(compileContract)
            runtime_recently_played_probe=\(runtimeNote)
            runtime_heavy_rotation_probe=\(heavyRotNote)
            runtime_local_library_probe=\(localLibraryNote)
            """

        case "live-queue-and-station":
            raw = await runLiveQueueAndStationProbe()

        case "play-catalog-brief":
            raw = await runPlayCatalogBriefProbe()

        case "library-write-compile-contract":
            raw = verifyLibraryWriteAPIsCompileWithoutExecuting()

        case "queue-and-station-contract":
            raw = verifyQueueAndStationAPIsCompile()

        case "now-playing-and-remote-commands":
            let center = MPRemoteCommandCenter.shared()
            let target = center.togglePlayPauseCommand.addTarget { _ in .success }
            let enabled = center.togglePlayPauseCommand.isEnabled
            center.togglePlayPauseCommand.removeTarget(target)
            let infoCenterAvailable = MPNowPlayingInfoCenter.default()
            raw = """
            mp_now_playing_info_center_available=\(type(of: infoCenterAvailable))
            mp_remote_command_toggle_target_registered=true
            mp_remote_command_toggle_enabled=\(enabled)
            """

        case "app-nap-activity":
            let token = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep],
                reason: "AgentDJ M0 Q10 App Nap verification"
            )
            let tokenType = String(describing: type(of: token))
            ProcessInfo.processInfo.endActivity(token)
            raw = """
            begin_activity_succeeded=true
            activity_token_type=\(tokenType)
            options=userInitiatedAllowingIdleSystemSleep
            """

        case "sound-settings-url":
            let urlString = "x-apple.systempreferences:com.apple.Sound-Settings.extension"
            let url = URL(string: urlString)!
            let handlerURL = NSWorkspace.shared.urlForApplication(toOpen: url)
            let extExists = FileManager.default.fileExists(
                atPath: "/System/Library/ExtensionKit/Extensions/Sound-Settings.appex"
            )
            let osVer = ProcessInfo.processInfo.operatingSystemVersionString
            raw = """
            macos_version=\(osVer)
            tested_url=\(urlString)
            resolved_handler_app=\(handlerURL?.path ?? "nil")
            sound_settings_appex_exists=\(extExists)
            """

        default:
            raw = "Unknown probe: \(probe)"
        }

        return redactPaths(raw)
    }

    /// Check the signed app's existing access without launching Music or prompting for permissions.
    @MainActor
    private static func probeMusicControlAccess() -> String {
        let trusted = AXIsProcessTrusted()
        let flags = "ax_trusted=\(trusted) post_event_preflight=\(CGPreflightPostEventAccess())"
        guard trusted else { return "\(flags) music_ui=not_checked" }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music")
        guard apps.count == 1, let music = apps.first else { return "\(flags) music_ui=no_unique_process" }
        let app = AXUIElementCreateApplication(music.processIdentifier)
        var role: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(app, kAXRoleAttribute as CFString, &role)
        guard result == .success, role as? String == kAXApplicationRole else {
            return "\(flags) music_ui=unconfirmed ax_result=\(result.rawValue)"
        }
        return "\(flags) music_ui=application_role_read"
    }

    /// Explicit Debug probe only. No route selection, library access, or playback.
    /// A missing discovery response can mean the system denied the routing service.
    @MainActor
    private static func probeHomePodDiscovery() async -> String {
        guard let sourceClass = NSClassFromString("MPAVEndpointRoutingDataSource") as? NSObject.Type,
              ["init", "setDiscoveryMode:", "didReceiveDiscoveryResults", "endpoints"].allSatisfy({
                  sourceClass.instancesRespond(to: NSSelectorFromString($0))
              })
        else { return "endpoint_discovery=unsupported" }

        let source = sourceClass.init()
        source.setValue(2, forKey: "discoveryMode")
        defer { source.setValue(0, forKey: "discoveryMode") }
        do {
            try await Task.sleep(for: .seconds(5))
        } catch {
            return "endpoint_discovery=cancelled"
        }
        guard source.value(forKey: "didReceiveDiscoveryResults") as? Bool == true else {
            return "endpoint_discovery=no_response"
        }
        guard let endpoints = source.value(forKey: "endpoints") as? NSDictionary else {
            return "endpoint_discovery=unknown_format"
        }
        // Count all reported endpoints. Their presence alone cannot prove HomePod playback.
        return "endpoint_discovery=responded endpoint_count=\(endpoints.count)"
    }

    private static func probeKeychainReadOnly() -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.agentdj.m0-probe-nonexistent",
            kSecAttrAccount as String: "probe",
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        return SecItemCopyMatching(query as CFDictionary, nil)
    }

    private static func verifyHistoryAndLibraryReadAPIsCompile() -> String {
        let _ = { () async throws in
            var recentSongs = MusicRecentlyPlayedRequest<Song>()
            recentSongs.limit = 5
            _ = try await recentSongs.response()

            var recentContainers = MusicRecentlyPlayedContainerRequest()
            recentContainers.limit = 5
            _ = try await recentContainers.response()

            var libSongs = MusicLibraryRequest<Song>()
            libSongs.sort(by: \.playCount, ascending: false)
            libSongs.limit = 5
            _ = try await libSongs.response()
        }
        return """
        recently_played_songs_sdk=MusicRecentlyPlayedRequest<Song> (macOS 14.0+ compile OK)
        recently_played_containers_sdk=MusicRecentlyPlayedContainerRequest (macOS 14.0+ compile OK)
        library_sort_by_playCount_sdk=MusicLibraryRequest<Song>.sort(by: \\.playCount) (macOS 14.0+ compile OK)
        heavy_rotation_note=No dedicated MusicHeavyRotationRequest struct in MusicKit; requires Apple Music REST API /v1/me/history/heavy-rotation via MusicDataRequest or fallback to MusicLibraryRequest sorted by playCount
        """
    }

    private static func verifyLibraryWriteAPIsCompileWithoutExecuting() -> String {
        // Compile-checked closure ONLY — never invoked without explicit PM consent (TaskSheet §6 & §3.D).
        // Empirical SDK finding on macOS: MusicLibrary.shared.createPlaylist / add(_:to:) / add(_:)
        // are marked @available(macOS, unavailable) in MusicKit.framework!
        // On macOS 14+, all four T2 write operations must use MusicDataRequest against Apple Music API
        // (which automatically attaches both Developer Token and Music User Token).
        let _ = { (songID: String, playlistID: String) async throws in
            var createReq = URLRequest(url: URL(string: "https://api.music.apple.com/v1/me/library/playlists")!)
            createReq.httpMethod = "POST"
            createReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            createReq.httpBody = Data(#"{"attributes":{"name":"AgentDJ 测试（请手动删除）","description":"M0 Q7"}}"#.utf8)
            _ = try await MusicDataRequest(urlRequest: createReq).response()

            var appendReq = URLRequest(url: URL(string: "https://api.music.apple.com/v1/me/library/playlists/\(playlistID)/tracks")!)
            appendReq.httpMethod = "POST"
            appendReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            appendReq.httpBody = Data(#"{"data":[{"id":"\#(songID)","type":"songs"}]}"#.utf8)
            _ = try await MusicDataRequest(urlRequest: appendReq).response()

            var addLibComps = URLComponents(string: "https://api.music.apple.com/v1/me/library")!
            addLibComps.queryItems = [URLQueryItem(name: "ids[songs]", value: songID)]
            var addLibReq = URLRequest(url: addLibComps.url!)
            addLibReq.httpMethod = "POST"
            _ = try await MusicDataRequest(urlRequest: addLibReq).response()

            let rateURL = URL(string: "https://api.music.apple.com/v1/me/ratings/songs/\(songID)")!
            var rateReq = URLRequest(url: rateURL)
            rateReq.httpMethod = "PUT"
            rateReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            rateReq.httpBody = Data(#"{"type":"ratings","attributes":{"value":1}}"#.utf8)
            _ = try await MusicDataRequest(urlRequest: rateReq).response()
        }
        return """
        native_musiclibrary_write_macos=@available(macOS, unavailable) — MusicLibrary.shared.createPlaylist / add(_:to:) / add(_:) are unavailable on macOS SDK!
        apple_music_api_via_musicdatarequest=SUPPORTED (MusicDataRequest compile OK for POST /v1/me/library/playlists, POST .../tracks, POST /v1/me/library?ids[songs]=..., PUT /v1/me/ratings/songs/{id})
        live_execution=SKIPPED_BY_RULE (never mutate real library without prior PM approval + H2/H3)
        """
    }

    private static func verifyQueueAndStationAPIsCompile() -> String {
        let _ = { (song: Song, station: Station) async throws in
            let player = ApplicationMusicPlayer.shared
            try await player.queue.insert(song, position: .afterCurrentEntry)
            try await player.queue.insert(song, position: .tail)
            var entries = player.queue.entries
            if entries.count >= 2 {
                entries.remove(at: 1)
                player.queue.entries = entries
            }
            player.queue = [station]
            try await player.play()
        }
        return """
        queue_insert_next=ApplicationMusicPlayer.shared.queue.insert(_:position: .afterCurrentEntry) (compile OK)
        queue_insert_tail=ApplicationMusicPlayer.shared.queue.insert(_:position: .tail) (compile OK)
        queue_entries_mutable=ApplicationMusicPlayer.shared.queue.entries is get/set MutableCollection (remove/move supported in-place on transient entries; full played history still benefits from app-owned SetSession model)
        station_queue_init=ApplicationMusicPlayer.shared.queue = [station] (compile OK)
        """
    }

    private static func runLiveQueueAndStationProbe() async -> String {
        guard MusicAuthorization.currentStatus == .authorized else {
            return "skipped (authorization=\(MusicAuthorization.currentStatus))"
        }
        var lines: [String] = []
        do {
            var songReq = MusicCatalogSearchRequest(term: "Miles Davis Kind of Blue", types: [Song.self])
            songReq.limit = 5
            let songs = Array(try await songReq.response().songs.prefix(4))
            guard songs.count >= 4 else {
                return "insufficient_catalog_songs=\(songs.count)"
            }
            let player = ApplicationMusicPlayer.shared
            let setOK = await CatalogStoreQueueBridge.setStoreQueue(storeIDs: [songs[0].id.rawValue, songs[1].id.rawValue])
            if !setOK {
                player.queue = [songs[0], songs[1]]
            }
            try await player.prepareToPlay()
            lines.append("store_bridge_used=\(setOK)")
            lines.append("initial_queue=\(player.queue.entries.map(\.title))")

            if !(await CatalogStoreQueueBridge.insertStoreQueueNext(storeIDs: [songs[2].id.rawValue])) {
                try await player.queue.insert(songs[2], position: .afterCurrentEntry)
            }
            lines.append("after_insert_next=\(player.queue.entries.map(\.title))")

            if !(await CatalogStoreQueueBridge.appendStoreQueue(storeIDs: [songs[3].id.rawValue])) {
                try await player.queue.insert(songs[3], position: .tail)
            }
            lines.append("after_insert_tail=\(player.queue.entries.map(\.title))")

            if player.queue.entries.count >= 3 {
                var entries = player.queue.entries
                let moved = entries.remove(at: entries.count - 1)
                entries.insert(moved, at: 1)
                player.queue.entries = entries
                lines.append("after_move=\(player.queue.entries.map(\.title))")
            }

            let firstTitle = songs[0].title
            try await player.skipToNextEntry()
            let retainedFirst = player.queue.entries.contains(where: { $0.title == firstTitle })
            lines.append("after_skip_next_current=\(player.queue.currentEntry?.title ?? "nil")")
            lines.append("played_entry_retained_in_queue_entries=\(retainedFirst) (total_entries=\(player.queue.entries.count))")
            player.stop()
        } catch {
            lines.append("queue_probe_error=\(error)")
        }

        do {
            var stReq = MusicCatalogSearchRequest(term: "Jazz", types: [Station.self])
            stReq.limit = 3
            let stations = try await stReq.response().stations
            if let station = stations.first {
                let player = ApplicationMusicPlayer.shared
                player.queue = [station]
                try await player.prepareToPlay()
                lines.append("station_found=\(station.id.rawValue):\(station.name)")
                lines.append("station_prepare_to_play=OK (currentEntry=\(player.queue.currentEntry?.title ?? station.name))")
                player.stop()
            } else {
                lines.append("station_found=none")
            }
        } catch {
            lines.append("station_probe_error=\(error)")
        }

        return lines.joined(separator: "\n")
    }

    private static func runPlayCatalogBriefProbe() async -> String {
        guard MusicAuthorization.currentStatus == .authorized else {
            return "skipped (authorization=\(MusicAuthorization.currentStatus))"
        }
        do {
            let service = MusicKitMusicService()
            let initial = try await service.playCatalogDemo(term: "Miles Davis Blue in Green")
            try await Task.sleep(for: .milliseconds(2500))
            let after = try await service.playerStatus()
            _ = try await service.playerControl(action: .pause)
            return """
            play_started_state=\(initial.state)
            track_id=\(initial.current_track?.id ?? "nil")
            track_title=\(initial.current_track?.title ?? "nil") - \(initial.current_track?.artist ?? "nil")
            elapsed_after_2500ms=\(String(format: "%.2f", after.elapsed_s))
            state_after_2500ms=\(after.state)
            """
        } catch {
            return "play_catalog_error=\(error)"
        }
    }

    public static func redactPaths(_ input: String) -> String {
        var result = input
        let usersPrefix = "/" + "Users/"
        let realUserHome = usersPrefix + NSUserName()
        result = result.replacingOccurrences(of: realUserHome, with: "~")
        if let regex = try? NSRegularExpression(pattern: usersPrefix + "[A-Za-z0-9._-]+") {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "~")
        }
        return result
    }
}
#endif
