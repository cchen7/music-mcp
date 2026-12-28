import Foundation
import MCPCore
import MediaPlayer
@preconcurrency import MusicKit
import ObjectiveC.runtime

/// Enqueues Apple Music catalog store IDs directly via `MPMusicPlayerStoreQueueDescriptor` on the
/// underlying `MPMusicPlayerController.applicationQueuePlayer` so `RemotePlayerService` uses
/// `MPCModelStorePlaybackItemsRequest` directly instead of `MPMusicPlayerPlayParametersQueueDescriptor`.
/// On macOS, `MPMusicPlayerPlayParametersQueueDescriptor` unconditionally initializes `ITLibrary`
/// (`MPiTunesLibraryObjectDatabase`), which stats user-imported local audio files in `~/Documents`,
/// `~/Desktop`, or `~/Downloads` and triggers unwanted macOS TCC folder permission prompts.
public enum CatalogStoreQueueBridge {
    public static var isAvailable: Bool {
        guard let player = underlyingMPController(),
              let descriptorClass = NSClassFromString("MPMusicPlayerStoreQueueDescriptor") as? NSObject.Type
        else {
            return false
        }
        let initStoreSel = NSSelectorFromString("initWithStoreIDs:")
        let setStoreSel = NSSelectorFromString("setQueueWithStoreIDs:")
        let setDescSel = NSSelectorFromString("setQueueWithDescriptor:")
        return descriptorClass.instancesRespond(to: initStoreSel)
            && (player.responds(to: setStoreSel) || player.responds(to: setDescSel))
    }

    @MainActor
    public static func setStoreQueue(storeIDs: [String]) -> Bool {
        guard !storeIDs.isEmpty,
              let player = underlyingMPController()
        else {
            return false
        }
        let setStoreSel = NSSelectorFromString("setQueueWithStoreIDs:")
        if player.responds(to: setStoreSel) {
            _ = player.perform(setStoreSel, with: storeIDs as NSArray)
            return true
        }
        guard let descriptor = makeStoreDescriptor(storeIDs: storeIDs) else {
            return false
        }
        let setDescSel = NSSelectorFromString("setQueueWithDescriptor:")
        guard player.responds(to: setDescSel) else { return false }
        _ = player.perform(setDescSel, with: descriptor)
        return true
    }

    @MainActor
    public static func insertStoreQueueNext(storeIDs: [String]) -> Bool {
        guard !storeIDs.isEmpty,
              let player = underlyingMPController(),
              let descriptor = makeStoreDescriptor(storeIDs: storeIDs)
        else {
            return false
        }
        let prependSel = NSSelectorFromString("prependQueueDescriptor:")
        guard player.responds(to: prependSel) else { return false }
        _ = player.perform(prependSel, with: descriptor)
        return true
    }

    @MainActor
    public static func appendStoreQueue(storeIDs: [String]) -> Bool {
        guard !storeIDs.isEmpty,
              let player = underlyingMPController(),
              let descriptor = makeStoreDescriptor(storeIDs: storeIDs)
        else {
            return false
        }
        let appendSel = NSSelectorFromString("appendQueueDescriptor:")
        guard player.responds(to: appendSel) else { return false }
        _ = player.perform(appendSel, with: descriptor)
        return true
    }

    public static func safeObjectIvar(from object: AnyObject, named ivarName: String) -> NSObject? {
        guard let cls: AnyClass = object_getClass(object),
              let ivar = class_getInstanceVariable(cls, ivarName),
              let encPtr = ivar_getTypeEncoding(ivar)
        else {
            return nil
        }
        let encoding = String(cString: encPtr)
        guard encoding.hasPrefix("@") else {
            return nil
        }
        return object_getIvar(object, ivar) as? NSObject
    }

    private static func underlyingMPController() -> NSObject? {
        guard let sup = Mirror(reflecting: ApplicationMusicPlayer.shared).superclassMirror,
              let wrapper = sup.children.first(where: { $0.label == "underlyingPlayerController" })?.value as? NSObject
        else {
            return nil
        }
        return safeObjectIvar(from: wrapper, named: "_underlyingPlayerController")
    }

    private static func makeStoreDescriptor(storeIDs: [String]) -> NSObject? {
        guard let classObj = NSClassFromString("MPMusicPlayerStoreQueueDescriptor") as? NSObject.Type,
              let metaClass = object_getClass(classObj)
        else {
            return nil
        }
        let allocSel = NSSelectorFromString("alloc")
        let initSel = NSSelectorFromString("initWithStoreIDs:")
        guard classObj.responds(to: allocSel),
              classObj.instancesRespond(to: initSel),
              let allocImp = class_getMethodImplementation(metaClass, allocSel),
              let initImp = class_getMethodImplementation(classObj, initSel)
        else {
            return nil
        }
        typealias AllocFn = @convention(c) (AnyClass, Selector) -> UnsafeMutableRawPointer?
        typealias InitFn = @convention(c) (UnsafeMutableRawPointer, Selector, NSArray) -> Unmanaged<NSObject>?
        let allocFn = unsafeBitCast(allocImp, to: AllocFn.self)
        guard let rawSelf = allocFn(classObj, allocSel) else {
            return nil
        }
        let initFn = unsafeBitCast(initImp, to: InitFn.self)
        return initFn(rawSelf, initSel, storeIDs as NSArray)?.takeRetainedValue()
    }
}

