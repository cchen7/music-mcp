import Darwin
import Foundation
import MCP
import MCPCore
import Music

public enum MCPCompatNormalizer {
    /// Works around modelcontextprotocol/swift-sdk 0.12.1 typing Client.Capabilities.experimental
    /// as `[String: String]?` instead of MCP's `Record<string, object>` (which rejects Codex CLI 0.172.0).
    public static func normalizeIncomingFrame(_ data: Data) -> Data {
        guard var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (root["method"] as? String) == "initialize",
              var params = root["params"] as? [String: Any],
              var capabilities = params["capabilities"] as? [String: Any],
              let experimental = capabilities["experimental"] as? [String: Any]
        else {
            return data
        }

        var coerced: [String: String] = [:]
        var mutated = false
        for (key, value) in experimental {
            if let str = value as? String {
                coerced[key] = str
            } else if JSONSerialization.isValidJSONObject(value),
                      let json = try? JSONSerialization.data(withJSONObject: value),
                      let jsonStr = String(data: json, encoding: .utf8)
            {
                coerced[key] = jsonStr
                mutated = true
            } else {
                coerced[key] = String(describing: value)
                mutated = true
            }
        }
        guard mutated else { return data }
        capabilities["experimental"] = coerced
        params["capabilities"] = capabilities
        root["params"] = params
        return (try? JSONSerialization.data(withJSONObject: root)) ?? data
    }
}

public actor ClientHandshakeRecorder {
    public private(set) var lastClientInfo: Client.Info?

    public init() {}

    public func record(_ info: Client.Info) {
        self.lastClientInfo = info
    }
}

public enum ToolDispatcher {
    /// Enforce the same routing boundary on both sides of IPC, including during app updates.
    static func routingError(_ params: CallTool.Parameters, residentVersion: String? = nil) -> AgentDJToolError? {
        let args = params.arguments ?? [:]
        var allowed = ["speaker", "use_default"]
        switch params.name {
        case ToolCatalog.homePodPlay.name: allowed += ["song_ids", "replace_playing", "volume"]
        case ToolCatalog.homePodVolume.name: allowed += ["volume", "delta"]
        case ToolCatalog.homePodPause.name: break
        default:
            guard ["speaker", "use_default", "replace_playing", "volume", "delta"].contains(where: { args[$0] != nil })
            else { return nil }
            return AgentDJToolError(code: .invalidArguments, message: "This tool cannot target a HomePod.",
                                    hint: "Only for explicit HomePod requests, use homepod_play, homepod_volume or homepod_pause.")
        }
        if let raw = args["volume"] {
            guard let value = raw.intValue, (0...100).contains(value), args["delta"] == nil else {
                return .invalidHomePodVolume
            }
        }
        if let raw = args["delta"] {
            guard let delta = raw.intValue, (-100...100).contains(delta), delta != 0 else {
                return .invalidHomePodVolume
            }
        }
        let named = args["speaker"]?.stringValue.map(HomePodSelection.isSelectable) == true && args["use_default"] == nil
        let preferred = args["speaker"] == nil && args["use_default"]?.boolValue == true
        guard args.keys.allSatisfy(allowed.contains), named || preferred,
              args["replace_playing"] == nil || args["replace_playing"]?.boolValue != nil else {
            return AgentDJToolError(code: .invalidArguments, message: "Invalid HomePod arguments.",
                                    hint: "Specify an exact speaker name without surrounding whitespace or use_default=true, never both.")
        }
        if let residentVersion, residentVersion != ToolCatalog.serverVersion {
            return AgentDJToolError(code: .appUnavailable,
                                    message: "The AgentDJ menu bar app and MCP bridge have different versions. No command was sent.",
                                    hint: "Quit the menu bar app, open the updated AgentDJ and reconnect your AI client.")
        }
        return nil
    }

