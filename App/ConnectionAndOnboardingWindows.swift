import AppKit
import Combine
import Foundation
import MCPCore
import Music
import SwiftUI

enum ConnectWindowTab: String, CaseIterable, Identifiable {
    case quick
    case manual

    var id: String { rawValue }

    var label: String {
        switch self {
        case .quick: return "快速设置（推荐）"
        case .manual: return "手动设置"
        }
    }
}

// MARK: - Shared Client Chip & Relative Time Helpers (Figma 6:683)

struct ClientChipView: View {
    let label: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tintOpacity = colorScheme == .dark ? 0.22 : 0.12
        HStack(spacing: 3) {
            Image(systemName: "sparkles")
                .font(.system(size: 9, weight: .medium))
            Text(label)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(Color("BrandViolet"))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color("BrandViolet").opacity(tintOpacity))
        )
    }
}

enum RelativeTimeFormatterHelper {
    static func string(for date: Date, relativeTo now: Date = Date()) -> String {
        let diff = max(0, now.timeIntervalSince(date))
        if diff < 60 {
            return "刚刚"
        }
        let minutes = Int(diff / 60)
        if minutes < 60 {
            return "\(minutes) 分钟前"
        }
        let hours = Int(diff / 3600)
        if hours < 24 {
            return "\(hours) 小时前"
        }
        let days = Int(diff / 86_400)
        return "\(days) 天前"
    }
}

struct CopyableCodeBlockView: View {
    let code: String
    let onCopy: () -> Void

    @State private var didCopy = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(code)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                onCopy()
                triggerCopiedFeedback()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                    if didCopy {
                        Text("已复制")
                            .font(.caption2.weight(.medium))
                    }
                }
                .foregroundStyle(didCopy ? Color.green : .secondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("复制命令")
            .accessibilityLabel(didCopy ? "已复制命令" : "复制命令")
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
        .onChange(of: code) {
            resetTask?.cancel()
            didCopy = false
        }
    }

    private func triggerCopiedFeedback() {
        resetTask?.cancel()
        didCopy = true
        resetTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                didCopy = false
            }
        }
    }
}

// MARK: - Window · Connect Your AI (640pt, Figma 11:710 & 11:767)

@MainActor
final class ConnectWindowController: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = ConnectWindowController()

    @Published var selectedTab: ConnectWindowTab = .quick
    @Published var selectedClient: SupportedMCPClient = .codexCLI
    private var window: NSWindow?

    private override init() {
        super.init()
    }

    func show(tab: ConnectWindowTab = .quick, model: MenuBarPanelModel) {
        selectedTab = tab
        if let existing = window {
            NSApplication.shared.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            existing.orderFrontRegardless()
            return
        }

        let rootView = ConnectAIWindowView(model: model, controller: self)
        let hosting = NSHostingView(rootView: rootView)

        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 510),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        newWindow.isReleasedWhenClosed = false
        newWindow.collectionBehavior = [.moveToActiveSpace]
        newWindow.title = "连接你的 AI"
        newWindow.contentView = hosting
        newWindow.delegate = self
        newWindow.center()

        self.window = newWindow
        NSApplication.shared.activate(ignoringOtherApps: true)
        newWindow.makeKeyAndOrderFront(nil)
        newWindow.orderFrontRegardless()
    }
}

private struct ConnectAIWindowView: View {
    @ObservedObject var model: MenuBarPanelModel
    @ObservedObject var controller: ConnectWindowController
    @State private var promptCopied = false
    @State private var promptCopyResetTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Spacer()
                Picker("", selection: $controller.selectedTab) {
                    ForEach(ConnectWindowTab.allCases) { tab in
                        Text(tab.label).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
                Spacer()
            }

            switch controller.selectedTab {
            case .quick:
                quickSetupContent
            case .manual:
                manualSetupContent
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 22)
        .frame(width: 640, height: 510, alignment: .top)
    }

