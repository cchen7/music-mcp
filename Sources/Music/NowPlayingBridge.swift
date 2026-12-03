import Foundation
import MCPCore
import MediaPlayer

@MainActor
public final class SystemNowPlayingCoordinator {
    public static let shared = SystemNowPlayingCoordinator()

    private var commandTargets: [(MPRemoteCommand, Any)] = []
    private var isBound = false

    private init() {}

    public func bind(
        service: any MusicService,
        onRemoteActionCompleted: (@Sendable () -> Void)? = nil
    ) {
        unbind()
        let center = MPRemoteCommandCenter.shared()

        let register: (MPRemoteCommand, @escaping @Sendable () async -> Void) -> Void = { [weak self] cmd, work in
            cmd.isEnabled = true
            let token = cmd.addTarget { _ in
                Task {
                    await work()
                    onRemoteActionCompleted?()
                }
                return .success
            }
            self?.commandTargets.append((cmd, token))
        }

        register(center.playCommand) {
            _ = try? await service.playerControl(action: .play)
        }
        register(center.pauseCommand) {
            _ = try? await service.playerControl(action: .pause)
        }
        register(center.togglePlayPauseCommand) {
            let state = await service.uiState().playbackState
            let action: PlaybackAction = (state == "playing") ? .pause : .play
            _ = try? await service.playerControl(action: action)
        }
        register(center.nextTrackCommand) {
            _ = try? await service.playerControl(action: .next)
        }
        register(center.previousTrackCommand) {
            _ = try? await service.playerControl(action: .previous)
        }

        isBound = true
    }

    public func sync(snapshot: PlayerStatusSnapshot) {
        let infoCenter = MPNowPlayingInfoCenter.default()
        guard let track = snapshot.current_track, snapshot.state != "stopped" else {
            infoCenter.nowPlayingInfo = nil
            infoCenter.playbackState = .stopped
            return
        }

        var info = infoCenter.nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = track.title
        info[MPMediaItemPropertyArtist] = track.artist
        if !track.album.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = track.album
        }
        if track.duration_s > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = Double(track.duration_s)
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = snapshot.elapsed_s
        info[MPNowPlayingInfoPropertyPlaybackRate] = (snapshot.state == "playing") ? 1.0 : 0.0
        if let pos = snapshot.queue_position, pos > 0 {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = pos - 1
        }
        if let count = snapshot.queue_count, count > 0 {
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = count
        }
        infoCenter.nowPlayingInfo = info
        infoCenter.playbackState = (snapshot.state == "playing") ? .playing : .paused
    }

    public func clearAndUnbind() {
        let infoCenter = MPNowPlayingInfoCenter.default()
        infoCenter.nowPlayingInfo = nil
        infoCenter.playbackState = .stopped
        unbind()
    }

    private func unbind() {
        guard isBound || !commandTargets.isEmpty else { return }
        for (cmd, token) in commandTargets {
            cmd.removeTarget(token)
        }
        commandTargets.removeAll()
        isBound = false
    }
}
