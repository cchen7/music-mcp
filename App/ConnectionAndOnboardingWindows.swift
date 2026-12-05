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
    let strings: AppStrings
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
                        Text(strings.copied)
                            .font(.caption2.weight(.medium))
                    }
                }
                .foregroundStyle(didCopy ? Color.green : .secondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(strings.copyCommandHelp)
            .accessibilityLabel(didCopy ? strings.copiedCommandAccessibility : strings.copyCommandAccessibility)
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
            existing.title = model.strings.connectYourAI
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
        newWindow.title = model.strings.connectYourAI
        newWindow.contentView = hosting
        newWindow.delegate = self
        newWindow.center()

        self.window = newWindow
        NSApplication.shared.activate(ignoringOtherApps: true)
        newWindow.makeKeyAndOrderFront(nil)
        newWindow.orderFrontRegardless()
    }

    func refreshWindowTitle(model: MenuBarPanelModel) {
        window?.title = model.strings.connectYourAI
    }

    #if DEBUG
    static func makeShowcaseController(tab: ConnectWindowTab = .quick, client: SupportedMCPClient = .codexCLI) -> ConnectWindowController {
        let c = ConnectWindowController()
        c.selectedTab = tab
        c.selectedClient = client
        return c
    }
    #endif
}

struct ConnectAIWindowView: View {
    @ObservedObject var model: MenuBarPanelModel
    @ObservedObject var controller: ConnectWindowController
    @State private var promptCopied = false
    @State private var promptCopyResetTask: Task<Void, Never>?

    var body: some View {
        let s = model.strings
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Spacer()
                Picker("", selection: $controller.selectedTab) {
                    ForEach(ConnectWindowTab.allCases) { tab in
                        Text(s.connectTabLabel(tab)).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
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
        let s = model.strings
        let execPath = model.connectionSnapshot.currentExecutablePath
        let promptText = ConnectionTemplates.setupPrompt(executablePath: execPath)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                quickStepCard(
                    number: "1",
                    title: s.step1Title,
                    detail: s.step1Body
                )
                quickStepCard(
                    number: "2",
                    title: s.step2Title,
                    detail: s.step2Body
                )
                quickStepCard(
                    number: "3",
                    title: s.step3Title,
                    detail: s.step3Body
                )
            }
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text(s.promptPreviewHeader)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(s.promptEnglishNote)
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
                    Text(s.connectedPrefix)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if model.connectionSnapshot.connectedClients.isEmpty {
                        Text(s.notConnectedShort)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(model.connectionSnapshot.connectedClients.prefix(4)) { client in
                            ClientChipView(label: client.displayName)
                        }
                    }
                }

                Spacer()

                Button(promptCopied ? s.copied : s.copySetupPrompt) {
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
                            model.strings.manualConnectedStatus(
                                relTime: model.strings.relativeTime(for: record.lastSeenAt),
                                lastTool: record.lastToolName
                            )
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    } else {
                        Text(model.strings.manualNotConnectedYet)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(model.strings.runInTerminal)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)

                CopyableCodeBlockView(code: client.addCommand(executablePath: execPath), strings: model.strings) {
                    model.copyManualCommandToPasteboard(for: client)
                }
                .id(client)

                Text(model.strings.verificationHint(for: client))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "key")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                    Text(model.strings.noTokenFootnote(for: client))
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
        let s = model.strings
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(s.connectionMethodHeader)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.localStdioNoTokenTitle)
                            .font(.body)
                            .foregroundStyle(.primary)
                        Text(s.localStdioNoTokenSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(s.connectYourAIEllipsis) {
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

                Text(s.connectedAIHeader)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)

                VStack(spacing: 0) {
                    let clients = model.connectionSnapshot.connectedClients
                    if clients.isEmpty {
                        Text(s.noConnectedAIYet)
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
                                Text(s.lastUsedLabel(s.relativeTime(for: record.lastSeenAt)))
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
        let s = model.strings
        return VStack(spacing: 12) {
            AgentDJBrandIcon(size: 80, cornerRadius: 18)

            Text(s.onboardingWelcomeTitle)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.primary)

            Text(s.onboardingWelcomeSubtitle)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            VStack(alignment: .leading, spacing: 12) {
                featureRow(
                    symbol: "text.bubble",
                    title: s.onboardingFeat1Title,
                    detail: s.onboardingFeat1Detail
                )
                featureRow(
                    symbol: "lock.shield",
                    title: s.onboardingFeat2Title,
                    detail: s.onboardingFeat2Detail
                )
                featureRow(
                    symbol: "terminal",
                    title: s.onboardingFeat3Title,
                    detail: s.onboardingFeat3Detail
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
        let s = model.strings
        let prompt = ConnectionTemplates.setupPrompt(
            executablePath: model.connectionSnapshot.currentExecutablePath
        )
        return VStack(spacing: 12) {
            Text(s.connectYourAI)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.primary)

            Text(s.onboardingConnectSubtitle)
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
        let s = model.strings
        return VStack(spacing: 14) {
            AgentDJBrandIcon(size: 56, cornerRadius: 13)

            Text(s.onboardingMenuBarTitle)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.primary)

            Text(s.onboardingMenuBarBody)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            MenuBarIllustrationStripView(strings: s)
                .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var stepFooter: some View {
        let s = model.strings
        switch step {
        case 0:
            VStack(spacing: 8) {
                if model.uiState.authorizationStatus == "authorized" {
                    Button(s.nextStep) {
                        step = 1
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button(s.setupMusicTitle) {
                        model.requestAppleMusicAccessAndContinue {
                            step = 1
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy)
                }

                Text(s.onboardingSubCaption)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        case 1:
            HStack(spacing: 10) {
                Button(model.didJustCopySetupPrompt ? s.copied : s.copySetupPrompt) {
                    model.copySetupPromptToPasteboard()
                }
                .buttonStyle(.borderedProminent)

                Button(s.nextStep) {
                    step = 2
                }
                .buttonStyle(.bordered)
            }
        default:
            Button(s.startUsing) {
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
            model: MenuBarPanelModel.shared,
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
    let strings: AppStrings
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
            Text(strings.menuBarSampleClock)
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
    @ObservedObject var model: MenuBarPanelModel
    let onOpenMenuBarSettings: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let s = model.strings
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                AgentDJBrandIcon(size: 44, cornerRadius: 10)

                VStack(alignment: .leading, spacing: 4) {
                    Text(s.alreadyRunningTitle)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(s.alreadyRunningBody)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            MenuBarIllustrationStripView(strings: s)

            HStack(spacing: 8) {
                Spacer()
                Button(s.openMenuBarSettings, action: onOpenMenuBarSettings)
                    .buttonStyle(.bordered)
                Button(s.okButton, action: onDismiss)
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
