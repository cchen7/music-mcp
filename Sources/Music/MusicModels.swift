import Foundation
import MCPCore

public struct QueueEntrySnapshot: Codable, Hashable, Sendable {
    public let entry_id: String
    public let song_id: String
    public let title: String
    public let artist: String
    public let album: String
    public let duration_s: Int
    public let url: String?
    public let playable: Bool
    public let explicit: Bool
    public let source_client: String?
    public let is_inserted: Bool?

    public init(entry: SetEntry) {
        self.entry_id = entry.id
        self.song_id = entry.track.id
        self.title = entry.track.title
        self.artist = entry.track.artist
        self.album = entry.track.album
        self.duration_s = entry.track.duration_s
        self.url = entry.track.url
        self.playable = entry.track.playable
        self.explicit = entry.track.explicit
        self.source_client = entry.sourceClient
        self.is_inserted = entry.isInserted ? true : nil
    }
}

public struct FocusSessionResponse: Codable, Hashable, Sendable {
    public let status: PlayerStatusSnapshot
    public let set_title: String
    public let enqueued_count: Int
    public let total_duration_s: Int
    public let target_duration_s: Int
    public let sleep_timer_remaining_s: Int?
    public let resolved_song_ids: [String]

    public init(
        status: PlayerStatusSnapshot,
        set_title: String,
        enqueued_count: Int,
        total_duration_s: Int,
        target_duration_s: Int,
        sleep_timer_remaining_s: Int?,
        resolved_song_ids: [String]
    ) {
        self.status = status
        self.set_title = set_title
        self.enqueued_count = enqueued_count
        self.total_duration_s = total_duration_s
        self.target_duration_s = target_duration_s
        self.sleep_timer_remaining_s = sleep_timer_remaining_s
        self.resolved_song_ids = resolved_song_ids
    }
}

public struct NowPlayingResourcePayload: Codable, Hashable, Sendable {
    public let uri: String
    public let status: PlayerStatusSnapshot
    public let last_modified_client: String?
    public let last_modified_at: String?
    public let up_next: [QueueEntrySnapshot]
    public let up_next_count: Int
    public let up_next_duration_s: Int

    public init(
        uri: String = MCPResourceCatalog.nowPlayingURI,
        status: PlayerStatusSnapshot,
        last_modified_client: String?,
        last_modified_at: String?,
        up_next: [QueueEntrySnapshot],
        up_next_count: Int,
        up_next_duration_s: Int
    ) {
        self.uri = uri
        self.status = status
        self.last_modified_client = last_modified_client
        self.last_modified_at = last_modified_at
        self.up_next = up_next
        self.up_next_count = up_next_count
        self.up_next_duration_s = up_next_duration_s
    }

    /// Semantic state digest excluding continuously ticking `elapsed_s` and `sleep_timer_remaining_s` seconds,
    /// so `resources/subscribe` notifies clients on genuine track/state/mode/queue changes rather than every clock tick.
    public var semanticFingerprint: String {
        let upNextIDs: String = up_next.map { "\($0.entry_id):\($0.song_id)" }.joined(separator: ",")
        let setTitlePart: String = status.set_title ?? ""
        let trackIDPart: String = status.current_track?.id ?? ""
        let queuePosPart: String = status.queue_position.map { "\($0)" } ?? ""
        let queueCountPart: String = status.queue_count.map { "\($0)" } ?? ""
        let shufflePart: String = status.shuffle ? "1" : "0"
        let timerPart: String = (status.sleep_timer_remaining_s != nil) ? "1" : "0"
        let clientPart: String = last_modified_client ?? ""
        let modTimePart: String = last_modified_at ?? ""
        let upNextCountPart: String = "\(up_next_count)"

        var out = status.state
        out += "|" + status.authorization_status
        out += "|" + setTitlePart
        out += "|" + trackIDPart
        out += "|" + queuePosPart
        out += "|" + queueCountPart
        out += "|" + shufflePart
        out += "|" + status.repeat_mode
        out += "|" + timerPart
        out += "|" + clientPart
        out += "|" + modTimePart
        out += "|" + upNextCountPart
        out += "|" + upNextIDs
        return out
    }
}

public struct ArtistDetailsResponse: Codable, Hashable, Sendable {
    public let artist: TrackSummary
    public let top_songs: [TrackSummary]?
    public let latest_release: TrackSummary?
    public let albums: [TrackSummary]?
    public let similar_artists: [TrackSummary]?
    public let station: TrackSummary?

    public init(
        artist: TrackSummary,
        top_songs: [TrackSummary]? = nil,
        latest_release: TrackSummary? = nil,
        albums: [TrackSummary]? = nil,
        similar_artists: [TrackSummary]? = nil,
        station: TrackSummary? = nil
    ) {
        self.artist = artist
        self.top_songs = top_songs
        self.latest_release = latest_release
        self.albums = albums
        self.similar_artists = similar_artists
        self.station = station
    }
}

public struct AlbumTracksResponse: Codable, Hashable, Sendable {
    public let album: TrackSummary
    public let track_count: Int
    public let tracks: [TrackSummary]

    public init(album: TrackSummary, track_count: Int, tracks: [TrackSummary]) {
        self.album = album
        self.track_count = track_count
        self.tracks = tracks
    }
}

public struct ChartSectionResult: Codable, Hashable, Sendable {
    public let kind: String
    public let type: String
    public let title: String
    public let items: [TrackSummary]