    private var quickSetupContent: some View {
        let execPath = model.connectionSnapshot.currentExecutablePath
        let promptText = ConnectionTemplates.setupPrompt(executablePath: execPath)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                quickStepCard(
                    number: "1",
                    title: "复制设置提示词",
                    detail: "点下面的按钮。提示词里已经带上这台 Mac 上的路径。"
                )
                quickStepCard(
                    number: "2",
                    title: "粘贴给你的 AI",
                    detail: "目前支持 Codex 和 Antigravity（agy）。"
                )
                quickStepCard(
                    number: "3",
                    title: "让它放一首歌",
                    detail: "AI 会自己改好配置，再调用 player_status 验证。"
                )
            }
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text("设置提示词预览")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("提示词用英文，AI 执行更稳定")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            ScrollView {
                Text(promptText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 150)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )

            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Text(execPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            HStack {
                HStack(spacing: 6) {
                    Text("已连接：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if model.connectionSnapshot.connectedClients.isEmpty {
                        Text("暂未连接")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(model.connectionSnapshot.connectedClients.prefix(4)) { client in
                            ClientChipView(label: client.displayName)
                        }
                    }
                }

                Spacer()

                Button(promptCopied ? "已复制" : "复制设置提示词") {
                    model.copySetupPromptToPasteboard()
                    triggerPromptCopied()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func quickStepCard(number: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(number)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor))

            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)

            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private var manualSetupContent: some View {
        let client = controller.selectedClient
        let execPath = model.connectionSnapshot.currentExecutablePath
        let matchedRecord = model.connectedRecord(for: client)

        return HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 2) {
                ForEach(SupportedMCPClient.allCases) { item in
                    let isSelected = controller.selectedClient == item
                    let isConnected = model.connectedRecord(for: item) != nil
                    Button {
                        controller.selectedClient = item
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "terminal")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Text(item.displayTitle)
                                .font(.body)
                                .foregroundStyle(.primary)
                            Spacer()
                            if isConnected {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(width: 200, height: 260)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )

            VStack(alignment: .leading, spacing: 10) {
                Text(client.displayTitle)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)

                HStack(spacing: 6) {
                    Circle()
                        .fill(matchedRecord != nil ? Color.green : Color.secondary.opacity(0.35))
                        .frame(width: 6, height: 6)
                    if let record = matchedRecord {
                        Text(
                            "已连接 · 最近一次调用 \(RelativeTimeFormatterHelper.string(for: record.lastSeenAt))（\(record.lastToolName)）"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    } else {
                        Text("尚未收到该客户端的调用")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text("在终端里运行：")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)

                CopyableCodeBlockView(code: client.addCommand(executablePath: execPath)) {
                    model.copyManualCommandToPasteboard(for: client)
                }
                .id(client)

                Text(client.verificationHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "key")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                    Text(client.noTokenFootnote)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func triggerPromptCopied() {
        promptCopyResetTask?.cancel()
        promptCopied = true
        promptCopyResetTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                promptCopied = false
            }
        }
    }
}

// MARK: - Settings · Connection Tab Content (Figma 12:1004, strictly no token/port/HTTP)

struct ConnectionSettingsContentView: View {
    @ObservedObject var model: MenuBarPanelModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("连接方式")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("本机命令 · 不需要令牌")
                            .font(.body)
                            .foregroundStyle(.primary)
                        Text("复制设置提示词粘贴给 AI，或按客户端手动设置。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("连接你的 AI…") {
                        model.openConnectWindow(tab: .quick)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.leading, 14)
                .padding(.trailing, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.03))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                )

                Text("已连接的 AI")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)

                VStack(spacing: 0) {
                    let clients = model.connectionSnapshot.connectedClients
                    if clients.isEmpty {
                        Text("还没有 AI 客户端连接过")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 18)
                    } else {
                        ForEach(Array(clients.enumerated()), id: \.element.id) { index, record in
                            if index > 0 {
                                Divider()
                            }
                            HStack {
                                ClientChipView(label: record.displayName)
                                Spacer()
                                Text("最近使用 · \(RelativeTimeFormatterHelper.string(for: record.lastSeenAt))")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.03))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                )
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
    }
}

