import Foundation
import MCPCore
@preconcurrency import MusicKit

/// Strictly additive HTTP methods allowed against Apple Music Web API.
/// `DELETE` and `PATCH` are intentionally omitted so destructive/rename requests cannot be constructed (F-PERM-06).
public enum AppleMusicHTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
}

public protocol AppleMusicWebTransport: Sendable {
    func send(url: URL, method: AppleMusicHTTPMethod, body: Data?) async throws -> (statusCode: Int, data: Data)
}

public struct LiveAppleMusicWebTransport: AppleMusicWebTransport {
    public init() {}

    public func send(
        url: URL,
        method: AppleMusicHTTPMethod,
        body: Data?
    ) async throws -> (statusCode: Int, data: Data) {
        var req = URLRequest(url: url)
        req.httpMethod = method.rawValue
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        do {
            let resp = try await MusicDataRequest(urlRequest: req).response()
            return (resp.urlResponse.statusCode, resp.data)
        } catch let dataError as MusicDataRequest.Error {
            return (dataError.status, Data())
        }
    }
}

// MARK: - Apple Music Web API JSON Envelopes

public enum AppleMusicWebCodec {
    struct DataEnvelope: Decodable {
        let data: [Resource]
    }

    struct SearchEnvelope: Decodable {
        let results: [String: DataEnvelope]?
    }

    struct Resource: Decodable {
        let id: String
        let type: String
        let attributes: Attributes?
        let relationships: Relationships?
    }

    struct Relationships: Decodable {
        let catalog: DataEnvelope?
        let tracks: DataEnvelope?
    }

    struct Attributes: Decodable {
        let name: String?
        let artistName: String?
        let albumName: String?
        let curatorName: String?
        let durationInMillis: Int?
        let url: String?
        let contentRating: String?
        let canEdit: Bool?
        let hasCatalog: Bool?
        let description: FlexibleDescription?
        let artwork: ArtworkPayload?
        let playParams: PlayParamsPayload?
    }

    struct FlexibleDescription: Decodable {
        let text: String

        init(from decoder: Decoder) throws {
            let single = try decoder.singleValueContainer()
            if let str = try? single.decode(String.self) {
                self.text = str
                return
            }
            struct Obj: Decodable {
                let standard: String?
                let short: String?
            }
            if let obj = try? single.decode(Obj.self) {
                self.text = obj.standard ?? obj.short ?? ""
                return
            }
            self.text = ""
        }
    }

    struct ArtworkPayload: Decodable {
        let url: String?

        func resolvedURL(size: Int = 224) -> URL? {
            guard let raw = url, !raw.isEmpty else { return nil }
            let replaced = raw
                .replacingOccurrences(of: "{w}", with: "\(size)")
                .replacingOccurrences(of: "{h}", with: "\(size)")
            return URL(string: replaced)
        }
    }

    struct PlayParamsPayload: Decodable {
        let id: String?
        let kind: String?
        let catalogId: String?
    }

    struct CreatePlaylistPayload: Encodable {
        struct Attrs: Encodable {
            let name: String
            let description: String?
        }
        struct TrackRef: Encodable {
            let id: String
            let type: String
        }
        struct TrackRel: Encodable {
            let data: [TrackRef]
        }
        struct Rels: Encodable {
            let tracks: TrackRel
        }

        let attributes: Attrs
        let relationships: Rels?
    }

    struct AppendTracksPayload: Encodable {
        struct TrackRef: Encodable {
            let id: String
            let type: String
        }
        let data: [TrackRef]
    }

    struct SongRatingPayload: Encodable {
        struct Attrs: Encodable {
            let value: Int
        }
        let type = "ratings"
        let attributes: Attrs
    }