    private static func enforcePermissionIfNeeded(
        tier: PermissionTier,
        toolName: String,
        itemCount: Int? = nil,
        service: any MusicService,
        permissionCoordinator: PermissionCoordinator?,
        clientInfo: Client.Info?
    ) async throws {
        guard tier != .t0 else { return }
        // Check base Apple Music TCC authorization first so we never pop S6 before S0/S1 setup.
        guard await service.isAppleMusicAuthorized() else {
            throw AgentDJToolError(
                code: .notAuthorized,
                message: "Apple Music authorization has not been completed yet.",
                hint: "Open AgentDJ in the macOS menu bar and complete '设置 Apple Music'."
            )
        }
        let intent = PermissionCoordinator.sanitizedIntent(toolName: toolName, itemCount: itemCount)
        if let permissionCoordinator {
            try await permissionCoordinator.authorize(
                tier: tier,
                toolName: toolName,
                rawClientName: clientInfo?.name,
                sanitizedIntent: intent
            )
        } else {
            throw PermissionCoordinator.makeTierDisabledError(tier: tier)
        }
    }

    public static func execute(
        params: CallTool.Parameters,
        service: any MusicService,
        permissionCoordinator: PermissionCoordinator? = nil,
        clientInfo: Client.Info? = nil
    ) async -> CallTool.Result {
        do {
            let displayClient = ClientDisplayName.format(clientInfo?.name)
            if let error = routingError(params) { throw error }
            switch params.name {
            case ToolCatalog.catalogSearch.name:
                let parsed = try parseCatalogSearchArguments(params.arguments)
                let response = try await service.catalogSearch(
                    queries: parsed.queries,
                    types: parsed.types,
                    limitPerType: parsed.limitPerType
                )
                return try encodeSuccess(response)

            case ToolCatalog.artistDetails.name:
                let parsed = try M2ToolArgumentParsers.parseArtistDetails(params.arguments)
                if parsed.artistID?.hasPrefix("r.") == true {
                    try await enforcePermissionIfNeeded(
                        tier: .t1,
                        toolName: params.name,
                        service: service,
                        permissionCoordinator: permissionCoordinator,
                        clientInfo: clientInfo
                    )
                }
                let response = try await service.artistDetails(
                    artistID: parsed.artistID,
                    artistName: parsed.artistName,
                    include: parsed.include,
                    limitPerSection: parsed.limitPerSection
                )
                return try encodeSuccess(response)

            case ToolCatalog.albumTracks.name:
                let albumID = try M2ToolArgumentParsers.parseAlbumTracks(params.arguments)
                if albumID.hasPrefix("l.") {
                    try await enforcePermissionIfNeeded(
                        tier: .t1,
                        toolName: params.name,
                        service: service,
                        permissionCoordinator: permissionCoordinator,
                        clientInfo: clientInfo
                    )
                }
                let response = try await service.albumTracks(albumID: albumID)
                return try encodeSuccess(response)

            case ToolCatalog.topCharts.name:
                let parsed = try M2ToolArgumentParsers.parseTopCharts(params.arguments)
                let response = try await service.topCharts(
                    kinds: parsed.kinds,
                    types: parsed.types,
                    genreID: parsed.genreID,
                    limit: parsed.limit
                )
                return try encodeSuccess(response)

            case ToolCatalog.playlistTracks.name:
                let parsed = try M2ToolArgumentParsers.parsePlaylistTracks(params.arguments)
                if parsed.playlistID.hasPrefix("p.") {
                    try await enforcePermissionIfNeeded(
                        tier: .t1,
                        toolName: params.name,
                        service: service,
                        permissionCoordinator: permissionCoordinator,
                        clientInfo: clientInfo
                    )
                }
                let response = try await service.playlistTracks(
                    playlistID: parsed.playlistID,
                    limit: parsed.limit
                )
                return try encodeSuccess(response)

            case ToolCatalog.homePodPlay.name, ToolCatalog.homePodPause.name, ToolCatalog.homePodVolume.name:
                let args = params.arguments ?? [:]
                let speaker = args["speaker"]?.stringValue
                let volume = args["volume"]?.intValue
                if params.name == ToolCatalog.homePodVolume.name {
                    let change = volume.map(HomePodVolume.set) ?? args["delta"]?.intValue.map(HomePodVolume.adjust) ?? .read
                    return try encodeSuccess(await service.homePodVolume(speaker: speaker, change: change))
                }
                if params.name == ToolCatalog.homePodPlay.name {
                    let parsed = try parseQueuePlayArguments(args)
                    return try encodeSuccess(await service.homePodPlay(
                        songIDs: parsed.songIDs, speaker: speaker, replacePlaying: args["replace_playing"]?.boolValue ?? false,
                        volume: volume
                    ))
                }
                return try encodeSuccess(await service.homePodPause(speaker: speaker))

            case ToolCatalog.queuePlay.name:
                let parsed = try parseQueuePlayArguments(params.arguments)
                let response = try await service.queuePlay(
                    songIDs: parsed.songIDs,
                    position: parsed.position,
                    setTitle: parsed.setTitle,
                    clientName: displayClient
                )
                return try encodeSuccess(response)

            case ToolCatalog.collectionPlay.name:
                let parsed = try M2ToolArgumentParsers.parseCollectionPlay(params.arguments)
                let isPersonalCollection = (parsed.kind == .playlist && parsed.id.hasPrefix("p."))
                    || (parsed.kind == .album && parsed.id.hasPrefix("l."))
                if isPersonalCollection {
                    try await enforcePermissionIfNeeded(
                        tier: .t1,
                        toolName: params.name,
                        service: service,
                        permissionCoordinator: permissionCoordinator,
                        clientInfo: clientInfo
                    )
                }
                let response = try await service.collectionPlay(
                    id: parsed.id,
                    kind: parsed.kind,
                    shuffle: parsed.shuffle,
                    setTitle: parsed.setTitle,
                    clientName: displayClient
                )
                return try encodeSuccess(response)

            case ToolCatalog.focusSession.name:
                let parsed = try parseFocusSessionArguments(params.arguments)
                let response = try await service.focusSession(
                    queries: parsed.queries,
                    durationMinutes: parsed.durationMinutes,
                    setTitle: parsed.setTitle,
                    shuffle: parsed.shuffle,
                    clientName: displayClient
                )
                return try encodeSuccess(response)

            case ToolCatalog.playerStatus.name:
                let snapshot = try await service.playerStatus()
                return try encodeSuccess(snapshot)

            case ToolCatalog.queueGet.name:
                let parsed = try M2ToolArgumentParsers.parseQueueGet(params.arguments)
                let response = try await service.queueGet(
                    includeHistory: parsed.includeHistory,
                    limit: parsed.limit
                )
                return try encodeSuccess(response)

            case ToolCatalog.queueEdit.name:
                let parsed = try M2ToolArgumentParsers.parseQueueEdit(params.arguments)
                let response = try await service.queueEdit(
                    action: parsed.action,
                    entryIDs: parsed.entryIDs,
                    toIndex: parsed.toIndex,
                    clientName: displayClient
                )
                return try encodeSuccess(response)

            case ToolCatalog.playerControl.name:
                guard let rawAction = params.arguments?["action"]?.stringValue,
                      let action = PlaybackAction(rawValue: rawAction)
                else {
                    return AgentDJToolError(
                        code: .invalidArguments,
                        message: "Missing or invalid 'action' parameter for player_control.",
                        hint: "Pass action as one of: play, pause, next, previous, stop."
                    ).toCallToolResult()
                }
                let snapshot = try await service.playerControl(action: action)
                return try encodeSuccess(snapshot)

            case ToolCatalog.playerSeek.name:
                let seconds = try M2ToolArgumentParsers.parsePlayerSeek(params.arguments)
                let snapshot = try await service.playerSeek(seconds: seconds)
                return try encodeSuccess(snapshot)

            case ToolCatalog.sleepTimer.name:
                let cmd = try M2ToolArgumentParsers.parseSleepTimer(params.arguments)
                let snapshot = try await service.sleepTimer(command: cmd)
                return try encodeSuccess(snapshot)

            case ToolCatalog.playerModes.name:
                let parsed = try M2ToolArgumentParsers.parsePlayerModes(params.arguments)
                let snapshot = try await service.playerModes(
                    shuffle: parsed.shuffle,
                    repeatMode: parsed.repeatMode
                )
                return try encodeSuccess(snapshot)

            case ToolCatalog.setTitleTool.name:
                let title = try M2ToolArgumentParsers.parseSetTitle(params.arguments)
                let snapshot = try await service.setTitle(title, clientName: displayClient)
                return try encodeSuccess(snapshot)

            case ToolCatalog.historyRecent.name:
                let limit = try M2ToolArgumentParsers.parseHistoryRecent(params.arguments)
                try await enforcePermissionIfNeeded(
                    tier: .t1,
                    toolName: params.name,
                    service: service,
                    permissionCoordinator: permissionCoordinator,
                    clientInfo: clientInfo
                )
                let response = try await service.historyRecent(limit: limit)
                return try encodeSuccess(response)

            case ToolCatalog.historyTop.name:
                let parsed = try M2ToolArgumentParsers.parseHistoryTop(params.arguments)
                try await enforcePermissionIfNeeded(
                    tier: .t1,
                    toolName: params.name,
                    service: service,
                    permissionCoordinator: permissionCoordinator,
                    clientInfo: clientInfo
                )
                let response = try await service.historyTop(
                    limit: parsed.limit,
                    artistName: parsed.artistName
                )
                return try encodeSuccess(response)

            case ToolCatalog.librarySearch.name:
                let parsed = try M2ToolArgumentParsers.parseLibrarySearch(params.arguments)
                try await enforcePermissionIfNeeded(
                    tier: .t1,
                    toolName: params.name,
                    service: service,
                    permissionCoordinator: permissionCoordinator,
                    clientInfo: clientInfo
                )
                let response = try await service.librarySearch(
                    text: parsed.text,
                    types: parsed.types,
                    limit: parsed.limit
                )
                return try encodeSuccess(response)

            case ToolCatalog.libraryPlaylists.name:
                let limit = try M2ToolArgumentParsers.parseLibraryPlaylists(params.arguments)
                try await enforcePermissionIfNeeded(
                    tier: .t1,
                    toolName: params.name,
                    service: service,
                    permissionCoordinator: permissionCoordinator,
                    clientInfo: clientInfo
                )
                let response = try await service.libraryPlaylists(limit: limit)
                return try encodeSuccess(response)

            case ToolCatalog.playlistCreate.name:
                let parsed = try M2ToolArgumentParsers.parsePlaylistCreate(params.arguments)
                try await enforcePermissionIfNeeded(
                    tier: .t2,
                    toolName: params.name,
                    itemCount: parsed.songIDs.count,
                    service: service,
                    permissionCoordinator: permissionCoordinator,
                    clientInfo: clientInfo
                )
                let response = try await service.playlistCreate(
                    name: parsed.name,
                    description: parsed.description,
                    songIDs: parsed.songIDs
                )
                return try encodeSuccess(response)

            case ToolCatalog.playlistAppend.name:
                let parsed = try M2ToolArgumentParsers.parsePlaylistAppend(params.arguments)
                try await enforcePermissionIfNeeded(
                    tier: .t2,
                    toolName: params.name,
                    itemCount: parsed.songIDs.count,
                    service: service,
                    permissionCoordinator: permissionCoordinator,
                    clientInfo: clientInfo
                )
                let response = try await service.playlistAppend(
                    playlistID: parsed.playlistID,
                    songIDs: parsed.songIDs
                )
                return try encodeSuccess(response)

            case ToolCatalog.libraryAdd.name:
                let parsed = try M2ToolArgumentParsers.parseLibraryAdd(params.arguments)
                try await enforcePermissionIfNeeded(
                    tier: .t2,
                    toolName: params.name,
                    itemCount: parsed.itemIDs.count,
                    service: service,
                    permissionCoordinator: permissionCoordinator,
                    clientInfo: clientInfo
                )
                let response = try await service.libraryAdd(
                    itemIDs: parsed.itemIDs,
                    kind: parsed.kind
                )
                return try encodeSuccess(response)

            case ToolCatalog.songRate.name:
                let parsed = try M2ToolArgumentParsers.parseSongRate(params.arguments)
                try await enforcePermissionIfNeeded(
                    tier: .t2,
                    toolName: params.name,
                    service: service,
                    permissionCoordinator: permissionCoordinator,
                    clientInfo: clientInfo
                )
                let response = try await service.songRate(
                    songID: parsed.songID,
                    rating: parsed.rating
                )
                return try encodeSuccess(response)

            default:
                return AgentDJToolError(
                    code: .invalidArguments,
                    message: "Unknown tool '\(params.name)'.",
                    hint: "Call tools/list to inspect supported AgentDJ tools."
                ).toCallToolResult()
            }
        } catch let toolError as AgentDJToolError {
            return toolError.toCallToolResult()
        } catch {
            return AgentDJToolError(
                code: .upstreamError,
                message: "Unexpected playback service failure: \(error.localizedDescription)",
                hint: "Retry once or check AgentDJ in the menu bar."
            ).toCallToolResult()
        }
    }