// MARK: - Window · First Launch Onboarding (520pt, Figma 11:817, 3 steps)

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    static let shared = OnboardingWindowController()

    private var window: NSWindow?
    private weak var model: MenuBarPanelModel?

    private override init() {
        super.init()
    }

    func showIfNeeded(model: MenuBarPanelModel) {
        self.model = model
        if let existing = window {
            NSApplication.shared.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            existing.orderFrontRegardless()
            return
        }

        let rootView = FirstLaunchOnboardingView(model: model) { [weak self] in
            self?.completeAndClose()
        }
        let hosting = NSHostingView(rootView: rootView)

        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 510),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newWindow.isReleasedWhenClosed = false
        newWindow.collectionBehavior = [.moveToActiveSpace]
        newWindow.titleVisibility = .hidden
        newWindow.titlebarAppearsTransparent = true
        newWindow.isMovableByWindowBackground = true
        newWindow.standardWindowButton(.miniaturizeButton)?.isHidden = true
        newWindow.standardWindowButton(.zoomButton)?.isHidden = true
        newWindow.contentView = hosting
        newWindow.delegate = self
        newWindow.center()

        self.window = newWindow
        NSApplication.shared.activate(ignoringOtherApps: true)
        newWindow.makeKeyAndOrderFront(nil)
        newWindow.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        model?.markOnboardingCompleted()
    }

    private func completeAndClose() {
        model?.markOnboardingCompleted()
        window?.close()
    }
}

private struct FirstLaunchOnboardingView: View {
    @ObservedObject var model: MenuBarPanelModel
    let onFinish: () -> Void

