import Foundation
import MCPCore
import MediaPlayer
@preconcurrency import MusicKit

extension MusicKitMusicService {
    func requireAuthorizedStatus() throws -> MusicAuthorization.Status {
        let auth = MusicAuthorization.currentStatus
        guard auth == .authorized else {
            throw AgentDJToolError(
                code: .notAuthorized,
                message: "Apple Music authorization status is '\(describeAuthInternal(auth))'.",
                hint: "Open AgentDJ in the macOS menu bar and complete '设置 Apple Music'."
            )
        }
        return auth
    }

    func requireActiveSubscription() async throws {
        let canPlay: Bool
        do {
            let sub = try await MusicSubscription.current
            canPlay = sub.canPlayCatalogContent
            lastKnownCanPlayCatalog = canPlay
            lastSubscriptionCheckAt = Date()
        } catch {
            throw AgentDJToolError(
                code: .upstreamError,
                message: "Unable to verify Apple Music subscription status: \(error.localizedDescription)",
                hint: "Ensure Apple Music is signed in and network is reachable, then retry."
            )
        }
        guard canPlay else {
            throw AgentDJToolError(
                code: .noSubscription,
                message: "Current Apple ID cannot play Apple Music catalog content.",
                hint: "Catalog search still works; tell the user an active Apple Music subscription is required to play."
            )
        }
    }