    static func mapSongOrItem(_ res: Resource) -> (summary: TrackSummary, artworkURL: URL?, catalogStoreID: String?) {
        let attrs = res.attributes
        let catalogRel = res.relationships?.catalog?.data.first
        let catalogAttrs = catalogRel?.attributes

        let resolvedCatalogID: String? = {
            if let cid = attrs?.playParams?.catalogId, MusicKitMusicService.isValidCatalogStoreSongID(cid) {
                return cid
            }
            if let relID = catalogRel?.id, MusicKitMusicService.isValidCatalogStoreSongID(relID) {
                return relID
            }
            if MusicKitMusicService.isValidCatalogStoreSongID(res.id) {
                return res.id
            }
            return nil
        }()

        let normalizedKind: String = {
            switch res.type {
            case "songs", "library-songs": return "song"
            case "albums", "library-albums": return "album"
            case "artists", "library-artists": return "artist"
            case "playlists", "library-playlists": return "playlist"
            case "stations": return "station"
            default: return res.type
            }
        }()

        let effectiveID = (normalizedKind == "playlist") ? res.id : (resolvedCatalogID ?? res.id)
        let title = attrs?.name ?? catalogAttrs?.name ?? ""
        let artist = attrs?.artistName ?? attrs?.curatorName ?? catalogAttrs?.artistName ?? (normalizedKind == "artist" ? title : "")
        let album = attrs?.albumName ?? catalogAttrs?.albumName ?? (normalizedKind == "album" ? title : "")
        let millis = attrs?.durationInMillis ?? catalogAttrs?.durationInMillis ?? 0
        let durationSeconds = max(0, Int((Double(millis) / 1000.0).rounded()))
        let url = attrs?.url ?? catalogAttrs?.url
        let isPlayable: Bool = {
            if normalizedKind == "artist" { return false }
            if normalizedKind == "song" {
                return resolvedCatalogID != nil
            }
            if normalizedKind == "album" {
                return resolvedCatalogID != nil || res.id.hasPrefix("l.")
            }
            return attrs?.playParams != nil || res.type.hasPrefix("library-")
        }()
        let isExplicit = (attrs?.contentRating ?? catalogAttrs?.contentRating) == "explicit"
        let artURL = attrs?.artwork?.resolvedURL() ?? catalogAttrs?.artwork?.resolvedURL()

        return (
            TrackSummary(
                id: effectiveID,
                kind: normalizedKind,
                title: title,
                artist: artist,
                album: album,
                duration_s: durationSeconds,
                url: url,
                playable: isPlayable,
                explicit: isExplicit
            ),
            artURL,
            resolvedCatalogID
        )
    }

    static func mapLibraryPlaylist(_ res: Resource) -> LibraryPlaylistSummary {
        let attrs = res.attributes
        return LibraryPlaylistSummary(
            id: res.id,
            kind: "playlist",
            title: attrs?.name ?? "未命名歌单",
            description: attrs?.description?.text ?? "",
            can_edit: attrs?.canEdit ?? true,
            playable: attrs?.playParams != nil || true
        )
    }
}

// MARK: - MusicKitMusicService M3 Extensions (T1 & T2)

extension MusicKitMusicService {
    public func historyRecent(limit: Int) async throws -> HistoryRecentResponse {
        _ = try requireAuthorizedStatus()
        let clamped = min(max(1, limit), ToolCatalog.maxSearchLimitPerType)

        var comps = URLComponents(string: "https://api.music.apple.com/v1/me/recent/played/tracks")!
        comps.queryItems = [URLQueryItem(name: "limit", value: "\(clamped)")]
        let (status, data) = try await sendWebRequest(url: comps.url!, method: .get, body: nil)

        if (200..<300).contains(status),
           let env = try? JSONDecoder().decode(AppleMusicWebCodec.DataEnvelope.self, from: data)
        {
            var items: [TrackSummary] = []
            for resource in env.data.prefix(clamped) {
                let mapped = AppleMusicWebCodec.mapSongOrItem(resource)
                if mapped.summary.kind == "song" {
                    if let cid = mapped.catalogStoreID {
                        cacheSong(id: cid, summary: mapped.summary, artworkURL: mapped.artworkURL)
                    }
                    items.append(mapped.summary)
                }
            }
            if !items.isEmpty {
                return HistoryRecentResponse(count: items.count, items: items)
            }
        } else if status == 401 || status == 403 {
            throw noCloudLibrarySubscriptionError()
        } else if status >= 500 {
            throw upstreamWebError(status: status, context: "history_recent")
        }

        // Native MusicKit fallback when Web API returns empty on fresh session
        if let nativeSongs = try? await Self.fetchNativeRecentlyPlayedSongs(limit: clamped), !nativeSongs.isEmpty {
            for (id, summary, artURL, artObj) in nativeSongs {
                cacheSong(id: id, summary: summary, artworkURL: artURL, musicArtwork: artObj)
            }
            let summaries = nativeSongs.map(\.1)
            return HistoryRecentResponse(count: summaries.count, items: summaries)
        }

        return HistoryRecentResponse(count: 0, items: [])
    }

