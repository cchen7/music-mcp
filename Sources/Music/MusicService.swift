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
    public let lastClientName: String?
    public let lastModifiedAt: Date?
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
        lastClientName: String? = nil,
        lastModifiedAt: Date? = nil,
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
        self.lastClientName = lastClientName
        self.lastModifiedAt = lastModifiedAt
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
        shuffle: Bool?,
        clientName: String?
    ) async throws -> QueuePlayResponse

    func collectionPlay(
        id: String,
        kind: CollectionPlayKind,
        shuffle: Bool?,
        setTitle: String?,
        clientName: String?
    ) async throws -> CollectionPlayResponse

    func homePodPlay(songIDs: [String], speaker: String?, replacePlaying: Bool, volume: Int?) async throws -> HomePodReceipt
    func homePodVolume(speaker: String?, change: HomePodVolume) async throws -> HomePodReceipt
    func homePodPause(speaker: String?) async throws -> HomePodReceipt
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

    // T1: Personal Library & Listening History Read-Only
    func historyRecent(limit: Int) async throws -> HistoryRecentResponse
    func historyTop(limit: Int, artistName: String?) async throws -> HistoryTopResponse
    func librarySearch(text: String, types: [LibrarySearchItemKind], limit: Int) async throws -> LibrarySearchResponse
    func libraryPlaylists(limit: Int) async throws -> LibraryPlaylistsResponse

    // T2: Additive Personal Library Writes (never delete or rename)
    func playlistCreate(name: String, description: String?, songIDs: [String]) async throws -> PlaylistWriteResponse
    func playlistAppend(playlistID: String, songIDs: [String]) async throws -> PlaylistWriteResponse
    func libraryAdd(itemIDs: [String], kind: LibraryAddItemKind?) async throws -> LibraryAddResponse
    func songRate(songID: String, rating: SongRatingValue) async throws -> SongRateResponse

    func isAppleMusicAuthorized() async -> Bool
    func uiState() async -> ResidentUIState
    func shutdownPlayback() async
}

extension MusicService {
    public func homePodVolume(speaker: String?, change: HomePodVolume) async throws -> HomePodReceipt {
        throw AgentDJToolError(code: .appUnavailable, message: "HomePod volume is unavailable.", hint: "Check AgentDJ setup.")
    }

    public func homePodPlay(songIDs: [String], speaker: String?, replacePlaying: Bool, volume: Int?) async throws -> HomePodReceipt {
        throw AgentDJToolError(code: .appUnavailable, message: "HomePod playback is unavailable.", hint: "Check AgentDJ setup.")
    }

    public func homePodPause(speaker: String?) async throws -> HomePodReceipt {
        throw AgentDJToolError(code: .appUnavailable, message: "HomePod control is unavailable.", hint: "Check AgentDJ setup.")
    }

    public func queuePlay(
        songIDs: [String],
        position: QueuePosition,
        setTitle: String?,
        clientName: String?
    ) async throws -> QueuePlayResponse {
        try await queuePlay(
            songIDs: songIDs,
            position: position,
            setTitle: setTitle,
            shuffle: nil,
            clientName: clientName
        )
    }