    private static func parseCatalogSearchArguments(
        _ args: [String: Value]?
    ) throws -> (queries: [String], types: [CatalogItemKind], limitPerType: Int) {
        guard let rawQueries = args?["queries"]?.arrayValue, !rawQueries.isEmpty else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'queries' must be a non-empty array of 1 to \(ToolCatalog.maxSearchQueries) search strings.",
                hint: "Pass queries like [\"Bill Evans\", \"Miles Davis\"]."
            )
        }
        guard rawQueries.count <= ToolCatalog.maxSearchQueries else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'queries' contains \(rawQueries.count) items; maximum is \(ToolCatalog.maxSearchQueries).",
                hint: "Split large searches into batches of at most \(ToolCatalog.maxSearchQueries) queries."
            )
        }

        var queries: [String] = []
        for item in rawQueries {
            guard let text = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty
            else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "Every entry in 'queries' must be a non-empty string.",
                    hint: "Remove blank strings from 'queries' and retry."
                )
            }
            queries.append(text)
        }

        var kinds: [CatalogItemKind] = [.song]
        if let rawTypesVal = args?["types"], !rawTypesVal.isNull {
            guard let rawTypes = rawTypesVal.arrayValue, !rawTypes.isEmpty else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'types' must be a non-empty array when provided.",
                    hint: "Use subset of: song, album, artist, playlist, station."
                )
            }
            var parsedKinds: [CatalogItemKind] = []
            for rawType in rawTypes {
                guard let name = rawType.stringValue,
                      let kind = CatalogItemKind.parse(name)
                else {
                    throw AgentDJToolError(
                        code: .invalidArguments,
                        message: "Unsupported catalog item type '\(rawType)'.",
                        hint: "Allowed types: song, album, artist, playlist, station."
                    )
                }
                if !parsedKinds.contains(kind) {
                    parsedKinds.append(kind)
                }
            }
            kinds = parsedKinds
        }

        var limit = ToolCatalog.defaultSearchLimitPerType
        if let rawLimitVal = args?["limit_per_type"], !rawLimitVal.isNull {
            let parsedInt = M2ToolArgumentParsers.parseInt(rawLimitVal)
            guard let intLimit = parsedInt,
                  (1...ToolCatalog.maxSearchLimitPerType).contains(intLimit)
            else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'limit_per_type' must be an integer between 1 and \(ToolCatalog.maxSearchLimitPerType).",
                    hint: "Omit limit_per_type for default 5, or pass 1..\(ToolCatalog.maxSearchLimitPerType)."
                )
            }
            limit = intLimit
        }

        return (queries, kinds, limit)
    }

    private static func parseQueuePlayArguments(
        _ args: [String: Value]?
    ) throws -> (songIDs: [String], position: QueuePosition, setTitle: String?) {
        guard let rawIDs = args?["song_ids"]?.arrayValue, !rawIDs.isEmpty else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'song_ids' must be a non-empty array of catalog song IDs.",
                hint: "Call catalog_search first and pass 1 to \(ToolCatalog.maxQueuePlaySongs) song IDs."
            )
        }
        guard rawIDs.count <= ToolCatalog.maxQueuePlaySongs else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'song_ids' contains \(rawIDs.count) items; maximum per call is \(ToolCatalog.maxQueuePlaySongs).",
                hint: "Pass at most \(ToolCatalog.maxQueuePlaySongs) song IDs in one request."
            )
        }

        var songIDs: [String] = []
        for rawID in rawIDs {
            guard let str = rawID.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !str.isEmpty
            else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "Every item in 'song_ids' must be a non-empty string ID.",
                    hint: "Pass valid song IDs returned by catalog_search."
                )
            }
            songIDs.append(str)
        }

        var position: QueuePosition = .now
        if let rawPosVal = args?["position"], !rawPosVal.isNull {
            guard let rawPos = rawPosVal.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  let parsedPos = QueuePosition(rawValue: rawPos)
            else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "Invalid 'position' value '\(rawPosVal)'.",
                    hint: "Pass position as 'now', 'next', or 'end'."
                )
            }
            position = parsedPos
        }

        var setTitle: String? = nil
        if let rawTitleVal = args?["set_title"], !rawTitleVal.isNull {
            guard let rawTitle = rawTitleVal.stringValue else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'set_title' must be a string up to \(ToolCatalog.maxSetTitleLength) characters.",
                    hint: "Pass a short descriptive title such as '深夜写代码' or omit set_title."
                )
            }
            let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count > ToolCatalog.maxSetTitleLength {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'set_title' is \(trimmed.count) characters; maximum is \(ToolCatalog.maxSetTitleLength).",
                    hint: "Shorten set_title to \(ToolCatalog.maxSetTitleLength) characters or fewer."
                )
            }
            setTitle = trimmed.isEmpty ? nil : trimmed
        }

        return (songIDs, position, setTitle)
    }

    private static func parseFocusSessionArguments(
        _ args: [String: Value]?
    ) throws -> (durationMinutes: Int, queries: [String], setTitle: String?, shuffle: Bool) {
        guard let durationMinutes = M2ToolArgumentParsers.parseInt(args?["duration_minutes"]),
              (1...240).contains(durationMinutes)
        else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'duration_minutes' must be an integer between 1 and 240.",
                hint: "Pass duration_minutes (for example 50) to focus_session."
            )
        }

        var queries: [String] = []
        if let rawMood = args?["mood"], rawMood != .null {
            guard let moodStr = rawMood.stringValue else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'mood' must be a string when provided.",
                    hint: "Pass a mood/genre string such as '器乐 专注' or 'instrumental ambient'."
                )
            }
            let trimmed = moodStr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                queries.append(trimmed)
            }
        }

        if let rawQueries = args?["queries"], rawQueries != .null {
            guard let arr = rawQueries.arrayValue, (1...5).contains(arr.count) else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'queries' must be an array of 1 to 5 non-empty strings when provided.",
                    hint: "Pass up to 5 search strings in 'queries'."
                )
            }
            for item in arr {
                guard let s = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
                    throw AgentDJToolError(
                        code: .invalidArguments,
                        message: "Each entry in 'queries' must be a non-empty string.",
                        hint: "Remove empty strings from 'queries'."
                    )
                }
                if !queries.contains(s) {
                    queries.append(s)
                }
            }
        }

        if queries.isEmpty {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "focus_session requires 'mood' or 'queries' to describe what to play.",
                hint: "Provide mood (e.g. '器乐 专注') or queries (e.g. ['ambient instrumental'])."
            )
        }
        queries = Array(queries.prefix(5))

        var setTitle = try M2ToolArgumentParsers.parseOptionalSetTitle(args)
        if setTitle == nil,
           let moodStr = args?["mood"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !moodStr.isEmpty
        {
            setTitle = String("专注 · \(moodStr)".prefix(ToolCatalog.maxSetTitleLength))
        }

        let shuffle = args?["shuffle"]?.boolValue ?? false
        return (durationMinutes, queries, setTitle, shuffle)
    }

    public static func isNowPlayingMutatingTool(_ toolName: String) -> Bool {
        switch toolName {
        case ToolCatalog.queuePlay.name,
             ToolCatalog.collectionPlay.name,
             ToolCatalog.focusSession.name,
             ToolCatalog.queueEdit.name,
             ToolCatalog.playerControl.name,
             ToolCatalog.playerSeek.name,
             ToolCatalog.sleepTimer.name,
             ToolCatalog.playerModes.name,
             ToolCatalog.setTitleTool.name:
            return true
        default:
            return false
        }
    }

    private static func encodeSuccess<T: Codable>(_ payload: T) throws -> CallTool.Result {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let jsonData = try encoder.encode(payload)
        let jsonString = String(data: jsonData, encoding: .utf8) ?? "{}"
        return try CallTool.Result(
            content: [.text(text: jsonString, annotations: nil, _meta: nil)],
            structuredContent: payload,
            isError: false
        )
    }
}

