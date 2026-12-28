import Foundation
import MCP

public enum AgentDJErrorCode: String, Codable, Sendable {
    case notAuthorized = "NOT_AUTHORIZED"
    case noSubscription = "NO_SUBSCRIPTION"
    case sharingOff = "SHARING_OFF"
    case changesOff = "CHANGES_OFF"
    case consentPending = "CONSENT_PENDING"
    case notFound = "NOT_FOUND"
    case notInRegion = "NOT_IN_REGION"
    case appUnavailable = "APP_UNAVAILABLE"
    case upstreamError = "UPSTREAM_ERROR"
    case invalidArguments = "INVALID_ARGUMENTS"
}

public struct AgentDJToolError: Error, Codable, Equatable, Sendable {
    public static let invalidHomePodVolume = Self(
        code: .invalidArguments,
        message: "Invalid HomePod volume.",
        hint: "Use one integer volume (0–100) or a nonzero delta (−100 to 100) with homepod_volume. Playback accepts volume only."
    )

    public static let unconfirmedHomePodVolume = Self(
        code: .upstreamError,
        message: "HomePod volume may have changed. No playback command was sent.",
        hint: "Query homepod_volume without volume or delta. Do not automatically retry or switch to Mac playback."
    )

    public static let unconfirmedHomePod = Self(
        code: .upstreamError,
        message: "HomePod playback change could not be confirmed.",
        hint: "The command may already have taken effect. Check the speaker before retrying. Never fall back to Mac playback."
    )

    public let code: AgentDJErrorCode
    public let message: String
    public let hint: String

    public init(code: AgentDJErrorCode, message: String, hint: String) {
        self.code = code
        self.message = message
        self.hint = hint
    }

    public func toCallToolResult() -> CallTool.Result {
        let payload: Value = .object([
            "error": .string(code.rawValue),
            "message": .string(message),
            "hint": .string(hint)
        ])
        let text = "[\(code.rawValue)] \(message) Next: \(hint)"
        return CallTool.Result(
            content: [.text(text: text, annotations: nil, _meta: nil)],
            structuredContent: Optional.some(payload),
            isError: true
        )
    }
}

public enum PermissionTier: String, Codable, CaseIterable, Sendable {
    case t0 = "T0"
    case t1 = "T1"
    case t2 = "T2"
}

public enum ClientDisplayName {
    public static func format(_ rawName: String?) -> String? {
        guard let trimmed = rawName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        let lower = trimmed.lowercased()
        if lower.contains("codex") {
            return "Codex"
        }
        if lower.contains("antigravity") || lower == "agy" || lower.hasPrefix("agy-") {
            return "Antigravity"
        }
        return trimmed
    }
}

public enum CatalogItemKind: String, Codable, CaseIterable, Sendable {
    case song
    case album
    case artist
    case playlist
    case station

    public static func parse(_ raw: String) -> CatalogItemKind? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "song", "songs":
            return .song
        case "album", "albums":
            return .album
        case "artist", "artists":
            return .artist
        case "playlist", "playlists":
            return .playlist
        case "station", "stations":
            return .station
        default:
            return nil
        }
    }
}

public enum QueuePosition: String, Codable, CaseIterable, Sendable {
    case now
    case next
    case end
}

public enum PlaybackAction: String, Codable, CaseIterable, Sendable {
    case play
    case pause
    case next
    case previous
    case stop
}

public enum ToolCatalog {
    public static let serverName = "agentdj"
    public static let serverVersion = "1.1.1"
    public static let maxSearchQueries = 10
    public static let defaultSearchLimitPerType = 5
    public static let maxSearchLimitPerType = 25
    public static let maxQueuePlaySongs = 50
    public static let maxSetTitleLength = 40