    public func focusSession(
        queries: [String],
        durationMinutes: Int,
        setTitle: String?,
        shuffle: Bool,
        clientName: String?
    ) async throws -> FocusSessionResponse {
        let searchResp = try await catalogSearch(
            queries: queries,
            types: [.song],
            limitPerType: ToolCatalog.maxSearchLimitPerType
        )

        var uniqueSongs: [TrackSummary] = []
        var seenIDs = Set<String>()
        for group in searchResp.results {
            for item in group.items where item.kind == "song" && item.playable {
                if seenIDs.insert(item.id).inserted {
                    uniqueSongs.append(item)
                }
            }
        }

        if uniqueSongs.isEmpty {
            let fallbackTokens = Array(
                queries
                    .flatMap { $0.split(whereSeparator: { $0.isWhitespace || $0 == "，" || $0 == "," || $0 == "、" }).map(String.init) }
                    .filter { !$0.isEmpty }
                    .prefix(5)
            )
            if !fallbackTokens.isEmpty && fallbackTokens != queries {
                let retryResp = try await catalogSearch(
                    queries: fallbackTokens,
                    types: [.song],
                    limitPerType: ToolCatalog.maxSearchLimitPerType
                )
                for group in retryResp.results {
                    for item in group.items where item.kind == "song" && item.playable {
                        if seenIDs.insert(item.id).inserted {
                            uniqueSongs.append(item)
                        }
                    }
                }
            }
        }

        guard !uniqueSongs.isEmpty else {
            throw AgentDJToolError(
                code: .notFound,
                message: "No playable catalog songs matched focus_session queries: \(queries.joined(separator: ", ")).",
                hint: "Try broader genre or artist keywords in 'mood' or 'queries'."
            )
        }

        let targetSeconds = max(60, durationMinutes * 60)
        var chosenTracks: [TrackSummary] = []
        var accumulatedSeconds = 0
        var idx = 0

        while accumulatedSeconds < targetSeconds && chosenTracks.count < ToolCatalog.maxQueuePlaySongs {
            let song = uniqueSongs[idx % uniqueSongs.count]
            chosenTracks.append(song)
            accumulatedSeconds += (song.duration_s > 0 ? song.duration_s : 180)
            idx += 1
        }

        let resolvedTitle: String = {
            if let custom = setTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                return String(custom.prefix(ToolCatalog.maxSetTitleLength))
            }
            let defaultLabel = "专注 \(durationMinutes) 分钟"
            return String(defaultLabel.prefix(ToolCatalog.maxSetTitleLength))
        }()

        let playResp = try await queuePlay(
            songIDs: chosenTracks.map(\.id),
            position: .now,
            setTitle: resolvedTitle,
            shuffle: shuffle,
            clientName: clientName
        )

        let actualTotalDuration = chosenTracks.reduce(0) { $0 + max(0, $1.duration_s) }
        if actualTotalDuration < targetSeconds {
            _ = try? await playerModes(shuffle: nil, repeatMode: .all)
        } else if playResp.status.repeat_mode == "one" {
            _ = try? await playerModes(shuffle: nil, repeatMode: .off)
        }

        let timedSnap = try await sleepTimer(command: .minutes(durationMinutes))