public actor ResourceSubscriptionState {
    private var subscribedURIs: Set<String> = []
    private var lastObservedFingerprint: String?

    public init() {}

    public static func extractFingerprint(fromJSON json: String?) -> String? {
        guard let json,
              let data = json.data(using: .utf8),
              let payload = try? JSONDecoder().decode(NowPlayingResourcePayload.self, from: data)
        else {
            return nil
        }
        return payload.semanticFingerprint
    }

    public func subscribe(_ uri: String) {
        subscribedURIs.insert(uri)
    }

    public func unsubscribe(_ uri: String) {
        subscribedURIs.remove(uri)
        if subscribedURIs.isEmpty {
            lastObservedFingerprint = nil
        }
    }

    public func isSubscribed(to uri: String) -> Bool {
        subscribedURIs.contains(uri)
    }

    public func syncFingerprint(fromJSON json: String?) {
        guard let fp = Self.extractFingerprint(fromJSON: json) else { return }
        lastObservedFingerprint = fp
    }

    public func recordObservedNowPlaying(_ json: String?) -> Bool {
        guard let fp = Self.extractFingerprint(fromJSON: json) else { return false }
        defer { lastObservedFingerprint = fp }
        guard let prev = lastObservedFingerprint else {
            return false
        }
        return prev != fp
    }
}

