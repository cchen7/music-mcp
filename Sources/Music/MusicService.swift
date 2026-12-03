import Foundation
import MCPCore
@preconcurrency import MusicKit

public struct TrackSummary: Codable, Hashable, Sendable {
    public let id: String
    public let kind: String
    public let title: String
    public let artist: String
    public let album: String
    public let duration_s: Int
    public let url: String?
    public let playable: Bool
    public let explicit: Bool

    public init(
        id: String,
        kind: String = "song",
        title: String,
        artist: String,
        album: String,
        duration_s: Int,
        url: String? = nil,
        playable: Bool = true,
        explicit: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.artist = artist
        self.album = album
        self.duration_s = duration_s
        self.url = url
        self.playable = playable
        self.explicit = explicit
    }
}

public struct CatalogQueryResult: Codable, Hashable, Sendable {
    public let query: String
    public let items: [TrackSummary]

    public init(query: String, items: [TrackSummary]) {
        self.query = query
        self.items = items
    }
}

public struct CatalogSearchResponse: Codable, Hashable, Sendable {
    public let results: [CatalogQueryResult]

    public init(results: [CatalogQueryResult]) {
        self.results = results
    }
}

public struct QueuePlayResponse: Codable, Hashable, Sendable {
    public let status: PlayerStatusSnapshot
    public let enqueued_count: Int
    public let position: String
    public let resolved_song_ids: [String]

    public init(
        status: PlayerStatusSnapshot,
        enqueued_count: Int,
        position: String,
        resolved_song_ids: [String]
    ) {
        self.status = status
        self.enqueued_count = enqueued_count
        self.position = position
        self.resolved_song_ids = resolved_song_ids
    }
}

public struct PlayerStatusSnapshot: Codable, Hashable, Sendable {
    public let state: String
    public let authorization_status: String
    public let set_title: String?
    public let current_track: TrackSummary?
    public let artwork_url: String?
    public let elapsed_s: Double
    public let queue_position: Int?
    public let queue_count: Int?
    public let shuffle: Bool
    public let repeat_mode: String
    public let sleep_timer_remaining_s: Int?

    public init(
        state: String,
        authorization_status: String,
        set_title: String?,
        current_track: TrackSummary?,
        artwork_url: String? = nil,
        elapsed_s: Double,
        queue_position: Int? = nil,
        queue_count: Int? = nil,
        shuffle: Bool,
        repeat_mode: String,
        sleep_timer_remaining_s: Int?
    ) {
        self.state = state
        self.authorization_status = authorization_status
        self.set_title = set_title
        self.current_track = current_track
        self.artwork_url = artwork_url
        self.elapsed_s = elapsed_s
        self.queue_position = queue_position
        self.queue_count = queue_count
        self.shuffle = shuffle
        self.repeat_mode = repeat_mode
        self.sleep_timer_remaining_s = sleep_timer_remaining_s
    }
}

public struct ResidentUIState: Hashable, Sendable {
    public let authorizationStatus: String
    public let canPlayCatalog: Bool?
    public let playbackState: String
    public let setTitle: String?
    public let currentTrack: TrackSummary?
    public let currentArtworkURL: URL?
    public let currentMusicArtwork: Artwork?
    public let elapsedSeconds: Double
    public let queuePosition: Int?
    public let queueCount: Int?
    public let upNextEntries: [SetEntry]
    public let upNextDurationSeconds: Int
    public let shuffle: Bool
    public let repeatMode: String
    public let sleepTimerRemainingSeconds: Int?
    public let sleepTimerEndOfTrack: Bool

    public init(
        authorizationStatus: String,
        canPlayCatalog: Bool?,
        playbackState: String,
        setTitle: String?,
        currentTrack: TrackSummary?,
        currentArtworkURL: URL?,
        currentMusicArtwork: Artwork? = nil,
        elapsedSeconds: Double,
        queuePosition: Int?,
        queueCount: Int?,
        upNextEntries: [SetEntry] = [],
        upNextDurationSeconds: Int = 0,
        shuffle: Bool,
        repeatMode: String,
        sleepTimerRemainingSeconds: Int?,
        sleepTimerEndOfTrack: Bool = false
    ) {
        self.authorizationStatus = authorizationStatus
        self.canPlayCatalog = canPlayCatalog
        self.playbackState = playbackState
        self.setTitle = setTitle
        self.currentTrack = currentTrack
        self.currentArtworkURL = currentArtworkURL
        self.currentMusicArtwork = currentMusicArtwork
        self.elapsedSeconds = elapsedSeconds
        self.queuePosition = queuePosition
        self.queueCount = queueCount
        self.upNextEntries = upNextEntries
        self.upNextDurationSeconds = upNextDurationSeconds
        self.shuffle = shuffle
        self.repeatMode = repeatMode
        self.sleepTimerRemainingSeconds = sleepTimerRemainingSeconds
        self.sleepTimerEndOfTrack = sleepTimerEndOfTrack
    }
}