public actor MusicKitMusicService: MusicService {
    struct CachedSong: Sendable {
        let summary: TrackSummary
        let artworkURL: URL?
        let musicArtwork: Artwork?
    }

    var appNapActivity: NSObjectProtocol?
    var session = SetSession()
    var cachedSongsByID: [String: CachedSong] = [:]
    var cachedSongOrder: [String] = []
    var lastKnownCanPlayCatalog: Bool?
    var lastSubscriptionCheckAt: Date?
    var pendingExpectedSongID: String?
    var pendingTransitionUntil: Date?
    var forcedStateOverride: (state: String, until: Date)?
    var sleepTimerDeadline: Date?
    var sleepTimerEndOfTrackSongID: String?
    var sleepTimerTask: Task<Void, Never>?
    private var controllingHomePod = false
    let webTransport: any AppleMusicWebTransport
    let onAsyncStateChange: (@Sendable () -> Void)?

    public init(
        webTransport: any AppleMusicWebTransport = LiveAppleMusicWebTransport(),
        onAsyncStateChange: (@Sendable () -> Void)? = nil
    ) {
        self.webTransport = webTransport
        self.onAsyncStateChange = onAsyncStateChange
    }

    public func isAppleMusicAuthorized() async -> Bool {
        MusicAuthorization.currentStatus == .authorized
    }

    public nonisolated static func isValidCatalogStoreSongID(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { $0.isASCII && $0.isNumber }
    }

    public nonisolated static func stopSystemPlayerImmediately() {
        ApplicationMusicPlayer.shared.stop()
    }

    public func invalidateSubscriptionCache() {
        lastKnownCanPlayCatalog = nil
        lastSubscriptionCheckAt = nil
    }

    @MainActor
    public static func requestAuthorizationInteractively() async -> MusicAuthorization.Status {
        await MusicAuthorization.request()
    }

    public func catalogSearch(
        queries: [String],
        types: [CatalogItemKind],
        limitPerType: Int
    ) async throws -> CatalogSearchResponse {
        let auth = MusicAuthorization.currentStatus
        guard auth == .authorized else {
            throw AgentDJToolError(
                code: .notAuthorized,
                message: "Apple Music authorization status is '\(describeAuth(auth))'.",
                hint: "Open AgentDJ in the macOS menu bar and complete '设置 Apple Music'."
            )
        }

        let clampedLimit = min(max(1, limitPerType), ToolCatalog.maxSearchLimitPerType)
        let searchableTypes = Self.mapSearchableTypes(types)

        do {
            let indexedOutputs = try await withThrowingTaskGroup(
                of: (Int, String, [TrackSummary], [(String, TrackSummary, URL?, Artwork?)]).self
            ) { group in
                for (idx, query) in queries.enumerated() {
                    group.addTask {
                        try await Self.performSingleSearch(
                            index: idx,
                            query: query,
                            kinds: types,
                            searchableTypes: searchableTypes,
                            limit: clampedLimit
                        )
                    }
                }

                var collected: [(Int, String, [TrackSummary], [(String, TrackSummary, URL?, Artwork?)])] = []
                for try await entry in group {
                    collected.append(entry)
                }
                return collected.sorted { $0.0 < $1.0 }
            }

            var results: [CatalogQueryResult] = []
            for (_, query, items, songCacheItems) in indexedOutputs {
                for (id, summary, artURL, artObj) in songCacheItems {
                    cacheSong(id: id, summary: summary, artworkURL: artURL, musicArtwork: artObj)
                }
                results.append(CatalogQueryResult(query: query, items: items))
            }
            return CatalogSearchResponse(results: results)
        } catch let toolErr as AgentDJToolError {
            throw toolErr
        } catch {
            throw AgentDJToolError(
                code: .upstreamError,
                message: "Apple Music catalog search failed: \(error.localizedDescription)",
                hint: "Check network connectivity and retry with a simpler query."
            )
        }
    }

    public func queuePlay(
        songIDs: [String],
        position: QueuePosition,
        setTitle: String?,
        shuffle: Bool? = nil,
        clientName: String?
    ) async throws -> QueuePlayResponse {
        let auth = MusicAuthorization.currentStatus
        guard auth == .authorized else {
            throw AgentDJToolError(
                code: .notAuthorized,
                message: "Apple Music authorization status is '\(describeAuth(auth))'.",
                hint: "Open AgentDJ in the macOS menu bar and complete '设置 Apple Music'."
            )
        }

        let canPlay: Bool
        do {
            let sub = try await MusicSubscription.current
            canPlay = sub.canPlayCatalogContent
            lastKnownCanPlayCatalog = canPlay
            lastSubscriptionCheckAt = Date()
        } catch {
            throw AgentDJToolError(
                code: .upstreamError,
                message: "Unable to verify Apple Music subscription status: \(error.localizedDescription)",
                hint: "Ensure Apple Music is signed in and network is reachable, then retry."
            )
        }

        guard canPlay else {
            throw AgentDJToolError(
                code: .noSubscription,
                message: "Current Apple ID cannot play Apple Music catalog content.",
                hint: "Catalog search still works; tell the user an active Apple Music subscription is required to play."
            )
        }

        let resolvedSongs = try await resolveCatalogSongs(songIDs: songIDs)
        let resolvedIDs = resolvedSongs.map(\.summary.id)
        let newEntries = resolvedSongs.map { item in
            SetEntry(
                track: item.summary,
                artworkURL: item.artworkURL,
                musicArtwork: item.musicArtwork,
                sourceClient: clientName
            )
        }

        let player = ApplicationMusicPlayer.shared
        let currentStatus = effectivePlaybackStatus(player: player)
        let shouldStartFresh = (position == .now)
            || (currentStatus == "stopped")
            || session.entries.isEmpty

        do {
            if shouldStartFresh {
                clearEndOfTrackSleepTimerIfNeeded()
                player.state.shuffleMode = .off
                session.replaceQueue(
                    entries: newEntries,
                    setTitle: setTitle,
                    clientName: clientName,
                    shuffle: shuffle
                )
                let queuedStoreIDs = session.entries.map(\.track.id)
                let queuedViaStore = await CatalogStoreQueueBridge.setStoreQueue(storeIDs: queuedStoreIDs)
                guard queuedViaStore else {
                    session.clear()
                    throw AgentDJToolError(
                        code: .upstreamError,
                        message: "Catalog store queue bridge is unavailable on this macOS runtime.",
                        hint: "Restart AgentDJ and try again."
                    )
                }
                markPendingTransition(expectedSongID: session.entries.first?.track.id)
                setForcedState("playing", duration: 1.5)
                try await player.play()
                updateAppNapActivity(isPlaying: true)
            } else {
                switch position {
                case .now:
                    break
                case .next:
                    let inserted = await CatalogStoreQueueBridge.insertStoreQueueNext(storeIDs: resolvedIDs)
                    guard inserted else {
                        throw AgentDJToolError(
                            code: .upstreamError,
                            message: "Failed to insert catalog tracks after the current item.",
                            hint: "Try position='now' to start a new queue."
                        )
                    }
                    session.insertNext(entries: newEntries, setTitle: setTitle, clientName: clientName)
                case .end:
                    let appended = await CatalogStoreQueueBridge.appendStoreQueue(storeIDs: resolvedIDs)
                    guard appended else {
                        throw AgentDJToolError(
                            code: .upstreamError,
                            message: "Failed to append catalog tracks to the queue tail.",
                            hint: "Try position='now' to start a new queue."
                        )
                    }
                    session.appendEnd(entries: newEntries, setTitle: setTitle, clientName: clientName)
                }
            }
        } catch let toolErr as AgentDJToolError {
            throw toolErr
        } catch {
            throw AgentDJToolError(
                code: .upstreamError,
                message: "Failed to enqueue and play requested tracks: \(error.localizedDescription)",
                hint: "Verify network connectivity and Apple Music sign-in, then retry."
            )
        }

        let snap = try await playerStatus()
        return QueuePlayResponse(
            status: snap,
            enqueued_count: newEntries.count,
            position: position.rawValue,
            resolved_song_ids: resolvedIDs
        )
    }

    public func playerStatus() async throws -> PlayerStatusSnapshot {
        let auth = MusicAuthorization.currentStatus
        guard auth == .authorized else {
            throw AgentDJToolError(
                code: .notAuthorized,
                message: "Apple Music authorization status is '\(describeAuth(auth))'.",
                hint: "Open AgentDJ in the macOS menu bar and complete '设置 Apple Music'."
            )
        }

        let snap = computeAuthorizedSnapshot(auth: auth)
        await syncNowPlaying(snapshot: snap)
        return snap
    }

    public func playerControl(action: PlaybackAction) async throws -> PlayerStatusSnapshot {
        let auth = MusicAuthorization.currentStatus
        guard auth == .authorized else {
            throw AgentDJToolError(
                code: .notAuthorized,
                message: "Cannot execute '\(action.rawValue)' while Apple Music authorization is '\(describeAuth(auth))'.",
                hint: "Open AgentDJ in the macOS menu bar and complete '设置 Apple Music'."
            )
        }

        let player = ApplicationMusicPlayer.shared
        let repeatAll = (player.state.repeatMode == .all)
        let elapsedBefore = max(0, player.playbackTime)
        let previousIndex = session.currentIndex
        do {
            switch action {
            case .play:
                let sub = try await MusicSubscription.current
                lastKnownCanPlayCatalog = sub.canPlayCatalogContent
                lastSubscriptionCheckAt = Date()
                guard sub.canPlayCatalogContent else {
                    throw AgentDJToolError(
                        code: .noSubscription,
                        message: "Current Apple ID cannot play Apple Music catalog content.",
                        hint: "Catalog search still works; tell the user an active Apple Music subscription is required to play."
                    )
                }
                setForcedState("playing", duration: 1.5)
                try await player.play()
                resumeEndOfTrackCountdownIfNeeded(player: player)
            case .pause:
                suspendEndOfTrackCountdownOnPause()
                setForcedState("paused", duration: 1.5)
                player.pause()
            case .next:
                clearEndOfTrackSleepTimerIfNeeded()
                let target = session.stepNext(repeatAll: repeatAll)
                markPendingTransition(expectedSongID: target?.track.id)
                do {
                    try await player.skipToNextEntry()
                } catch {
                    clearPendingTransition()
                    session.restoreCurrentIndex(previousIndex)
                    throw error
                }
            case .previous:
                if elapsedBefore <= 3.0 {
                    clearEndOfTrackSleepTimerIfNeeded()
                }
                let target = session.stepPrevious(elapsedBeforeSkip: elapsedBefore, repeatAll: repeatAll)
                markPendingTransition(expectedSongID: target?.track.id)
                do {
                    try await player.skipToPreviousEntry()
                    if elapsedBefore > 3.0 {
                        resumeEndOfTrackCountdownIfNeeded(player: player, overrideElapsed: 0)
                    }
                } catch {
                    clearPendingTransition()
                    session.restoreCurrentIndex(previousIndex)
                    throw error
                }
            case .stop:
                cancelSleepTimerInternal()
                clearPendingTransition()
                setForcedState("stopped", duration: 2.0)
                player.pause()
                player.stop()
                session.clear()
                updateAppNapActivity(isPlaying: false)
            }
        } catch let toolErr as AgentDJToolError {
            throw toolErr
        } catch {
            throw AgentDJToolError(
                code: .upstreamError,
                message: "MusicKit player action '\(action.rawValue)' failed: \(error.localizedDescription)",
                hint: "Verify Apple Music is signed in and has items in queue, then retry."
            )
        }

        let snap = computeAuthorizedSnapshot(auth: auth)
        await syncNowPlaying(snapshot: snap)
        return snap
    }

    public func shutdownPlayback() async {
        cancelSleepTimerInternal()
        clearPendingTransition()
        session.clear()
        updateAppNapActivity(isPlaying: false)
        ApplicationMusicPlayer.shared.stop()
        await MainActor.run {
            SystemNowPlayingCoordinator.shared.clearAndUnbind()
        }
    }

    public func uiState() async -> ResidentUIState {
        let auth = MusicAuthorization.currentStatus
        let authString = describeAuth(auth)
        guard auth == .authorized else {
            return ResidentUIState(
                authorizationStatus: authString,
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

        let now = Date()
        let shouldProbeSubscription = (lastKnownCanPlayCatalog != true)
            && (lastSubscriptionCheckAt == nil || now.timeIntervalSince(lastSubscriptionCheckAt!) >= 15)
        if shouldProbeSubscription {
            lastSubscriptionCheckAt = now
            if let sub = try? await MusicSubscription.current {
                lastKnownCanPlayCatalog = sub.canPlayCatalogContent
            }
        }

        let snap = computeAuthorizedSnapshot(auth: auth)
        await syncNowPlaying(snapshot: snap)
        let liveEntry = ApplicationMusicPlayer.shared.queue.currentEntry
        let fallbackURL = extractEntryArtworkURL(liveEntry)
        let fallbackArt = extractEntryMusicArtwork(liveEntry)
        let artworkURL = session.currentEntry?.artworkURL ?? fallbackURL
        let musicArt = session.currentEntry?.musicArtwork ?? fallbackArt

        return ResidentUIState(
            authorizationStatus: authString,
            canPlayCatalog: lastKnownCanPlayCatalog,
            playbackState: snap.state,
            setTitle: snap.set_title,
            lastClientName: snap.state == "stopped" ? nil : session.lastClientName,
            lastModifiedAt: snap.state == "stopped" ? nil : session.lastModifiedAt,
            currentTrack: snap.current_track,
            currentArtworkURL: snap.state == "stopped" ? nil : artworkURL,
            currentMusicArtwork: snap.state == "stopped" ? nil : musicArt,
            elapsedSeconds: snap.elapsed_s,
            queuePosition: snap.queue_position,
            queueCount: snap.queue_count,
            upNextEntries: snap.state == "stopped" ? [] : session.upNextEntries,
            upNextDurationSeconds: snap.state == "stopped" ? 0 : session.upNextDurationSeconds,
            shuffle: snap.shuffle,
            repeatMode: snap.repeat_mode,
            sleepTimerRemainingSeconds: snap.sleep_timer_remaining_s,
            sleepTimerEndOfTrack: sleepTimerEndOfTrackSongID != nil
        )
    }

    #if DEBUG
    public func playCatalogDemo(term: String = "Miles Davis Blue in Green") async throws -> PlayerStatusSnapshot {
        let auth = await ensureAuthorizedIfPossible()
        guard auth == .authorized else {
            throw AgentDJToolError(
                code: .notAuthorized,
                message: "Apple Music authorization status is '\(describeAuth(auth))'.",
                hint: "Allow Apple Music access in the macOS prompt or System Settings."
            )
        }
        let searchResp = try await catalogSearch(queries: [term], types: [.song], limitPerType: 5)
        guard let song = searchResp.results.first?.items.first(where: \.playable) ?? searchResp.results.first?.items.first else {
            throw AgentDJToolError(
                code: .notFound,
                message: "No playable catalog track found for '\(term)'.",
                hint: "Try another search query."
            )
        }
        let playResp = try await queuePlay(
            songIDs: [song.id],
            position: .now,
            setTitle: "M0 第一首歌试听",
            clientName: nil
        )
        return playResp.status
    }
    #endif

    func markPendingTransition(expectedSongID: String?) {
        pendingExpectedSongID = expectedSongID
        pendingTransitionUntil = expectedSongID == nil ? nil : Date().addingTimeInterval(1.5)
    }

    func clearPendingTransition() {
        pendingExpectedSongID = nil
        pendingTransitionUntil = nil
    }

    func setForcedState(_ state: String, duration: TimeInterval) {
        forcedStateOverride = (state, Date().addingTimeInterval(duration))
    }

    func effectivePlaybackStatus(player: ApplicationMusicPlayer) -> String {
        let live = describePlaybackStatus(player.state.playbackStatus)
        if let override = forcedStateOverride {
            if Date() >= override.until || live == override.state {
                forcedStateOverride = nil
            } else {
                return override.state
            }
        }
        return live
    }

    func syncNowPlaying(snapshot: PlayerStatusSnapshot) async {
        await MainActor.run {
            SystemNowPlayingCoordinator.shared.sync(snapshot: snapshot)
        }
    }

    func cancelSleepTimerInternal() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerDeadline = nil
        sleepTimerEndOfTrackSongID = nil
    }

    func clearEndOfTrackSleepTimerIfNeeded() {
        guard sleepTimerEndOfTrackSongID != nil else { return }
        sleepTimerEndOfTrackSongID = nil
        if sleepTimerDeadline == nil {
            sleepTimerTask?.cancel()
            sleepTimerTask = nil
        }
    }

    func suspendEndOfTrackCountdownOnPause() {
        guard sleepTimerEndOfTrackSongID != nil, sleepTimerDeadline == nil else { return }
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
    }

    func resumeEndOfTrackCountdownIfNeeded(player: ApplicationMusicPlayer, overrideElapsed: Double? = nil) {
        guard let endSongID = sleepTimerEndOfTrackSongID,
              sleepTimerDeadline == nil,
              let current = session.currentEntry?.track,
              current.id == endSongID,
              current.duration_s > 0
        else {
            return
        }
        let elapsed = overrideElapsed ?? max(0, player.playbackTime)
        let rem = max(0.5, Double(current.duration_s) - elapsed)
        armSleepTimerCountdownInternal(seconds: rem)
    }

    func computeAuthorizedSnapshot(auth: MusicAuthorization.Status) -> PlayerStatusSnapshot {
        let player = ApplicationMusicPlayer.shared
        var state = effectivePlaybackStatus(player: player)
        let elapsed = max(0, player.playbackTime)

        let liveEntry = player.queue.currentEntry
        let liveSong = mapHydratedSongEntry(liveEntry)
        let liveArtwork = extractEntryArtworkURL(liveEntry)

        let inTransitionGrace: Bool = {
            guard let until = pendingTransitionUntil, Date() < until else {
                clearPendingTransition()
                return false
            }
            if let expected = pendingExpectedSongID, liveSong?.id == expected {
                clearPendingTransition()
                return false
            }
            return true
        }()

        // If end_of_track sleep timer was armed for a song and playback auto-advanced to the next song, pause immediately!
        if let targetEndSongID = sleepTimerEndOfTrackSongID,
           let liveID = liveSong?.id,
           !inTransitionGrace,
           liveID != targetEndSongID
        {
            player.pause()
            setForcedState("paused", duration: 1.5)
            state = "paused"
            cancelSleepTimerInternal()
        }

        if let liveID = liveSong?.id, state != "stopped", !inTransitionGrace {
            session.reconcileCurrentSongID(liveID, fallbackArtworkURL: liveArtwork)
        }

        updateAppNapActivity(isPlaying: state == "playing")

        let currentTrack: TrackSummary?
        if state == "stopped" {
            currentTrack = nil
        } else if inTransitionGrace, let expectedTrack = session.currentEntry?.track {
            currentTrack = expectedTrack
        } else if let liveSong {
            if let sessionTrack = session.currentEntry?.track, sessionTrack.id == liveSong.id {
                currentTrack = sessionTrack
            } else {
                currentTrack = liveSong
            }
        } else if let sessionTrack = session.currentEntry?.track {
            currentTrack = sessionTrack
        } else {
            currentTrack = mapFallbackEntry(liveEntry)
        }

        let artworkURLString: String? = {
            guard state != "stopped",
                  let candidate = session.currentEntry?.artworkURL ?? liveArtwork,
                  let scheme = candidate.scheme?.lowercased(),
                  scheme == "https" || scheme == "http"
            else {
                return nil
            }
            return candidate.absoluteString
        }()

        let effectiveElapsed = state == "stopped" ? 0 : (inTransitionGrace ? 0 : elapsed)
        let sleepRemaining: Int? = {
            if let endSongID = sleepTimerEndOfTrackSongID {
                guard state != "stopped", let track = currentTrack, track.id == endSongID, track.duration_s > 0 else {
                    return nil
                }
                return max(0, Int(ceil(Double(track.duration_s) - effectiveElapsed)))
            }
            guard let deadline = sleepTimerDeadline else { return nil }
            let diff = deadline.timeIntervalSinceNow
            if diff <= 0 { return nil }
            return Int(ceil(diff))
        }()

        let shuffle = session.isShuffleEnabled
        let repeatMode = describeRepeatMode(player.state.repeatMode)

        return PlayerStatusSnapshot(
            state: state,
            authorization_status: describeAuth(auth),
            set_title: state == "stopped" ? nil : session.title,
            current_track: currentTrack,
            artwork_url: artworkURLString,
            elapsed_s: effectiveElapsed,
            queue_position: state == "stopped" ? nil : session.oneBasedPosition,
            queue_count: state == "stopped" ? nil : session.count,
            shuffle: shuffle,
            repeat_mode: repeatMode,
            sleep_timer_remaining_s: sleepRemaining
        )
    }

    func cacheSong(
        id: String,
        summary: TrackSummary,
        artworkURL: URL?,
        musicArtwork: Artwork? = nil
    ) {
        if cachedSongsByID[id] == nil {
            cachedSongOrder.append(id)
            if cachedSongOrder.count > 500, let oldest = cachedSongOrder.first {
                cachedSongOrder.removeFirst()
                cachedSongsByID.removeValue(forKey: oldest)
            }
        }
        cachedSongsByID[id] = CachedSong(
            summary: summary,
            artworkURL: artworkURL,
            musicArtwork: musicArtwork
        )
    }

    public func homePodPlay(songIDs: [String], speaker: String?, replacePlaying: Bool, volume: Int? = nil) async throws -> HomePodReceipt {
        try await controlHomePod(speaker) {
            try HomePodEndpoint.validateCatalogIDs(songIDs)
            try await requireActiveSubscription()
            let ids = try await resolveCatalogSongs(songIDs: songIDs).map { $0.summary.id }
            return .play(ids, replace: replacePlaying, volume: volume)
        }
    }

    public func homePodPause(speaker: String?) async throws -> HomePodReceipt {
        try await controlHomePod(speaker) { .pause }
    }

    public func homePodVolume(speaker: String?, change: HomePodVolume) async throws -> HomePodReceipt {
        try await controlHomePod(speaker) { .volume(change) }
    }

    private func controlHomePod(_ speaker: String?, operation: () async throws -> HomePodRequest) async throws -> HomePodReceipt {
        _ = try requireAuthorizedStatus()
        let name = try HomePodSelection.resolve(speaker, fallback: HomePodSelection.storedName())
        guard !controllingHomePod else {
            throw AgentDJToolError(code: .appUnavailable, message: "Another HomePod request is in progress.",
                                   hint: "Wait for that request to finish before sending another one.")
        }
        controllingHomePod = true
        defer { controllingHomePod = false }
        let request = try await operation()
        return try await request.perform(on: name)
    }

    private func resolveCatalogSongs(songIDs: [String]) async throws -> [CachedSong] {
        let uncachedNumericIDs = Array(
            Set(songIDs.filter { id in
                guard Self.isValidCatalogStoreSongID(id) else { return false }
                guard let cached = cachedSongsByID[id] else { return true }
                return !cached.summary.playable
            })
        )

        if !uncachedNumericIDs.isEmpty {
            let fetched = try await Self.fetchCatalogSongsBatch(ids: uncachedNumericIDs)
            for (id, summary, artURL, artObj) in fetched {
                cacheSong(id: id, summary: summary, artworkURL: artURL, musicArtwork: artObj)
            }
        }

        var ordered: [CachedSong] = []
        for requestedID in songIDs {
            guard Self.isValidCatalogStoreSongID(requestedID) else {
                throw AgentDJToolError(
                    code: .notFound,
                    message: "Catalog song id '\(requestedID)' was not found.",
                    hint: "Use catalog_search to find valid numeric song IDs for the requested player."
                )
            }
            if let hit = cachedSongsByID[requestedID], hit.summary.playable {
                ordered.append(hit)
                continue
            }
            if let eq = try await Self.fetchEquivalentSong(foreignID: requestedID) {
                cacheSong(id: eq.0, summary: eq.1, artworkURL: eq.2, musicArtwork: eq.3)
                cacheSong(id: requestedID, summary: eq.1, artworkURL: eq.2, musicArtwork: eq.3)
                guard eq.1.playable else {
                    throw AgentDJToolError(
                        code: .notInRegion,
                        message: "Song '\(eq.1.title)' (\(requestedID)) is not playable in the user's region.",
                        hint: "Run catalog_search to find playable alternatives in the user's storefront."
                    )
                }
                ordered.append(CachedSong(summary: eq.1, artworkURL: eq.2, musicArtwork: eq.3))
                continue
            }
            if let unplayable = cachedSongsByID[requestedID] {
                throw AgentDJToolError(
                    code: .notInRegion,
                    message: "Song '\(unplayable.summary.title)' (\(requestedID)) is not playable in the user's region.",
                    hint: "Run catalog_search to find playable alternatives in the user's storefront."
                )
            }
            throw AgentDJToolError(
                code: .notFound,
                message: "Catalog song id '\(requestedID)' was not found.",
                hint: "Use catalog_search to find valid song IDs for the requested player."
            )
        }
        return ordered
    }

    private nonisolated static func mapSearchableTypes(_ kinds: [CatalogItemKind]) -> [any MusicCatalogSearchable.Type] {
        var result: [any MusicCatalogSearchable.Type] = []
        for kind in kinds {
            switch kind {
            case .song: result.append(Song.self)
            case .album: result.append(Album.self)
            case .artist: result.append(Artist.self)
            case .playlist: result.append(Playlist.self)
            case .station: result.append(Station.self)
            }
        }
        return result.isEmpty ? [Song.self] : result
    }

    private nonisolated static func performSingleSearch(
        index: Int,
        query: String,
        kinds: [CatalogItemKind],
        searchableTypes: [any MusicCatalogSearchable.Type],
        limit: Int
    ) async throws -> (Int, String, [TrackSummary], [(String, TrackSummary, URL?, Artwork?)]) {
        var request = MusicCatalogSearchRequest(term: query, types: searchableTypes)
        request.limit = limit
        let response = try await request.response()

        var items: [TrackSummary] = []
        var songCache: [(String, TrackSummary, URL?, Artwork?)] = []

        for kind in kinds {
            switch kind {
            case .song:
                for song in response.songs.prefix(limit) {
                    let summary = mapSong(song)
                    let art = song.artwork?.url(width: 224, height: 224)
                    items.append(summary)
                    songCache.append((summary.id, summary, art, song.artwork))
                }
            case .album:
                for album in response.albums.prefix(limit) {
                    items.append(
                        TrackSummary(
                            id: album.id.rawValue,
                            kind: "album",
                            title: album.title,
                            artist: album.artistName,
                            album: album.title,
                            duration_s: 0,
                            url: album.url?.absoluteString,
                            playable: album.playParameters != nil,
                            explicit: album.contentRating == .explicit
                        )
                    )
                }
            case .artist:
                for artist in response.artists.prefix(limit) {
                    items.append(
                        TrackSummary(
                            id: artist.id.rawValue,
                            kind: "artist",
                            title: artist.name,
                            artist: artist.name,
                            album: "",
                            duration_s: 0,
                            url: artist.url?.absoluteString,
                            playable: false,
                            explicit: false
                        )
                    )
                }
            case .playlist:
                for playlist in response.playlists.prefix(limit) {
                    items.append(
                        TrackSummary(
                            id: playlist.id.rawValue,
                            kind: "playlist",
                            title: playlist.name,
                            artist: playlist.curatorName ?? "",
                            album: "",
                            duration_s: 0,
                            url: playlist.url?.absoluteString,
                            playable: playlist.playParameters != nil,
                            explicit: false
                        )
                    )
                }
            case .station:
                for station in response.stations.prefix(limit) {
                    items.append(
                        TrackSummary(
                            id: station.id.rawValue,
                            kind: "station",
                            title: station.name,
                            artist: station.stationProviderName ?? "",
                            album: "",
                            duration_s: 0,
                            url: station.url?.absoluteString,
                            playable: station.playParameters != nil,
                            explicit: station.contentRating == .explicit
                        )
                    )
                }
            }
        }
        return (index, query, items, songCache)
    }

    private nonisolated static func fetchCatalogSongsBatch(
        ids: [String]
    ) async throws -> [(String, TrackSummary, URL?, Artwork?)] {
        let validIDs = ids.filter { isValidCatalogStoreSongID($0) }
        guard !validIDs.isEmpty else { return [] }

        var collected: [(String, TrackSummary, URL?, Artwork?)] = []
        let chunkSize = 25
        var start = 0
        while start < validIDs.count {
            let slice = Array(validIDs[start..<min(start + chunkSize, validIDs.count)])
            start += chunkSize
            let musicIDs = slice.map { MusicItemID($0) }
            let request = MusicCatalogResourceRequest<Song>(matching: \.id, memberOf: musicIDs)
            do {
                let response = try await request.response()
                for song in response.items {
                    let summary = mapSong(song)
                    let art = song.artwork?.url(width: 224, height: 224)
                    collected.append((summary.id, summary, art, song.artwork))
                }
            } catch let dataError as MusicDataRequest.Error {
                if dataError.status == 404 {
                    continue
                }
                if dataError.status == 400, slice.count > 1 {
                    for singleID in slice {
                        let singleReq = MusicCatalogResourceRequest<Song>(
                            matching: \.id,
                            equalTo: MusicItemID(singleID)
                        )
                        if let singleResp = try? await singleReq.response(),
                           let song = singleResp.items.first
                        {
                            let summary = mapSong(song)
                            collected.append((summary.id, summary, song.artwork?.url(width: 224, height: 224), song.artwork))
                        }
                    }
                    continue
                }
                if dataError.status == 400 {
                    continue
                }
                throw dataError
            }
        }
        return collected
    }

    private nonisolated static func fetchEquivalentSong(
        foreignID: String
    ) async throws -> (String, TrackSummary, URL?, Artwork?)? {
        guard let storefront = try? await MusicDataRequest.currentCountryCode,
              !storefront.isEmpty
        else {
            return nil
        }
        var comps = URLComponents(string: "https://api.music.apple.com/v1/catalog/\(storefront)/songs")
        comps?.queryItems = [URLQueryItem(name: "filter[equivalents]", value: foreignID)]
        guard let url = comps?.url else { return nil }
        guard let dataResp = try? await MusicDataRequest(urlRequest: URLRequest(url: url)).response(),
              dataResp.urlResponse.statusCode == 200
        else {
            return nil
        }
        struct SongsEnvelope: Decodable {
            let data: [Song]
        }
        guard let decoded = try? JSONDecoder().decode(SongsEnvelope.self, from: dataResp.data),
              let first = decoded.data.first(where: { $0.playParameters != nil }) ?? decoded.data.first
        else {
            return nil
        }
        let summary = mapSong(first)
        return (summary.id, summary, first.artwork?.url(width: 224, height: 224), first.artwork)
    }

    nonisolated static func mapSong(_ song: Song) -> TrackSummary {
        TrackSummary(
            id: song.id.rawValue,
            kind: "song",
            title: song.title,
            artist: song.artistName,
            album: song.albumTitle ?? "",
            duration_s: Int((song.duration ?? 0).rounded()),
            url: song.url?.absoluteString,
            playable: song.playParameters != nil,
            explicit: song.contentRating == .explicit
        )
    }

    func updateAppNapActivityInternal(isPlaying: Bool) {
        updateAppNapActivity(isPlaying: isPlaying)
    }

    func describeAuthInternal(_ status: MusicAuthorization.Status) -> String {
        describeAuth(status)
    }

    func describePlaybackStatusInternal(_ status: MusicKit.MusicPlayer.PlaybackStatus) -> String {
        describePlaybackStatus(status)
    }

    private func extractEntryArtworkURL(_ entry: ApplicationMusicPlayer.Queue.Entry?) -> URL? {
        guard let entry else { return nil }
        if case .some(.song(let song)) = entry.item {
            return song.artwork?.url(width: 224, height: 224)
        }
        return entry.artwork?.url(width: 224, height: 224)
    }

    private func extractEntryMusicArtwork(_ entry: ApplicationMusicPlayer.Queue.Entry?) -> Artwork? {
        guard let entry else { return nil }
        if case .some(.song(let song)) = entry.item {
            return song.artwork ?? entry.artwork
        }
        return entry.artwork
    }

    private func ensureAuthorizedIfPossible() async -> MusicAuthorization.Status {
        let current = MusicAuthorization.currentStatus
        if current == .notDetermined {
            return await MusicAuthorization.request()
        }
        return current
    }

    private func updateAppNapActivity(isPlaying: Bool) {
        if isPlaying {
            if appNapActivity == nil {
                appNapActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiatedAllowingIdleSystemSleep],
                    reason: "AgentDJ continuous Apple Music playback"
                )
            }
        } else if let token = appNapActivity {
            ProcessInfo.processInfo.endActivity(token)
            appNapActivity = nil
        }
    }

    private func mapHydratedSongEntry(_ entry: ApplicationMusicPlayer.Queue.Entry?) -> TrackSummary? {
        guard let entry, case .some(.song(let song)) = entry.item else {
            return nil
        }
        return Self.mapSong(song)
    }

    private func mapFallbackEntry(_ entry: ApplicationMusicPlayer.Queue.Entry?) -> TrackSummary? {
        guard let entry, !entry.title.isEmpty else { return nil }
        return TrackSummary(
            id: entry.id,
            kind: "song",
            title: entry.title,
            artist: entry.subtitle ?? "",
            album: "",
            duration_s: 0,
            url: nil,
            playable: true,
            explicit: false
        )
    }

    private func describeAuth(_ status: MusicAuthorization.Status) -> String {
        switch status {
        case .notDetermined: return "notDetermined"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .authorized: return "authorized"
        @unknown default: return "unknown"
        }
    }

    private func describePlaybackStatus(_ status: MusicKit.MusicPlayer.PlaybackStatus) -> String {
        switch status {
        case .playing: return "playing"
        case .paused: return "paused"
        case .stopped: return "stopped"
        case .interrupted: return "paused"
        case .seekingForward, .seekingBackward: return "playing"
        @unknown default: return "stopped"
        }
    }

    private func describeRepeatMode(_ mode: MusicKit.MusicPlayer.RepeatMode?) -> String {
        switch mode {
        case .some(.one): return "one"
        case .some(.all): return "all"
        default: return "off"
        }
    }
}
