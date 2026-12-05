import AppKit
import Combine
import Foundation
import MCPCore
import Music
import SwiftUI

enum AgentDJSettingsTab: String, CaseIterable, Identifiable {
    case general
    case privacy
    case connection
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "通用"
        case .privacy: return "隐私"
        case .connection: return "连接"
        case .about: return "关于"
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .privacy: return "hand.raised"
        case .connection: return "link"
        case .about: return "info.circle"
        }
    }
}

// MARK: - S6 Floating Consent Window Controller (Figma 10:777 & 10:813)

@MainActor
final class ConsentWindowController: NSObject, NSWindowDelegate {
    static let shared = ConsentWindowController()

    private var panel: NSPanel?
    private var activePromptID: UUID?
    private var isProgrammaticClose = false
    private weak var model: MenuBarPanelModel?

    private override init() {
        super.init()
    }

    func sync(with prompt: ConsentPromptRequest?, model: MenuBarPanelModel) {
        self.model = model
        guard let prompt else {
            dismissPanelProgrammatically()
            return
        }

        if activePromptID == prompt.id, let existing = panel, existing.isVisible {
            return
        }

        dismissPanelProgrammatically()
        activePromptID = prompt.id

        let contentView = ConsentPromptView(
            prompt: prompt,
            model: model,
            onAllow: { [weak model] in
                model?.resolveConsent(.allow, for: prompt.id)
            },
            onLater: { [weak model] in
                model?.resolveConsent(.decline, for: prompt.id)
            }
        )
        let hosting = NSHostingView(rootView: contentView)
        let fitting = hosting.fittingSize
        let height = max(240, fitting.height)

        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: height),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.isReleasedWhenClosed = false
        newPanel.hidesOnDeactivate = false
        newPanel.isFloatingPanel = true
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.isMovableByWindowBackground = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        newPanel.standardWindowButton(.zoomButton)?.isHidden = true
        newPanel.delegate = self
        newPanel.contentView = hosting
        newPanel.center()

        self.panel = newPanel
        NSApplication.shared.activate(ignoringOtherApps: true)
        newPanel.makeKeyAndOrderFront(nil)
        newPanel.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        guard !isProgrammaticClose else { return }
        if let promptID = activePromptID {
            activePromptID = nil
            model?.resolveConsent(.decline, for: promptID)
        }
    }

    private func dismissPanelProgrammatically() {
        guard let existing = panel else {
            activePromptID = nil
            return
        }
        isProgrammaticClose = true
        existing.orderOut(nil)
        existing.close()
        isProgrammaticClose = false
        panel = nil
        activePromptID = nil
    }
}

struct ConsentPromptView: View {
    let prompt: ConsentPromptRequest
    @ObservedObject var model: MenuBarPanelModel
    let onAllow: () -> Void
    let onLater: () -> Void

    @State private var now = Date()
    private let ticker = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var isWriteTier: Bool {
        prompt.tier == .t2
    }

    private var remainingSeconds: Int {
        max(0, Int(ceil(prompt.expiresAt.timeIntervalSince(now))))
    }