    public static let catalogSearch = Tool(
        name: "catalog_search",
        title: "Catalog Search",
        description:
            "Search the Apple Music catalog in the user's region. Pass several queries at once (for example a list of artists or song titles, 1 to 10 queries) to save calls. Returns concise item metadata and ids for queue_play. Works without a subscription.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "queries": .object([
                    "type": .string("array"),
                    "description": .string("1 to 10 search queries to run in one call (artists, song titles, moods, albums, or stations)."),
                    "items": .object(["type": .string("string")]),
                    "minItems": .int(1),
                    "maxItems": .int(maxSearchQueries)
                ]),
                "types": .object([
                    "type": .string("array"),
                    "description": .string("Catalog item kinds to search. Defaults to [\"song\"]."),
                    "items": .object([
                        "type": .string("string"),
                        "enum": .array(CatalogItemKind.allCases.map { .string($0.rawValue) })
                    ])
                ]),
                "limit_per_type": .object([
                    "type": .string("integer"),
                    "description": .string("Maximum items returned per type for each query (default 5, max 25)."),
                    "minimum": .int(1),
                    "maximum": .int(maxSearchLimitPerType),
                    "default": .int(defaultSearchLimitPerType)
                ])
            ]),
            "required": .array([.string("queries")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Catalog Search",
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: true
        )
    )

    public static let queuePlay = Tool(
        name: "queue_play",
        title: "Queue Play",
        description:
            "Play or enqueue Apple Music catalog songs by id on this Mac: start playing immediately ('now'), insert right after the current song ('next'), or append to the end of the queue ('end'). Optionally attach a short set_title (up to 40 characters) shown in the menu bar panel. Requires Apple Music authorization and an active subscription. Call catalog_search first to get song_ids, and player_status afterward to inspect playback.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "song_ids": .object([
                    "type": .string("array"),
                    "description": .string("1 to 50 Apple Music catalog song IDs from catalog_search."),
                    "items": .object(["type": .string("string")]),
                    "minItems": .int(1),
                    "maxItems": .int(maxQueuePlaySongs)
                ]),
                "position": .object([
                    "type": .string("string"),
                    "description": .string("Where to place the songs: 'now' replaces the queue and starts playback immediately, 'next' inserts after the current track, 'end' appends to the tail. Defaults to 'now'."),
                    "enum": .array(QueuePosition.allCases.map { .string($0.rawValue) }),
                    "default": .string(QueuePosition.now.rawValue)
                ]),
                "set_title": .object([
                    "type": .string("string"),
                    "description": .string("Optional short title for this set of songs (up to 40 characters), displayed in the AgentDJ menu bar panel."),
                    "maxLength": .int(maxSetTitleLength)
                ])
            ]),
            "required": .array([.string("song_ids")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Queue Play",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: false,
            openWorldHint: false
        )
    )

    public static let playerStatus = Tool(
        name: "player_status",
        title: "Player Status",
        description:
            "Read the current Apple Music playback state, active track, elapsed progress, queue position, shuffle/repeat modes, sleep timer, and active set title on this Mac. Works without modifying playback or requiring library sharing. Call player_control or queue_play next to adjust playback.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([:]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Player Status",
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false
        )
    )

    public static let playerControl = Tool(
        name: "player_control",
        title: "Player Control",
        description:
            "Control Apple Music playback on this Mac: play, pause, skip to the next or previous track, or stop playback. Requires Apple Music authorization and an active subscription for catalog playback. Call player_status afterward to inspect the updated state.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "action": .object([
                    "type": .string("string"),
                    "description": .string("Playback action to perform: play, pause, next, previous, or stop."),
                    "enum": .array(PlaybackAction.allCases.map { .string($0.rawValue) })
                ])
            ]),
            "required": .array([.string("action")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Player Control",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: false,
            openWorldHint: false
        )
    )

    public static let focusSession = Tool(
        name: "focus_session",
        title: "Start Focus Session",
        description: "Start a timed focus or mood session in one call: searches the Apple Music catalog, queues enough playable songs to cover duration_minutes, names the set, starts playback, and arms the sleep timer to pause automatically when time is up.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "duration_minutes": .object([
                    "type": .string("integer"),
                    "minimum": .int(1),
                    "maximum": .int(240),
                    "description": .string("Target session length in minutes (1–240). Automatically sets the sleep timer.")
                ]),
                "mood": .object([
                    "type": .string("string"),
                    "description": .string("Primary mood, genre, or style description (e.g. 'instrumental ambient coding' or '器乐 专注'). Provide mood, queries, or both.")
                ]),
                "queries": .object([
                    "type": .string("array"),
                    "minItems": .int(1),
                    "maxItems": .int(5),
                    "items": .object(["type": .string("string")]),
                    "description": .string("Optional list of 1–5 specific search terms (artists, genres, moods) to diversify the session.")
                ]),
                "set_title": .object([
                    "type": .string("string"),
                    "maxLength": .int(maxSetTitleLength),
                    "description": .string("Optional short set label shown in the menu bar panel (<= 40 characters).")
                ]),
                "shuffle": .object([
                    "type": .string("boolean"),
                    "description": .string("Whether to shuffle the curated tracks (default false).")
                ])
            ]),
            "required": .array([.string("duration_minutes")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: Tool.Annotations(
            title: "Start Focus Session",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: false,
            openWorldHint: false
        )
    )

    private static let speakerArgument: Value = .object([
        "type": .string("string"),
        "minLength": .int(1),
        "description": .string("Exact local HomePod name requested by the user. Supply either speaker or use_default=true.")
    ])

    private static let defaultSpeakerArgument: Value = .object([
        "type": .string("boolean"),
        "enum": .array([.bool(true)]),
        "description": .string("Use true only if the user explicitly requests HomePod without naming a room. Never infer this from a general music request.")
    ])

    // With oneOf, omitting both or sending both fails validation.
    private static let homePodTarget: Value = .array([
        .object(["required": .array([.string("speaker")])]),
        .object(["required": .array([.string("use_default")])])
    ])

    private static let homePodVolumeArgument: Value = .object([
        "type": .string("integer"), "minimum": .int(0), "maximum": .int(100),
        "description": .string("Absolute volume in percent. Only supply when explicitly requested. Omit to preserve the current level.")
    ])

    public static let homePodVolume = Tool(
        name: "homepod_volume",
        title: "HomePod Volume",
        description: "Only for explicit HomePod requests. Read a single speaker's current volume with just its target. To change it, supply either volume (absolute percent) or delta (signed percentage points, clamped to 0–100). Returns the measured volume. Never auto-retry. Does not change the queue, mute switch or Mac volume. For playback at a requested volume use homepod_play directly.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "speaker": speakerArgument, "use_default": defaultSpeakerArgument,
                "volume": homePodVolumeArgument,
                "delta": .object([
                    "type": .string("integer"), "minimum": .int(-100), "maximum": .int(100),
                    "not": .object(["const": .int(0)]),
                    "description": .string("Signed change in percentage points, e.g. -5 to lower 50% to 45%.")
                ])
            ]),
            "oneOf": homePodTarget,
            "not": .object(["required": .array([.string("volume"), .string("delta")])]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(title: "HomePod Volume", readOnlyHint: false, destructiveHint: false,
                           idempotentHint: false, openWorldHint: true)
    )

    public static let homePodPlay = Tool(
        name: "homepod_play",
        title: "Play on HomePod",
        description: "Only for explicit HomePod requests. Send 1–50 playable Apple Music catalog song IDs in order to a single HomePod. If requested, pass volume here to set and verify it before playback. Replaces its temporary queue. AutoPlay may add songs afterwards. Does not save a playlist or change Mac playback. For queue_confirmed report the returned message: the speaker reports playing but progress is unverified. Never automatically retry or fall back to queue_play.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "speaker": speakerArgument,
                "use_default": defaultSpeakerArgument,
                "volume": homePodVolumeArgument,
                "song_ids": .object([
                    "type": .string("array"), "items": .object(["type": .string("string")]),
                    "minItems": .int(1), "maxItems": .int(maxQueuePlaySongs),
                    "description": .string("Ordered catalog IDs from catalog_search.")
                ]),
                "replace_playing": .object([
                    "type": .string("boolean"), "default": .bool(false),
                    "description": .string("Only enable if the user wants to interrupt audio already playing on this speaker.")
                ])
            ]),
            "required": .array([.string("song_ids")]),
            "oneOf": homePodTarget,
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(title: "Play on HomePod", readOnlyHint: false, destructiveHint: false,
                           idempotentHint: false, openWorldHint: true)
    )

    public static let homePodPause = Tool(
        name: "homepod_pause",
        title: "Pause HomePod",
        description: "Only for explicit HomePod requests. Pause the selected HomePod's own Apple Music player and verify the result. Use speaker or use_default=true. Does not control Mac audio.",
        inputSchema: .object([
            "type": .string("object"), "properties": .object(["speaker": speakerArgument, "use_default": defaultSpeakerArgument]),
            "oneOf": homePodTarget,
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(title: "Pause HomePod", readOnlyHint: false, destructiveHint: false,
                           idempotentHint: true, openWorldHint: true)
    )

    public static let allTools: [Tool] = [
        catalogSearch,
        artistDetails,
        albumTracks,
        topCharts,
        playlistTracks,
        queuePlay,
        homePodPlay,
        homePodPause,
        homePodVolume,
        collectionPlay,
        focusSession,
        playerStatus,
        queueGet,
        queueEdit,
        playerControl,
        playerSeek,
        sleepTimer,
        playerModes,
        setTitleTool,
        historyRecent,
        historyTop,
        librarySearch,
        libraryPlaylists,
        playlistCreate,
        playlistAppend,
        libraryAdd,
        songRate
    ]

    public static let permissionTiers: [String: PermissionTier] = [
        catalogSearch.name: .t0,
        artistDetails.name: .t0,
        albumTracks.name: .t0,
        topCharts.name: .t0,
        playlistTracks.name: .t0,
        queuePlay.name: .t0,
        homePodPlay.name: .t0,
        homePodPause.name: .t0,
        homePodVolume.name: .t0,
        collectionPlay.name: .t0,
        focusSession.name: .t0,
        playerStatus.name: .t0,
        queueGet.name: .t0,
        queueEdit.name: .t0,
        playerControl.name: .t0,
        playerSeek.name: .t0,
        sleepTimer.name: .t0,
        playerModes.name: .t0,
        setTitleTool.name: .t0,
        historyRecent.name: .t1,
        historyTop.name: .t1,
        librarySearch.name: .t1,
        libraryPlaylists.name: .t1,
        playlistCreate.name: .t2,
        playlistAppend.name: .t2,
        libraryAdd.name: .t2,
        songRate.name: .t2
    ]
}
