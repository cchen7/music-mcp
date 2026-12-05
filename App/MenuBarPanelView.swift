import AppKit
import Combine
import Foundation
import MCPCore
import Music
@preconcurrency import MusicKit
import SwiftUI
import UniformTypeIdentifiers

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
    case attention
    case searchOnly

    var label: String {
        switch self {
        case .ready: return "已就绪"
        case .playing: return "播放中"
        case .setup: return "需要设置"
        case .attention: return "需要处理"
        case .searchOnly: return "仅可搜索"
        }
    }

    var isOrange: Bool {
        switch self {
        case .setup, .attention, .searchOnly: return true
        case .ready, .playing: return false
        }
    }
}

@MainActor
final class MenuBarPanelModel: ObservableObject {
    static let shared = MenuBarPanelModel()

    @Published private(set) var uiState: ResidentUIState
    @Published private(set) var permissionSnapshot: PermissionSnapshot
    @Published private(set) var connectionSnapshot: ConnectionSnapshot
    @Published private(set) var didJustCopySetupPrompt: Bool = false
    @Published var lastErrorText: String?
    @Published private(set) var isBusy: Bool = false

    private var service: (any MusicService)?
    private var permissionCoordinator: PermissionCoordinator?
    private var connectionCoordinator: ConnectionCoordinator?
    private var onQuit: (() -> Void)?
    private var suppressConsentWindow = false
    private var allowOnboardingOnFirstLaunch = false
    private var hasLoadedInitialConnectionState = false
    private var hasFinishedAppLaunch = false
    private var didEvaluateFirstLaunchOnboarding = false
    private var cancellables: Set<AnyCancellable> = []
    private var pollTimer: Timer?
    private var copyFeedbackTask: Task<Void, Never>?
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
        self.permissionSnapshot = PermissionSnapshot(
            sharingEnabled: false,
            changesEnabled: false,
            activePrompt: nil,
            recentRequests: []
        )
        let fallbackPath = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .resolvingSymlinksInPath()
            .path
        self.connectionSnapshot = ConnectionSnapshot(
            currentExecutablePath: fallbackPath,
            needsReconnect: false,
            hasCompletedOnboarding: true,
            connectedClients: []
        )
    }

    var menuBarIconState: MenuBarIconVisualState {
        if uiState.authorizationStatus != "authorized"
            || permissionSnapshot.activePrompt != nil
            || connectionSnapshot.needsReconnect
        {
            return .attention
        }
        return uiState.playbackState == "playing" ? .playing : .idle
    }

    var statusBadgeKind: PanelStatusBadgeKind {
        if uiState.authorizationStatus != "authorized" {
            return .setup
        }
        if permissionSnapshot.activePrompt != nil || connectionSnapshot.needsReconnect {
            return .attention
        }
        if uiState.canPlayCatalog == false {
            return .searchOnly
        }
        return uiState.playbackState == "playing" ? .playing : .ready
    }

    func bind(
        service: any MusicService,
        permissionCoordinator: PermissionCoordinator,
        connectionCoordinator: ConnectionCoordinator,
        suppressConsentWindow: Bool = false,
        allowOnboardingOnFirstLaunch: Bool = false,
        onQuit: @escaping () -> Void
    ) {
        self.service = service
        self.permissionCoordinator = permissionCoordinator
        self.connectionCoordinator = connectionCoordinator
        self.suppressConsentWindow = suppressConsentWindow
        self.allowOnboardingOnFirstLaunch = allowOnboardingOnFirstLaunch
        self.hasLoadedInitialConnectionState = false
        self.didEvaluateFirstLaunchOnboarding = false
        self.onQuit = onQuit
        cancellables.removeAll()
        stopPollTimer()

        Task { [weak self] in
            await permissionCoordinator.setStateObserver(presenterAttached: true) { [weak self] snap in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.permissionSnapshot = snap
                    if !self.suppressConsentWindow {
                        ConsentWindowController.shared.sync(with: snap.activePrompt, model: self)
                    }
                }
            }
            await connectionCoordinator.setStateObserver { [weak self] connSnap in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.connectionSnapshot = connSnap
                }
            }
            let initialConn = await connectionCoordinator.snapshot()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.connectionSnapshot = initialConn
                self.hasLoadedInitialConnectionState = true
                self.presentOnboardingIfReady()
            }
        }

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

    func setSharingEnabled(_ enabled: Bool) {
        guard let permissionCoordinator else { return }
        Task {
            await permissionCoordinator.setSharingEnabled(enabled)
        }
    }

    func setChangesEnabled(_ enabled: Bool) {
        guard let permissionCoordinator else { return }
        Task {
            await permissionCoordinator.setChangesEnabled(enabled)
        }
    }

    func resolveConsent(_ decision: ConsentDecision, for promptID: UUID) {
        guard let permissionCoordinator else { return }
        Task {
            await permissionCoordinator.resolveActivePrompt(id: promptID, decision: decision)
        }
    }

    func clearRecentPermissionRequests() {
        guard let permissionCoordinator else { return }
        Task {
            await permissionCoordinator.clearRecentRequests()
        }
    }

    func openSettingsWindow(tab: AgentDJSettingsTab = .privacy) {
        SettingsWindowController.shared.show(tab: tab, model: self)
    }

    func openConnectWindow(tab: ConnectWindowTab = .quick) {
        ConnectWindowController.shared.show(tab: tab, model: self)
    }

    func showAlreadyRunningPrompt() {
        guard !suppressConsentWindow else { return }
        AlreadyRunningWindowController.shared.show()
    }

    func connectedRecord(for client: SupportedMCPClient) -> ConnectedClientRecord? {
        connectionSnapshot.connectedClients.first {
            $0.displayName.caseInsensitiveCompare(client.matchedDisplayName) == .orderedSame
        }
    }

    func copySetupPromptToPasteboard() {
        let prompt = ConnectionTemplates.setupPrompt(
            executablePath: connectionSnapshot.currentExecutablePath
        )
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(prompt, forType: .string)

        copyFeedbackTask?.cancel()
        didJustCopySetupPrompt = true
        copyFeedbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.didJustCopySetupPrompt = false
            }
        }

        if let connectionCoordinator {
            Task {
                await connectionCoordinator.acknowledgeCurrentExecutablePath()
            }
        }
    }

    func copyManualCommandToPasteboard(for client: SupportedMCPClient) {
        let cmd = client.addCommand(executablePath: connectionSnapshot.currentExecutablePath)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(cmd, forType: .string)

        if let connectionCoordinator {
            Task {
                await connectionCoordinator.acknowledgeCurrentExecutablePath()
            }
        }
    }

    func onApplicationDidFinishLaunching() {
        hasFinishedAppLaunch = true
        presentOnboardingIfReady()
    }

    private func presentOnboardingIfReady() {
        guard hasFinishedAppLaunch,
              hasLoadedInitialConnectionState,
              !didEvaluateFirstLaunchOnboarding
        else {
            return
        }
        didEvaluateFirstLaunchOnboarding = true
        if allowOnboardingOnFirstLaunch
            && !suppressConsentWindow
            && !connectionSnapshot.hasCompletedOnboarding
            && connectionSnapshot.connectedClients.isEmpty
        {
            OnboardingWindowController.shared.showIfNeeded(model: self)
        }
    }

    func markOnboardingCompleted() {
        guard let connectionCoordinator else { return }
        Task {
            await connectionCoordinator.markOnboardingCompleted()
        }
    }

    func requestAppleMusicAccessAndContinue(onDone: @escaping () -> Void) {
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
            onDone()
        }
    }

    func setPanelVisible(_ visible: Bool) {
        isPanelVisible = visible
        updatePollTimerState()
        if visible {
            if !suppressConsentWindow, let prompt = permissionSnapshot.activePrompt {
                ConsentWindowController.shared.sync(with: prompt, model: self)
            }
            if uiState.canPlayCatalog == false {
                recheckStatus()
            } else {
                refreshNow()
            }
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

    func seek(to seconds: Double) {
        guard let service else { return }
        lastErrorText = nil
        Task {
            do {
                _ = try await service.playerSeek(seconds: seconds)
                await refresh()
            } catch let toolErr as AgentDJToolError {
                lastErrorText = toolErr.message
            } catch {
                lastErrorText = error.localizedDescription
            }
        }
    }

    func toggleShuffle() {
        guard let service else { return }
        let nextShuffle = !uiState.shuffle
        Task {
            do {
                _ = try await service.playerModes(shuffle: nextShuffle, repeatMode: nil)
                await refresh()
            } catch let toolErr as AgentDJToolError {
                lastErrorText = toolErr.message
            } catch {
                lastErrorText = error.localizedDescription
            }
        }
    }

    func cycleRepeatMode() {
        guard let service else { return }
        let nextRepeat: RepeatModeOption = {
            switch uiState.repeatMode {
            case "off": return .all
            case "all": return .one
            default: return .off
            }
        }()
        Task {
            do {
                _ = try await service.playerModes(shuffle: nil, repeatMode: nextRepeat)
                await refresh()
            } catch let toolErr as AgentDJToolError {
                lastErrorText = toolErr.message
            } catch {
                lastErrorText = error.localizedDescription
            }
        }
    }

    func setSleepTimer(_ command: SleepTimerCommand) {
        guard let service else { return }
        lastErrorText = nil
        Task {
            do {
                _ = try await service.sleepTimer(command: command)
                await refresh()
            } catch let toolErr as AgentDJToolError {
                lastErrorText = toolErr.message
            } catch {
                lastErrorText = error.localizedDescription
            }
        }
    }

    func jumpToQueueEntry(_ entryID: String) {
        guard let service, !isBusy else { return }
        isBusy = true
        lastErrorText = nil
        Task {
            do {
                _ = try await service.queueEdit(
                    action: .jump,
                    entryIDs: [entryID],
                    toIndex: nil,
                    clientName: nil
                )
                await refresh()
            } catch let toolErr as AgentDJToolError {
                lastErrorText = toolErr.message
            } catch {
                lastErrorText = error.localizedDescription
            }
            isBusy = false
        }
    }

    func removeQueueEntry(_ entryID: String) {
        guard let service else { return }
        lastErrorText = nil
        Task {
            do {
                _ = try await service.queueEdit(
                    action: .remove,
                    entryIDs: [entryID],
                    toIndex: nil,
                    clientName: nil
                )
                await refresh()
            } catch let toolErr as AgentDJToolError {
                lastErrorText = toolErr.message
            } catch {
                lastErrorText = error.localizedDescription
            }
        }
    }

    func moveQueueEntry(entryID: String, toUpNextIndex: Int) {
        guard let service else { return }
        lastErrorText = nil
        Task {
            do {
                _ = try await service.queueEdit(
                    action: .move,
                    entryIDs: [entryID],
                    toIndex: toUpNextIndex,
                    clientName: nil
                )
                await refresh()
            } catch let toolErr as AgentDJToolError {
                lastErrorText = toolErr.message
            } catch {
                lastErrorText = error.localizedDescription
            }
        }
    }

    func openTrackInMusic(_ track: TrackSummary) {
        if let rawURL = track.url {
            if rawURL.hasPrefix("https://music.apple.com") {
                let deep = "music://" + rawURL.dropFirst("https://".count)
                if let deepURL = URL(string: deep), NSWorkspace.shared.open(deepURL) {
                    return
                }
            }
            if let webURL = URL(string: rawURL), NSWorkspace.shared.open(webURL) {
                return
            }
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Music.app"))
    }

    func copyTrackInfo(_ track: TrackSummary) {
        var text = "\(track.title) — \(track.artist)"
        if !track.album.isEmpty {
            text += "（\(track.album)）"
        }
        if let url = track.url, !url.isEmpty {
            text += "\n\(url)"
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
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
        let needsPolling = isPanelVisible
            || uiState.playbackState == "playing"
            || uiState.sleepTimerRemainingSeconds != nil
            || uiState.sleepTimerEndOfTrack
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
    @Environment(\.colorScheme) private var colorScheme
    @State private var scrubPreviewSeconds: Double?
    @State private var showAllUpNext: Bool = false
    @State private var draggingEntryID: String?

    var body: some View {
        VStack(spacing: 0) {
            panelHeader

            switch model.uiState.authorizationStatus {
            case "authorized":
                authorizedContent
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
            draggingEntryID = nil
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

    @ViewBuilder
    private var authorizedContent: some View {
        VStack(spacing: 0) {
            if model.connectionSnapshot.needsReconnect {
                reconnectWarningBanner
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }

            if model.uiState.canPlayCatalog == false && model.uiState.currentTrack == nil {
                noSubscriptionStateView
            } else if let track = model.uiState.currentTrack {
                if model.uiState.canPlayCatalog == false {
                    noSubscriptionBanner
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                }

                activeNowPlayingSection(track: track)

                if !model.uiState.upNextEntries.isEmpty {
                    Divider()
                        .padding(.horizontal, 14)
                    upNextSection
                }
            } else {
                emptyReadyCard
            }

            Divider()
                .padding(.horizontal, 14)

            connectAndPermissionsSection
        }
    }

    private var reconnectWarningBanner: some View {
        let bgOpacity = colorScheme == .dark ? 0.22 : 0.14
        return HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text("AgentDJ 的位置变了")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                Text("你移动或更新了 App，AI 里记的旧路径已失效。复制新的设置提示词，粘贴给每个 AI 即可。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(model.didJustCopySetupPrompt ? "已复制" : "复制设置提示词") {
                    model.copySetupPromptToPasteboard()
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .padding(.top, 1)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 11)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(bgOpacity))
        )
    }

    private var connectAndPermissionsSection: some View {
        let clients = model.connectionSnapshot.connectedClients
        let isUnconnectedHighlight = clients.isEmpty
        let highlightBg: Color = isUnconnectedHighlight
            ? Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.09)
            : Color.clear

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("连接你的 AI")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(clients.isEmpty ? "还没有连接" : "已连接 \(clients.count) 个")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer()
            }

            if clients.isEmpty {
                Text("三步连上：复制设置提示词 → 粘贴给你的 AI → 让它放一首歌试试")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 6) {
                    ForEach(clients.prefix(4)) { record in
                        ClientChipView(label: record.displayName)
                    }
                }
            }

            HStack(spacing: 8) {
                Button(model.didJustCopySetupPrompt ? "已复制" : "复制设置提示词") {
                    model.copySetupPromptToPasteboard()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("手动设置…") {
                    model.openConnectWindow(tab: .manual)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 4) {
                panelPermissionRow(
                    title: "共享资料库和收听记录",
                    subtitle: "允许 AI 读取你的歌单、资料库和最近播放",
                    isOn: Binding(
                        get: { model.permissionSnapshot.sharingEnabled },
                        set: { model.setSharingEnabled($0) }
                    )
                )

                panelPermissionRow(
                    title: "允许修改资料库",
                    subtitle: "新建歌单、添加歌曲和评分；不会删除任何内容",
                    isOn: Binding(
                        get: { model.permissionSnapshot.changesEnabled },
                        set: { model.setChangesEnabled($0) }
                    )
                )
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(highlightBg)
    }

    private func panelPermissionRow(
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
        .padding(.vertical, 4)
    }

    private var noSubscriptionBanner: some View {
        let bgOpacity = colorScheme == .dark ? 0.22 : 0.14
        return HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text("没有检测到 Apple Music 订阅")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                Text("可以搜索，不能播放。订阅后会自动恢复，无需重启。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 11)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(bgOpacity))
        )
    }

    private var noSubscriptionStateView: some View {
        VStack(spacing: 10) {
            noSubscriptionBanner

            VStack(spacing: 8) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 24))
                    .foregroundStyle(.secondary)
                Text("暂时不能播放")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Text("你的 AI 仍然可以搜索曲库、查看专辑和歌单。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 20)
            .padding(.bottom, 18)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 14)
    }

    private var emptyReadyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "music.note.list")
                .font(.system(size: 24))
                .foregroundStyle(.secondary)
            Text("还没有在播放")
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
            Text("对你的 AI 说一句，比如：「放点适合写代码的歌」")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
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
        .padding(.top, 4)
        .padding(.bottom, 14)
    }

    private func activeNowPlayingSection(track: TrackSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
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

            if let mkArt = model.uiState.currentMusicArtwork {
                ArtworkImage(mkArt, width: 56, height: 56)
            } else if let url = model.uiState.currentArtworkURL,
                      let scheme = url.scheme?.lowercased(),
                      scheme == "https" || scheme == "http"
            {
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
        let rawElapsed = scrubPreviewSeconds ?? model.uiState.elapsedSeconds
        let elapsed = min(max(0, rawElapsed), duration > 0 ? duration : rawElapsed)
        let fraction = duration > 0 ? min(1.0, max(0.0, elapsed / duration)) : 0.0
        let remaining = duration > 0 ? max(0, duration - elapsed) : 0

        return VStack(spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.primary.opacity(0.10))
                        .frame(height: 4)

                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(scrubPreviewSeconds != nil ? Color.accentColor : Color.secondary)
                        .frame(width: max(0, geo.size.width * fraction), height: 4)
                }
                .frame(height: 12)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard duration > 0 else { return }
                            let ratio = min(1.0, max(0.0, value.location.x / max(1, geo.size.width)))
                            scrubPreviewSeconds = ratio * duration
                        }
                        .onEnded { value in
                            guard duration > 0 else {
                                scrubPreviewSeconds = nil
                                return
                            }
                            let ratio = min(1.0, max(0.0, value.location.x / max(1, geo.size.width)))
                            let target = ratio * duration
                            scrubPreviewSeconds = nil
                            model.seek(to: target)
                        }
                )
            }
            .frame(height: 12)
            .accessibilityElement()
            .accessibilityLabel("播放进度")
            .accessibilityValue(duration > 0 ? "\(formatTime(elapsed))，剩余 \(formatTime(remaining))" : formatTime(elapsed))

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
            HStack(spacing: 12) {
                Button {
                    model.toggleShuffle()
                } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(model.uiState.shuffle ? Color.accentColor : Color.secondary)
                .help(model.uiState.shuffle ? "关闭随机播放" : "开启随机播放")
                .accessibilityLabel(model.uiState.shuffle ? "随机播放，已开启" : "随机播放，已关闭")

                Button {
                    model.cycleRepeatMode()
                } label: {
                    Image(systemName: model.uiState.repeatMode == "one" ? "repeat.1" : "repeat")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(model.uiState.repeatMode != "off" ? Color.accentColor : Color.secondary)
                .help("切换循环模式（关 / 全部 / 单曲）")
                .accessibilityLabel("循环模式：\(repeatAccessibilityLabel)")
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

            HStack(spacing: 8) {
                Button {
                    model.openSoundSettings()
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("打开系统声音设置")
                .accessibilityLabel("声音输出设置")

                sleepTimerMenu
            }
        }
        .padding(.top, 2)
    }

    private var sleepTimerMenu: some View {
        Menu {
            Button("15 分钟") {
                model.setSleepTimer(.minutes(15))
            }
            Button("30 分钟") {
                model.setSleepTimer(.minutes(30))
            }
            Button("60 分钟") {
                model.setSleepTimer(.minutes(60))
            }
            Button("本首结束后") {
                model.setSleepTimer(.endOfTrack)
            }
            .disabled(
                model.uiState.currentTrack == nil
                    || model.uiState.currentTrack?.kind == "station"
                    || (model.uiState.currentTrack?.duration_s ?? 0) <= 0
            )

            Divider()

            Button("关闭") {
                model.setSleepTimer(.cancel)
            }
            .disabled(model.uiState.sleepTimerRemainingSeconds == nil && !model.uiState.sleepTimerEndOfTrack)
        } label: {
            if let rem = model.uiState.sleepTimerRemainingSeconds {
                HStack(spacing: 3) {
                    Image(systemName: "timer")
                        .font(.system(size: 10, weight: .medium))
                    Text(formatTime(Double(rem)))
                        .font(.caption2.weight(.medium).monospacedDigit())
                }
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
                .padding(.trailing, 7)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
            } else {
                Image(systemName: "timer")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("定时停止播放")
        .accessibilityLabel(
            model.uiState.sleepTimerRemainingSeconds.map { "睡眠定时，剩余 \(formatTime(Double($0)))" } ?? "睡眠定时"
        )
    }

    private var upNextSection: some View {
        let allUpcoming = model.uiState.upNextEntries
        let displayed = showAllUpNext ? allUpcoming : Array(allUpcoming.prefix(4))
        let totalMins = max(1, Int((Double(model.uiState.upNextDurationSeconds) / 60.0).rounded()))

        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                HStack(spacing: 6) {
                    Text("接下来")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("\(allUpcoming.count) 首 · \(totalMins) 分钟")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                if allUpcoming.count > 4 {
                    Button(showAllUpNext ? "收起" : "全部") {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showAllUpNext.toggle()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.bottom, 2)

            if showAllUpNext && allUpcoming.count > 4 {
                ScrollView {
                    upNextRowsList(entries: displayed, fullUpcoming: allUpcoming)
                }
                .frame(maxHeight: 220)
            } else {
                upNextRowsList(entries: displayed, fullUpcoming: allUpcoming)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private func upNextRowsList(entries: [SetEntry], fullUpcoming: [SetEntry]) -> some View {
        VStack(spacing: 2) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                QueueRowView(
                    entry: entry,
                    durationText: formatTime(Double(entry.track.duration_s)),
                    onPlayNext: {
                        model.moveQueueEntry(entryID: entry.id, toUpNextIndex: 0)
                    },
                    onJumpNow: {
                        model.jumpToQueueEntry(entry.id)
                    },
                    onRemove: {
                        model.removeQueueEntry(entry.id)
                    },
                    onOpenInMusic: {
                        model.openTrackInMusic(entry.track)
                    },
                    onCopyInfo: {
                        model.copyTrackInfo(entry.track)
                    }
                )
                .onDrag {
                    draggingEntryID = entry.id
                    return NSItemProvider(object: entry.id as NSString)
                }
                .onDrop(
                    of: [UTType.plainText, UTType.text],
                    delegate: QueueRowDropDelegate(
                        targetIndex: index,
                        fullUpcoming: fullUpcoming,
                        draggingEntryID: $draggingEntryID,
                        onCommitMove: { sourceID, destIndex in
                            model.moveQueueEntry(entryID: sourceID, toUpNextIndex: destIndex)
                        }
                    )
                )
            }
        }
    }

    private var repeatAccessibilityLabel: String {
        switch model.uiState.repeatMode {
        case "one": return "单曲循环"
        case "all": return "列表循环"
        default: return "关闭"
        }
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
                Button("设置…") {
                    model.openSettingsWindow(tab: .privacy)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .keyboardShortcut(",")

                #if DEBUG
                if model.uiState.authorizationStatus == "authorized" && model.uiState.currentTrack == nil {
                    Button("试播爵士") {
                        model.playDebugDemo()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .disabled(model.isBusy)
                }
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

private struct QueueRowView: View {
    let entry: SetEntry
    let durationText: String
    let onPlayNext: () -> Void
    let onJumpNow: () -> Void
    let onRemove: () -> Void
    let onOpenInMusic: () -> Void
    let onCopyInfo: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color("BrandViolet").opacity(0.18),
                                Color.accentColor.opacity(0.14)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                if let mkArt = entry.musicArtwork {
                    ArtworkImage(mkArt, width: 32, height: 32)
                } else if let url = entry.artworkURL,
                          let scheme = url.scheme?.lowercased(),
                          scheme == "https" || scheme == "http"
                {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        default:
                            Image(systemName: "music.note")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 32, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(entry.track.title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(entry.track.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(durationText)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .padding(.leading, 4)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.05) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture(count: 2, perform: onJumpNow)
        .contextMenu {
            Button(action: onPlayNext) {
                Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button(action: onRemove) {
                Label("从队列移除", systemImage: "minus.circle")
            }
            Divider()
            Button(action: onOpenInMusic) {
                Label("在“音乐”中打开", systemImage: "arrow.up.forward.app")
            }
            Button(action: onCopyInfo) {
                Label("复制歌曲信息", systemImage: "doc.on.doc")
            }
        }
    }
}

private struct QueueRowDropDelegate: DropDelegate {
    let targetIndex: Int
    let fullUpcoming: [SetEntry]
    @Binding var draggingEntryID: String?
    let onCommitMove: (String, Int) -> Void

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { draggingEntryID = nil }
        if let sourceID = draggingEntryID {
            guard fullUpcoming.contains(where: { $0.id == sourceID }) else { return false }
            if fullUpcoming.indices.contains(targetIndex), fullUpcoming[targetIndex].id == sourceID {
                return false
            }
            onCommitMove(sourceID, targetIndex)
            return true
        }
        guard let provider = info.itemProviders(for: [UTType.plainText, UTType.text]).first else {
            return false
        }
        provider.loadObject(ofClass: NSString.self) { item, _ in
            guard let raw = item as? String, !raw.isEmpty else { return }
            DispatchQueue.main.async {
                guard fullUpcoming.contains(where: { $0.id == raw }) else { return }
                onCommitMove(raw, targetIndex)
            }
        }
        return true
    }
}