    var body: some View {
        let s = model.strings
        let displayClient = s.localizedClientName(prompt.clientName)
        let displayIntent = s.localizedAuditIntent(toolName: prompt.toolName, rawSummary: prompt.intentSummary)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                AgentDJBrandIcon(size: 52, cornerRadius: 11.8)

                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        isWriteTier
                            ? s.tr(
                                "「\(displayClient)」想修改你的音乐资料库",
                                "“\(displayClient)” Wants to Modify Your Music Library"
                            )
                            : s.tr(
                                "「\(displayClient)」想读取你的音乐资料库和收听记录",
                                "“\(displayClient)” Wants to Read Your Library & History"
                            )
                    )
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                    Text(
                        s.tr(
                            "来自本机 · 工具 \(prompt.toolName) · \(displayIntent)",
                            "Local call · Tool \(prompt.toolName) · \(displayIntent)"
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(
                    isWriteTier
                        ? s.tr("开启「允许修改资料库」后，AI 可以：", "Enabling “Allow Library Changes” lets AI:")
                        : s.tr("开启「共享资料库和收听记录」后，AI 可以读取：", "Enabling “Share Library & Listening History” lets AI read:")
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)

                if isWriteTier {
                    bulletRow(symbol: "checkmark", text: s.tr("新建歌单、往歌单里加歌", "Create new playlists and append songs"))
                    bulletRow(symbol: "checkmark", text: s.tr("把歌曲加入资料库", "Add songs to your library"))
                    bulletRow(symbol: "checkmark", text: s.tr("把歌曲标记为喜欢 / 不喜欢", "Rate songs as loved or disliked"))
                    bulletRow(
                        symbol: "xmark",
                        text: s.tr(
                            "不能删除或重命名任何内容（App 里没有这类功能）",
                            "Cannot delete or rename anything (no such capability exists in AgentDJ)"
                        )
                    )
                } else {
                    bulletRow(symbol: "checkmark", text: s.tr("资料库里的歌曲、专辑和艺人", "Songs, albums, and artists in your library"))
                    bulletRow(symbol: "checkmark", text: s.tr("你的歌单和歌单里的歌", "Your playlists and their tracks"))
                    bulletRow(symbol: "checkmark", text: s.tr("最近播放和常听记录", "Recently played and heavy-rotation history"))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )

            Text(
                isWriteTier
                    ? s.tr(
                        "改动会写进你的 Apple Music 资料库，并可能同步到你的其他设备。该结果也会返回给 \(displayClient) 的 AI 服务提供方。你随时可以在面板或设置里关闭。",
                        "Changes are saved to your Apple Music library and may sync across devices. Results are sent to \(displayClient)'s AI service provider. You can turn this off anytime."
                    )
                    : s.tr(
                        "这些信息会发送给 \(displayClient) 及其背后的 AI 服务提供方。你随时可以在面板或设置里关闭。",
                        "This data will be sent to \(displayClient) and its AI service provider. You can turn this off anytime in the panel or Settings."
                    )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text(
                    s.tr(
                        "\(remainingSeconds) 秒后自动选择「以后再说」",
                        "Auto-selecting “Not Now” in \(remainingSeconds)s"
                    )
                )
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)

                Spacer()

                HStack(spacing: 8) {
                    Button(s.tr("以后再说", "Not Now"), action: onLater)
                        .buttonStyle(.bordered)
                        .keyboardShortcut(.cancelAction)

                    Button(
                        isWriteTier ? s.tr("允许修改", "Allow Changes") : s.tr("开启共享", "Enable Sharing"),
                        action: onAllow
                    )
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(.top, 28)
        .padding(.bottom, 20)
        .padding(.horizontal, 20)
        .frame(width: 460)
        .onReceive(ticker) { tick in
            now = tick
        }
    }

    private func bulletRow(symbol: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(symbol == "xmark" ? .secondary : Color.accentColor)
                .frame(width: 12)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Settings Window Controller (Figma 12:927)

@MainActor
final class SettingsWindowController: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    @Published var selectedTab: AgentDJSettingsTab = .privacy
    private var window: NSWindow?

    private override init() {
        super.init()
    }

    func show(tab: AgentDJSettingsTab = .general, model: MenuBarPanelModel) {
        selectedTab = tab
        if let existing = window {
            existing.title = model.strings.settingsTabTitle(tab)
            NSApplication.shared.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            existing.orderFrontRegardless()
            return
        }

        let rootView = AgentDJSettingsWindowView(model: model, controller: self)
        let hosting = NSHostingView(rootView: rootView)

        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 470),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        newWindow.isReleasedWhenClosed = false
        newWindow.collectionBehavior = [.moveToActiveSpace]
        newWindow.title = model.strings.settingsTabTitle(tab)
        newWindow.contentView = hosting
        newWindow.delegate = self
        newWindow.center()

        self.window = newWindow
        NSApplication.shared.activate(ignoringOtherApps: true)
        newWindow.makeKeyAndOrderFront(nil)
        newWindow.orderFrontRegardless()
    }

    func updateWindowTitle(_ title: String) {
        window?.title = title
    }

    func refreshWindowTitle(model: MenuBarPanelModel) {
        window?.title = model.strings.settingsTabTitle(selectedTab)
    }

    #if DEBUG
    static func makeShowcaseController(tab: AgentDJSettingsTab = .privacy) -> SettingsWindowController {
        let c = SettingsWindowController()
        c.selectedTab = tab
        return c
    }
    #endif
}

struct AgentDJSettingsWindowView: View {
    @ObservedObject var model: MenuBarPanelModel
    @ObservedObject var controller: SettingsWindowController

    var body: some View {
        let s = model.strings
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(AgentDJSettingsTab.allCases) { tab in
                    let isSelected = controller.selectedTab == tab
                    let tabLabel = s.settingsTabTitle(tab)
                    Button {
                        controller.selectedTab = tab
                        controller.updateWindowTitle(tabLabel)
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.symbolName)
                                .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                            Text(tabLabel)
                                .font(.caption2.weight(isSelected ? .medium : .regular))
                        }
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.primary.opacity(0.08) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tabLabel)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 8)

            Divider()

            Group {
                switch controller.selectedTab {
                case .general:
                    GeneralSettingsContentView(model: model)
                case .privacy:
                    PrivacySettingsContentView(model: model)
                case .connection:
                    ConnectionSettingsContentView(model: model)
                case .about:
                    AboutSettingsContentView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 600, height: 470)
    }
}

private struct PrivacySettingsContentView: View {
    @ObservedObject var model: MenuBarPanelModel
    @Environment(\.colorScheme) private var colorScheme

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    var body: some View {
        let s = model.strings
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(s.privacySectionHeader)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                VStack(spacing: 0) {
                    settingsPermissionRow(
                        title: s.sharingTitle,
                        subtitle: s.sharingSubtitle,
                        isOn: Binding(
                            get: { model.permissionSnapshot.sharingEnabled },
                            set: { model.setSharingEnabled($0) }
                        )
                    )

                    Divider()

                    settingsPermissionRow(
                        title: s.changesTitle,
                        subtitle: s.changesSubtitle,
                        isOn: Binding(
                            get: { model.permissionSnapshot.changesEnabled },
                            set: { model.setChangesEnabled($0) }
                        )
                    )
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.03))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                )

