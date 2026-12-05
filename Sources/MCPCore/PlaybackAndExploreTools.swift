import Foundation
import MCP

public enum ArtistIncludeSection: String, Codable, CaseIterable, Sendable {
    case topSongs = "top_songs"
    case latestRelease = "latest_release"
    case albums
    case similarArtists = "similar_artists"
    case station
}

public enum ChartKindOption: String, Codable, CaseIterable, Sendable {
    case mostPlayed = "most_played"
    case cityTop = "city_top"
    case dailyGlobalTop = "daily_global_top"
}

public enum ChartItemTypeOption: String, Codable, CaseIterable, Sendable {
    case song
    case album
    case playlist

    public static func parse(_ raw: String) -> ChartItemTypeOption? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "song", "songs": return .song
        case "album", "albums": return .album
        case "playlist", "playlists": return .playlist
        default: return nil
        }
    }
}

public enum CollectionPlayKind: String, Codable, CaseIterable, Sendable {
    case album
    case playlist
    case station
}

public enum QueueEditAction: String, Codable, CaseIterable, Sendable {
    case jump
    case remove
    case move
    case clear
}

public enum RepeatModeOption: String, Codable, CaseIterable, Sendable {
    case off
    case one
    case all
}

extension ToolCatalog {
    public static let artistDetails = Tool(
        name: "artist_details",
        title: "Artist Details",
        description:
            "Fetch an Apple Music catalog artist's top songs, latest release, albums, similar artists, and personal radio station by artist_id or artist_name. Works without a subscription. Use returned song ids with queue_play, or album/station ids with collection_play.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "artist_id": .object([
                    "type": .string("string"),
                    "description": .string("Apple Music catalog artist ID from catalog_search. Provide artist_id or artist_name.")
                ]),
                "artist_name": .object([
                    "type": .string("string"),
                    "description": .string("Artist name to resolve when artist_id is not known.")
                ]),
                "include": .object([
                    "type": .string("array"),
                    "description": .string("Sections to load. Defaults to all: top_songs, latest_release, albums, similar_artists, station."),
                    "items": .object([
                        "type": .string("string"),
                        "enum": .array(ArtistIncludeSection.allCases.map { .string($0.rawValue) })
                    ])
                ]),
                "limit_per_section": .object([
                    "type": .string("integer"),
                    "description": .string("Maximum items returned per section (default 5, max 25)."),
                    "minimum": .int(1),
                    "maximum": .int(maxSearchLimitPerType),
                    "default": .int(defaultSearchLimitPerType)
                ])
            ]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Artist Details",
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: true
        )
    )

    public static let albumTracks = Tool(
        name: "album_tracks",
        title: "Album Tracks",
        description:
            "List the tracks of an Apple Music catalog album by album_id. Works without a subscription. Pass returned song ids to queue_play, or play the whole album directly with collection_play.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "album_id": .object([
                    "type": .string("string"),
                    "description": .string("Apple Music catalog album ID from catalog_search or artist_details.")
                ])
            ]),
            "required": .array([.string("album_id")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Album Tracks",
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: true
        )
    )

    public static let topCharts = Tool(
        name: "top_charts",
        title: "Top Charts",
        description:
            "Get Apple Music top charts in the user's region across songs, albums, or playlists (most_played, city_top, daily_global_top), optionally filtered by genre_id. Works without a subscription. Pass returned song ids to queue_play or album/playlist ids to collection_play.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "kinds": .object([
                    "type": .string("array"),
                    "description": .string("Chart kinds to fetch. Defaults to [\"most_played\"]."),
                    "items": .object([
                        "type": .string("string"),
                        "enum": .array(ChartKindOption.allCases.map { .string($0.rawValue) })
                    ])
                ]),
                "types": .object([
                    "type": .string("array"),
                    "description": .string("Catalog item types to include in charts: song, album, playlist. Defaults to [\"song\"]."),
                    "items": .object([
                        "type": .string("string"),
                        "enum": .array(ChartItemTypeOption.allCases.map { .string($0.rawValue) })
                    ])
                ]),
                "genre_id": .object([
                    "type": .string("string"),
                    "description": .string("Optional Apple Music catalog genre ID (for example '11' for Jazz).")
                ]),
                "limit": .object([
                    "type": .string("integer"),
                    "description": .string("Maximum items per chart (default 10, max 25)."),
                    "minimum": .int(1),
                    "maximum": .int(maxSearchLimitPerType),
                    "default": .int(10)
                ])
            ]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Top Charts",
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: true
        )
    )

    public static let playlistTracks = Tool(
        name: "playlist_tracks",
        title: "Playlist Tracks",
        description:
            "List tracks in an Apple Music playlist by playlist_id. Editorial/catalog playlists ('pl.*') work immediately in T0 without library sharing; personal library playlists ('p.*') require the user to enable library sharing (T1). Works without a subscription for catalog playlists.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "playlist_id": .object([
                    "type": .string("string"),
                    "description": .string("Playlist ID ('pl.*' for catalog playlists or 'p.*' for user library playlists).")
                ]),
                "limit": .object([
                    "type": .string("integer"),
                    "description": .string("Maximum tracks to return (default 25, max 100)."),
                    "minimum": .int(1),
                    "maximum": .int(100),
                    "default": .int(25)
                ])
            ]),
            "required": .array([.string("playlist_id")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Playlist Tracks",
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: true
        )
    )

    public static let collectionPlay = Tool(
        name: "collection_play",
        title: "Collection Play",
        description:
            "Play an entire Apple Music album, playlist ('pl.*' catalog or 'p.*' personal library with T1 sharing), or radio station ('ra.*') by id and kind ('album', 'playlist', or 'station'). Optionally toggle shuffle and attach a set_title (up to 40 characters). Requires Apple Music authorization and an active subscription.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "id": .object([
                    "type": .string("string"),
                    "description": .string("ID of the album (catalog ID or 'l.*' library ID), playlist ('pl.*' or 'p.*'), or station ('ra.*').")
                ]),
                "kind": .object([
                    "type": .string("string"),
                    "description": .string("Collection type: album, playlist, or station."),
                    "enum": .array(CollectionPlayKind.allCases.map { .string($0.rawValue) })
                ]),
                "shuffle": .object([
                    "type": .string("boolean"),
                    "description": .string("Optional shuffle toggle applied before starting playback.")
                ]),
                "set_title": .object([
                    "type": .string("string"),
                    "description": .string("Optional short title for this set (up to 40 characters) shown in the menu bar panel."),
                    "maxLength": .int(maxSetTitleLength)
                ])
            ]),
            "required": .array([.string("id"), .string("kind")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Collection Play",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: false,
            openWorldHint: false
        )
    )

    public static let queueGet = Tool(
        name: "queue_get",
        title: "Get Queue",
        description:
            "Inspect the active AgentDJ playback queue: currently playing song, upcoming tracks (up_next), optional played history, and total durations. Returns entry_id values that can be passed to queue_edit.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "include_history": .object([
                    "type": .string("boolean"),
                    "description": .string("Include already-played tracks from the current set (default false)."),
                    "default": .bool(false)
                ]),
                "limit": .object([
                    "type": .string("integer"),
                    "description": .string("Maximum upcoming (and history) entries to return (default 25, max 100)."),
                    "minimum": .int(1),
                    "maximum": .int(100),
                    "default": .int(25)
                ])
            ]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Get Queue",
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false
        )
    )

    public static let queueEdit = Tool(
        name: "queue_edit",
        title: "Edit Queue",
        description:
            "Modify the transient AgentDJ playback queue without touching the user's Apple Music library: 'jump' to a queued entry, 'remove' entries from up_next, 'move' entries within up_next to 0-based to_index (0 = play next), or 'clear' the queue and stop playback. Call queue_get first to inspect entry_ids.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "action": .object([
                    "type": .string("string"),
                    "description": .string("Queue operation: jump, remove, move, or clear."),
                    "enum": .array(QueueEditAction.allCases.map { .string($0.rawValue) })
                ]),
                "entry_ids": .object([
                    "type": .string("array"),
                    "description": .string("Target queue entry_ids (from queue_get) or song_ids. Required for jump, remove, and move."),
                    "items": .object(["type": .string("string")])
                ]),
                "to_index": .object([
                    "type": .string("integer"),
                    "description": .string("0-based destination index in up_next when action is 'move' (0 places items right after the current song)."),
                    "minimum": .int(0)
                ])
            ]),
            "required": .array([.string("action")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Edit Queue",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: false,
            openWorldHint: false
        )
    )

    public static let playerSeek = Tool(
        name: "player_seek",
        title: "Player Seek",
        description:
            "Seek to a specific position (in seconds) within the currently playing or paused track.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "seconds": .object([
                    "type": .string("number"),
                    "description": .string("Target playback position in seconds (>= 0)."),
                    "minimum": .int(0)
                ])
            ]),
            "required": .array([.string("seconds")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Player Seek",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false
        )
    )

    public static let sleepTimer = Tool(
        name: "sleep_timer",
        title: "Sleep Timer",
        description:
            "Schedule playback to pause automatically after N minutes (1 to 480), at the end of the current track (end_of_track=true), or cancel an active sleep timer (cancel=true). Setting a new timer replaces any existing timer.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "minutes": .object([
                    "type": .string("integer"),
                    "description": .string("Pause playback after this many minutes (1 to 480)."),
                    "minimum": .int(1),
                    "maximum": .int(480)
                ]),
                "end_of_track": .object([
                    "type": .string("boolean"),
                    "description": .string("When true, pause automatically when the current song finishes.")
                ]),
                "cancel": .object([
                    "type": .string("boolean"),
                    "description": .string("When true, cancel any active sleep timer.")
                ])
            ]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Sleep Timer",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false
        )
    )

    public static let playerModes = Tool(
        name: "player_modes",
        title: "Player Modes",
        description:
            "Configure playback shuffle (true/false) and/or repeat mode ('off', 'one', 'all') on the active AgentDJ player.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "shuffle": .object([
                    "type": .string("boolean"),
                    "description": .string("Enable or disable song shuffle.")
                ]),
                "repeat": .object([
                    "type": .string("string"),
                    "description": .string("Repeat mode: off, one, or all."),
                    "enum": .array(RepeatModeOption.allCases.map { .string($0.rawValue) })
                ])
            ]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Player Modes",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false
        )
    )

    public static let setTitleTool = Tool(
        name: "set_title",
        title: "Set Title",
        description:
            "Name or rename the current set of songs shown in the AgentDJ menu bar panel (up to 40 characters; pass an empty string to clear).",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "title": .object([
                    "type": .string("string"),
                    "description": .string("Short display name for the active set (up to 40 characters)."),
                    "maxLength": .int(maxSetTitleLength)
                ])
            ]),
            "required": .array([.string("title")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Set Title",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false
        )
    )
}