public protocol MusicService: Sendable {
    func catalogSearch(
        queries: [String],
        types: [CatalogItemKind],
        limitPerType: Int
    ) async throws -> CatalogSearchResponse

    func artistDetails(
        artistID: String?,
        artistName: String?,
        include: [ArtistIncludeSection],
        limitPerSection: Int
    ) async throws -> ArtistDetailsResponse

    func albumTracks(albumID: String) async throws -> AlbumTracksResponse

    func topCharts(
        kinds: [ChartKindOption],
        types: [ChartItemTypeOption],
        genreID: String?,
        limit: Int
    ) async throws -> TopChartsResponse

    func playlistTracks(playlistID: String, limit: Int) async throws -> PlaylistTracksResponse

    func queuePlay(
        songIDs: [String],
        position: QueuePosition,
        setTitle: String?,
        clientName: String?
    ) async throws -> QueuePlayResponse

    func collectionPlay(
        id: String,
        kind: CollectionPlayKind,
        shuffle: Bool?,
        setTitle: String?,
        clientName: String?
    ) async throws -> CollectionPlayResponse

    func playerStatus() async throws -> PlayerStatusSnapshot

    func queueGet(includeHistory: Bool, limit: Int) async throws -> QueueGetResponse

    func queueEdit(
        action: QueueEditAction,
        entryIDs: [String],
        toIndex: Int?,
        clientName: String?
    ) async throws -> QueueEditResponse

    func playerControl(action: PlaybackAction) async throws -> PlayerStatusSnapshot
    func playerSeek(seconds: Double) async throws -> PlayerStatusSnapshot
    func sleepTimer(command: SleepTimerCommand) async throws -> PlayerStatusSnapshot
    func playerModes(shuffle: Bool?, repeatMode: RepeatModeOption?) async throws -> PlayerStatusSnapshot
    func setTitle(_ title: String, clientName: String?) async throws -> PlayerStatusSnapshot

    func uiState() async -> ResidentUIState
    func shutdownPlayback() async
}

public struct UnconfiguredMusicService: MusicService {
    public init() {}

    private func notAuthError(_ detail: String = "Apple Music authorization has not been completed yet.") -> AgentDJToolError {
        AgentDJToolError(
            code: .notAuthorized,
            message: detail,
            hint: "Open AgentDJ in the macOS menu bar and complete '设置 Apple Music'."
        )
    }

    public func catalogSearch(
        queries: [String],
        types: [CatalogItemKind],
        limitPerType: Int
    ) async throws -> CatalogSearchResponse {
        throw notAuthError()
    }

    public func artistDetails(
        artistID: String?,
        artistName: String?,
        include: [ArtistIncludeSection],
        limitPerSection: Int
    ) async throws -> ArtistDetailsResponse {
        throw notAuthError()
    }

    public func albumTracks(albumID: String) async throws -> AlbumTracksResponse {
        throw notAuthError()
    }

    public func topCharts(
        kinds: [ChartKindOption],
        types: [ChartItemTypeOption],
        genreID: String?,
        limit: Int
    ) async throws -> TopChartsResponse {
        throw notAuthError()
    }

    public func playlistTracks(playlistID: String, limit: Int) async throws -> PlaylistTracksResponse {
        throw notAuthError()
    }

    public func queuePlay(
        songIDs: [String],
        position: QueuePosition,
        setTitle: String?,
        clientName: String?
    ) async throws -> QueuePlayResponse {
        throw notAuthError()
    }

    public func collectionPlay(
        id: String,
        kind: CollectionPlayKind,
        shuffle: Bool?,
        setTitle: String?,
        clientName: String?
    ) async throws -> CollectionPlayResponse {
        throw notAuthError()
    }

