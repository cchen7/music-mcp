import Foundation
import MCP
import MCPCore
import Music

enum M2ToolArgumentParsers {
    static func parseInt(_ val: Value?) -> Int? {
        guard let val, !val.isNull else { return nil }
        if let i = val.intValue { return i }
        if let d = val.doubleValue, d.isFinite, d.rounded() == d {
            return Int(exactly: d)
        }
        return nil
    }

    static func parseDouble(_ val: Value?) -> Double? {
        guard let val, !val.isNull else { return nil }
        if let d = val.doubleValue, d.isFinite { return d }
        if let i = val.intValue { return Double(i) }
        return nil
    }

    static func parseOptionalSetTitle(_ args: [String: Value]?, key: String = "set_title") throws -> String? {
        guard let rawTitleVal = args?[key], !rawTitleVal.isNull else { return nil }
        guard let rawTitle = rawTitleVal.stringValue else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'\(key)' must be a string up to \(ToolCatalog.maxSetTitleLength) characters.",
                hint: "Pass a short descriptive title up to \(ToolCatalog.maxSetTitleLength) characters."
            )
        }
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > ToolCatalog.maxSetTitleLength {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'\(key)' is \(trimmed.count) characters; maximum is \(ToolCatalog.maxSetTitleLength).",
                hint: "Shorten '\(key)' to \(ToolCatalog.maxSetTitleLength) characters or fewer."
            )
        }
        return trimmed.isEmpty ? nil : trimmed
    }

    static func parseArtistDetails(
        _ args: [String: Value]?
    ) throws -> (artistID: String?, artistName: String?, include: [ArtistIncludeSection], limitPerSection: Int) {
        let artistID = args?["artist_id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let artistName = args?["artist_name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanID = (artistID?.isEmpty == false) ? artistID : nil
        let cleanName = (artistName?.isEmpty == false) ? artistName : nil

        guard cleanID != nil || cleanName != nil else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Either 'artist_id' or 'artist_name' must be provided for artist_details.",
                hint: "Pass artist_id (from catalog_search) or artist_name (for example 'Bill Evans')."
            )
        }

        var include = ArtistIncludeSection.allCases
        if let rawInc = args?["include"], !rawInc.isNull {
            guard let arr = rawInc.arrayValue, !arr.isEmpty else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'include' must be a non-empty array when provided.",
                    hint: "Allowed values: top_songs, latest_release, albums, similar_artists, station."
                )
            }
            var parsed: [ArtistIncludeSection] = []
            for v in arr {
                guard let s = v.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                      let sec = ArtistIncludeSection(rawValue: s)
                else {
                    throw AgentDJToolError(
                        code: .invalidArguments,
                        message: "Unsupported 'include' section '\(v)'.",
                        hint: "Allowed values: top_songs, latest_release, albums, similar_artists, station."
                    )
                }
                if !parsed.contains(sec) { parsed.append(sec) }
            }
            include = parsed
        }

        var limit = ToolCatalog.defaultSearchLimitPerType
        if let rawLim = args?["limit_per_section"], !rawLim.isNull {
            guard let parsedLim = parseInt(rawLim), (1...ToolCatalog.maxSearchLimitPerType).contains(parsedLim) else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'limit_per_section' must be an integer between 1 and \(ToolCatalog.maxSearchLimitPerType).",
                    hint: "Omit limit_per_section for default 5, or pass 1..\(ToolCatalog.maxSearchLimitPerType)."
                )
            }
            limit = parsedLim
        }
        return (cleanID, cleanName, include, limit)
    }

    static func parseAlbumTracks(_ args: [String: Value]?) throws -> String {
        guard let id = args?["album_id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty
        else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'album_id' must be a non-empty string.",
                hint: "Call catalog_search with types=[\"album\"] first to get album_id."
            )
        }
        return id
    }

    static func parseTopCharts(
        _ args: [String: Value]?
    ) throws -> (kinds: [ChartKindOption], types: [ChartItemTypeOption], genreID: String?, limit: Int) {
        var kinds: [ChartKindOption] = [.mostPlayed]
        if let rawKinds = args?["kinds"], !rawKinds.isNull {
            guard let arr = rawKinds.arrayValue, !arr.isEmpty else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'kinds' must be a non-empty array when provided.",
                    hint: "Allowed kinds: most_played, city_top, daily_global_top."
                )
            }
            var parsed: [ChartKindOption] = []
            for v in arr {
                guard let s = v.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                      let k = ChartKindOption(rawValue: s)
                else {
                    throw AgentDJToolError(
                        code: .invalidArguments,
                        message: "Unsupported chart kind '\(v)'.",
                        hint: "Allowed kinds: most_played, city_top, daily_global_top."
                    )
                }
                if !parsed.contains(k) { parsed.append(k) }
            }
            kinds = parsed
        }

        var types: [ChartItemTypeOption] = [.song]
        if let rawTypes = args?["types"], !rawTypes.isNull {
            guard let arr = rawTypes.arrayValue, !arr.isEmpty else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'types' must be a non-empty array when provided.",
                    hint: "Allowed chart item types: song, album, playlist."
                )
            }
            var parsed: [ChartItemTypeOption] = []
            for v in arr {
                guard let s = v.stringValue, let t = ChartItemTypeOption.parse(s) else {
                    throw AgentDJToolError(
                        code: .invalidArguments,
                        message: "Unsupported chart item type '\(v)'.",
                        hint: "Allowed chart item types: song, album, playlist."
                    )
                }
                if !parsed.contains(t) { parsed.append(t) }
            }
            types = parsed
        }

        let rawGenre = args?["genre_id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let genreID = (rawGenre?.isEmpty == false) ? rawGenre : nil

        var limit = 10
        if let rawLim = args?["limit"], !rawLim.isNull {
            guard let parsedLim = parseInt(rawLim), (1...ToolCatalog.maxSearchLimitPerType).contains(parsedLim) else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'limit' must be an integer between 1 and \(ToolCatalog.maxSearchLimitPerType).",
                    hint: "Pass limit between 1 and \(ToolCatalog.maxSearchLimitPerType) (default 10)."
                )
            }
            limit = parsedLim
        }
        return (kinds, types, genreID, limit)
    }

    static func parsePlaylistTracks(_ args: [String: Value]?) throws -> (playlistID: String, limit: Int) {
        guard let id = args?["playlist_id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty
        else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'playlist_id' must be a non-empty string.",
                hint: "Call catalog_search with types=[\"playlist\"] first to get playlist_id."
            )
        }
        var limit = 25
        if let rawLim = args?["limit"], !rawLim.isNull {
            guard let parsedLim = parseInt(rawLim), (1...100).contains(parsedLim) else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'limit' must be an integer between 1 and 100.",
                    hint: "Omit limit for default 25, or pass 1..100."
                )
            }
            limit = parsedLim
        }
        return (id, limit)
    }

    static func parseCollectionPlay(
        _ args: [String: Value]?
    ) throws -> (id: String, kind: CollectionPlayKind, shuffle: Bool?, setTitle: String?) {
        guard let id = args?["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty
        else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'id' must be a non-empty catalog collection ID.",
                hint: "Pass id from catalog_search and kind as album, playlist, or station."
            )
        }
        guard let rawKind = args?["kind"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let kind = CollectionPlayKind(rawValue: rawKind)
        else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Missing or invalid 'kind' for collection_play.",
                hint: "Pass kind as 'album', 'playlist', or 'station'."
            )
        }
        var shuffle: Bool?
        if let rawShuffle = args?["shuffle"], !rawShuffle.isNull {
            guard let b = rawShuffle.boolValue else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'shuffle' must be a boolean when provided.",
                    hint: "Pass shuffle=true or shuffle=false."
                )
            }
            shuffle = b
        }
        let setTitle = try parseOptionalSetTitle(args)
        return (id, kind, shuffle, setTitle)
    }

    static func parseQueueGet(_ args: [String: Value]?) throws -> (includeHistory: Bool, limit: Int) {
        var includeHistory = false
        if let rawHist = args?["include_history"], !rawHist.isNull {
            guard let b = rawHist.boolValue else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'include_history' must be a boolean.",
                    hint: "Pass include_history=true or omit it."
                )
            }
            includeHistory = b
        }
        var limit = 25
        if let rawLim = args?["limit"], !rawLim.isNull {
            guard let parsedLim = parseInt(rawLim), (1...100).contains(parsedLim) else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'limit' must be an integer between 1 and 100.",
                    hint: "Omit limit for default 25, or pass 1..100."
                )
            }
            limit = parsedLim
        }
        return (includeHistory, limit)
    }

    static func parseQueueEdit(
        _ args: [String: Value]?
    ) throws -> (action: QueueEditAction, entryIDs: [String], toIndex: Int?) {
        guard let rawAct = args?["action"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let action = QueueEditAction(rawValue: rawAct)
        else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Missing or invalid 'action' for queue_edit.",
                hint: "Pass action as one of: jump, remove, move, clear."
            )
        }

        var entryIDs: [String] = []
        if let rawIDs = args?["entry_ids"], !rawIDs.isNull {
            guard let arr = rawIDs.arrayValue else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'entry_ids' must be an array of strings.",
                    hint: "Pass entry_ids from queue_get."
                )
            }
            for v in arr {
                guard let s = v.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
                    throw AgentDJToolError(
                        code: .invalidArguments,
                        message: "Every item in 'entry_ids' must be a non-empty string.",
                        hint: "Pass valid entry_ids from queue_get."
                    )
                }
                entryIDs.append(s)
            }
        }

        if action != .clear && entryIDs.isEmpty {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Action '\(action.rawValue)' requires at least one item in 'entry_ids'.",
                hint: "Call queue_get first and pass target entry_ids."
            )
        }
        if action == .jump && entryIDs.count != 1 {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Action 'jump' requires exactly 1 entry_id (got \(entryIDs.count)).",
                hint: "Pass a single entry_id to jump to."
            )
        }

        var toIndex: Int?
        if let rawIdx = args?["to_index"], !rawIdx.isNull {
            guard let idx = parseInt(rawIdx), idx >= 0 else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'to_index' must be a non-negative integer.",
                    hint: "Pass 0 to move items right after the current track."
                )
            }
            toIndex = idx
        }
        if action == .move && toIndex == nil {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Action 'move' requires 'to_index' (0 = play next).",
                hint: "Pass to_index=0 to play next or another 0-based offset in up_next."
            )
        }

        return (action, entryIDs, toIndex)
    }

    static func parsePlayerSeek(_ args: [String: Value]?) throws -> Double {
        guard let seconds = parseDouble(args?["seconds"]), seconds >= 0 else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'seconds' must be a non-negative number.",
                hint: "Pass seconds >= 0 (for example 90)."
            )
        }
        return seconds
    }

    static func parseSleepTimer(_ args: [String: Value]?) throws -> SleepTimerCommand {
        let cancel = args?["cancel"]?.boolValue ?? false
        let endOfTrack = args?["end_of_track"]?.boolValue ?? false
        let hasMinutes = args?["minutes"] != nil && !(args?["minutes"]?.isNull ?? true)

        let activeFlags = (cancel ? 1 : 0) + (endOfTrack ? 1 : 0) + (hasMinutes ? 1 : 0)
        guard activeFlags == 1 else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Provide exactly one of 'minutes' (1..480), 'end_of_track=true', or 'cancel=true'.",
                hint: "Example: {\"minutes\": 30} or {\"cancel\": true}."
            )
        }
        if cancel { return .cancel }
        if endOfTrack { return .endOfTrack }
        guard let mins = parseInt(args?["minutes"]), (1...480).contains(mins) else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'minutes' must be an integer between 1 and 480.",
                hint: "Pass minutes between 1 and 480."
            )
        }
        return .minutes(mins)
    }

    static func parsePlayerModes(
        _ args: [String: Value]?
    ) throws -> (shuffle: Bool?, repeatMode: RepeatModeOption?) {
        var shuffle: Bool?
        if let rawShuf = args?["shuffle"], !rawShuf.isNull {
            guard let b = rawShuf.boolValue else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'shuffle' must be a boolean.",
                    hint: "Pass shuffle=true or shuffle=false."
                )
            }
            shuffle = b
        }

        var repeatMode: RepeatModeOption?
        let rawRepVal = args?["repeat"] ?? args?["repeat_mode"]
        if let rawRepVal, !rawRepVal.isNull {
            guard let s = rawRepVal.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  let mode = RepeatModeOption(rawValue: s)
            else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "Invalid 'repeat' mode '\(rawRepVal)'.",
                    hint: "Pass repeat as 'off', 'one', or 'all'."
                )
            }
            repeatMode = mode
        }

        guard shuffle != nil || repeatMode != nil else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Provide at least one of 'shuffle' or 'repeat' for player_modes.",
                hint: "Example: {\"shuffle\": true, \"repeat\": \"all\"}."
            )
        }
        return (shuffle, repeatMode)
    }

    static func parseSetTitle(_ args: [String: Value]?) throws -> String {
        guard let rawTitle = args?["title"]?.stringValue else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'title' is required and must be a string up to \(ToolCatalog.maxSetTitleLength) characters.",
                hint: "Pass a short set title such as '深夜写代码' or '' to clear."
            )
        }
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > ToolCatalog.maxSetTitleLength {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'title' is \(trimmed.count) characters; maximum is \(ToolCatalog.maxSetTitleLength).",
                hint: "Shorten 'title' to \(ToolCatalog.maxSetTitleLength) characters or fewer."
            )
        }
        return trimmed
    }

    // MARK: - M3 Library & History Parsers (T1 & T2)

    static func parseHistoryRecent(_ args: [String: Value]?) throws -> Int {
        var limit = 10
        if let rawLim = args?["limit"], !rawLim.isNull {
            guard let parsed = parseInt(rawLim), (1...ToolCatalog.maxSearchLimitPerType).contains(parsed) else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'limit' must be an integer between 1 and \(ToolCatalog.maxSearchLimitPerType).",
                    hint: "Omit limit for default 10, or pass 1..\(ToolCatalog.maxSearchLimitPerType)."
                )
            }
            limit = parsed
        }
        return limit
    }

    static func parseHistoryTop(_ args: [String: Value]?) throws -> (limit: Int, artistName: String?) {
        let limit = try parseHistoryRecent(args)
        var artistName: String?
        if let rawArtist = args?["artist_name"], !rawArtist.isNull {
            guard let s = rawArtist.stringValue else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'artist_name' must be a string when provided.",
                    hint: "Pass an artist name such as 'Miles Davis' or omit artist_name."
                )
            }
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            artistName = trimmed.isEmpty ? nil : trimmed
        }
        return (limit, artistName)
    }

    static func parseLibrarySearch(
        _ args: [String: Value]?
    ) throws -> (text: String, types: [LibrarySearchItemKind], limit: Int) {
        guard let rawText = args?["text"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawText.isEmpty
        else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'text' must be a non-empty search string.",
                hint: "Pass a non-empty query in 'text'."
            )
        }

        var types: [LibrarySearchItemKind] = [.song]
        if let rawTypes = args?["types"], !rawTypes.isNull {
            guard let arr = rawTypes.arrayValue, !arr.isEmpty else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'types' must be a non-empty array when provided.",
                    hint: "Allowed library item types: song, album, artist, playlist."
                )
            }
            var parsed: [LibrarySearchItemKind] = []
            for v in arr {
                guard let s = v.stringValue, let k = LibrarySearchItemKind.parse(s) else {
                    throw AgentDJToolError(
                        code: .invalidArguments,
                        message: "Unsupported library item type '\(v)'.",
                        hint: "Allowed library item types: song, album, artist, playlist."
                    )
                }
                if !parsed.contains(k) { parsed.append(k) }
            }
            types = parsed
        }

        let limit = try parseHistoryRecent(args)
        return (rawText, types, limit)
    }

    static func parseLibraryPlaylists(_ args: [String: Value]?) throws -> Int {
        var limit = 25
        if let rawLim = args?["limit"], !rawLim.isNull {
            guard let parsed = parseInt(rawLim), (1...100).contains(parsed) else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'limit' must be an integer between 1 and 100.",
                    hint: "Omit limit for default 25, or pass 1..100."
                )
            }
            limit = parsed
        }
        return limit
    }

    static func parsePlaylistCreate(
        _ args: [String: Value]?
    ) throws -> (name: String, description: String?, songIDs: [String]) {
        guard let rawName = args?["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawName.isEmpty
        else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'name' is required and must be a non-empty string.",
                hint: "Pass a playlist name between 1 and \(ToolCatalog.maxPlaylistNameLength) characters."
            )
        }
        guard rawName.count <= ToolCatalog.maxPlaylistNameLength else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'name' is \(rawName.count) characters; maximum is \(ToolCatalog.maxPlaylistNameLength).",
                hint: "Shorten playlist name to \(ToolCatalog.maxPlaylistNameLength) characters or fewer."
            )
        }

        var description: String?
        if let rawDesc = args?["description"], !rawDesc.isNull {
            guard let s = rawDesc.stringValue else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'description' must be a string up to \(ToolCatalog.maxPlaylistDescriptionLength) characters.",
                    hint: "Pass a string description or omit it."
                )
            }
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count > ToolCatalog.maxPlaylistDescriptionLength {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'description' exceeds \(ToolCatalog.maxPlaylistDescriptionLength) characters.",
                    hint: "Shorten description to \(ToolCatalog.maxPlaylistDescriptionLength) characters or fewer."
                )
            }
            description = trimmed.isEmpty ? nil : trimmed
        }

        var songIDs: [String] = []
        if let rawSongs = args?["song_ids"], !rawSongs.isNull {
            guard let arr = rawSongs.arrayValue else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'song_ids' must be an array of song ID strings.",
                    hint: "Pass song_ids from catalog_search or omit song_ids."
                )
            }
            guard arr.count <= ToolCatalog.maxPlaylistSongsPerCall else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "'song_ids' contains \(arr.count) items; maximum per call is \(ToolCatalog.maxPlaylistSongsPerCall).",
                    hint: "Create the playlist with up to \(ToolCatalog.maxPlaylistSongsPerCall) songs, then use playlist_append."
                )
            }
            for item in arr {
                guard let id = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
                    throw AgentDJToolError(
                        code: .invalidArguments,
                        message: "Every item in 'song_ids' must be a non-empty string.",
                        hint: "Pass valid song IDs from catalog_search."
                    )
                }
                songIDs.append(id)
            }
        }

        return (rawName, description, songIDs)
    }

    static func parsePlaylistAppend(
        _ args: [String: Value]?
    ) throws -> (playlistID: String, songIDs: [String]) {
        guard let playlistID = args?["playlist_id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !playlistID.isEmpty
        else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'playlist_id' is required and must be a non-empty string.",
                hint: "Pass a personal playlist ID ('p.*') from library_playlists or playlist_create."
            )
        }
        guard playlistID.hasPrefix("p."), playlistID.count > 2 else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "playlist_append requires a personal library playlist ID starting with 'p.' (got '\(playlistID)').",
                hint: "Pass a personal library playlist ID ('p.*') from library_playlists or playlist_create."
            )
        }
        guard let rawSongs = args?["song_ids"]?.arrayValue, !rawSongs.isEmpty else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'song_ids' must be a non-empty array of 1 to \(ToolCatalog.maxPlaylistSongsPerCall) song IDs.",
                hint: "Call catalog_search first and pass song_ids to append."
            )
        }
        guard rawSongs.count <= ToolCatalog.maxPlaylistSongsPerCall else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'song_ids' contains \(rawSongs.count) items; maximum per call is \(ToolCatalog.maxPlaylistSongsPerCall).",
                hint: "Split into batches of at most \(ToolCatalog.maxPlaylistSongsPerCall) songs."
            )
        }
        var songIDs: [String] = []
        for item in rawSongs {
            guard let id = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "Every item in 'song_ids' must be a non-empty string.",
                    hint: "Pass valid song IDs."
                )
            }
            songIDs.append(id)
        }
        return (playlistID, songIDs)
    }

    static func parseLibraryAdd(
        _ args: [String: Value]?
    ) throws -> (itemIDs: [String], kind: LibraryAddItemKind?) {
        guard let rawIDs = args?["item_ids"]?.arrayValue, !rawIDs.isEmpty else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'item_ids' must be a non-empty array of 1 to \(ToolCatalog.maxQueuePlaySongs) catalog IDs.",
                hint: "Pass catalog IDs from catalog_search."
            )
        }
        guard rawIDs.count <= ToolCatalog.maxQueuePlaySongs else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'item_ids' contains \(rawIDs.count) items; maximum per call is \(ToolCatalog.maxQueuePlaySongs).",
                hint: "Pass at most \(ToolCatalog.maxQueuePlaySongs) IDs per call."
            )
        }
        var itemIDs: [String] = []
        for v in rawIDs {
            guard let id = v.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "Every item in 'item_ids' must be a non-empty string.",
                    hint: "Pass valid catalog IDs."
                )
            }
            itemIDs.append(id)
        }

        var kind: LibraryAddItemKind?
        if let rawKind = args?["kind"], !rawKind.isNull {
            guard let s = rawKind.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  let parsed = LibraryAddItemKind(rawValue: s)
            else {
                throw AgentDJToolError(
                    code: .invalidArguments,
                    message: "Unsupported 'kind' '\(rawKind)' for library_add.",
                    hint: "Allowed kinds: song, album, playlist."
                )
            }
            kind = parsed
        }
        return (itemIDs, kind)
    }

    static func parseSongRate(
        _ args: [String: Value]?
    ) throws -> (songID: String, rating: SongRatingValue) {
        guard let songID = args?["song_id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !songID.isEmpty
        else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "'song_id' is required and must be a non-empty string.",
                hint: "Pass a valid song ID from catalog_search or player_status."
            )
        }
        guard let rawRating = args?["rating"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let rating = SongRatingValue(rawValue: rawRating)
        else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Missing or invalid 'rating' for song_rate.",
                hint: "Pass rating as 'love' or 'dislike'."
            )
        }
        return (songID, rating)
    }
}