    public func artistDetails(
        artistID: String?,
        artistName: String?,
        include: [ArtistIncludeSection],
        limitPerSection: Int
    ) async throws -> ArtistDetailsResponse {
        _ = try requireAuthorizedStatus()
        let clampedLimit = min(max(1, limitPerSection), ToolCatalog.maxSearchLimitPerType)

        var effectiveID = artistID
        var effectiveName = artistName
        if let rawID = artistID {
            if rawID.hasPrefix("artist:") {
                let extracted = String(rawID.dropFirst("artist:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                effectiveID = nil
                if effectiveName == nil && !extracted.isEmpty {
                    effectiveName = extracted
                }
            } else if rawID.hasPrefix("r.") {
                let resolvedRef = try await resolveLibraryArtistReference(artistID: rawID)
                effectiveID = resolvedRef.catalogID
                if effectiveName == nil {
                    effectiveName = resolvedRef.fallbackName
                }
            }
        }

        do {
            let resolved = try await Self.fetchHydratedArtist(
                artistID: effectiveID,
                artistName: effectiveName,
                include: include,
                limit: clampedLimit
            )
            for (songID, summary, artURL, artObj) in resolved.cachedSongs {
                cacheSong(id: songID, summary: summary, artworkURL: artURL, musicArtwork: artObj)
            }
            return resolved.response
        } catch let toolErr as AgentDJToolError {
            throw toolErr
        } catch {
            throw AgentDJToolError(
                code: .upstreamError,
                message: "Failed to load artist details: \(error.localizedDescription)",
                hint: "Verify network connectivity or call catalog_search with types=[\"artist\"]."
            )
        }
    }

    public func albumTracks(albumID: String) async throws -> AlbumTracksResponse {
        _ = try requireAuthorizedStatus()
        do {
            let resolved: (response: AlbumTracksResponse, cachedSongs: [(String, TrackSummary, URL?, Artwork?)])
            if albumID.hasPrefix("l.") {
                resolved = try await fetchPersonalAlbumForPlayback(albumID: albumID)
            } else {
                resolved = try await Self.fetchHydratedAlbumTracks(albumID: albumID)
            }
            for (songID, summary, artURL, artObj) in resolved.cachedSongs {
                cacheSong(id: songID, summary: summary, artworkURL: artURL, musicArtwork: artObj)
            }
            return resolved.response
        } catch let toolErr as AgentDJToolError {
            throw toolErr
        } catch {
            throw AgentDJToolError(
                code: .upstreamError,
                message: "Failed to load album tracks: \(error.localizedDescription)",
                hint: "Call catalog_search with types=[\"album\"] to obtain a valid album_id."
            )
        }
    }

    public func topCharts(
        kinds: [ChartKindOption],
        types: [ChartItemTypeOption],
        genreID: String?,
        limit: Int
    ) async throws -> TopChartsResponse {
        _ = try requireAuthorizedStatus()
        let clampedLimit = min(max(1, limit), ToolCatalog.maxSearchLimitPerType)
        do {
            let resolved = try await Self.fetchTopCharts(
                kinds: kinds,
                types: types,
                genreID: genreID,
                limit: clampedLimit
            )
            for (songID, summary, artURL, artObj) in resolved.cachedSongs {
                cacheSong(id: songID, summary: summary, artworkURL: artURL, musicArtwork: artObj)
            }
            return resolved.response
        } catch let toolErr as AgentDJToolError {
            throw toolErr
        } catch {
            throw AgentDJToolError(
                code: .upstreamError,
                message: "Failed to fetch Apple Music top charts: \(error.localizedDescription)",
                hint: "Retry with default kinds=[\"most_played\"] or omit genre_id."
            )
        }
    }

    public func playlistTracks(playlistID: String, limit: Int) async throws -> PlaylistTracksResponse {
        _ = try requireAuthorizedStatus()
        let clampedLimit = min(max(1, limit), 100)
        if playlistID.hasPrefix("p.") {
            return try await fetchPersonalPlaylistTracks(playlistID: playlistID, limit: clampedLimit)
        }
        do {
            let resolved = try await Self.fetchHydratedPlaylistTracks(playlistID: playlistID, limit: clampedLimit)
            for (songID, summary, artURL, artObj) in resolved.cachedSongs {
                cacheSong(id: songID, summary: summary, artworkURL: artURL, musicArtwork: artObj)
            }
            return resolved.response
        } catch let toolErr as AgentDJToolError {
            throw toolErr
        } catch {
            throw AgentDJToolError(
                code: .upstreamError,
                message: "Failed to load playlist tracks: \(error.localizedDescription)",
                hint: "Call catalog_search with types=[\"playlist\"] to find a valid 'pl.*' catalog playlist ID."
            )
        }
    }

    public func collectionPlay(
        id: String,
        kind: CollectionPlayKind,
        shuffle: Bool?,
        setTitle: String?,
        clientName: String?
    ) async throws -> CollectionPlayResponse {
        let auth = try requireAuthorizedStatus()
        try await requireActiveSubscription()
        clearEndOfTrackSleepTimerIfNeeded()

        let player = ApplicationMusicPlayer.shared
        player.state.shuffleMode = .off

        switch kind {
        case .album:
            let albumData: (response: AlbumTracksResponse, cachedSongs: [(String, TrackSummary, URL?, Artwork?)])
            if id.hasPrefix("l.") {
                albumData = try await fetchPersonalAlbumForPlayback(albumID: id)
            } else {
                albumData = try await Self.fetchHydratedAlbumTracks(albumID: id)
            }
            for (songID, summary, artURL, artObj) in albumData.cachedSongs {
                cacheSong(id: songID, summary: summary, artworkURL: artURL, musicArtwork: artObj)
            }
            let playableSongs = albumData.cachedSongs.filter { $0.1.playable && Self.isValidCatalogStoreSongID($0.0) }
            guard !playableSongs.isEmpty else {
                throw AgentDJToolError(
                    code: .notInRegion,
                    message: "Album '\(albumData.response.album.title)' has no playable tracks in the current region.",
                    hint: "Search for another edition or album via catalog_search."
                )
            }
            let rawEntries = playableSongs.map {
                SetEntry(track: $0.1, artworkURL: $0.2, musicArtwork: $0.3, sourceClient: clientName)
            }
            session.replaceQueue(
                entries: rawEntries,
                setTitle: setTitle ?? albumData.response.album.title,
                clientName: clientName,
                shuffle: shuffle
            )
            let storeIDs = session.entries.map(\.track.id)
            guard await CatalogStoreQueueBridge.setStoreQueue(storeIDs: storeIDs) else {
                session.clear()
                throw AgentDJToolError(
                    code: .upstreamError,
                    message: "Catalog store queue bridge is unavailable.",
                    hint: "Restart AgentDJ and retry."
                )
            }
            markPendingTransition(expectedSongID: session.entries.first?.track.id)
            setForcedState("playing", duration: 1.5)
            try await player.play()
            updateAppNapActivityInternal(isPlaying: true)

            let snap = computeAuthorizedSnapshot(auth: auth)
            await syncNowPlaying(snapshot: snap)
            return CollectionPlayResponse(
                status: snap,
                collection: albumData.response.album,
                enqueued_count: session.entries.count
            )

        case .playlist:
            let plData: (response: PlaylistTracksResponse, cachedSongs: [(String, TrackSummary, URL?, Artwork?)])
            if id.hasPrefix("p.") {
                plData = try await fetchPersonalPlaylistForPlayback(playlistID: id, limit: 100)
            } else {
                plData = try await Self.fetchHydratedPlaylistTracks(playlistID: id, limit: 100)
            }
            for (songID, summary, artURL, artObj) in plData.cachedSongs {
                cacheSong(id: songID, summary: summary, artworkURL: artURL, musicArtwork: artObj)
            }
            let playableSongs = plData.cachedSongs.filter { $0.1.playable && Self.isValidCatalogStoreSongID($0.0) }
            guard !playableSongs.isEmpty else {
                throw AgentDJToolError(
                    code: .notInRegion,
                    message: "Playlist '\(plData.response.playlist.title)' has no playable catalog tracks in the current region.",
                    hint: "Try another playlist from catalog_search or library_playlists."
                )
            }
            let rawEntries = playableSongs.map {
                SetEntry(track: $0.1, artworkURL: $0.2, musicArtwork: $0.3, sourceClient: clientName)
            }
            session.replaceQueue(
                entries: rawEntries,
                setTitle: setTitle ?? plData.response.playlist.title,
                clientName: clientName,
                shuffle: shuffle
            )
            let storeIDs = session.entries.map(\.track.id)
            guard await CatalogStoreQueueBridge.setStoreQueue(storeIDs: storeIDs) else {
                session.clear()
                throw AgentDJToolError(
                    code: .upstreamError,
                    message: "Catalog store queue bridge is unavailable.",
                    hint: "Restart AgentDJ and retry."
                )
            }
            markPendingTransition(expectedSongID: session.entries.first?.track.id)
            setForcedState("playing", duration: 1.5)
            try await player.play()
            updateAppNapActivityInternal(isPlaying: true)

            let snap = computeAuthorizedSnapshot(auth: auth)
            await syncNowPlaying(snapshot: snap)
            return CollectionPlayResponse(
                status: snap,
                collection: plData.response.playlist,
                enqueued_count: session.entries.count
            )

        case .station:
            let stationMeta = try await Self.enqueueAndPlayStation(stationID: id)
            let stationEntry = SetEntry(
                track: stationMeta.summary,
                artworkURL: stationMeta.artworkURL,
                musicArtwork: stationMeta.musicArtwork,
                sourceClient: clientName
            )
            session.replaceQueue(
                entries: [stationEntry],
                setTitle: setTitle ?? stationMeta.summary.title,
                clientName: clientName,
                shuffle: shuffle
            )
            clearPendingTransition()
            setForcedState("playing", duration: 1.5)
            updateAppNapActivityInternal(isPlaying: true)

            let snap = computeAuthorizedSnapshot(auth: auth)
            await syncNowPlaying(snapshot: snap)
            return CollectionPlayResponse(
                status: snap,
                collection: stationMeta.summary,
                enqueued_count: 1
            )
        }
    }

    public func queueGet(includeHistory: Bool, limit: Int) async throws -> QueueGetResponse {
        let auth = try requireAuthorizedStatus()
        let snap = computeAuthorizedSnapshot(auth: auth)
        return buildQueueGetResponse(state: snap.state, includeHistory: includeHistory, limit: limit)
    }

    public func queueEdit(
        action: QueueEditAction,
        entryIDs: [String],
        toIndex: Int?,
        clientName: String?
    ) async throws -> QueueEditResponse {
        let auth = try requireAuthorizedStatus()
        let player = ApplicationMusicPlayer.shared

        let affected: Int
        switch action {
        case .clear:
            affected = session.entries.count
            cancelSleepTimerInternal()
            clearPendingTransition()
            setForcedState("stopped", duration: 2.0)
            player.pause()
            player.stop()
            session.clear()
            updateAppNapActivityInternal(isPlaying: false)

        case .jump:
            try await requireActiveSubscription()
            let previousIndex = session.currentIndex
            guard let targetID = entryIDs.first,
                  let jumped = session.jump(toIdentifier: targetID)
            else {
                throw AgentDJToolError(
                    code: .notFound,
                    message: "Target queue entry was not found.",
                    hint: "Call queue_get first and pass a valid entry_id."
                )
            }
            clearEndOfTrackSleepTimerIfNeeded()
            let remainingStoreIDs = Array(session.entries[session.currentIndex..<session.entries.count])
                .map(\.track.id)
                .filter { Self.isValidCatalogStoreSongID($0) }
            guard !remainingStoreIDs.isEmpty,
                  await CatalogStoreQueueBridge.setStoreQueue(storeIDs: remainingStoreIDs)
            else {
                session.restoreCurrentIndex(previousIndex)
                throw AgentDJToolError(
                    code: .upstreamError,
                    message: "Unable to jump queue to track '\(jumped.track.title)'.",
                    hint: "Use queue_play with position='now' instead."
                )
            }
            markPendingTransition(expectedSongID: jumped.track.id)
            setForcedState("playing", duration: 1.5)
            do {
                try await player.play()
            } catch {
                clearPendingTransition()
                session.restoreCurrentIndex(previousIndex)
                throw error
            }
            updateAppNapActivityInternal(isPlaying: true)
            affected = 1

        case .remove:
            switch session.removeEntries(identifiers: entryIDs) {
            case .applied(let count):
                affected = count
                await syncUpcomingQueueWithPlayer(player: player)
            case .targetIsCurrentTrack:
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "Cannot remove the currently playing entry via queue_edit(remove).",
                    hint: "Use player_control(action='next') to skip the current track, or remove upcoming entries."
                )
            case .notFound:
                throw AgentDJToolError(
                    code: .notFound,
                    message: "One or more entry_ids were not found in the queue.",
                    hint: "Call queue_get first to inspect active entry_ids."
                )
            }

        case .move:
            let destination = toIndex ?? 0
            switch session.moveUpcomingEntries(identifiers: entryIDs, toUpNextIndex: destination) {
            case .applied(let count):
                affected = count
                await syncUpcomingQueueWithPlayer(player: player)
            case .targetIsCurrentTrack:
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "Cannot move the currently playing entry; only upcoming entries in up_next can be reordered.",
                    hint: "Pass entry_ids from queue_get's up_next list."
                )
            case .notFound:
                throw AgentDJToolError(
                    code: .notFound,
                    message: "One or more entry_ids were not found in up_next.",
                    hint: "Call queue_get first to inspect upcoming entry_ids."
                )
            }
        }

        if action != .clear {
            session.recordMutation(clientName: clientName)
        }
        let snap = computeAuthorizedSnapshot(auth: auth)
        await syncNowPlaying(snapshot: snap)
        return QueueEditResponse(
            action: action.rawValue,
            affected_count: affected,
            queue: buildQueueGetResponse(state: snap.state, includeHistory: false, limit: 50)
        )
    }