                noDeleteInfoBanner

                HStack {
                    Text(s.recentRequestsHeader)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !model.permissionSnapshot.recentRequests.isEmpty {
                        Button(s.clearHistory) {
                            model.clearRecentPermissionRequests()
                        }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                    }
                }
                .padding(.top, 2)

                VStack(spacing: 0) {
                    let entries = model.permissionSnapshot.recentRequests
                    if entries.isEmpty {
                        Text(s.emptyRecentRequests)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 18)
                    } else {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 {
                                Divider()
                            }
                            auditEntryRow(entry)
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

                Text(s.localAuditFootnote)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
    }

    private func settingsPermissionRow(
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .padding(.vertical, 9)
    }

    private var noDeleteInfoBanner: some View {
        let s = model.strings
        let tintOpacity = colorScheme == .dark ? 0.20 : 0.10
        return HStack(alignment: .top, spacing: 9) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.accentColor)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(s.noDeleteBannerTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                Text(s.noDeleteBannerBody)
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
                .fill(Color.accentColor.opacity(tintOpacity))
        )
    }

    private func auditEntryRow(_ entry: ConsentAuditEntry) -> some View {
        let s = model.strings
        let violetOpacity = colorScheme == .dark ? 0.22 : 0.12
        let displayClient = s.localizedClientName(entry.clientName)
        let displayAction = s.localizedAuditIntent(toolName: entry.toolName, rawSummary: entry.actionSummary)
        let displayOutcome = s.localizedConsentOutcome(entry.outcome)
        return HStack(spacing: 10) {
            Text(Self.timeFormatter.string(from: entry.timestamp))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.tertiary)

            HStack(spacing: 3) {
                Image(systemName: "sparkles")
                    .font(.system(size: 9, weight: .medium))
                Text(displayClient)
                    .font(.caption2.weight(.medium))
            }
            .foregroundStyle(Color("BrandViolet"))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color("BrandViolet").opacity(violetOpacity))
            )

            Text(displayAction)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(displayOutcome)
                .font(.callout)
                .foregroundStyle(entry.outcome == .allowed ? Color.green : Color.orange)
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
    }
}