public enum MCPServerFactory {
    public static func makeServer(
        recorder: ClientHandshakeRecorder = ClientHandshakeRecorder(),
        subscriptions: ResourceSubscriptionState = ResourceSubscriptionState(),
        callHandler: @escaping @Sendable (CallTool.Parameters, Client.Info?) async -> CallTool.Result,
        readResourceHandler: (@Sendable (ReadResource.Parameters, Client.Info?) async throws -> ReadResource.Result)? = nil,
        pollNowPlayingIfRunning: (@Sendable () -> String?)? = nil
    ) async -> Server {
        let server = Server(
            name: ToolCatalog.serverName,
            version: ToolCatalog.serverVersion,
            capabilities: .init(
                prompts: .init(listChanged: false),
                resources: .init(subscribe: true, listChanged: false),
                tools: .init(listChanged: false)
            )
        )
        await server.withMethodHandler(ListTools.self) { _ in
            ListTools.Result(tools: ToolCatalog.allTools)
        }
        await server.withMethodHandler(ListPrompts.self) { _ in
            ListPrompts.Result(prompts: MCPPromptCatalog.allPrompts)
        }
        await server.withMethodHandler(GetPrompt.self) { params in
            try MCPPromptCatalog.renderPrompt(params)
        }
        await server.withMethodHandler(ListResources.self) { _ in
            ListResources.Result(resources: MCPResourceCatalog.allResources)
        }
        await server.withMethodHandler(ResourceSubscribe.self) { params in
            guard params.uri == MCPResourceCatalog.nowPlayingURI else {
                throw MCPError.invalidParams("Unknown resource URI '\(params.uri)'.")
            }
            await subscriptions.subscribe(params.uri)
            if let pollNowPlayingIfRunning {
                await subscriptions.syncFingerprint(fromJSON: pollNowPlayingIfRunning())
            }
            return Empty()
        }
        await server.withMethodHandler(ResourceUnsubscribe.self) { params in
            guard params.uri == MCPResourceCatalog.nowPlayingURI else {
                throw MCPError.invalidParams("Unknown resource URI '\(params.uri)'.")
            }
            await subscriptions.unsubscribe(params.uri)
            return Empty()
        }
        await server.withMethodHandler(ReadResource.self) { params in
            guard params.uri == MCPResourceCatalog.nowPlayingURI else {
                throw MCPError.invalidParams("Unknown resource URI '\(params.uri)'.")
            }
            if let readResourceHandler {
                let info = await recorder.lastClientInfo
                let res = try await readResourceHandler(params, info)
                await subscriptions.syncFingerprint(fromJSON: res.contents.first?.text)
                return res
            }
            throw MCPError.internalError("Resource reader is not configured.")
        }
        await server.withMethodHandler(CallTool.self) { params in
            let info = await recorder.lastClientInfo
            let result = await callHandler(params, info)
            if result.isError != true,
               ToolDispatcher.isNowPlayingMutatingTool(params.name),
               await subscriptions.isSubscribed(to: MCPResourceCatalog.nowPlayingURI)
            {
                if let pollNowPlayingIfRunning {
                    await subscriptions.syncFingerprint(fromJSON: pollNowPlayingIfRunning())
                }
                try? await server.notify(
                    ResourceUpdatedNotification.message(.init(uri: MCPResourceCatalog.nowPlayingURI))
                )
            }
            return result
        }
        return server
    }