        return FocusSessionResponse(
            status: timedSnap,
            set_title: resolvedTitle,
            enqueued_count: playResp.enqueued_count,
            total_duration_s: actualTotalDuration,
            target_duration_s: targetSeconds,
            sleep_timer_remaining_s: timedSnap.sleep_timer_remaining_s,
            resolved_song_ids: playResp.resolved_song_ids
        )
    }

    public func nowPlayingResourcePayload() async -> NowPlayingResourcePayload {
        let ui = await uiState()
        let isoMod = ui.lastModifiedAt.map { ISO8601DateFormatter().string(from: $0) }
        let safeArtworkURL: String? = {
            guard ui.playbackState != "stopped",
                  let url = ui.currentArtworkURL,
                  let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http"
            else {
                return nil
            }
            return url.absoluteString
        }()
        let snap = PlayerStatusSnapshot(
            state: ui.playbackState,
            authorization_status: ui.authorizationStatus,
            set_title: ui.setTitle,
            current_track: ui.currentTrack,
            artwork_url: safeArtworkURL,
            elapsed_s: ui.elapsedSeconds,
            queue_position: ui.queuePosition,
            queue_count: ui.queueCount,
            shuffle: ui.shuffle,
            repeat_mode: ui.repeatMode,
            sleep_timer_remaining_s: ui.sleepTimerRemainingSeconds
        )
        return NowPlayingResourcePayload(
            status: snap,
            last_modified_client: ui.lastClientName,
            last_modified_at: isoMod,
            up_next: ui.upNextEntries.prefix(15).map(QueueEntrySnapshot.init),
            up_next_count: ui.upNextEntries.count,
            up_next_duration_s: ui.upNextDurationSeconds
        )
    }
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
        shuffle: Bool? = nil,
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

    public func historyRecent(limit: Int) async throws -> HistoryRecentResponse {
        throw notAuthError()
    }

    public func historyTop(limit: Int, artistName: String?) async throws -> HistoryTopResponse {
        throw notAuthError()
    }

    public func librarySearch(text: String, types: [LibrarySearchItemKind], limit: Int) async throws -> LibrarySearchResponse {
        throw notAuthError()
    }

    public func libraryPlaylists(limit: Int) async throws -> LibraryPlaylistsResponse {
        throw notAuthError()
    }

    public func playlistCreate(name: String, description: String?, songIDs: [String]) async throws -> PlaylistWriteResponse {
        throw notAuthError()
    }

    public func playlistAppend(playlistID: String, songIDs: [String]) async throws -> PlaylistWriteResponse {
        throw notAuthError()
    }

    public func libraryAdd(itemIDs: [String], kind: LibraryAddItemKind?) async throws -> LibraryAddResponse {
        throw notAuthError()
    }

    public func songRate(songID: String, rating: SongRatingValue) async throws -> SongRateResponse {
        throw notAuthError()
    }

    public func isAppleMusicAuthorized() async -> Bool {
        false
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
    private var activeSpeakers = Set<String>()
    private var volumes = [String: Int]()
    private let preferredHomePod: String?

    public func homePodVolume(speaker: String?, change: HomePodVolume) async throws -> HomePodReceipt {
        try requireAuthorized()
        let name = try HomePodSelection.resolve(speaker, fallback: preferredHomePod)
        let level = try change.target(from: volumes[name] ?? 30)
        if change != .read { volumes[name] = level }
        return HomePodReceipt(volume: level)
    }

    public func homePodPlay(songIDs: [String], speaker: String?, replacePlaying: Bool, volume: Int? = nil) async throws -> HomePodReceipt {
        try requireAuthorized()
        guard hasSubscription else {
            throw AgentDJToolError(code: .noSubscription, message: "Subscription required.", hint: "Check Apple Music.")
        }
        let name = try HomePodSelection.resolve(speaker, fallback: preferredHomePod)
        guard replacePlaying || !activeSpeakers.contains(name) else {
            throw AgentDJToolError(code: .invalidArguments, message: "Speaker busy.", hint: "Confirm replacement.")
        }
        let ids = try songIDs.map { id in
            let mapped = equivalentMap[id] ?? id
            guard catalogPool.contains(where: { $0.id == mapped && $0.kind == "song" && $0.playable }) else {
                throw AgentDJToolError(code: .notFound, message: "Song unavailable.", hint: "Check catalog_search.")
            }
            return mapped
        }
        if let volume { volumes[name] = try HomePodVolume.set(volume).target(from: volumes[name] ?? 30) }
        activeSpeakers.insert(name)
        return HomePodReceipt(state: "playing", resolved_song_ids: ids, elapsed_s: 1, autoplay: false, volume: volume)
    }

    public func homePodPause(speaker: String?) async throws -> HomePodReceipt {
        try requireAuthorized()
        activeSpeakers.remove(try HomePodSelection.resolve(speaker, fallback: preferredHomePod))
        return HomePodReceipt(state: "paused", resolved_song_ids: [], elapsed_s: nil, autoplay: nil)
    }

    private struct PersonalPlaylist {
        var summary: LibraryPlaylistSummary
        var tracks: [TrackSummary]
    }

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
    private var personalLibraryItems: [TrackSummary]
    private var personalPlaylists: [PersonalPlaylist]
    private var ratingsBySongID: [String: SongRatingValue] = [:]
    private var nextPlaylistCounter: Int = 2

    public init(
        tracks: [TrackSummary]? = nil,
        authorizationStatus: String = "authorized",
        hasSubscription: Bool = true,
        preferredHomePod: String? = nil,
        equivalentMap: [String: String] = ["us-song-001": "fake-song-001"]
    ) {
        self.preferredHomePod = preferredHomePod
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
        self.equivalentMap = equivalentMap
        let playableInitial = (tracks ?? defaultSongs).filter(\.playable)
        self.personalLibraryItems = playableInitial + [
            TrackSummary(
                id: "l.fake-lib-album-001",
                kind: "album",
                title: "Kind of Blue",
                artist: "Miles Davis",
                album: "Kind of Blue",
                duration_s: 0,
                url: "https://music.apple.com/cn/album/kind-of-blue/268443092"
            ),
            TrackSummary(
                id: "r.fake-lib-artist-001",
                kind: "artist",
                title: "Miles Davis",
                artist: "Miles Davis",
                album: "",
                duration_s: 0,
                url: "https://music.apple.com/cn/artist/miles-davis/44984",
                playable: false
            )
        ]
        self.personalPlaylists = [
            PersonalPlaylist(
                summary: LibraryPlaylistSummary(
                    id: "p.fake-library-001",
                    title: "周末慢跑爵士",
                    description: "个人常听收藏",
                    can_edit: true,
                    playable: true
                ),
                tracks: Array(playableInitial.prefix(2))
            )
        ]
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
        var effectiveName = artistName
        if let rawID = artistID, rawID.hasPrefix("artist:") && effectiveName == nil {
            effectiveName = String(rawID.dropFirst("artist:".count))
        }
        let artist: TrackSummary
        if let artistID,
           let match = (catalogPool + personalLibraryItems).first(where: { $0.kind == "artist" && $0.id == artistID })
        {
            artist = match
        } else if let effectiveName,
                  let match = (catalogPool + personalLibraryItems).first(where: {
                      $0.kind == "artist" && $0.title.lowercased().contains(effectiveName.lowercased())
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
        guard let album = (catalogPool + personalLibraryItems).first(where: { $0.kind == "album" && $0.id == albumID }) else {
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
        if let personal = personalPlaylists.first(where: { $0.summary.id == playlistID }) {
            let plTrackSummary = TrackSummary(
                id: personal.summary.id,
                kind: "playlist",
                title: personal.summary.title,
                artist: "我的歌单",
                album: "",
                duration_s: 0,
                url: nil,
                playable: personal.summary.playable
            )
            let slice = Array(personal.tracks.prefix(limit))
            return PlaylistTracksResponse(playlist: plTrackSummary, track_count: slice.count, tracks: slice)
        }
        guard let playlist = catalogPool.first(where: { $0.kind == "playlist" && $0.id == playlistID }) else {
            throw AgentDJToolError(
                code: .notFound,
                message: "Playlist '\(playlistID)' was not found.",
                hint: "Call catalog_search with types=[\"playlist\"] or library_playlists first."
            )
        }
        let tracks = Array(catalogPool.filter { $0.kind == "song" && $0.playable }.prefix(limit))
        return PlaylistTracksResponse(playlist: playlist, track_count: tracks.count, tracks: tracks)
    }

    public func queuePlay(
        songIDs: [String],
        position: QueuePosition,
        setTitle: String?,
        shuffle: Bool? = nil,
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
            session.replaceQueue(
                entries: resolvedEntries,
                setTitle: setTitle,
                clientName: clientName,
                shuffle: shuffle
            )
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
        guard hasSubscription else {
            throw AgentDJToolError(
                code: .noSubscription,
                message: "Current Apple ID does not have an active Apple Music subscription.",
                hint: "Catalog search still works; let the user know an Apple Music subscription is required to play."
            )
        }

        if kind == .playlist, let personal = personalPlaylists.first(where: { $0.summary.id == id }) {
            guard !personal.tracks.isEmpty else {
                throw AgentDJToolError(
                    code: .notFound,
                    message: "Playlist '\(personal.summary.title)' has no playable tracks.",
                    hint: "Append songs with playlist_append or pick another playlist."
                )
            }
            clearFakeEndOfTrackTimer()
            let entries = personal.tracks.map {
                SetEntry(
                    track: $0,
                    artworkURL: URL(string: "https://example.com/artwork/\($0.id).jpg"),
                    sourceClient: clientName
                )
            }
            session.replaceQueue(
                entries: entries,
                setTitle: setTitle ?? personal.summary.title,
                clientName: clientName,
                shuffle: shuffle
            )
            shuffleEnabled = session.isShuffleEnabled
            playbackState = "playing"
            elapsed = 0
            let summary = TrackSummary(
                id: personal.summary.id,
                kind: "playlist",
                title: personal.summary.title,
                artist: "我的歌单",
                album: "",
                duration_s: 0,
                playable: true
            )
            return CollectionPlayResponse(
                status: snapshot(),
                collection: summary,
                enqueued_count: session.entries.count
            )
        }

        guard let collection = (catalogPool + personalLibraryItems).first(where: { $0.kind == kind.rawValue && $0.id == id }) else {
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
        if action != .clear {
            session.recordMutation(clientName: clientName)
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

    public func historyRecent(limit: Int) async throws -> HistoryRecentResponse {
        try requireAuthorized()
        let songs = Array(personalLibraryItems.filter { $0.kind == "song" }.prefix(limit))
        return HistoryRecentResponse(count: songs.count, items: songs)
    }

    public func historyTop(limit: Int, artistName: String?) async throws -> HistoryTopResponse {
        try requireAuthorized()
        let topSongs = Array(personalLibraryItems.filter { $0.kind == "song" }.prefix(limit))
        let topArtists = Array(personalLibraryItems.filter { $0.kind == "artist" }.prefix(limit))
        if let artistName, !artistName.isEmpty {
            let needle = artistName.lowercased()
            let matched = personalLibraryItems.first { item in
                (item.kind == "artist" && item.title.lowercased().contains(needle))
                    || (item.kind == "song" && item.artist.lowercased().contains(needle))
            }
            let artistSummary = matched.map { item in
                item.kind == "artist"
                    ? item
                    : TrackSummary(
                        id: "lib-artist-\(item.artist)",
                        kind: "artist",
                        title: item.artist,
                        artist: item.artist,
                        album: "",
                        duration_s: 0,
                        playable: false
                    )
            }
            return HistoryTopResponse(
                top_songs: topSongs,
                top_artists: topArtists,
                queried_artist: artistName,
                artist_in_library: artistSummary != nil,
                matched_library_artist: artistSummary
            )
        }
        return HistoryTopResponse(top_songs: topSongs, top_artists: topArtists)
    }

    public func librarySearch(
        text: String,
        types: [LibrarySearchItemKind],
        limit: Int
    ) async throws -> LibrarySearchResponse {
        try requireAuthorized()
        let needle = text.lowercased()
        let allowedKinds = Set(types.map(\.rawValue))
        var matches: [TrackSummary] = []

        for item in personalLibraryItems where allowedKinds.contains(item.kind) {
            if item.title.lowercased().contains(needle)
                || item.artist.lowercased().contains(needle)
                || item.album.lowercased().contains(needle)
            {
                matches.append(item)
            }
        }
        if allowedKinds.contains("playlist") {
            for pl in personalPlaylists where pl.summary.title.lowercased().contains(needle) {
                matches.append(
                    TrackSummary(
                        id: pl.summary.id,
                        kind: "playlist",
                        title: pl.summary.title,
                        artist: "我的歌单",
                        album: "",
                        duration_s: 0,
                        playable: pl.summary.playable
                    )
                )
            }
        }
        let capped = Array(matches.prefix(limit * max(1, types.count)))
        return LibrarySearchResponse(query: text, count: capped.count, items: capped)
    }

    public func libraryPlaylists(limit: Int) async throws -> LibraryPlaylistsResponse {
        try requireAuthorized()
        let list = Array(personalPlaylists.map(\.summary).prefix(limit))
        return LibraryPlaylistsResponse(count: list.count, playlists: list)
    }

    public func playlistCreate(
        name: String,
        description: String?,
        songIDs: [String]
    ) async throws -> PlaylistWriteResponse {
        try requireAuthorized()
        let resolvedSongs = try resolvePersonalOrCatalogSongs(songIDs)
        let newID = String(format: "p.fake-library-%03d", nextPlaylistCounter)
        nextPlaylistCounter += 1
        let summary = LibraryPlaylistSummary(
            id: newID,
            title: name,
            description: description ?? "",
            can_edit: true,
            playable: true
        )
        personalPlaylists.insert(PersonalPlaylist(summary: summary, tracks: resolvedSongs), at: 0)
        return PlaylistWriteResponse(
            playlist_id: newID,
            name: name,
            description: description,
            added_track_count: resolvedSongs.count
        )
    }

    public func playlistAppend(
        playlistID: String,
        songIDs: [String]
    ) async throws -> PlaylistWriteResponse {
        try requireAuthorized()
        guard !playlistID.hasPrefix("pl.") else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Cannot append songs to an Apple Music editorial playlist ('\(playlistID)').",
                hint: "Pass a personal library playlist ID ('p.*') from library_playlists or playlist_create."
            )
        }
        guard let idx = personalPlaylists.firstIndex(where: { $0.summary.id == playlistID }) else {
            throw AgentDJToolError(
                code: .notFound,
                message: "Personal library playlist '\(playlistID)' was not found.",
                hint: "Call library_playlists to inspect editable personal playlists, or create one with playlist_create."
            )
        }
        let resolvedSongs = try resolvePersonalOrCatalogSongs(songIDs)
        personalPlaylists[idx].tracks.append(contentsOf: resolvedSongs)
        return PlaylistWriteResponse(
            playlist_id: playlistID,
            name: personalPlaylists[idx].summary.title,
            description: personalPlaylists[idx].summary.description.isEmpty ? nil : personalPlaylists[idx].summary.description,
            added_track_count: resolvedSongs.count
        )
    }

    public func libraryAdd(
        itemIDs: [String],
        kind: LibraryAddItemKind?
    ) async throws -> LibraryAddResponse {
        try requireAuthorized()
        for id in itemIDs {
            let mapped = equivalentMap[id] ?? id
            guard let item = catalogPool.first(where: { $0.id == mapped }) else {
                throw AgentDJToolError(
                    code: .notFound,
                    message: "Catalog item '\(id)' was not found.",
                    hint: "Call catalog_search first to obtain valid catalog IDs."
                )
            }
            if let kind, item.kind != kind.rawValue {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "Item '\(id)' has kind '\(item.kind)', which does not match requested kind '\(kind.rawValue)'.",
                    hint: "Omit kind or pass matching item_ids."
                )
            }
            if !personalLibraryItems.contains(where: { $0.id == item.id }) {
                personalLibraryItems.insert(item, at: 0)
            }
        }
        return LibraryAddResponse(added_count: itemIDs.count, item_ids: itemIDs)
    }

    public func songRate(
        songID: String,
        rating: SongRatingValue
    ) async throws -> SongRateResponse {
        try requireAuthorized()
        let mapped = equivalentMap[songID] ?? songID
        let exists = catalogPool.contains(where: { $0.kind == "song" && $0.id == mapped })
            || personalLibraryItems.contains(where: { $0.kind == "song" && $0.id == mapped })
        guard exists else {
            throw AgentDJToolError(
                code: .notFound,
                message: "Song '\(songID)' was not found.",
                hint: "Call catalog_search or library_search first to get a valid song_id."
            )
        }
        ratingsBySongID[mapped] = rating
        return SongRateResponse(song_id: mapped, rating: rating.rawValue)
    }

    public func rating(forSongID songID: String) -> SongRatingValue? {
        ratingsBySongID[songID]
    }

    public func isAppleMusicAuthorized() async -> Bool {
        authorizationStatus == "authorized"
    }

    private func resolvePersonalOrCatalogSongs(_ songIDs: [String]) throws -> [TrackSummary] {
        var resolved: [TrackSummary] = []
        for rawID in songIDs {
            let mapped = equivalentMap[rawID] ?? rawID
            guard let item = catalogPool.first(where: { $0.kind == "song" && $0.id == mapped })
                ?? personalLibraryItems.first(where: { $0.kind == "song" && $0.id == mapped })
            else {
                throw AgentDJToolError(
                    code: .notFound,
                    message: "Song '\(rawID)' was not found.",
                    hint: "Call catalog_search first to look up valid song IDs."
                )
            }
            resolved.append(item)
        }
        return resolved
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
            lastClientName: playbackState == "stopped" ? nil : session.lastClientName,
            lastModifiedAt: playbackState == "stopped" ? nil : session.lastModifiedAt,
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
