import Foundation
import MCP

public enum LibrarySearchItemKind: String, Codable, CaseIterable, Sendable {
    case song
    case album
    case artist
    case playlist

    public static func parse(_ raw: String) -> LibrarySearchItemKind? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "song", "songs": return .song
        case "album", "albums": return .album
        case "artist", "artists": return .artist
        case "playlist", "playlists": return .playlist
        default: return nil
        }
    }
}

public enum LibraryAddItemKind: String, Codable, CaseIterable, Sendable {
    case song
    case album
    case playlist
}

public enum SongRatingValue: String, Codable, CaseIterable, Sendable {
    case love
    case dislike

    public var apiNumericValue: Int {
        switch self {
        case .love: return 1
        case .dislike: return -1
        }
    }
}

extension ToolCatalog {
    public static let maxPlaylistSongsPerCall = 100
    public static let maxPlaylistNameLength = 100
    public static let maxPlaylistDescriptionLength = 300

    // MARK: - T1 Library & Listening History Read-Only Tools (#16 - #19)

    public static let historyRecent = Tool(
        name: "history_recent",
        title: "Recent Listening History",
        description:
            "Read the user's recently played songs in Apple Music. Requires the '共享资料库和收听记录' (T1) permission; if off, AgentDJ will prompt the user for consent (up to 60s). Use returned song ids with queue_play.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "limit": .object([
                    "type": .string("integer"),
                    "description": .string("Maximum recently played tracks to return (default 10, max 25)."),
                    "minimum": .int(1),
                    "maximum": .int(maxSearchLimitPerType),
                    "default": .int(10)
                ])
            ]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Recent Listening History",
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false
        )
    )

    public static let historyTop = Tool(
        name: "history_top",
        title: "Top Listening Stats",
        description:
            "Read the user's heavy-rotation / most-played songs and artists, and optionally check whether a specific artist_name is in the user's Apple Music library. Requires the '共享资料库和收听记录' (T1) permission.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "limit": .object([
                    "type": .string("integer"),
                    "description": .string("Maximum items to return per section (default 10, max 25)."),
                    "minimum": .int(1),
                    "maximum": .int(maxSearchLimitPerType),
                    "default": .int(10)
                ]),
                "artist_name": .object([
                    "type": .string("string"),
                    "description": .string("Optional artist name to check for presence in the user's personal library.")
                ])
            ]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Top Listening Stats",
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false
        )
    )

    public static let librarySearch = Tool(
        name: "library_search",
        title: "Search Personal Library",
        description:
            "Search the user's personal Apple Music library across songs, albums, artists, and playlists. Requires the '共享资料库和收听记录' (T1) permission. If T1 is declined, fall back to catalog_search.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "text": .object([
                    "type": .string("string"),
                    "description": .string("Non-empty search query for the user's personal library.")
                ]),
                "types": .object([
                    "type": .string("array"),
                    "description": .string("Library item kinds to search: song, album, artist, playlist. Defaults to [\"song\"]."),
                    "items": .object([
                        "type": .string("string"),
                        "enum": .array(LibrarySearchItemKind.allCases.map { .string($0.rawValue) })
                    ])
                ]),
                "limit": .object([
                    "type": .string("integer"),
                    "description": .string("Maximum items returned per type (default 10, max 25)."),
                    "minimum": .int(1),
                    "maximum": .int(maxSearchLimitPerType),
                    "default": .int(10)
                ])
            ]),
            "required": .array([.string("text")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Search Personal Library",
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false
        )
    )

    public static let libraryPlaylists = Tool(
        name: "library_playlists",
        title: "List Personal Playlists",
        description:
            "List the user's personal Apple Music playlists ('p.*'). Requires the '共享资料库和收听记录' (T1) permission. Pass a returned playlist id to playlist_tracks, collection_play, or playlist_append.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "limit": .object([
                    "type": .string("integer"),
                    "description": .string("Maximum playlists to return (default 25, max 100)."),
                    "minimum": .int(1),
                    "maximum": .int(100),
                    "default": .int(25)
                ])
            ]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "List Personal Playlists",
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false
        )
    )

    // MARK: - T2 Additive Library Modification Tools (#20 - #23, strictly non-destructive)

    public static let playlistCreate = Tool(
        name: "playlist_create",
        title: "Create Playlist",
        description:
            "Create a new playlist in the user's Apple Music library with an optional description and initial song_ids. Requires the '允许修改资料库' (T2) permission; if off, AgentDJ will prompt the user for consent (up to 60s). Strictly additive — AgentDJ never deletes or renames existing playlists.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "name": .object([
                    "type": .string("string"),
                    "description": .string("Name for the new playlist (1 to 100 characters)."),
                    "maxLength": .int(maxPlaylistNameLength)
                ]),
                "description": .object([
                    "type": .string("string"),
                    "description": .string("Optional description for the new playlist (up to 300 characters)."),
                    "maxLength": .int(maxPlaylistDescriptionLength)
                ]),
                "song_ids": .object([
                    "type": .string("array"),
                    "description": .string("Optional list of 1 to 100 song IDs (from catalog_search or library_search) to include initially."),
                    "items": .object(["type": .string("string")]),
                    "maxItems": .int(maxPlaylistSongsPerCall)
                ])
            ]),
            "required": .array([.string("name")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Create Playlist",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: false,
            openWorldHint: false
        )
    )

    public static let playlistAppend = Tool(
        name: "playlist_append",
        title: "Append Songs to Playlist",
        description:
            "Append one or more songs to the end of an existing personal playlist ('p.*') in the user's Apple Music library. Requires the '允许修改资料库' (T2) permission. Strictly additive — existing tracks are never removed or reordered.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "playlist_id": .object([
                    "type": .string("string"),
                    "description": .string("Personal library playlist ID ('p.*') from library_playlists or playlist_create.")
                ]),
                "song_ids": .object([
                    "type": .string("array"),
                    "description": .string("1 to 100 song IDs to append to the end of the playlist."),
                    "items": .object(["type": .string("string")]),
                    "minItems": .int(1),
                    "maxItems": .int(maxPlaylistSongsPerCall)
                ])
            ]),
            "required": .array([.string("playlist_id"), .string("song_ids")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Append Songs to Playlist",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: false,
            openWorldHint: false
        )
    )

    public static let libraryAdd = Tool(
        name: "library_add",
        title: "Add Items to Library",
        description:
            "Save Apple Music catalog songs, albums, or playlists into the user's personal library. Requires the '允许修改资料库' (T2) permission. Strictly additive.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "item_ids": .object([
                    "type": .string("array"),
                    "description": .string("1 to 50 Apple Music catalog IDs to add to the user's library."),
                    "items": .object(["type": .string("string")]),
                    "minItems": .int(1),
                    "maxItems": .int(maxQueuePlaySongs)
                ]),
                "kind": .object([
                    "type": .string("string"),
                    "description": .string("Optional explicit item kind when adding albums ('album'), playlists ('playlist'), or songs ('song'). If omitted, 'pl.*' IDs are added as playlists and numeric IDs as songs."),
                    "enum": .array(LibraryAddItemKind.allCases.map { .string($0.rawValue) })
                ])
            ]),
            "required": .array([.string("item_ids")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Add Items to Library",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false
        )
    )

    public static let songRate = Tool(
        name: "song_rate",
        title: "Rate Song",
        description:
            "Mark a song in Apple Music as 'love' (favorite / suggest more) or 'dislike' (suggest less). Requires the '允许修改资料库' (T2) permission.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "song_id": .object([
                    "type": .string("string"),
                    "description": .string("Apple Music catalog song ID or library song ID ('i.*') to rate.")
                ]),
                "rating": .object([
                    "type": .string("string"),
                    "description": .string("Rating preference: 'love' or 'dislike'."),
                    "enum": .array(SongRatingValue.allCases.map { .string($0.rawValue) })
                ])
            ]),
            "required": .array([.string("song_id"), .string("rating")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Rate Song",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false
        )
    )
}
