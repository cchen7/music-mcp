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
    private var appNapActivity: NSObjectProtocol?
    private var activeSetTitle: String?
    private var lastEnqueuedTrack: TrackSummary?

    public init() {}

    public func playerStatus() async throws -> PlayerStatusSnapshot {
        let auth = MusicAuthorization.currentStatus
        guard auth == .authorized else {
            throw AgentDJToolError(
                code: .notAuthorized,
                message: "Apple Music authorization status is '\(describeAuth(auth))'.",
                hint: "Open AgentDJ in the macOS menu bar and complete '设置 Apple Music'."
            )
        }

        let player = ApplicationMusicPlayer.shared
        let state = describePlaybackStatus(player.state.playbackStatus)
        let elapsed = max(0, player.playbackTime)
        updateAppNapActivity(isPlaying: state == "playing")

        let currentTrack = mapEntry(player.queue.currentEntry) ?? (state == "stopped" ? nil : lastEnqueuedTrack)
        let shuffle = (player.state.shuffleMode == .songs)
        let repeatMode = describeRepeatMode(player.state.repeatMode)

        return PlayerStatusSnapshot(
            state: state,
            authorization_status: describeAuth(auth),
            set_title: activeSetTitle,
            current_track: currentTrack,
            elapsed_s: elapsed,
            shuffle: shuffle,
            repeat_mode: repeatMode,
            sleep_timer_remaining_s: nil
        )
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
        do {
            switch action {
            case .play:
                let sub = try await MusicSubscription.current
                guard sub.canPlayCatalogContent else {
                    throw AgentDJToolError(
                        code: .noSubscription,
                        message: "Current Apple ID cannot play Apple Music catalog content.",
                        hint: "Catalog search still works; tell the user an active Apple Music subscription is required to play."
                    )
                }
                try await player.play()
            case .pause:
                player.pause()
            case .next:
                try await player.skipToNextEntry()
            case .previous:
                try await player.skipToPreviousEntry()
            case .stop:
                player.stop()
                lastEnqueuedTrack = nil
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

        return try await playerStatus()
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
        let sub = try await MusicSubscription.current
        guard sub.canPlayCatalogContent else {
            throw AgentDJToolError(
                code: .noSubscription,
                message: "Current Apple ID cannot play Apple Music catalog content.",
                hint: "An active Apple Music subscription is required."
            )
        }
        activeSetTitle = "M0 第一首歌试听"
        lastEnqueuedTrack = try await Self.searchAndStartPlayback(term: term)
        return try await playerStatus()
    }

    private nonisolated static func searchAndStartPlayback(term: String) async throws -> TrackSummary {
        var search = MusicCatalogSearchRequest(term: term, types: [Song.self])
        search.limit = 5
        let response = try await search.response()
        guard let song = response.songs.first(where: { $0.playParameters != nil }) ?? response.songs.first else {
            throw AgentDJToolError(
                code: .notFound,
                message: "No playable catalog track found for '\(term)'.",
                hint: "Try another search query."
            )
        }
        let summary = TrackSummary(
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
        let player = ApplicationMusicPlayer.shared
        let usedStoreDescriptor = await CatalogStoreQueueBridge.setStoreQueue(storeIDs: [song.id.rawValue])
        if !usedStoreDescriptor {
            player.queue = [song]
        }
        try await player.play()
        return summary
    }
    #endif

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

    private func mapEntry(_ entry: ApplicationMusicPlayer.Queue.Entry?) -> TrackSummary? {
        guard let entry else { return nil }
        switch entry.item {
        case .song(let song):
            return TrackSummary(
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
        default:
            return TrackSummary(
                id: entry.id,
                kind: "entry",
                title: entry.title,
                artist: entry.subtitle ?? "",
                album: "",
                duration_s: 0,
                url: nil,
                playable: true,
                explicit: false
            )
        }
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
