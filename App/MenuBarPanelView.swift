import AppKit
import Combine
import Foundation
import MCPCore
import Music
@preconcurrency import MusicKit
import SwiftUI

extension Notification.Name {
    static let agentDJDidExecuteTool = Notification.Name("dev.agentdj.didExecuteTool")
}

enum MenuBarIconVisualState: Equatable {
    case idle
    case playing
    case attention

    var assetName: String {
        switch self {
        case .idle: return "MenuBarIdle"
        case .playing: return "MenuBarPlaying"
        case .attention: return "MenuBarAttention"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .idle: return "AgentDJ，已就绪"
        case .playing: return "AgentDJ，播放中"
        case .attention: return "AgentDJ，需要设置"
        }
    }
}

enum PanelStatusBadgeKind: Equatable {
    case ready
    case playing
    case setup
    case searchOnly

    var label: String {
        switch self {
        case .ready: return "已就绪"
        case .playing: return "播放中"
        case .setup: return "需要设置"
        case .searchOnly: return "仅可搜索"
        }
    }

    var isOrange: Bool {
        switch self {
        case .setup, .searchOnly: return true
        case .ready, .playing: return false
        }
    }
}

@MainActor
final class MenuBarPanelModel: ObservableObject {
    static let shared = MenuBarPanelModel()

    @Published private(set) var uiState: ResidentUIState
    @Published var lastErrorText: String?
    @Published private(set) var isBusy: Bool = false

    private var service: (any MusicService)?
    private var onQuit: (() -> Void)?
    private var cancellables: Set<AnyCancellable> = []
    private var pollTimer: Timer?
    private var isPanelVisible = false

    private init() {
        let initialAuth: String = {
            switch MusicAuthorization.currentStatus {
            case .authorized: return "authorized"
            case .denied: return "denied"
            case .restricted: return "restricted"
            case .notDetermined: return "notDetermined"
            @unknown default: return "notDetermined"
            }
        }()
        self.uiState = ResidentUIState(
            authorizationStatus: initialAuth,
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

    var menuBarIconState: MenuBarIconVisualState {
        if uiState.authorizationStatus != "authorized" {
            return .attention
        }
        return uiState.playbackState == "playing" ? .playing : .idle
    }

    var statusBadgeKind: PanelStatusBadgeKind {
        if uiState.authorizationStatus != "authorized" {
            return .setup
        }
        if uiState.canPlayCatalog == false {
            return .searchOnly
        }
        return uiState.playbackState == "playing" ? .playing : .ready
    }

    func bind(service: any MusicService, onQuit: @escaping () -> Void) {
        self.service = service
        self.onQuit = onQuit
        cancellables.removeAll()
        stopPollTimer()

        NotificationCenter.default.publisher(for: .agentDJDidExecuteTool)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshNow()
            }
            .store(in: &cancellables)

        ApplicationMusicPlayer.shared.state.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshNow()
            }
            .store(in: &cancellables)

        refreshNow()
    }

    func setPanelVisible(_ visible: Bool) {
        isPanelVisible = visible
        updatePollTimerState()
        if visible {
            refreshNow()
        }
    }

    func recheckStatus() {
        Task {
            if let mk = service as? MusicKitMusicService {
                await mk.invalidateSubscriptionCache()
            }
            await refresh()
        }
    }

    func refreshNow() {
        Task {
            await refresh()
        }
    }

    func refresh() async {
        guard let service else { return }
        let latest = await service.uiState()
        if latest != uiState {
            uiState = latest
        }
        if latest.authorizationStatus == "authorized", lastErrorText != nil, latest.playbackState == "playing" {
            lastErrorText = nil
        }
        updatePollTimerState()
    }

    func requestAppleMusicAccess() {
        guard !isBusy else { return }
        isBusy = true
        lastErrorText = nil
        NSApplication.shared.activate(ignoringOtherApps: true)
        Task {
            _ = await MusicKitMusicService.requestAuthorizationInteractively()
            if let mk = service as? MusicKitMusicService {
                await mk.invalidateSubscriptionCache()
            }
            await refresh()
            isBusy = false
        }
    }

    func performControl(_ action: PlaybackAction) {
        guard let service, !isBusy else { return }
        isBusy = true
        lastErrorText = nil
        Task {
            do {
                _ = try await service.playerControl(action: action)
                await refresh()
            } catch let toolErr as AgentDJToolError {
                lastErrorText = toolErr.message
            } catch {
                lastErrorText = error.localizedDescription
            }
            isBusy = false
        }
    }

