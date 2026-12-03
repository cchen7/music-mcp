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