    public func historyTop(limit: Int, artistName: String?) async throws -> HistoryTopResponse {
        _ = try requireAuthorizedStatus()
        let clamped = min(max(1, limit), ToolCatalog.maxSearchLimitPerType)

        // 1. Fetch recent played tracks + heavy-rotation containers to synthesize top songs & artists
        var tracksComps = URLComponents(string: "https://api.music.apple.com/v1/me/recent/played/tracks")!
        tracksComps.queryItems = [URLQueryItem(name: "limit", value: "25")]
        let (tracksStatus, tracksData) = try await sendWebRequest(url: tracksComps.url!, method: .get, body: nil)
        if tracksStatus == 401 || tracksStatus == 403 {
            throw noCloudLibrarySubscriptionError()
        }
        if tracksStatus >= 500 {
            throw upstreamWebError(status: tracksStatus, context: "history_top")
        }

        var topSongs: [TrackSummary] = []
        var artistCounts: [String: (count: Int, sample: TrackSummary)] = [:]

        if (200..<300).contains(tracksStatus),
           let env = try? JSONDecoder().decode(AppleMusicWebCodec.DataEnvelope.self, from: tracksData)
        {
            var seenSongIDs = Set<String>()
            for res in env.data {
                let mapped = AppleMusicWebCodec.mapSongOrItem(res)
                if mapped.summary.kind == "song" {
                    if let cid = mapped.catalogStoreID {
                        cacheSong(id: cid, summary: mapped.summary, artworkURL: mapped.artworkURL)
                    }
                    if seenSongIDs.insert(mapped.summary.id).inserted, topSongs.count < clamped {
                        topSongs.append(mapped.summary)
                    }
                    let artistKey = mapped.summary.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !artistKey.isEmpty {
                        let artistSummary = TrackSummary(
                            id: "artist:\(artistKey)",
                            kind: "artist",
                            title: artistKey,
                            artist: artistKey,
                            album: "",
                            duration_s: 0,
                            playable: false
                        )
                        let prev = artistCounts[artistKey]?.count ?? 0
                        artistCounts[artistKey] = (prev + 1, artistSummary)
                    }
                }
            }
        }

        var hrComps = URLComponents(string: "https://api.music.apple.com/v1/me/history/heavy-rotation")!
        hrComps.queryItems = [URLQueryItem(name: "limit", value: "\(min(10, clamped))")]
        if let (hrStatus, hrData) = try? await sendWebRequest(url: hrComps.url!, method: .get, body: nil),
           (200..<300).contains(hrStatus),
           let hrEnv = try? JSONDecoder().decode(AppleMusicWebCodec.DataEnvelope.self, from: hrData)
        {
            for res in hrEnv.data {
                let mapped = AppleMusicWebCodec.mapSongOrItem(res)
                let artistKey = mapped.summary.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                if !artistKey.isEmpty {
                    let artistSummary = TrackSummary(
                        id: "artist:\(artistKey)",
                        kind: "artist",
                        title: artistKey,
                        artist: artistKey,
                        album: "",
                        duration_s: 0,
                        playable: false
                    )
                    let prev = artistCounts[artistKey]?.count ?? 0
                    artistCounts[artistKey] = (prev + 2, artistSummary)
                }
            }
        }

        let topArtists = artistCounts.values
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.sample.title < rhs.sample.title
            }
            .prefix(clamped)
            .map(\.sample)

