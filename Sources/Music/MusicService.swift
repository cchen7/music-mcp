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

public struct PlayerStatusSnapshot: Codable, Hashable, Sendable {
    public let state: String
    public let authorization_status: String
    public let set_title: String?
    public let current_track: TrackSummary?
    public let elapsed_s: Double
    public let shuffle: Bool
    public let repeat_mode: String
    public let sleep_timer_remaining_s: Int?

    public init(
        state: String,
        authorization_status: String,
        set_title: String?,
        current_track: TrackSummary?,
        elapsed_s: Double,
        shuffle: Bool,
        repeat_mode: String,
        sleep_timer_remaining_s: Int?
    ) {
        self.state = state
        self.authorization_status = authorization_status
        self.set_title = set_title
        self.current_track = current_track
        self.elapsed_s = elapsed_s
        self.shuffle = shuffle
        self.repeat_mode = repeat_mode
        self.sleep_timer_remaining_s = sleep_timer_remaining_s
    }
}

public protocol MusicService: Sendable {
    func playerStatus() async throws -> PlayerStatusSnapshot
    func playerControl(action: PlaybackAction) async throws -> PlayerStatusSnapshot
}

public struct UnconfiguredMusicService: MusicService {
    public init() {}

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
}

#if DEBUG
public actor FakeMusicService: MusicService {
    private let tracks: [TrackSummary]
    private var currentIndex: Int = 0
    private var playbackState: String = "paused"
    private var elapsed: Double = 0
    private var setTitle: String? = "深夜专注爵士"

    public init(tracks: [TrackSummary]? = nil) {
        self.tracks = tracks ?? [
            TrackSummary(
                id: "fake-song-001",
                title: "Blue in Green",
                artist: "Miles Davis",
                album: "Kind of Blue",
                duration_s: 337,
                url: "https://music.apple.com/cn/album/blue-in-green/268443092?i=268443134"
            ),
            TrackSummary(
                id: "fake-song-002",
                title: "Waltz for Debby",
                artist: "Bill Evans Trio",
                album: "Waltz for Debby",
                duration_s: 419,
                url: "https://music.apple.com/cn/album/waltz-for-debby/1440763826"
            )
        ]
    }

    public func playerStatus() async throws -> PlayerStatusSnapshot {
        snapshot()
    }

    public func playerControl(action: PlaybackAction) async throws -> PlayerStatusSnapshot {
        switch action {
        case .play:
            playbackState = "playing"
        case .pause:
            playbackState = "paused"
        case .stop:
            playbackState = "stopped"
            elapsed = 0
        case .next:
            if !tracks.isEmpty {
                currentIndex = (currentIndex + 1) % tracks.count
                elapsed = 0
            }
        case .previous:
            if !tracks.isEmpty {
                currentIndex = (currentIndex - 1 + tracks.count) % tracks.count
                elapsed = 0
            }
        }
        return snapshot()
    }

    private func snapshot() -> PlayerStatusSnapshot {
        let activeTrack = playbackState == "stopped" || tracks.isEmpty ? nil : tracks[currentIndex]
        return PlayerStatusSnapshot(
            state: playbackState,
            authorization_status: "authorized",
            set_title: setTitle,
            current_track: activeTrack,
            elapsed_s: elapsed,
            shuffle: false,
            repeat_mode: "off",
            sleep_timer_remaining_s: nil
        )
    }
}
#endif