    #if DEBUG
    func playDebugDemo() {
        guard let service, !isBusy else { return }
        isBusy = true
        lastErrorText = nil
        Task {
            do {
                if let mk = service as? MusicKitMusicService {
                    _ = try await mk.playCatalogDemo()
                } else {
                    _ = try await service.playerControl(action: .play)
                }
                await refresh()
            } catch let toolErr as AgentDJToolError {
                lastErrorText = toolErr.message
            } catch {
                lastErrorText = error.localizedDescription
            }
            isBusy = false
        }
    }
    #endif

    func openMediaPrivacySettings() {
        let privacyURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Media")
        if let privacyURL, NSWorkspace.shared.open(privacyURL) {
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }

    func openSoundSettings() {
        let soundURL = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")
        if let soundURL, NSWorkspace.shared.open(soundURL) {
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }

    func quitApp() {
        stopPollTimer()
        let activeService = service
        let finishQuit = onQuit
        Task {
            await activeService?.shutdownPlayback()
            finishQuit?()
        }
    }

    private func updatePollTimerState() {
        let needsPolling = isPanelVisible || uiState.playbackState == "playing"
        if needsPolling {
            guard pollTimer == nil else { return }
            pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.refresh()
                }
            }
        } else {
            stopPollTimer()
        }
    }

    private func stopPollTimer() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
}

struct MenuBarStatusIcon: View {
    let state: MenuBarIconVisualState

    var body: some View {
        Group {
            switch state {
            case .idle, .playing:
                Image(state.assetName)
                    .renderingMode(.template)
            case .attention:
                Image(state.assetName)
                    .renderingMode(.original)
            }
        }
        .accessibilityLabel(state.accessibilityLabel)
    }
}

struct AgentDJBrandIcon: View {
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 123.0 / 255.0, green: 92.0 / 255.0, blue: 250.0 / 255.0),
                            Color(red: 255.0 / 255.0, green: 107.0 / 255.0, blue: 87.0 / 255.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image("AppMark")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .padding(size * 0.19)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct StatusPillView: View {
    let kind: PanelStatusBadgeKind
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tintOpacity = colorScheme == .dark ? 0.22 : 0.14
        let accent: Color = kind.isOrange ? .orange : .green

        HStack(spacing: 5) {
            if kind == .playing {
                Image(systemName: "waveform")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent)
            } else {
                Circle()
                    .fill(accent)
                    .frame(width: 6, height: 6)
            }
            Text(kind.label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.primary)
        }
        .padding(.leading, 8)
        .padding(.trailing, 9)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(accent.opacity(tintOpacity))
        )
    }
}

struct MenuBarPanelView: View {
    @ObservedObject var model: MenuBarPanelModel

    var body: some View {
        VStack(spacing: 0) {
            panelHeader

            switch model.uiState.authorizationStatus {
            case "authorized":
                authorizedNowPlayingSection
            case "denied", "restricted":
                authorizationDeniedCard
            default:
                authorizationSetupCard
            }

            if let errorText = model.lastErrorText {
                inlineErrorBanner(errorText)
            }

            panelFooter
        }
        .frame(width: 360)
        .onAppear {
            model.setPanelVisible(true)
        }
        .onDisappear {
            model.setPanelVisible(false)
        }
    }