        // 2. Optional check whether a specific artist is in the user's personal library
        if let artistName, !artistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmed = artistName.trimmingCharacters(in: .whitespacesAndNewlines)
            let libSearch = try await librarySearch(text: trimmed, types: [.artist, .song], limit: 10)
            let lower = trimmed.lowercased()
            let matchedArtist: TrackSummary? = libSearch.items.first(where: {
                $0.kind == "artist" && $0.title.lowercased().contains(lower)
            }) ?? libSearch.items.first(where: {
                $0.kind == "song" && $0.artist.lowercased().contains(lower)
            }).map { song in
                TrackSummary(
                    id: "artist:\(song.artist)",
                    kind: "artist",
                    title: song.artist,
                    artist: song.artist,
                    album: "",
                    duration_s: 0,
                    playable: false
                )
            }

            return HistoryTopResponse(
                top_songs: topSongs,
                top_artists: Array(topArtists),
                queried_artist: trimmed,
                artist_in_library: matchedArtist != nil,
                matched_library_artist: matchedArtist
            )
        }

        return HistoryTopResponse(top_songs: topSongs, top_artists: Array(topArtists))
    }

    public func librarySearch(
        text: String,
        types: [LibrarySearchItemKind],
        limit: Int
    ) async throws -> LibrarySearchResponse {
        _ = try requireAuthorizedStatus()
        let clamped = min(max(1, limit), ToolCatalog.maxSearchLimitPerType)
        let apiTypes = types.map { kind -> String in
            switch kind {
            case .song: return "library-songs"
            case .album: return "library-albums"
            case .artist: return "library-artists"
            case .playlist: return "library-playlists"
            }
        }.joined(separator: ",")

        var comps = URLComponents(string: "https://api.music.apple.com/v1/me/library/search")!
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "term", value: text),
            URLQueryItem(name: "types", value: apiTypes),
            URLQueryItem(name: "limit", value: "\(clamped)")
        ]
        if types.contains(.song) {
            queryItems.append(URLQueryItem(name: "include[library-songs]", value: "catalog"))
        }
        if types.contains(.album) {
            queryItems.append(URLQueryItem(name: "include[library-albums]", value: "catalog"))
        }
        if types.contains(.artist) {
            queryItems.append(URLQueryItem(name: "include[library-artists]", value: "catalog"))
        }
        comps.queryItems = queryItems

        let (status, data) = try await sendWebRequest(url: comps.url!, method: .get, body: nil)
        if status == 401 || status == 403 {
            throw noCloudLibrarySubscriptionError()
        }
        if status == 404 || data.isEmpty {
            return LibrarySearchResponse(query: text, count: 0, items: [])
        }
        guard (200..<300).contains(status) else {
            throw upstreamWebError(status: status, context: "library_search")
        }

        let decoded = try? JSONDecoder().decode(AppleMusicWebCodec.SearchEnvelope.self, from: data)
        let resultsMap = decoded?.results ?? [:]
        var collected: [TrackSummary] = []

        for kind in types {
            let bucketKey: String = {
                switch kind {
                case .song: return "library-songs"
                case .album: return "library-albums"
                case .artist: return "library-artists"
                case .playlist: return "library-playlists"
                }
            }()
            for res in (resultsMap[bucketKey]?.data ?? []).prefix(clamped) {
                let mapped = AppleMusicWebCodec.mapSongOrItem(res)
                if let cid = mapped.catalogStoreID, mapped.summary.kind == "song" {
                    cacheSong(id: cid, summary: mapped.summary, artworkURL: mapped.artworkURL)
                }
                collected.append(mapped.summary)
            }
        }

        return LibrarySearchResponse(query: text, count: collected.count, items: collected)
    }

    public func libraryPlaylists(limit: Int) async throws -> LibraryPlaylistsResponse {
        _ = try requireAuthorizedStatus()
        let clamped = min(max(1, limit), 100)

        var comps = URLComponents(string: "https://api.music.apple.com/v1/me/library/playlists")!
        comps.queryItems = [URLQueryItem(name: "limit", value: "\(clamped)")]
        let (status, data) = try await sendWebRequest(url: comps.url!, method: .get, body: nil)
        if status == 401 || status == 403 {
            throw noCloudLibrarySubscriptionError()
        }
        if status == 404 || data.isEmpty {
            return LibraryPlaylistsResponse(count: 0, playlists: [])
        }
        guard (200..<300).contains(status) else {
            throw upstreamWebError(status: status, context: "library_playlists")
        }

        let decoded = try JSONDecoder().decode(AppleMusicWebCodec.DataEnvelope.self, from: data)
        let playlists = decoded.data.prefix(clamped).map(AppleMusicWebCodec.mapLibraryPlaylist)
        return LibraryPlaylistsResponse(count: playlists.count, playlists: playlists)
    }

    public func playlistCreate(
        name: String,
        description: String?,
        songIDs: [String]
    ) async throws -> PlaylistWriteResponse {
        _ = try requireAuthorizedStatus()
        let url = URL(string: "https://api.music.apple.com/v1/me/library/playlists")!

        let trackRefs = songIDs.map { id in
            AppleMusicWebCodec.CreatePlaylistPayload.TrackRef(
                id: id,
                type: id.hasPrefix("i.") ? "library-songs" : "songs"
            )
        }
        let payload = AppleMusicWebCodec.CreatePlaylistPayload(
            attributes: .init(name: name, description: description),
            relationships: trackRefs.isEmpty ? nil : .init(tracks: .init(data: trackRefs))
        )
        let body = try JSONEncoder().encode(payload)
        let (status, data) = try await sendWebRequest(url: url, method: .post, body: body)

        if status == 401 || status == 403 {
            throw noCloudLibrarySubscriptionError()
        }
        if status == 400 || status == 404 {
            throw AgentDJToolError(
                code: .notFound,
                message: "Apple Music rejected playlist creation (HTTP \(status)); one or more song_ids may be invalid.",
                hint: "Verify song_ids via catalog_search before calling playlist_create."
            )
        }
        guard (200..<300).contains(status) else {
            throw upstreamWebError(status: status, context: "playlist_create")
        }

        let created = try? JSONDecoder().decode(AppleMusicWebCodec.DataEnvelope.self, from: data).data.first
        let createdID = created?.id ?? ""
        let createdName = created?.attributes?.name ?? name
        return PlaylistWriteResponse(
            playlist_id: createdID,
            name: createdName,
            description: description,
            added_track_count: songIDs.count
        )
    }

    public func playlistAppend(
        playlistID: String,
        songIDs: [String]
    ) async throws -> PlaylistWriteResponse {
        _ = try requireAuthorizedStatus()
        guard !playlistID.hasPrefix("pl.") else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Cannot append songs to an Apple Music editorial playlist ('\(playlistID)').",
                hint: "Pass a personal library playlist ID ('p.*') from library_playlists or playlist_create."
            )
        }
        guard Self.isSafeLibraryIdentifier(playlistID) else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Invalid playlist_id format '\(playlistID)'.",
                hint: "Pass a valid playlist_id from library_playlists or playlist_create."
            )
        }

        let url = URL(string: "https://api.music.apple.com/v1/me/library/playlists/\(playlistID)/tracks")!
        let refs = songIDs.map { id in
            AppleMusicWebCodec.AppendTracksPayload.TrackRef(
                id: id,
                type: id.hasPrefix("i.") ? "library-songs" : "songs"
            )
        }
        let body = try JSONEncoder().encode(AppleMusicWebCodec.AppendTracksPayload(data: refs))
        let (status, _) = try await sendWebRequest(url: url, method: .post, body: body)

        if status == 401 || status == 403 {
            throw noCloudLibrarySubscriptionError()
        }
        if status == 404 {
            throw AgentDJToolError(
                code: .notFound,
                message: "Personal playlist '\(playlistID)' or one of the requested songs was not found.",
                hint: "Call library_playlists to verify playlist_id and catalog_search to verify song_ids."
            )
        }
        if status == 400 {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Apple Music rejected appending tracks to '\(playlistID)' (playlist may not be editable).",
                hint: "Choose a playlist with can_edit=true from library_playlists."
            )
        }
        guard (200..<300).contains(status) else {
            throw upstreamWebError(status: status, context: "playlist_append")
        }

        return PlaylistWriteResponse(
            playlist_id: playlistID,
            name: playlistID,
            description: nil,
            added_track_count: songIDs.count
        )
    }

    public func libraryAdd(
        itemIDs: [String],
        kind: LibraryAddItemKind?
    ) async throws -> LibraryAddResponse {
        _ = try requireAuthorizedStatus()
        var songs: [String] = []
        var albums: [String] = []
        var playlists: [String] = []

        for id in itemIDs {
            if let kind {
                switch kind {
                case .song: songs.append(id)
                case .album: albums.append(id)
                case .playlist: playlists.append(id)
                }
            } else if id.hasPrefix("pl.") {
                playlists.append(id)
            } else {
                songs.append(id)
            }
        }

        var comps = URLComponents(string: "https://api.music.apple.com/v1/me/library")!
        var queryItems: [URLQueryItem] = []
        if !songs.isEmpty {
            queryItems.append(URLQueryItem(name: "ids[songs]", value: songs.joined(separator: ",")))
        }
        if !albums.isEmpty {
            queryItems.append(URLQueryItem(name: "ids[albums]", value: albums.joined(separator: ",")))
        }
        if !playlists.isEmpty {
            queryItems.append(URLQueryItem(name: "ids[playlists]", value: playlists.joined(separator: ",")))
        }
        comps.queryItems = queryItems

        let (status, _) = try await sendWebRequest(url: comps.url!, method: .post, body: nil)
        if status == 401 || status == 403 {
            throw noCloudLibrarySubscriptionError()
        }
        if status == 404 || status == 400 {
            throw AgentDJToolError(
                code: .notFound,
                message: "One or more catalog IDs could not be added to the library (HTTP \(status)).",
                hint: "Pass valid catalog song, album, or 'pl.*' playlist IDs from catalog_search."
            )
        }
        guard (200..<300).contains(status) else {
            throw upstreamWebError(status: status, context: "library_add")
        }

        return LibraryAddResponse(added_count: itemIDs.count, item_ids: itemIDs)
    }

    public func songRate(
        songID: String,
        rating: SongRatingValue
    ) async throws -> SongRateResponse {
        _ = try requireAuthorizedStatus()
        guard Self.isSafeLibraryIdentifier(songID) else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Invalid song_id format '\(songID)'.",
                hint: "Pass a valid song ID from catalog_search or library_search."
            )
        }

        let resourcePath = songID.hasPrefix("i.") ? "library-songs" : "songs"
        let url = URL(string: "https://api.music.apple.com/v1/me/ratings/\(resourcePath)/\(songID)")!
        let body = try JSONEncoder().encode(
            AppleMusicWebCodec.SongRatingPayload(attributes: .init(value: rating.apiNumericValue))
        )
        let (status, _) = try await sendWebRequest(url: url, method: .put, body: body)

        if status == 401 || status == 403 {
            throw noCloudLibrarySubscriptionError()
        }
        if status == 404 || status == 400 {
            throw AgentDJToolError(
                code: .notFound,
                message: "Song '\(songID)' could not be rated (HTTP \(status)).",
                hint: "Pass a valid song_id from catalog_search or library_search."
            )
        }
        guard (200..<300).contains(status) else {
            throw upstreamWebError(status: status, context: "song_rate")
        }

        return SongRateResponse(song_id: songID, rating: rating.rawValue)
    }

    // MARK: - Personal Playlist ('p.*') Helpers for playlist_tracks & collection_play

    func fetchPersonalPlaylistTracks(playlistID: String, limit: Int) async throws -> PlaylistTracksResponse {
        let resolved = try await fetchPersonalPlaylistForPlayback(playlistID: playlistID, limit: limit)
        for (songID, summary, artURL, artObj) in resolved.cachedSongs {
            cacheSong(id: songID, summary: summary, artworkURL: artURL, musicArtwork: artObj)
        }
        return resolved.response
    }

    func fetchPersonalPlaylistForPlayback(
        playlistID: String,
        limit: Int
    ) async throws -> (response: PlaylistTracksResponse, cachedSongs: [(String, TrackSummary, URL?, Artwork?)]) {
        guard Self.isSafeLibraryIdentifier(playlistID) else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Invalid personal playlist_id '\(playlistID)'.",
                hint: "Call library_playlists first to inspect valid playlist IDs."
            )
        }

        let metaURL = URL(string: "https://api.music.apple.com/v1/me/library/playlists/\(playlistID)")!
        let (metaStatus, metaData) = try await sendWebRequest(url: metaURL, method: .get, body: nil)
        if metaStatus == 401 || metaStatus == 403 {
            throw noCloudLibrarySubscriptionError()
        }
        if metaStatus == 404 {
            throw AgentDJToolError(
                code: .notFound,
                message: "Personal playlist '\(playlistID)' was not found.",
                hint: "Call library_playlists to inspect available personal playlists."
            )
        }
        guard (200..<300).contains(metaStatus),
              let plResource = try? JSONDecoder().decode(AppleMusicWebCodec.DataEnvelope.self, from: metaData).data.first
        else {
            throw upstreamWebError(status: metaStatus, context: "playlist metadata")
        }

        let plLibSummary = AppleMusicWebCodec.mapLibraryPlaylist(plResource)
        let plSummary = TrackSummary(
            id: plLibSummary.id,
            kind: "playlist",
            title: plLibSummary.title,
            artist: "我的歌单",
            album: "",
            duration_s: 0,
            playable: true
        )

        var tracksComps = URLComponents(string: "https://api.music.apple.com/v1/me/library/playlists/\(playlistID)/tracks")!
        tracksComps.queryItems = [
            URLQueryItem(name: "limit", value: "\(min(max(1, limit), 100))"),
            URLQueryItem(name: "include", value: "catalog")
        ]
        let (trStatus, trData) = try await sendWebRequest(url: tracksComps.url!, method: .get, body: nil)
        if trStatus == 404 || trData.isEmpty {
            return (PlaylistTracksResponse(playlist: plSummary, track_count: 0, tracks: []), [])
        }
        guard (200..<300).contains(trStatus) else {
            throw upstreamWebError(status: trStatus, context: "playlist tracks")
        }

        let trEnv = try JSONDecoder().decode(AppleMusicWebCodec.DataEnvelope.self, from: trData)
        var tracks: [TrackSummary] = []
        var cachedSongs: [(String, TrackSummary, URL?, Artwork?)] = []
        for item in trEnv.data.prefix(limit) {
            let mapped = AppleMusicWebCodec.mapSongOrItem(item)
            tracks.append(mapped.summary)
            if let cid = mapped.catalogStoreID {
                cachedSongs.append((cid, mapped.summary, mapped.artworkURL, nil))
            }
        }

        return (
            PlaylistTracksResponse(playlist: plSummary, track_count: tracks.count, tracks: tracks),
            cachedSongs
        )
    }

    func fetchPersonalAlbumForPlayback(
        albumID: String
    ) async throws -> (response: AlbumTracksResponse, cachedSongs: [(String, TrackSummary, URL?, Artwork?)]) {
        guard Self.isSafeLibraryIdentifier(albumID) else {
            throw AgentDJToolError(
                code: .invalidArguments,
                message: "Invalid personal album_id '\(albumID)'.",
                hint: "Call library_search or catalog_search with types=[\"album\"] first."
            )
        }

        var metaComps = URLComponents(string: "https://api.music.apple.com/v1/me/library/albums/\(albumID)")!
        metaComps.queryItems = [URLQueryItem(name: "include", value: "catalog,tracks")]
        let (metaStatus, metaData) = try await sendWebRequest(url: metaComps.url!, method: .get, body: nil)
        if metaStatus == 401 || metaStatus == 403 {
            throw noCloudLibrarySubscriptionError()
        }
        if metaStatus == 404 {
            throw AgentDJToolError(
                code: .notFound,
                message: "Personal library album '\(albumID)' was not found.",
                hint: "Call library_search with types=[\"album\"] first."
            )
        }
        guard (200..<300).contains(metaStatus),
              let albResource = try? JSONDecoder().decode(AppleMusicWebCodec.DataEnvelope.self, from: metaData).data.first
        else {
            throw upstreamWebError(status: metaStatus, context: "library album")
        }

        let albMapped = AppleMusicWebCodec.mapSongOrItem(albResource)
        var tracksComps = URLComponents(string: "https://api.music.apple.com/v1/me/library/albums/\(albumID)/tracks")!
        tracksComps.queryItems = [
            URLQueryItem(name: "limit", value: "100"),
            URLQueryItem(name: "include", value: "catalog")
        ]
        let (trStatus, trData) = try await sendWebRequest(url: tracksComps.url!, method: .get, body: nil)
        var tracks: [TrackSummary] = []
        var cachedSongs: [(String, TrackSummary, URL?, Artwork?)] = []

        let rawTracks: [AppleMusicWebCodec.Resource]
        if (200..<300).contains(trStatus),
           let trEnv = try? JSONDecoder().decode(AppleMusicWebCodec.DataEnvelope.self, from: trData)
        {
            rawTracks = trEnv.data
        } else {
            rawTracks = albResource.relationships?.tracks?.data ?? []
        }

        for item in rawTracks {
            let mapped = AppleMusicWebCodec.mapSongOrItem(item)
            tracks.append(mapped.summary)
            if let cid = mapped.catalogStoreID {
                cachedSongs.append((cid, mapped.summary, mapped.artworkURL ?? albMapped.artworkURL, nil))
            }
        }

        return (
            AlbumTracksResponse(album: albMapped.summary, track_count: tracks.count, tracks: tracks),
            cachedSongs
        )
    }

    func resolveLibraryArtistReference(
        artistID: String
    ) async throws -> (catalogID: String?, fallbackName: String?) {
        guard Self.isSafeLibraryIdentifier(artistID) else { return (nil, nil) }
        var comps = URLComponents(string: "https://api.music.apple.com/v1/me/library/artists/\(artistID)")!
        comps.queryItems = [URLQueryItem(name: "include", value: "catalog")]
        let (status, data) = try await sendWebRequest(url: comps.url!, method: .get, body: nil)
        guard (200..<300).contains(status),
              let res = try? JSONDecoder().decode(AppleMusicWebCodec.DataEnvelope.self, from: data).data.first
        else {
            return (nil, nil)
        }
        let mapped = AppleMusicWebCodec.mapSongOrItem(res)
        return (mapped.catalogStoreID, mapped.summary.title.isEmpty ? nil : mapped.summary.title)
    }

    // MARK: - Internal Helpers

    public nonisolated static func isSafeLibraryIdentifier(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 128, id != ".", !id.contains("..") else { return false }
        return id.allSatisfy { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "." || ch == "-" || ch == "_")
        }
    }

    private func sendWebRequest(
        url: URL,
        method: AppleMusicHTTPMethod,
        body: Data?
    ) async throws -> (statusCode: Int, data: Data) {
        do {
            return try await webTransport.send(url: url, method: method, body: body)
        } catch let toolErr as AgentDJToolError {
            throw toolErr
        } catch {
            throw AgentDJToolError(
                code: .upstreamError,
                message: "Apple Music API request failed: \(error.localizedDescription)",
                hint: "Check network connectivity and retry."
            )
        }
    }

    private func noCloudLibrarySubscriptionError() -> AgentDJToolError {
        AgentDJToolError(
            code: .noSubscription,
            message: "Accessing or modifying iCloud Music Library requires an active Apple Music subscription.",
            hint: "Catalog search still works; tell the user an active Apple Music subscription with Sync Library is required."
        )
    }

    private func upstreamWebError(status: Int, context: String) -> AgentDJToolError {
        AgentDJToolError(
            code: .upstreamError,
            message: "Apple Music service returned HTTP \(status) during \(context).",
            hint: "Wait a moment and retry."
        )
    }

    private nonisolated static func fetchNativeRecentlyPlayedSongs(
        limit: Int
    ) async throws -> [(String, TrackSummary, URL?, Artwork?)] {
        var req = MusicRecentlyPlayedRequest<Song>()
        req.limit = limit
        let resp = try await req.response()
        return resp.items.prefix(limit).map { song in
            let s = mapSong(song)
            return (s.id, s, song.artwork?.url(width: 224, height: 224), song.artwork)
        }
    }
}