    public func playerStatus() async throws -> PlayerStatusSnapshot {
        throw notAuthError()
    }

    public func queueGet(includeHistory: Bool, limit: Int) async throws -> QueueGetResponse {
        throw notAuthError()
    }

    public func queueEdit(
        action: QueueEditAction,
        entryIDs: [String],
        toIndex: Int?,
        clientName: String?
    ) async throws -> QueueEditResponse {
        throw notAuthError()
    }

    public func playerControl(action: PlaybackAction) async throws -> PlayerStatusSnapshot {
        throw notAuthError("Cannot run '\(action.rawValue)' before Apple Music is authorized.")
    }

    public func playerSeek(seconds: Double) async throws -> PlayerStatusSnapshot {
        throw notAuthError()
    }

    public func sleepTimer(command: SleepTimerCommand) async throws -> PlayerStatusSnapshot {
        throw notAuthError()
    }

    public func playerModes(shuffle: Bool?, repeatMode: RepeatModeOption?) async throws -> PlayerStatusSnapshot {
        throw notAuthError()
    }

    public func setTitle(_ title: String, clientName: String?) async throws -> PlayerStatusSnapshot {
        throw notAuthError()
    }

    public func uiState() async -> ResidentUIState {
        ResidentUIState(
            authorizationStatus: "notDetermined",
            canPlayCatalog: nil,
            playbackState: "stopped",
            setTitle: nil,
            currentTrack: nil,
            currentArtworkURL: nil,
            elapsedSeconds: 0,
            queuePosition: nil,
            queueCount: nil,
            shuffle: false,
            repeatMode: "off",
            sleepTimerRemainingSeconds: nil
        )
    }

    public func shutdownPlayback() async {}
}