    public static func runStdioWithHandler(
        callHandler: @escaping @Sendable (CallTool.Parameters, Client.Info?) async -> CallTool.Result,
        readResourceHandler: (@Sendable (ReadResource.Parameters, Client.Info?) async throws -> ReadResource.Result)? = nil,
        pollNowPlayingIfRunning: (@Sendable () -> String?)? = nil
    ) async throws {
        let recorder = ClientHandshakeRecorder()
        let subscriptions = ResourceSubscriptionState()
        let server = await makeServer(
            recorder: recorder,
            subscriptions: subscriptions,
            callHandler: callHandler,
            readResourceHandler: readResourceHandler,
            pollNowPlayingIfRunning: pollNowPlayingIfRunning
        )
        let (bridgeSide, serverSide) = await InMemoryTransport.createConnectedPair()
        try await bridgeSide.connect()
        try await server.start(transport: serverSide) { clientInfo, _ in
            await recorder.record(clientInfo)
        }

        let watchTask = Task {
            guard let pollNowPlayingIfRunning else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled else { break }
                if await subscriptions.isSubscribed(to: MCPResourceCatalog.nowPlayingURI) {
                    let latest = pollNowPlayingIfRunning()
                    if await subscriptions.recordObservedNowPlaying(latest) {
                        try? await server.notify(
                            ResourceUpdatedNotification.message(.init(uri: MCPResourceCatalog.nowPlayingURI))
                        )
                    }
                }
            }
        }