    @State private var step: Int = 0

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case 0:
                    welcomeStep
                case 1:
                    connectStep
                default:
                    menuBarLocationStep
                }
            }

            Spacer(minLength: 14)

            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { idx in
                    Circle()
                        .fill(idx == step ? Color.accentColor : Color.primary.opacity(0.18))
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.bottom, 14)

            stepFooter
        }
        .padding(.top, 32)
        .padding(.bottom, 24)
        .padding(.horizontal, 36)
        .frame(width: 520, height: 510, alignment: .top)
    }

    private var welcomeStep: some View {
        VStack(spacing: 12) {
            AgentDJBrandIcon(size: 80, cornerRadius: 18)

            Text("欢迎使用 AgentDJ")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.primary)

            Text("让你的 AI 助手替你挑歌、排队、播放 Apple Music。")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            VStack(alignment: .leading, spacing: 12) {
                featureRow(
                    symbol: "text.bubble",
                    title: "用一句话点歌",
                    detail: "「来点适合写代码的，45 分钟左右」"
                )
                featureRow(
                    symbol: "lock.shield",
                    title: "只在这台 Mac 上运行",
                    detail: "读取或修改资料库之前，先征得你同意"
                )
                featureRow(
                    symbol: "terminal",
                    title: "连上你常用的 AI",
                    detail: "Codex、Antigravity（agy）"
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
    }

    private var connectStep: some View {
        let prompt = ConnectionTemplates.setupPrompt(
            executablePath: model.connectionSnapshot.currentExecutablePath
        )
        return VStack(spacing: 12) {
            Text("连接你的 AI")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.primary)

            Text("复制下面的设置提示词粘贴给 Codex 或 Antigravity，AI 会自动完成配置。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            ScrollView {
                Text(prompt)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 170)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
    }

    private var menuBarLocationStep: some View {
        VStack(spacing: 14) {
            AgentDJBrandIcon(size: 56, cornerRadius: 13)

            Text("准备就绪，它在屏幕右上角")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.primary)

            Text("AgentDJ 常驻在 macOS 菜单栏，没有 Dock 图标。退出 AI 客户端或关闭窗口后，音乐都会继续播放。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            MenuBarIllustrationStripView()
                .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var stepFooter: some View {
        switch step {
        case 0:
            VStack(spacing: 8) {
                if model.uiState.authorizationStatus == "authorized" {
                    Button("下一步") {
                        step = 1
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("设置 Apple Music") {
                        model.requestAppleMusicAccessAndContinue {
                            step = 1
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy)
                }

                Text("播放需要 Apple Music 订阅；没有订阅也能搜索。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        case 1:
            HStack(spacing: 10) {
                Button(model.didJustCopySetupPrompt ? "已复制" : "复制设置提示词") {
                    model.copySetupPromptToPasteboard()
                }
                .buttonStyle(.borderedProminent)

                Button("下一步") {
                    step = 2
                }
                .buttonStyle(.bordered)
            }
        default:
            Button("开始使用") {
                onFinish()
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func featureRow(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Dialog · App Already Running (440pt, Figma 10:902, F-UI-08 / A12)

@MainActor
final class AlreadyRunningWindowController: NSObject, NSWindowDelegate {
    static let shared = AlreadyRunningWindowController()

    private var panel: NSPanel?

    private override init() {
        super.init()
    }

    func show() {
        if let existing = panel {
            NSApplication.shared.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            existing.orderFrontRegardless()
            return
        }

        let contentView = AlreadyRunningDialogView(
            onOpenMenuBarSettings: { [weak self] in
                self?.openMenuBarSystemSettings()
                self?.panel?.close()
            },
            onDismiss: { [weak self] in
                self?.panel?.close()
            }
        )
        let hosting = NSHostingView(rootView: contentView)
        let fitting = hosting.fittingSize

        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: max(180, fitting.height)),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.isReleasedWhenClosed = false
        newPanel.hidesOnDeactivate = false
        newPanel.isFloatingPanel = true
        newPanel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.isMovableByWindowBackground = true
        newPanel.level = .floating
        newPanel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        newPanel.standardWindowButton(.zoomButton)?.isHidden = true
        newPanel.contentView = hosting
        newPanel.center()

        self.panel = newPanel
        NSApplication.shared.activate(ignoringOtherApps: true)
        newPanel.makeKeyAndOrderFront(nil)
        newPanel.orderFrontRegardless()
    }

    private func openMenuBarSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension"),
           NSWorkspace.shared.open(url)
        {
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }
}

struct MenuBarIllustrationStripView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let startColor = colorScheme == .dark
            ? Color(red: 0.18, green: 0.23, blue: 0.36)
            : Color(red: 220.0 / 255.0, green: 231.0 / 255.0, blue: 255.0 / 255.0)
        let endColor = colorScheme == .dark
            ? Color(red: 0.30, green: 0.19, blue: 0.26)
            : Color(red: 255.0 / 255.0, green: 227.0 / 255.0, blue: 236.0 / 255.0)

        HStack(spacing: 14) {
            Spacer(minLength: 0)

            Image("MenuBarIdle")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 16, height: 16)
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor)
                )

            Image(systemName: "battery.75percent")
                .font(.system(size: 12))
                .foregroundStyle(.primary)
            Image(systemName: "wifi")
                .font(.system(size: 12))
                .foregroundStyle(.primary)
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.primary)
            Image(systemName: "switch.2")
                .font(.system(size: 12))
                .foregroundStyle(.primary)
            Text("周六 22:30")
                .font(.callout)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [startColor, endColor],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
        )
        .accessibilityHidden(true)
    }
}

private struct AlreadyRunningDialogView: View {
    let onOpenMenuBarSettings: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                AgentDJBrandIcon(size: 44, cornerRadius: 10)

                VStack(alignment: .leading, spacing: 4) {
                    Text("AgentDJ 已经在运行")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.primary)
                    Text("它在屏幕右上角的菜单栏里。如果看不到图标，可能被刘海或其他菜单栏图标挡住了。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            MenuBarIllustrationStripView()

            HStack(spacing: 8) {
                Spacer()
                Button("打开菜单栏设置", action: onOpenMenuBarSettings)
                    .buttonStyle(.bordered)
                Button("好", action: onDismiss)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.top, 26)
        .padding(.bottom, 20)
        .padding(.horizontal, 20)
        .frame(width: 440)
    }
}