#if DEBUG
public actor FakeMusicService: MusicService {
    private let catalogPool: [TrackSummary]
    private let equivalentMap: [String: String]
    private var session: SetSession
    private var playbackState: String = "paused"
    private var elapsed: Double = 0
    private var shuffleEnabled: Bool = false
    private var repeatModeValue: RepeatModeOption = .off
    private var sleepRemainingSeconds: Int?
    private var sleepEndOfTrack: Bool = false
    private var authorizationStatus: String
    private var hasSubscription: Bool
    private var librarySharingEnabled: Bool

    public init(
        tracks: [TrackSummary]? = nil,
        authorizationStatus: String = "authorized",
        hasSubscription: Bool = true,
        librarySharingEnabled: Bool = false,
        equivalentMap: [String: String] = ["us-song-001": "fake-song-001"]
    ) {
        let defaultSongs: [TrackSummary] = [
            TrackSummary(
                id: "fake-song-001",
                kind: "song",
                title: "Blue in Green",
                artist: "Miles Davis",
                album: "Kind of Blue",
                duration_s: 337,
                url: "https://music.apple.com/cn/album/blue-in-green/268443092?i=268443134"
            ),
            TrackSummary(
                id: "fake-song-002",
                kind: "song",
                title: "Waltz for Debby",
                artist: "Bill Evans Trio",
                album: "Waltz for Debby",
                duration_s: 419,
                url: "https://music.apple.com/cn/album/waltz-for-debby/1440763826"
            ),
            TrackSummary(
                id: "fake-song-003",
                kind: "song",
                title: "Autumn Leaves",
                artist: "Chet Baker",
                album: "She Was Too Good to Me",
                duration_s: 423,
                url: "https://music.apple.com/cn/album/autumn-leaves/1443801157"
            ),
            TrackSummary(
                id: "fake-song-unplayable",
                kind: "song",
                title: "Region Locked Sketch",
                artist: "Studio Archive",
                album: "Vault",
                duration_s: 180,
                url: nil,
                playable: false
            )
        ]
        let extraItems: [TrackSummary] = [
            TrackSummary(
                id: "fake-album-001",
                kind: "album",
                title: "Kind of Blue",
                artist: "Miles Davis",
                album: "Kind of Blue",
                duration_s: 0,
                url: "https://music.apple.com/cn/album/kind-of-blue/268443092"
            ),
            TrackSummary(
                id: "fake-artist-001",
                kind: "artist",
                title: "Miles Davis",
                artist: "Miles Davis",
                album: "",
                duration_s: 0,
                url: "https://music.apple.com/cn/artist/miles-davis/44984",
                playable: false
            ),
            TrackSummary(
                id: "fake-playlist-001",
                kind: "playlist",
                title: "纯享爵士夜",
                artist: "Apple Music 爵士乐",
                album: "",
                duration_s: 0,
                url: "https://music.apple.com/cn/playlist/pl.fake001"
            ),
            TrackSummary(
                id: "fake-station-001",
                kind: "station",
                title: "柔和爵士电台",
                artist: "Apple Music 电台",
                album: "",
                duration_s: 0,
                url: "https://music.apple.com/cn/station/ra.fake001"
            )
        ]
        let initialSongs = tracks ?? Array(defaultSongs.prefix(2))
        self.catalogPool = (tracks ?? defaultSongs) + extraItems
        self.session = SetSession(
            title: "深夜专注爵士",
            entries: initialSongs.map {
                SetEntry(
                    track: $0,
                    artworkURL: URL(string: "https://example.com/artwork/\($0.id).jpg")
                )
            },
            currentIndex: 0
        )
        self.authorizationStatus = authorizationStatus
        self.hasSubscription = hasSubscription
        self.librarySharingEnabled = librarySharingEnabled
        self.equivalentMap = equivalentMap
    }

    public func advanceSimulatedTime(seconds: Int) {
        guard seconds > 0 else { return }
        if playbackState == "playing" {
            elapsed += Double(seconds)
            if let duration = session.currentEntry?.track.duration_s, duration > 0, elapsed >= Double(duration) {
                if sleepEndOfTrack {
                    playbackState = "paused"
                    elapsed = Double(duration)
                    sleepRemainingSeconds = nil
                    sleepEndOfTrack = false
                    return
                }
                session.stepNext(repeatAll: repeatModeValue == .all)
                elapsed = 0
            }
            if sleepEndOfTrack, let duration = session.currentEntry?.track.duration_s, duration > 0 {
                sleepRemainingSeconds = max(1, Int(ceil(Double(duration) - elapsed)))
            }
        }
        if !sleepEndOfTrack, let rem = sleepRemainingSeconds {
            if seconds >= rem {
                sleepRemainingSeconds = nil
                if playbackState == "playing" {
                    playbackState = "paused"
                }
            } else {
                sleepRemainingSeconds = rem - seconds
            }
        }
    }

    public func catalogSearch(
        queries: [String],
        types: [CatalogItemKind],
        limitPerType: Int
    ) async throws -> CatalogSearchResponse {
        try requireAuthorized()
        let allowedKinds = Set(types.map(\.rawValue))
        let queryResults: [CatalogQueryResult] = queries.map { query in
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var collected: [TrackSummary] = []
            for kind in types where allowedKinds.contains(kind.rawValue) {
                let kindPool = catalogPool.filter { $0.kind == kind.rawValue }
                let directMatches = kindPool.filter { item in
                    item.title.lowercased().contains(needle)
                        || item.artist.lowercased().contains(needle)
                        || item.album.lowercased().contains(needle)
                        || needle.contains("jazz")
                        || needle.contains("爵士")
                }
                let chosen = directMatches.isEmpty ? kindPool : directMatches
                collected.append(contentsOf: chosen.prefix(limitPerType))
            }
            return CatalogQueryResult(query: query, items: collected)
        }
        return CatalogSearchResponse(results: queryResults)
    }

    public func artistDetails(
        artistID: String?,
        artistName: String?,
        include: [ArtistIncludeSection],
        limitPerSection: Int
    ) async throws -> ArtistDetailsResponse {
        try requireAuthorized()
        let artist: TrackSummary
        if let artistID, let match = catalogPool.first(where: { $0.kind == "artist" && $0.id == artistID }) {
            artist = match
        } else if let artistName,
                  let match = catalogPool.first(where: {
                      $0.kind == "artist" && $0.title.lowercased().contains(artistName.lowercased())
                  })
        {
            artist = match
        } else {
            throw AgentDJToolError(
                code: .notFound,
                message: "Artist was not found in the current region catalog.",
                hint: "Call catalog_search with types=[\"artist\"] to find a valid artist_id."
            )
        }

        let includeSet = Set(include)
        let songs = catalogPool.filter { $0.kind == "song" && $0.playable }
        let albums = catalogPool.filter { $0.kind == "album" }
        let similar = [
            TrackSummary(
                id: "fake-artist-002",
                kind: "artist",
                title: "Bill Evans",
                artist: "Bill Evans",
                album: "",
                duration_s: 0,
                url: "https://music.apple.com/cn/artist/bill-evans/45000",
                playable: false
            )
        ]
        let station = catalogPool.first { $0.kind == "station" }

        return ArtistDetailsResponse(
            artist: artist,
            top_songs: includeSet.contains(.topSongs) ? Array(songs.prefix(limitPerSection)) : nil,
            latest_release: includeSet.contains(.latestRelease) ? albums.first : nil,
            albums: includeSet.contains(.albums) ? Array(albums.prefix(limitPerSection)) : nil,
            similar_artists: includeSet.contains(.similarArtists) ? Array(similar.prefix(limitPerSection)) : nil,
            station: includeSet.contains(.station) ? station : nil
        )
    }

    public func albumTracks(albumID: String) async throws -> AlbumTracksResponse {
        try requireAuthorized()
        guard let album = catalogPool.first(where: { $0.kind == "album" && $0.id == albumID }) else {
            throw AgentDJToolError(
                code: .notFound,
                message: "Album '\(albumID)' was not found.",
                hint: "Call catalog_search with types=[\"album\"] first."
            )
        }
        let tracks = catalogPool.filter { $0.kind == "song" && $0.playable }
        return AlbumTracksResponse(album: album, track_count: tracks.count, tracks: tracks)
    }

    public func topCharts(
        kinds: [ChartKindOption],
        types: [ChartItemTypeOption],
        genreID: String?,
        limit: Int
    ) async throws -> TopChartsResponse {
        try requireAuthorized()
        var sections: [ChartSectionResult] = []
        for kind in kinds {
            for type in types {
                let items = Array(catalogPool.filter { $0.kind == type.rawValue && ($0.playable || type != .song) }.prefix(limit))
                sections.append(
                    ChartSectionResult(
                        kind: kind.rawValue,
                        type: type.rawValue,
                        title: "\(kind.rawValue)-\(type.rawValue)\(genreID.map { "-g\($0)" } ?? "")",
                        items: items
                    )
                )
            }
        }
        return TopChartsResponse(charts: sections)
    }

    public func playlistTracks(playlistID: String, limit: Int) async throws -> PlaylistTracksResponse {
        try requireAuthorized()
        if playlistID.hasPrefix("p.") && !librarySharingEnabled {
            throw AgentDJToolError(
                code: .sharingOff,
                message: "Personal library playlist '\(playlistID)' requires '共享资料库和收听记录' (T1) to be enabled.",
                hint: "Ask the user to enable library sharing in the AgentDJ panel, or search editorial playlists ('pl.*') via catalog_search."
            )
        }
        guard let playlist = catalogPool.first(where: { $0.kind == "playlist" && $0.id == playlistID }) else {
            throw AgentDJToolError(
                code: .notFound,
                message: "Playlist '\(playlistID)' was not found.",
                hint: "Call catalog_search with types=[\"playlist\"] to find editorial playlists."
            )
        }
        let tracks = Array(catalogPool.filter { $0.kind == "song" && $0.playable }.prefix(limit))
        return PlaylistTracksResponse(playlist: playlist, track_count: tracks.count, tracks: tracks)
    }

    public func queuePlay(
        songIDs: [String],
        position: QueuePosition,
        setTitle: String?,
        clientName: String?
    ) async throws -> QueuePlayResponse {
        try requireAuthorized()
        guard hasSubscription else {
            throw AgentDJToolError(
                code: .noSubscription,
                message: "Current Apple ID does not have an active Apple Music subscription.",
                hint: "Catalog search still works; let the user know an Apple Music subscription is required to play."
            )
        }

        var resolvedEntries: [SetEntry] = []
        var resolvedIDs: [String] = []
        for rawID in songIDs {
            let mappedID = equivalentMap[rawID] ?? rawID
            guard let item = catalogPool.first(where: { $0.kind == "song" && $0.id == mappedID }) else {
                throw AgentDJToolError(
                    code: .notFound,
                    message: "Song id '\(rawID)' was not found in the current region catalog.",
                    hint: "Call catalog_search to look up playable song IDs in the user's region."
                )
            }
            guard item.playable else {
                throw AgentDJToolError(
                    code: .notInRegion,
                    message: "Song '\(item.title)' (\(rawID)) is not playable in the current region.",
                    hint: "Pick another track returned by catalog_search with playable=true."
                )
            }
            resolvedEntries.append(
                SetEntry(
                    track: item,
                    artworkURL: URL(string: "https://example.com/artwork/\(item.id).jpg"),
                    sourceClient: clientName
                )
            )
            resolvedIDs.append(item.id)
        }

        let wasStoppedOrEmpty = (playbackState == "stopped" || session.entries.isEmpty)
        switch position {
        case .now:
            clearFakeEndOfTrackTimer()
            session.replaceQueue(entries: resolvedEntries, setTitle: setTitle, clientName: clientName)
            playbackState = "playing"
            elapsed = 0
        case .next:
            if wasStoppedOrEmpty { clearFakeEndOfTrackTimer() }
            session.insertNext(entries: resolvedEntries, setTitle: setTitle, clientName: clientName)
            if wasStoppedOrEmpty {
                playbackState = "playing"
                elapsed = 0
            }
        case .end:
            if wasStoppedOrEmpty { clearFakeEndOfTrackTimer() }
            session.appendEnd(entries: resolvedEntries, setTitle: setTitle, clientName: clientName)
            if wasStoppedOrEmpty {
                playbackState = "playing"
                elapsed = 0
            }
        }

        return QueuePlayResponse(
            status: snapshot(),
            enqueued_count: resolvedEntries.count,
            position: position.rawValue,
            resolved_song_ids: resolvedIDs
        )
    }

    public func collectionPlay(
        id: String,
        kind: CollectionPlayKind,
        shuffle: Bool?,
        setTitle: String?,
        clientName: String?
    ) async throws -> CollectionPlayResponse {
        try requireAuthorized()
        if kind == .playlist && id.hasPrefix("p.") && !librarySharingEnabled {
            throw AgentDJToolError(
                code: .sharingOff,
                message: "Personal library playlist '\(id)' requires '共享资料库和收听记录' (T1) to be enabled.",
                hint: "Ask the user to enable library sharing, or play a catalog playlist ('pl.*')."
            )
        }
        guard hasSubscription else {
            throw AgentDJToolError(
                code: .noSubscription,
                message: "Current Apple ID does not have an active Apple Music subscription.",
                hint: "Catalog search still works; let the user know an Apple Music subscription is required to play."
            )
        }
        guard let collection = catalogPool.first(where: { $0.kind == kind.rawValue && $0.id == id }) else {
            throw AgentDJToolError(
                code: .notFound,
                message: "\(kind.rawValue.capitalized) '\(id)' was not found.",
                hint: "Call catalog_search with types=[\"\(kind.rawValue)\"] to get a valid id."
            )
        }
        clearFakeEndOfTrackTimer()

        let entriesToPlay: [SetEntry]
        if kind == .station {
            entriesToPlay = [
                SetEntry(
                    track: collection,
                    artworkURL: URL(string: "https://example.com/artwork/\(collection.id).jpg"),
                    sourceClient: clientName
                )
            ]
        } else {
            let playableSongs = catalogPool.filter { $0.kind == "song" && $0.playable }
            entriesToPlay = playableSongs.map {
                SetEntry(
                    track: $0,
                    artworkURL: URL(string: "https://example.com/artwork/\($0.id).jpg"),
                    sourceClient: clientName
                )
            }
        }
        session.replaceQueue(
            entries: entriesToPlay,
            setTitle: setTitle ?? collection.title,
            clientName: clientName,
            shuffle: shuffle
        )
        shuffleEnabled = session.isShuffleEnabled
        playbackState = "playing"
        elapsed = 0
        return CollectionPlayResponse(
            status: snapshot(),
            collection: collection,
            enqueued_count: session.entries.count
        )
    }

    public func queueGet(includeHistory: Bool, limit: Int) async throws -> QueueGetResponse {
        try requireAuthorized()
        return makeQueueGetResponse(includeHistory: includeHistory, limit: limit)
    }

    public func queueEdit(
        action: QueueEditAction,
        entryIDs: [String],
        toIndex: Int?,
        clientName: String?
    ) async throws -> QueueEditResponse {
        try requireAuthorized()
        let affected: Int
        switch action {
        case .clear:
            affected = session.entries.count
            session.clear()
            playbackState = "stopped"
            elapsed = 0
            sleepRemainingSeconds = nil
            sleepEndOfTrack = false
        case .jump:
            guard hasSubscription else {
                throw AgentDJToolError(
                    code: .noSubscription,
                    message: "Current Apple ID does not have an active Apple Music subscription.",
                    hint: "An active Apple Music subscription is required to jump and play."
                )
            }
            guard let targetID = entryIDs.first, session.jump(toIdentifier: targetID) != nil else {
                throw AgentDJToolError(
                    code: .notFound,
                    message: "Target queue entry was not found.",
                    hint: "Call queue_get first and pass a valid entry_id."
                )
            }
            clearFakeEndOfTrackTimer()
            playbackState = "playing"
            elapsed = 0
            affected = 1
        case .remove:
            switch session.removeEntries(identifiers: entryIDs) {
            case .applied(let count):
                affected = count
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
            let dest = toIndex ?? 0
            switch session.moveUpcomingEntries(identifiers: entryIDs, toUpNextIndex: dest) {
            case .applied(let count):
                affected = count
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
        return QueueEditResponse(
            action: action.rawValue,
            affected_count: affected,
            queue: makeQueueGetResponse(includeHistory: false, limit: 50)
        )
    }

    public func playerStatus() async throws -> PlayerStatusSnapshot {
        try requireAuthorized()
        return snapshot()
    }

    public func playerControl(action: PlaybackAction) async throws -> PlayerStatusSnapshot {
        try requireAuthorized()
        switch action {
        case .play:
            guard hasSubscription else {
                throw AgentDJToolError(
                    code: .noSubscription,
                    message: "Current Apple ID does not have an active Apple Music subscription.",
                    hint: "Catalog search still works; let the user know an Apple Music subscription is required to play."
                )
            }
            playbackState = "playing"
        case .pause:
            playbackState = "paused"
        case .stop:
            playbackState = "stopped"
            elapsed = 0
            sleepRemainingSeconds = nil
            sleepEndOfTrack = false
            session.clear()
        case .next:
            clearFakeEndOfTrackTimer()
            session.stepNext(repeatAll: repeatModeValue == .all)
            elapsed = 0
        case .previous:
            if elapsed <= 3.0 {
                clearFakeEndOfTrackTimer()
            }
            session.stepPrevious(elapsedBeforeSkip: elapsed, repeatAll: repeatModeValue == .all)
            elapsed = 0
            if sleepEndOfTrack, let dur = session.currentEntry?.track.duration_s, dur > 0 {
                sleepRemainingSeconds = dur
            }
        }
        return snapshot()
    }

    public func playerSeek(seconds: Double) async throws -> PlayerStatusSnapshot {
        try requireAuthorized()
        guard playbackState != "stopped", let current = session.currentEntry else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "No active track is loaded to seek.",
                hint: "Start playback with queue_play or collection_play before seeking."
            )
        }
        let maxDuration = Double(max(0, current.track.duration_s))
        elapsed = maxDuration > 0 ? min(max(0, seconds), maxDuration) : max(0, seconds)
        if sleepEndOfTrack, maxDuration > 0 {
            sleepRemainingSeconds = max(1, Int(ceil(maxDuration - elapsed)))
        }
        return snapshot()
    }

    public func sleepTimer(command: SleepTimerCommand) async throws -> PlayerStatusSnapshot {
        try requireAuthorized()
        switch command {
        case .cancel:
            sleepRemainingSeconds = nil
            sleepEndOfTrack = false
        case .minutes(let mins):
            sleepRemainingSeconds = mins * 60
            sleepEndOfTrack = false
        case .endOfTrack:
            guard playbackState != "stopped", let current = session.currentEntry else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "Cannot set end_of_track sleep timer when no song is active.",
                    hint: "Start playing a track first or specify minutes instead."
                )
            }
            guard current.track.kind != "station", current.track.duration_s > 0 else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "End-of-track sleep timer requires a song with a finite duration.",
                    hint: "Pass minutes (for example {\"minutes\": 30}) when listening to a radio station."
                )
            }
            let remaining = max(1, current.track.duration_s - Int(elapsed.rounded(.down)))
            sleepRemainingSeconds = remaining
            sleepEndOfTrack = true
        }
        return snapshot()
    }

    public func playerModes(shuffle: Bool?, repeatMode: RepeatModeOption?) async throws -> PlayerStatusSnapshot {
        try requireAuthorized()
        if let shuffle {
            _ = session.setShuffle(shuffle)
            shuffleEnabled = session.isShuffleEnabled
        }
        if let repeatMode {
            repeatModeValue = repeatMode
        }
        return snapshot()
    }

    private func clearFakeEndOfTrackTimer() {
        if sleepEndOfTrack {
            sleepEndOfTrack = false
            sleepRemainingSeconds = nil
        }
    }

    public func setTitle(_ title: String, clientName: String?) async throws -> PlayerStatusSnapshot {
        try requireAuthorized()
        session.updateTitle(title, clientName: clientName)
        return snapshot()
    }

    public func shutdownPlayback() async {
        playbackState = "stopped"
        elapsed = 0
        sleepRemainingSeconds = nil
        sleepEndOfTrack = false
        session.clear()
    }

    public func uiState() async -> ResidentUIState {
        let activeTrack = playbackState == "stopped" ? nil : session.currentEntry?.track
        return ResidentUIState(
            authorizationStatus: authorizationStatus,
            canPlayCatalog: authorizationStatus == "authorized" ? hasSubscription : nil,
            playbackState: playbackState,
            setTitle: playbackState == "stopped" ? nil : session.title,
            currentTrack: activeTrack,
            currentArtworkURL: playbackState == "stopped" ? nil : session.currentEntry?.artworkURL,
            elapsedSeconds: elapsed,
            queuePosition: playbackState == "stopped" ? nil : session.oneBasedPosition,
            queueCount: playbackState == "stopped" ? nil : session.count,
            upNextEntries: playbackState == "stopped" ? [] : session.upNextEntries,
            upNextDurationSeconds: playbackState == "stopped" ? 0 : session.upNextDurationSeconds,
            shuffle: session.isShuffleEnabled,
            repeatMode: repeatModeValue.rawValue,
            sleepTimerRemainingSeconds: sleepRemainingSeconds,
            sleepTimerEndOfTrack: sleepEndOfTrack
        )
    }

    private func makeQueueGetResponse(includeHistory: Bool, limit: Int) -> QueueGetResponse {
        let clamped = min(max(1, limit), 100)
        let nowEntry = (playbackState == "stopped") ? nil : session.currentEntry.map(QueueEntrySnapshot.init)
        let upcomingAll = (playbackState == "stopped") ? [] : session.upNextEntries
        let upcoming = Array(upcomingAll.prefix(clamped)).map(QueueEntrySnapshot.init)
        let hist: [QueueEntrySnapshot]? = includeHistory
            ? Array(session.historyEntries.suffix(clamped)).map(QueueEntrySnapshot.init)
            : nil
        return QueueGetResponse(
            set_title: playbackState == "stopped" ? nil : session.title,
            state: playbackState,
            now_playing: nowEntry,
            up_next: upcoming,
            up_next_count: upcomingAll.count,
            up_next_duration_s: upcomingAll.reduce(0) { $0 + max(0, $1.track.duration_s) },
            history: hist,
            total_count: playbackState == "stopped" ? 0 : session.entries.count,
            total_duration_s: playbackState == "stopped" ? 0 : session.totalDurationSeconds
        )
    }

    private func requireAuthorized() throws {
        guard authorizationStatus == "authorized" else {
            throw AgentDJToolError(
                code: .notAuthorized,
                message: "Apple Music authorization status is '\(authorizationStatus)'.",
                hint: "Open AgentDJ in the macOS menu bar and complete '设置 Apple Music'."
            )
        }
    }

    private func snapshot() -> PlayerStatusSnapshot {
        let activeTrack = playbackState == "stopped" ? nil : session.currentEntry?.track
        return PlayerStatusSnapshot(
            state: playbackState,
            authorization_status: authorizationStatus,
            set_title: playbackState == "stopped" ? nil : session.title,
            current_track: activeTrack,
            artwork_url: playbackState == "stopped" ? nil : session.currentEntry?.artworkURL?.absoluteString,
            elapsed_s: elapsed,
            queue_position: playbackState == "stopped" ? nil : session.oneBasedPosition,
            queue_count: playbackState == "stopped" ? nil : session.count,
            shuffle: session.isShuffleEnabled,
            repeat_mode: repeatModeValue.rawValue,
            sleep_timer_remaining_s: sleepRemainingSeconds
        )
    }
}
#endif