        let outboundTask = Task {
            do {
                for try await payload in await bridgeSide.receive() {
                    var framed = payload
                    if framed.last != 0x0A {
                        framed.append(0x0A)
                    }
                    framed.withUnsafeBytes { rawBuf in
                        guard let base = rawBuf.baseAddress else { return }
                        var written = 0
                        while written < rawBuf.count {
                            let n = Darwin.write(STDOUT_FILENO, base.advanced(by: written), rawBuf.count - written)
                            if n <= 0 { break }
                            written += n
                        }
                    }
                }
            } catch {}
        }

        let (stdinLines, stdinContinuation) = AsyncStream<Data>.makeStream()
        let readerThread = Thread {
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while true {
                let n = Darwin.read(STDIN_FILENO, &chunk, chunk.count)
                if n > 0 {
                    buffer.append(contentsOf: chunk[0..<n])
                    while let nlIndex = buffer.firstIndex(of: 0x0A) {
                        let line = Data(buffer[buffer.startIndex..<nlIndex])
                        buffer.removeSubrange(buffer.startIndex...nlIndex)
                        if !line.isEmpty {
                            stdinContinuation.yield(line)
                        }
                    }
                } else if n == 0 {
                    if !buffer.isEmpty {
                        stdinContinuation.yield(buffer)
                    }
                    break
                } else if errno != EINTR {
                    break
                }
            }
            stdinContinuation.finish()
        }
        readerThread.name = "dev.agentdj.stdio.reader"
        readerThread.start()