    private var panelHeader: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                AgentDJBrandIcon(size: 20, cornerRadius: 4.5)
                Text("AgentDJ")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.primary)
            }
            Spacer(minLength: 8)
            StatusPillView(kind: model.statusBadgeKind)
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
        .padding(.leading, 14)
        .padding(.trailing, 12)
    }

    private var authorizationSetupCard: some View {
        VStack(spacing: 8) {
            AgentDJBrandIcon(size: 44, cornerRadius: 10)
                .padding(.bottom, 2)

            Text("设置 Apple Music")
                .font(.headline)
                .foregroundStyle(.primary)

            Text("AgentDJ 需要访问 Apple Music，才能替你的 AI 搜索和播放音乐。只在这台 Mac 上运行，不收集任何数据。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button("设置 Apple Music") {
                model.requestAppleMusicAccess()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(model.isBusy)
            .padding(.top, 4)
        }
        .padding(.top, 20)
        .padding(.bottom, 18)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private var authorizationDeniedCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 26))
                .foregroundStyle(.orange)
                .padding(.bottom, 2)

            Text("无法访问 Apple Music")
                .font(.headline)
                .foregroundStyle(.primary)

            Text("你之前选了“不允许”。请到 系统设置 › 隐私与安全性 › 媒体与 Apple Music，打开 AgentDJ。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("打开系统设置") {
                    model.openMediaPrivacySettings()
                }
                .buttonStyle(.borderedProminent)

                Button("重新检查") {
                    model.recheckStatus()
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 4)
        }
        .padding(.top, 20)
        .padding(.bottom, 18)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private var authorizedNowPlayingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.uiState.canPlayCatalog == false {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 13))
                    Text("当前账户没有有效的 Apple Music 订阅，AI 仍可搜索曲库，但无法直接播放歌曲。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.orange.opacity(0.12))
                )
            }

            if let setTitle = model.uiState.setTitle, !setTitle.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color("BrandViolet"))
                    Text("本组「\(setTitle)」")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 12) {
                artworkThumbnail

                if let track = model.uiState.currentTrack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(artistAlbumLine(for: track))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        if let pos = model.uiState.queuePosition,
                           let count = model.uiState.queueCount,
                           count > 0
                        {
                            Text("第 \(pos) 首，共 \(count) 首")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("还没有正在播放的音乐")
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text("对 Codex 或 Antigravity 说“放点轻松的爵士”即可开始播放。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            progressBarSection

            controlsRow
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 12)
    }

    private var artworkThumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color("BrandViolet").opacity(0.22),
                            Color.accentColor.opacity(0.16)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            if let url = model.uiState.currentArtworkURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    default:
                        Image(systemName: "music.note")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }

    private var progressBarSection: some View {
        let duration = Double(max(0, model.uiState.currentTrack?.duration_s ?? 0))
        let elapsed = min(max(0, model.uiState.elapsedSeconds), duration > 0 ? duration : model.uiState.elapsedSeconds)
        let fraction = duration > 0 ? min(1.0, max(0.0, elapsed / duration)) : 0.0
        let remaining = duration > 0 ? max(0, duration - elapsed) : 0

        return VStack(spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.primary.opacity(0.10))
                        .frame(height: 4)

                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.secondary)
                        .frame(width: max(0, geo.size.width * fraction), height: 4)
                }
            }
            .frame(height: 4)

            HStack {
                Text(formatTime(elapsed))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                Spacer()
                Text(duration > 0 ? "-\(formatTime(remaining))" : "0:00")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var controlsRow: some View {
        let hasTrack = model.uiState.currentTrack != nil
        let isPlaying = model.uiState.playbackState == "playing"

        return HStack {
            HStack(spacing: 14) {
                Image(systemName: "shuffle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model.uiState.shuffle ? Color.accentColor : Color.secondary.opacity(0.45))
                    .accessibilityLabel(model.uiState.shuffle ? "随机播放已开启" : "随机播放已关闭")

                Image(systemName: model.uiState.repeatMode == "one" ? "repeat.1" : "repeat")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model.uiState.repeatMode != "off" ? Color.accentColor : Color.secondary.opacity(0.45))
                    .accessibilityLabel("循环模式：\(model.uiState.repeatMode)")
            }

            Spacer()

            HStack(spacing: 22) {
                Button {
                    model.performControl(.previous)
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(hasTrack ? .primary : .tertiary)
                .disabled(!hasTrack || model.isBusy)
                .accessibilityLabel("上一首")

                Button {
                    model.performControl(isPlaying ? .pause : .play)
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle((hasTrack || isPlaying) ? .primary : .tertiary)
                .disabled((!hasTrack && !isPlaying) || model.isBusy)
                .accessibilityLabel(isPlaying ? "暂停" : "播放")

                Button {
                    model.performControl(.next)
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(hasTrack ? .primary : .tertiary)
                .disabled(!hasTrack || model.isBusy)
                .accessibilityLabel("下一首")
            }

            Spacer()

            HStack(spacing: 10) {
                Button {
                    model.openSoundSettings()
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("打开系统声音设置")
                .accessibilityLabel("声音输出设置")
            }
        }
        .padding(.top, 2)
    }

    private func inlineErrorBanner(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
                .font(.caption)
            Text(message)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private var panelFooter: some View {
        VStack(spacing: 0) {
            Divider()
                .padding(.horizontal, 14)

            HStack {
                #if DEBUG
                if model.uiState.authorizationStatus == "authorized" && model.uiState.currentTrack == nil {
                    Button("试播爵士曲目") {
                        model.playDebugDemo()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .disabled(model.isBusy)
                } else {
                    Text("AgentDJ")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                #else
                Text("AgentDJ")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                #endif

                Spacer()

                Button("退出 AgentDJ") {
                    model.quitApp()
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .keyboardShortcut("q")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private func artistAlbumLine(for track: TrackSummary) -> String {
        if track.album.isEmpty {
            return track.artist
        }
        return "\(track.artist) — \(track.album)"
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