    public func playerSeek(seconds: Double) async throws -> PlayerStatusSnapshot {
        let auth = try requireAuthorizedStatus()
        let player = ApplicationMusicPlayer.shared
        let state = effectivePlaybackStatus(player: player)
        guard state != "stopped" else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "No active track is loaded to seek.",
                hint: "Start playback with queue_play or collection_play before seeking."
            )
        }
        let duration = Double(max(0, session.currentEntry?.track.duration_s ?? 0))
        let clamped = duration > 0 ? min(max(0, seconds), duration) : max(0, seconds)
        clearPendingTransition()
        player.playbackTime = clamped
        if sleepTimerEndOfTrackSongID != nil, duration > 0, state == "playing" {
            armSleepTimerCountdownInternal(seconds: max(0.5, duration - clamped))
        }
        let snap = computeAuthorizedSnapshot(auth: auth)
        await syncNowPlaying(snapshot: snap)
        return snap
    }

    public func sleepTimer(command: SleepTimerCommand) async throws -> PlayerStatusSnapshot {
        let auth = try requireAuthorizedStatus()
        switch command {
        case .cancel:
            cancelSleepTimerInternal()
        case .minutes(let minutes):
            cancelSleepTimerInternal()
            let totalSeconds = Double(minutes * 60)
            sleepTimerDeadline = Date().addingTimeInterval(totalSeconds)
            armSleepTimerCountdownInternal(seconds: totalSeconds)
        case .endOfTrack:
            let snapNow = computeAuthorizedSnapshot(auth: auth)
            guard snapNow.state != "stopped", let track = snapNow.current_track else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "Cannot set end_of_track sleep timer when no song is active.",
                    hint: "Start playing a track first or specify minutes instead."
                )
            }
            guard track.kind != "station", track.duration_s > 0 else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "End-of-track sleep timer requires a song with a finite duration.",
                    hint: "Pass minutes (for example {\"minutes\": 30}) when listening to a radio station."
                )
            }
            cancelSleepTimerInternal()
            sleepTimerEndOfTrackSongID = track.id
            if snapNow.state == "playing" {
                let remaining = max(0.5, Double(track.duration_s) - snapNow.elapsed_s)
                armSleepTimerCountdownInternal(seconds: remaining)
            }
        }
        let snap = computeAuthorizedSnapshot(auth: auth)
        await syncNowPlaying(snapshot: snap)
        return snap
    }

    public func playerModes(shuffle: Bool?, repeatMode: RepeatModeOption?) async throws -> PlayerStatusSnapshot {
        let auth = try requireAuthorizedStatus()
        let player = ApplicationMusicPlayer.shared
        player.state.shuffleMode = .off
        if let shuffle, session.setShuffle(shuffle) {
            await syncUpcomingQueueWithPlayer(player: player)
        }
        if let repeatMode {
            switch repeatMode {
            case .off:
                player.state.repeatMode = MusicKit.MusicPlayer.RepeatMode.none
            case .one:
                player.state.repeatMode = .one
            case .all:
                player.state.repeatMode = .all
            }
        }
        let snap = computeAuthorizedSnapshot(auth: auth)
        await syncNowPlaying(snapshot: snap)
        return snap
    }

    public func setTitle(_ title: String, clientName: String?) async throws -> PlayerStatusSnapshot {
        let auth = try requireAuthorizedStatus()
        session.updateTitle(title, clientName: clientName)
        let snap = computeAuthorizedSnapshot(auth: auth)
        await syncNowPlaying(snapshot: snap)
        return snap
    }

    func armSleepTimerCountdownInternal(seconds: Double) {
        sleepTimerTask?.cancel()
        sleepTimerTask = Task { [weak self] in
            let nanos = UInt64(max(0.2, seconds) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled, let self else { return }
            await self.fireSleepTimerPause()
        }
    }

    private func fireSleepTimerPause() async {
        let player = ApplicationMusicPlayer.shared
        if let endSongID = sleepTimerEndOfTrackSongID, sleepTimerDeadline == nil {
            let status = effectivePlaybackStatus(player: player)
            if status == "paused" {
                sleepTimerTask = nil
                return
            }
            if status == "playing",
               let current = session.currentEntry?.track,
               current.id == endSongID,
               current.duration_s > 0
            {
                let rem = Double(current.duration_s) - max(0, player.playbackTime)
                if rem > 0.5 {
                    armSleepTimerCountdownInternal(seconds: rem)
                    return
                }
            }
        }

        cancelSleepTimerInternal()
        setForcedState("paused", duration: 1.5)
        player.pause()
        updateAppNapActivityInternal(isPlaying: false)
        let auth = MusicAuthorization.currentStatus
        if auth == .authorized {
            let snap = computeAuthorizedSnapshot(auth: auth)
            await syncNowPlaying(snapshot: snap)
        }
        onAsyncStateChange?()
    }

    private func syncUpcomingQueueWithPlayer(player: ApplicationMusicPlayer) async {
        let desiredTailIDs = session.upNextEntries.map(\.track.id).filter { Self.isValidCatalogStoreSongID($0) }

        // First try glitch-free in-place reordering/pruning on materialized Queue.Entries if all IDs are present
        let liveEntries = Array(player.queue.entries)
        if let currentLive = player.queue.currentEntry,
           let currentIdx = liveEntries.firstIndex(where: { $0.id == currentLive.id })
        {
            var pool = Array(liveEntries[(currentIdx + 1)..<liveEntries.count])
            var matchedOrdered: [ApplicationMusicPlayer.Queue.Entry] = []
            var allMatched = true
            for wantedSongID in desiredTailIDs {
                if let matchIdx = pool.firstIndex(where: { entry in
                    if case .some(.song(let s)) = entry.item {
                        return s.id.rawValue == wantedSongID
                    }
                    return false
                }) {
                    matchedOrdered.append(pool.remove(at: matchIdx))
                } else {
                    allMatched = false
                    break
                }
            }
            if allMatched {
                let prefix = Array(liveEntries[0...currentIdx])
                player.queue.entries = ApplicationMusicPlayer.Queue.Entries(prefix + matchedOrdered)
                return
            }
        }

        // Fallback when upcoming entries were not yet materialized by MediaPlayer: rebuild from currentIndex & preserve playbackTime
        guard let currentSongID = session.currentEntry?.track.id,
              Self.isValidCatalogStoreSongID(currentSongID)
        else {
            return
        }
        let wasPlaying = effectivePlaybackStatus(player: player) == "playing"
        let savedTime = max(0, player.playbackTime)
        let rebuildIDs = [currentSongID] + desiredTailIDs
        if await CatalogStoreQueueBridge.setStoreQueue(storeIDs: rebuildIDs) {
            if wasPlaying {
                markPendingTransition(expectedSongID: currentSongID)
                setForcedState("playing", duration: 1.5)
                try? await player.play()
            } else {
                try? await player.prepareToPlay()
            }
            if savedTime > 0.25 {
                player.playbackTime = savedTime
            }
        }
    }

    private func buildQueueGetResponse(state: String, includeHistory: Bool, limit: Int) -> QueueGetResponse {
        let clamped = min(max(1, limit), 100)
        let isStopped = (state == "stopped")
        let nowSnap = isStopped ? nil : session.currentEntry.map(QueueEntrySnapshot.init)
        let allUpcoming = isStopped ? [] : session.upNextEntries
        let upcomingSnaps = Array(allUpcoming.prefix(clamped)).map(QueueEntrySnapshot.init)
        let histSnaps: [QueueEntrySnapshot]? = includeHistory
            ? Array(session.historyEntries.suffix(clamped)).map(QueueEntrySnapshot.init)
            : nil

        return QueueGetResponse(
            set_title: isStopped ? nil : session.title,
            state: state,
            now_playing: nowSnap,
            up_next: upcomingSnaps,
            up_next_count: allUpcoming.count,
            up_next_duration_s: allUpcoming.reduce(0) { $0 + max(0, $1.track.duration_s) },
            history: histSnaps,
            total_count: isStopped ? 0 : session.entries.count,
            total_duration_s: isStopped ? 0 : session.totalDurationSeconds
        )
    }

    private nonisolated static func fetchOptionalFirstCatalogItem<Item>(
        _ request: MusicCatalogResourceRequest<Item>
    ) async throws -> Item? where Item: MusicItem & Decodable {
        do {
            return try await request.response().items.first
        } catch let dataErr as MusicDataRequest.Error where dataErr.status == 404 || dataErr.status == 400 {
            return nil
        }
    }

    private nonisolated static func fetchHydratedArtist(
        artistID: String?,
        artistName: String?,
        include: [ArtistIncludeSection],
        limit: Int
    ) async throws -> (response: ArtistDetailsResponse, cachedSongs: [(String, TrackSummary, URL?, Artwork?)]) {
        var baseArtist: Artist?
        if let artistID, !artistID.isEmpty {
            let req = MusicCatalogResourceRequest<Artist>(matching: \.id, equalTo: MusicItemID(artistID))
            baseArtist = try await fetchOptionalFirstCatalogItem(req)
        }
        if baseArtist == nil, let artistName, !artistName.isEmpty {
            var search = MusicCatalogSearchRequest(term: artistName, types: [Artist.self])
            search.limit = 1
            baseArtist = try await search.response().artists.first
        }

        guard let foundArtist = baseArtist else {
            throw AgentDJToolError(
                code: .notFound,
                message: "Artist was not found in the Apple Music catalog.",
                hint: "Call catalog_search with types=[\"artist\"] to look up a valid artist_id."
            )
        }

        let includeSet = Set(include)
        var properties: [PartialMusicAsyncProperty<Artist>] = []
        if includeSet.contains(.topSongs) { properties.append(.topSongs) }
        if includeSet.contains(.latestRelease) { properties.append(.latestRelease) }
        if includeSet.contains(.albums) { properties.append(.albums) }
        if includeSet.contains(.similarArtists) { properties.append(.similarArtists) }
        if includeSet.contains(.station) { properties.append(.station) }

        let hydrated = properties.isEmpty ? foundArtist : (try await foundArtist.with(properties))
        let artistSummary = TrackSummary(
            id: hydrated.id.rawValue,
            kind: "artist",
            title: hydrated.name,
            artist: hydrated.name,
            album: "",
            duration_s: 0,
            url: hydrated.url?.absoluteString,
            playable: false,
            explicit: false
        )

        var cachedSongs: [(String, TrackSummary, URL?, Artwork?)] = []
        let topSongs: [TrackSummary]? = includeSet.contains(.topSongs)
            ? (hydrated.topSongs ?? []).prefix(limit).map { song in
                let s = mapSong(song)
                cachedSongs.append((s.id, s, song.artwork?.url(width: 224, height: 224), song.artwork))
                return s
            }
            : nil

        let latestRelease: TrackSummary? = includeSet.contains(.latestRelease)
            ? hydrated.latestRelease.map(mapAlbumSummary)
            : nil

        let albums: [TrackSummary]? = includeSet.contains(.albums)
            ? (hydrated.albums ?? []).prefix(limit).map(mapAlbumSummary)
            : nil

        let similarArtists: [TrackSummary]? = includeSet.contains(.similarArtists)
            ? (hydrated.similarArtists ?? []).prefix(limit).map { sim in
                TrackSummary(
                    id: sim.id.rawValue,
                    kind: "artist",
                    title: sim.name,
                    artist: sim.name,
                    album: "",
                    duration_s: 0,
                    url: sim.url?.absoluteString,
                    playable: false,
                    explicit: false
                )
            }
            : nil

        let station: TrackSummary? = includeSet.contains(.station)
            ? hydrated.station.map(mapStationSummary)
            : nil

        return (
            ArtistDetailsResponse(
                artist: artistSummary,
                top_songs: topSongs,
                latest_release: latestRelease,
                albums: albums,
                similar_artists: similarArtists,
                station: station
            ),
            cachedSongs
        )
    }

    private nonisolated static func fetchHydratedAlbumTracks(
        albumID: String
    ) async throws -> (response: AlbumTracksResponse, cachedSongs: [(String, TrackSummary, URL?, Artwork?)]) {
        let req = MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: MusicItemID(albumID))
        var foundAlbum: Album? = try await fetchOptionalFirstCatalogItem(req)
        if foundAlbum == nil {
            foundAlbum = try await fetchEquivalentAlbum(foreignID: albumID)
        }
        guard let baseAlbum = foundAlbum else {
            throw AgentDJToolError(
                code: .notFound,
                message: "Catalog album id '\(albumID)' was not found.",
                hint: "Call catalog_search with types=[\"album\"] to find a valid album_id."
            )
        }

        let hydrated = try await baseAlbum.with([.tracks])
        let albumSummary = mapAlbumSummary(hydrated)
        let fallbackArt = hydrated.artwork?.url(width: 224, height: 224)

        var tracks: [TrackSummary] = []
        var cachedSongs: [(String, TrackSummary, URL?, Artwork?)] = []
        for track in hydrated.tracks ?? [] {
            let mapped = mapCatalogTrack(
                track,
                defaultAlbumTitle: hydrated.title,
                fallbackArtwork: fallbackArt,
                fallbackMusicArtwork: hydrated.artwork
            )
            tracks.append(mapped.summary)
            if mapped.isSong {
                cachedSongs.append((mapped.summary.id, mapped.summary, mapped.artworkURL, mapped.musicArtwork))
            }
        }

        return (
            AlbumTracksResponse(album: albumSummary, track_count: tracks.count, tracks: tracks),
            cachedSongs
        )
    }

    private nonisolated static func fetchHydratedPlaylistTracks(
        playlistID: String,
        limit: Int
    ) async throws -> (response: PlaylistTracksResponse, cachedSongs: [(String, TrackSummary, URL?, Artwork?)]) {
        let req = MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: MusicItemID(playlistID))
        guard let basePlaylist = try await fetchOptionalFirstCatalogItem(req) else {
            throw AgentDJToolError(
                code: .notFound,
                message: "Catalog playlist id '\(playlistID)' was not found.",
                hint: "Call catalog_search with types=[\"playlist\"] to find a valid 'pl.*' playlist_id."
            )
        }

        let hydrated = try await basePlaylist.with([.tracks])
        let plSummary = mapPlaylistSummary(hydrated)
        let fallbackArt = hydrated.artwork?.url(width: 224, height: 224)

        var tracks: [TrackSummary] = []
        var cachedSongs: [(String, TrackSummary, URL?, Artwork?)] = []
        for track in (hydrated.tracks ?? []).prefix(limit) {
            let mapped = mapCatalogTrack(
                track,
                defaultAlbumTitle: "",
                fallbackArtwork: fallbackArt,
                fallbackMusicArtwork: hydrated.artwork
            )
            tracks.append(mapped.summary)
            if mapped.isSong {
                cachedSongs.append((mapped.summary.id, mapped.summary, mapped.artworkURL, mapped.musicArtwork))
            }
        }

        return (
            PlaylistTracksResponse(playlist: plSummary, track_count: tracks.count, tracks: tracks),
            cachedSongs
        )
    }

    private nonisolated static func fetchTopCharts(
        kinds: [ChartKindOption],
        types: [ChartItemTypeOption],
        genreID: String?,
        limit: Int
    ) async throws -> (response: TopChartsResponse, cachedSongs: [(String, TrackSummary, URL?, Artwork?)]) {
        var resolvedGenre: Genre?
        if let genreID, !genreID.isEmpty {
            let genreReq = MusicCatalogResourceRequest<Genre>(matching: \.id, equalTo: MusicItemID(genreID))
            resolvedGenre = try await fetchOptionalFirstCatalogItem(genreReq)
            if resolvedGenre == nil {
                throw AgentDJToolError(
                    code: .notFound,
                    message: "Catalog genre_id '\(genreID)' was not found.",
                    hint: "Omit genre_id to fetch overall charts in the user's region."
                )
            }
        }

        let mkKinds: [MusicCatalogChartKind] = kinds.map { opt in
            switch opt {
            case .mostPlayed: return .mostPlayed
            case .cityTop: return .cityTop
            case .dailyGlobalTop: return .dailyGlobalTop
            }
        }

        var mkTypes: [any MusicCatalogChartRequestable.Type] = []
        for t in types {
            switch t {
            case .song: mkTypes.append(Song.self)
            case .album: mkTypes.append(Album.self)
            case .playlist: mkTypes.append(Playlist.self)
            }
        }

        var chartReq = MusicCatalogChartsRequest(
            genre: resolvedGenre,
            kinds: mkKinds.isEmpty ? [.mostPlayed] : mkKinds,
            types: mkTypes.isEmpty ? [Song.self] : mkTypes
        )
        chartReq.limit = limit
        let resp = try await chartReq.response()

        var sections: [ChartSectionResult] = []
        var cachedSongs: [(String, TrackSummary, URL?, Artwork?)] = []

        for chart in resp.songCharts {
            let items = chart.items.prefix(limit).map { song -> TrackSummary in
                let s = mapSong(song)
                cachedSongs.append((s.id, s, song.artwork?.url(width: 224, height: 224), song.artwork))
                return s
            }
            sections.append(
                ChartSectionResult(
                    kind: describeChartKind(chart.kind),
                    type: "song",
                    title: chart.title,
                    items: items
                )
            )
        }
        for chart in resp.albumCharts {
            sections.append(
                ChartSectionResult(
                    kind: describeChartKind(chart.kind),
                    type: "album",
                    title: chart.title,
                    items: chart.items.prefix(limit).map(mapAlbumSummary)
                )
            )
        }
        for chart in resp.playlistCharts {
            sections.append(
                ChartSectionResult(
                    kind: describeChartKind(chart.kind),
                    type: "playlist",
                    title: chart.title,
                    items: chart.items.prefix(limit).map(mapPlaylistSummary)
                )
            )
        }

        return (TopChartsResponse(charts: sections), cachedSongs)
    }

    private nonisolated static func enqueueAndPlayStation(
        stationID: String
    ) async throws -> (summary: TrackSummary, artworkURL: URL?, musicArtwork: Artwork?) {
        let req = MusicCatalogResourceRequest<Station>(matching: \.id, equalTo: MusicItemID(stationID))
        guard let station = try await fetchOptionalFirstCatalogItem(req) else {
            throw AgentDJToolError(
                code: .notFound,
                message: "Catalog station id '\(stationID)' was not found.",
                hint: "Call catalog_search with types=[\"station\"] to find a valid 'ra.*' station ID."
            )
        }
        guard station.playParameters != nil else {
            throw AgentDJToolError(
                code: .notInRegion,
                message: "Station '\(station.name)' is not playable in the current region.",
                hint: "Pick another station from catalog_search."
            )
        }
        let player = ApplicationMusicPlayer.shared
        player.queue = [station]
        try await player.play()
        return (mapStationSummary(station), station.artwork?.url(width: 224, height: 224), station.artwork)
    }

    private nonisolated static func fetchEquivalentAlbum(foreignID: String) async throws -> Album? {
        guard isValidCatalogStoreSongID(foreignID),
              let storefront = try? await MusicDataRequest.currentCountryCode,
              !storefront.isEmpty
        else {
            return nil
        }
        var comps = URLComponents(string: "https://api.music.apple.com/v1/catalog/\(storefront)/albums")
        comps?.queryItems = [URLQueryItem(name: "filter[equivalents]", value: foreignID)]
        guard let url = comps?.url,
              let dataResp = try? await MusicDataRequest(urlRequest: URLRequest(url: url)).response(),
              dataResp.urlResponse.statusCode == 200
        else {
            return nil
        }
        struct AlbumsEnvelope: Decodable {
            let data: [Album]
        }
        return (try? JSONDecoder().decode(AlbumsEnvelope.self, from: dataResp.data))?.data.first
    }

    private nonisolated static func mapCatalogTrack(
        _ track: Track,
        defaultAlbumTitle: String,
        fallbackArtwork: URL?,
        fallbackMusicArtwork: Artwork?
    ) -> (summary: TrackSummary, artworkURL: URL?, musicArtwork: Artwork?, isSong: Bool) {
        switch track {
        case .song(let song):
            let s = mapSong(song)
            return (
                s,
                song.artwork?.url(width: 224, height: 224) ?? fallbackArtwork,
                song.artwork ?? fallbackMusicArtwork,
                true
            )
        case .musicVideo(let mv):
            let summary = TrackSummary(
                id: mv.id.rawValue,
                kind: "music_video",
                title: mv.title,
                artist: mv.artistName,
                album: mv.albumTitle ?? defaultAlbumTitle,
                duration_s: Int((mv.duration ?? 0).rounded()),
                url: mv.url?.absoluteString,
                playable: false,
                explicit: mv.contentRating == .explicit
            )
            return (
                summary,
                mv.artwork?.url(width: 224, height: 224) ?? fallbackArtwork,
                mv.artwork ?? fallbackMusicArtwork,
                false
            )
        @unknown default:
            let summary = TrackSummary(
                id: track.id.rawValue,
                kind: "song",
                title: track.title,
                artist: track.artistName,
                album: track.albumTitle ?? defaultAlbumTitle,
                duration_s: Int((track.duration ?? 0).rounded()),
                url: nil,
                playable: track.playParameters != nil,
                explicit: track.contentRating == .explicit
            )
            return (
                summary,
                track.artwork?.url(width: 224, height: 224) ?? fallbackArtwork,
                track.artwork ?? fallbackMusicArtwork,
                false
            )
        }
    }

    private nonisolated static func mapAlbumSummary(_ album: Album) -> TrackSummary {
        TrackSummary(
            id: album.id.rawValue,
            kind: "album",
            title: album.title,
            artist: album.artistName,
            album: album.title,
            duration_s: 0,
            url: album.url?.absoluteString,
            playable: album.playParameters != nil,
            explicit: album.contentRating == .explicit
        )
    }

    private nonisolated static func mapPlaylistSummary(_ playlist: Playlist) -> TrackSummary {
        TrackSummary(
            id: playlist.id.rawValue,
            kind: "playlist",
            title: playlist.name,
            artist: playlist.curatorName ?? "",
            album: "",
            duration_s: 0,
            url: playlist.url?.absoluteString,
            playable: playlist.playParameters != nil,
            explicit: false
        )
    }

    private nonisolated static func mapStationSummary(_ station: Station) -> TrackSummary {
        TrackSummary(
            id: station.id.rawValue,
            kind: "station",
            title: station.name,
            artist: station.stationProviderName ?? "",
            album: "",
            duration_s: 0,
            url: station.url?.absoluteString,
            playable: station.playParameters != nil,
            explicit: station.contentRating == .explicit
        )
    }

    private nonisolated static func describeChartKind(_ kind: MusicCatalogChartKind) -> String {
        switch kind {
        case .mostPlayed: return ChartKindOption.mostPlayed.rawValue
        case .cityTop: return ChartKindOption.cityTop.rawValue
        case .dailyGlobalTop: return ChartKindOption.dailyGlobalTop.rawValue
        @unknown default: return "most_played"
        }
    }
}