        for await rawLine in stdinLines {
            let normalized = MCPCompatNormalizer.normalizeIncomingFrame(rawLine)
            try? await bridgeSide.send(normalized)
        }

        watchTask.cancel()
        await bridgeSide.disconnect()
        await server.stop()
        _ = await outboundTask.result
    }

    public static func runStdio(
        serviceProvider: @escaping @Sendable (Client.Info?) async throws -> any MusicService
    ) async throws {
        try await runStdioWithHandler(
            callHandler: { params, clientInfo in
                do {
                    let service = try await serviceProvider(clientInfo)
                    return await ToolDispatcher.execute(params: params, service: service, clientInfo: clientInfo)
                } catch let toolError as AgentDJToolError {
                    return toolError.toCallToolResult()
                } catch {
                    return AgentDJToolError(
                        code: .appUnavailable,
                        message: "Failed to connect to AgentDJ resident app: \(error.localizedDescription)",
                        hint: "Call the tool again to retry auto-launch, or open AgentDJ manually."
                    ).toCallToolResult()
                }
            },
            readResourceHandler: { params, clientInfo in
                let service = try await serviceProvider(clientInfo)
                let payload = await service.nowPlayingResourcePayload()
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let json = String(data: (try? encoder.encode(payload)) ?? Data("{}".utf8), encoding: .utf8) ?? "{}"
                return ReadResource.Result(
                    contents: [.text(json, uri: params.uri, mimeType: "application/json")]
                )
            }
        )
    }
}
