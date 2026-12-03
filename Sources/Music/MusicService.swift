import Foundation
import MCPCore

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
    public let elapsedSeconds: Double
    public let queuePosition: Int?
    public let queueCount: Int?
    public let shuffle: Bool
    public let repeatMode: String
    public let sleepTimerRemainingSeconds: Int?

    public init(
        authorizationStatus: String,
        canPlayCatalog: Bool?,
        playbackState: String,
        setTitle: String?,
        currentTrack: TrackSummary?,
        currentArtworkURL: URL?,
        elapsedSeconds: Double,
        queuePosition: Int?,
        queueCount: Int?,
        shuffle: Bool,
        repeatMode: String,
        sleepTimerRemainingSeconds: Int?
    ) {
        self.authorizationStatus = authorizationStatus
        self.canPlayCatalog = canPlayCatalog
        self.playbackState = playbackState
        self.setTitle = setTitle
        self.currentTrack = currentTrack
        self.currentArtworkURL = currentArtworkURL
        self.elapsedSeconds = elapsedSeconds
        self.queuePosition = queuePosition
        self.queueCount = queueCount
        self.shuffle = shuffle
        self.repeatMode = repeatMode
        self.sleepTimerRemainingSeconds = sleepTimerRemainingSeconds
    }
}

public protocol MusicService: Sendable {
    func catalogSearch(
        queries: [String],
        types: [CatalogItemKind],
        limitPerType: Int
    ) async throws -> CatalogSearchResponse

    func queuePlay(
        songIDs: [String],
        position: QueuePosition,
        setTitle: String?,
        clientName: String?
    ) async throws -> QueuePlayResponse

    func playerStatus() async throws -> PlayerStatusSnapshot
    func playerControl(action: PlaybackAction) async throws -> PlayerStatusSnapshot
    func uiState() async -> ResidentUIState
    func shutdownPlayback() async
}

public struct UnconfiguredMusicService: MusicService {
    public init() {}

    public func catalogSearch(
        queries: [String],
        types: [CatalogItemKind],
        limitPerType: Int
    ) async throws -> CatalogSearchResponse {
        throw AgentDJToolError(
            code: .notAuthorized,
            message: "Apple Music authorization has not been completed yet.",
            hint: "Open AgentDJ in the macOS menu bar and complete '设置 Apple Music'."
        )
    }

    public func queuePlay(
        songIDs: [String],
        position: QueuePosition,
        setTitle: String?,
        clientName: String?
    ) async throws -> QueuePlayResponse {
        throw AgentDJToolError(
            code: .notAuthorized,
            message: "Apple Music authorization has not been completed yet.",
            hint: "Open AgentDJ in the macOS menu bar and complete '设置 Apple Music'."
        )
    }

    public func playerStatus() async throws -> PlayerStatusSnapshot {
        throw AgentDJToolError(
            code: .notAuthorized,
            message: "Apple Music authorization has not been completed yet.",
            hint: "Open AgentDJ in the macOS menu bar and complete Apple Music setup."
        )
    }

    public func playerControl(action: PlaybackAction) async throws -> PlayerStatusSnapshot {
        throw AgentDJToolError(
            code: .notAuthorized,
            message: "Cannot run '\(action.rawValue)' before Apple Music is authorized.",
            hint: "Open AgentDJ in the macOS menu bar and complete Apple Music setup."
        )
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
    private var authorizationStatus: String
    private var hasSubscription: Bool

    public init(
        tracks: [TrackSummary]? = nil,
        authorizationStatus: String = "authorized",
        hasSubscription: Bool = true,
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
            entries: initialSongs.map { SetEntry(track: $0) },
            currentIndex: 0
        )
        self.authorizationStatus = authorizationStatus
        self.hasSubscription = hasSubscription
        self.equivalentMap = equivalentMap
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
            resolvedEntries.append(SetEntry(track: item, sourceClient: clientName))
            resolvedIDs.append(item.id)
        }

        let wasStoppedOrEmpty = (playbackState == "stopped" || session.entries.isEmpty)
        switch position {
        case .now:
            session.replaceQueue(entries: resolvedEntries, setTitle: setTitle, clientName: clientName)
            playbackState = "playing"
            elapsed = 0
        case .next:
            session.insertNext(entries: resolvedEntries, setTitle: setTitle, clientName: clientName)
            if wasStoppedOrEmpty {
                playbackState = "playing"
                elapsed = 0
            }
        case .end:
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
            session.clear()
        case .next:
            session.stepNext(repeatAll: false)
            elapsed = 0
        case .previous:
            session.stepPrevious(elapsedBeforeSkip: elapsed, repeatAll: false)
            elapsed = 0
        }
        return snapshot()
    }

    public func shutdownPlayback() async {
        playbackState = "stopped"
        elapsed = 0
        session.clear()
    }

    public func uiState() async -> ResidentUIState {
        let activeTrack = playbackState == "stopped" ? nil : session.currentEntry?.track
        return ResidentUIState(
            authorizationStatus: authorizationStatus,
            canPlayCatalog: authorizationStatus == "authorized" ? hasSubscription : nil,
            playbackState: playbackState,
            setTitle: session.title,
            currentTrack: activeTrack,
            currentArtworkURL: session.currentEntry?.artworkURL,
            elapsedSeconds: elapsed,
            queuePosition: playbackState == "stopped" ? nil : session.oneBasedPosition,
            queueCount: playbackState == "stopped" ? nil : session.count,
            shuffle: false,
            repeatMode: "off",
            sleepTimerRemainingSeconds: nil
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
            set_title: session.title,
            current_track: activeTrack,
            elapsed_s: elapsed,
            queue_position: playbackState == "stopped" ? nil : session.oneBasedPosition,
            queue_count: playbackState == "stopped" ? nil : session.count,
            shuffle: false,
            repeat_mode: "off",
            sleep_timer_remaining_s: nil
        )
    }
}
#endif