    public init(kind: String, type: String, title: String, items: [TrackSummary]) {
        self.kind = kind
        self.type = type
        self.title = title
        self.items = items
    }
}

public struct TopChartsResponse: Codable, Hashable, Sendable {
    public let charts: [ChartSectionResult]

    public init(charts: [ChartSectionResult]) {
        self.charts = charts
    }
}

public struct PlaylistTracksResponse: Codable, Hashable, Sendable {
    public let playlist: TrackSummary
    public let track_count: Int
    public let tracks: [TrackSummary]

    public init(playlist: TrackSummary, track_count: Int, tracks: [TrackSummary]) {
        self.playlist = playlist
        self.track_count = track_count
        self.tracks = tracks
    }
}

public struct CollectionPlayResponse: Codable, Hashable, Sendable {
    public let status: PlayerStatusSnapshot
    public let collection: TrackSummary
    public let enqueued_count: Int

    public init(status: PlayerStatusSnapshot, collection: TrackSummary, enqueued_count: Int) {
        self.status = status
        self.collection = collection
        self.enqueued_count = enqueued_count
    }
}

public struct QueueGetResponse: Codable, Hashable, Sendable {
    public let set_title: String?
    public let state: String
    public let now_playing: QueueEntrySnapshot?
    public let up_next: [QueueEntrySnapshot]
    public let up_next_count: Int
    public let up_next_duration_s: Int
    public let history: [QueueEntrySnapshot]?
    public let total_count: Int
    public let total_duration_s: Int

    public init(
        set_title: String?,
        state: String,
        now_playing: QueueEntrySnapshot?,
        up_next: [QueueEntrySnapshot],
        up_next_count: Int,
        up_next_duration_s: Int,
        history: [QueueEntrySnapshot]?,
        total_count: Int,
        total_duration_s: Int
    ) {
        self.set_title = set_title
        self.state = state
        self.now_playing = now_playing
        self.up_next = up_next
        self.up_next_count = up_next_count
        self.up_next_duration_s = up_next_duration_s
        self.history = history
        self.total_count = total_count
        self.total_duration_s = total_duration_s
    }
}

public struct QueueEditResponse: Codable, Hashable, Sendable {
    public let action: String
    public let affected_count: Int
    public let queue: QueueGetResponse

    public init(action: String, affected_count: Int, queue: QueueGetResponse) {
        self.action = action
        self.affected_count = affected_count
        self.queue = queue
    }
}

public enum SleepTimerCommand: Hashable, Sendable {
    case minutes(Int)
    case endOfTrack
    case cancel
}

// MARK: - M3 Library & History Models (T1 & T2)

public struct LibraryPlaylistSummary: Codable, Hashable, Sendable {
    public let id: String
    public let kind: String
    public let title: String
    public let description: String
    public let can_edit: Bool
    public let playable: Bool

    public init(
        id: String,
        kind: String = "playlist",
        title: String,
        description: String = "",
        can_edit: Bool = true,
        playable: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.description = description
        self.can_edit = can_edit
        self.playable = playable
    }
}

public struct HistoryRecentResponse: Codable, Hashable, Sendable {
    public let count: Int
    public let items: [TrackSummary]

    public init(count: Int, items: [TrackSummary]) {
        self.count = count
        self.items = items
    }
}

public struct HistoryTopResponse: Codable, Hashable, Sendable {
    public let top_songs: [TrackSummary]
    public let top_artists: [TrackSummary]
    public let queried_artist: String?
    public let artist_in_library: Bool?
    public let matched_library_artist: TrackSummary?

    public init(
        top_songs: [TrackSummary],
        top_artists: [TrackSummary],
        queried_artist: String? = nil,
        artist_in_library: Bool? = nil,
        matched_library_artist: TrackSummary? = nil
    ) {
        self.top_songs = top_songs
        self.top_artists = top_artists
        self.queried_artist = queried_artist
        self.artist_in_library = artist_in_library
        self.matched_library_artist = matched_library_artist
    }
}

public struct LibrarySearchResponse: Codable, Hashable, Sendable {
    public let query: String
    public let count: Int
    public let items: [TrackSummary]

    public init(query: String, count: Int, items: [TrackSummary]) {
        self.query = query
        self.count = count
        self.items = items
    }
}

public struct LibraryPlaylistsResponse: Codable, Hashable, Sendable {
    public let count: Int
    public let playlists: [LibraryPlaylistSummary]

    public init(count: Int, playlists: [LibraryPlaylistSummary]) {
        self.count = count
        self.playlists = playlists
    }
}

public struct PlaylistWriteResponse: Codable, Hashable, Sendable {
    public let playlist_id: String
    public let name: String
    public let description: String?
    public let added_track_count: Int

    public init(
        playlist_id: String,
        name: String,
        description: String? = nil,
        added_track_count: Int
    ) {
        self.playlist_id = playlist_id
        self.name = name
        self.description = description
        self.added_track_count = added_track_count
    }
}

public struct LibraryAddResponse: Codable, Hashable, Sendable {
    public let added_count: Int
    public let item_ids: [String]

    public init(added_count: Int, item_ids: [String]) {
        self.added_count = added_count
        self.item_ids = item_ids
    }
}

public struct SongRateResponse: Codable, Hashable, Sendable {
    public let song_id: String
    public let rating: String

    public init(song_id: String, rating: String) {
        self.song_id = song_id
        self.rating = rating
    }
}
