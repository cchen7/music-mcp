import AppKit
import Foundation
import MCPCore
import Music
import Network
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Network Low Data Mode Monitor (S7, F-UI-09)

@MainActor
final class NetworkConstraintMonitor {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "dev.agentdj.network.monitor", qos: .utility)
    private var started = false

    func start(onConstrainedChanged: @escaping @MainActor (Bool) -> Void) {
        guard !started else { return }
        started = true

        #if DEBUG
        if ProcessInfo.processInfo.environment["AGENTDJ_SIMULATE_LOW_DATA"] == "1" {
            onConstrainedChanged(true)
            return
        }
        #endif

        monitor.pathUpdateHandler = { path in
            let constrained = path.isConstrained
            Task { @MainActor in
                onConstrainedChanged(constrained)
            }
        }
        monitor.start(queue: queue)
    }

    func stop() {
        guard started else { return }
        started = false
        monitor.cancel()
    }
}

// MARK: - Launch at Login Helper (SMAppService, macOS 14.0+, F-SET-04)

enum LaunchAtLoginService {
    static func apply(enabled: Bool) {
        let bundlePath = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let service = SMAppService.mainApp
        do {
            if enabled {
                guard bundlePath.hasPrefix("/Applications/") else { return }
                if service.status != .enabled {
                    try service.register()
                }
            } else {
                if service.status == .enabled {
                    try service.unregister()
                }
            }
        } catch {
            // Ignore when running outside /Applications or without login-item entitlement.
        }
    }
}

// MARK: - Settings · General Tab Content (Figma 12:852 / 12:874)

struct GeneralSettingsContentView: View {
    @ObservedObject var model: MenuBarPanelModel
    @State private var didExportFeedback = false

    var body: some View {
        let s = model.strings
        let prefs = model.generalPreferences

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Group 1: Launch at Login / Menu Bar Icon Animation / Language
                VStack(spacing: 0) {
                    generalToggleRow(
                        title: s.launchAtLoginTitle,
                        subtitle: s.launchAtLoginSubtitle,
                        isOn: Binding(
                            get: { prefs.launchAtLogin },
                            set: { model.setLaunchAtLogin($0) }
                        )
                    )

                    Divider()

                    generalToggleRow(
                        title: s.animateIconTitle,
                        subtitle: s.animateIconSubtitle,
                        isOn: Binding(
                            get: { prefs.animateMenuBarIcon },
                            set: { model.setAnimateMenuBarIcon($0) }
                        )
                    )

                    Divider()

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.languageTitle)
                                .font(.body)
                                .foregroundStyle(.primary)
                            Text(s.languageSubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker(
                            s.languageTitle,
                            selection: Binding(
                                get: { prefs.language },
                                set: { model.setAppLanguage($0) }
                            )
                        ) {
                            ForEach(AppLanguagePreference.allCases) { item in
                                Text(s.languageOptionLabel(item)).tag(item)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityLabel(s.languageTitle)
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 12)
                    .padding(.vertical, 10)
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.03))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                )

                // Group 2: Default Sleep Timer Duration
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.defaultSleepTitle)
                            .font(.body)
                            .foregroundStyle(.primary)
                        Text(s.defaultSleepSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker(
                        s.defaultSleepTitle,
                        selection: Binding(
                            get: { prefs.defaultSleepTimer },
                            set: { model.setDefaultSleepTimer($0) }
                        )
                    ) {
                        ForEach(DefaultSleepTimerOption.allCases) { option in
                            Text(s.sleepOptionLabel(option)).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel(s.defaultSleepTitle)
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

                // Group 3: 7-Day Sanitized Diagnostic Export (S5)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.diagnosticsTitle)
                            .font(.body)
                            .foregroundStyle(.primary)
                        Text(s.diagnosticsSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(didExportFeedback ? s.exportedFeedback : s.exportEllipsis) {
                        model.exportDiagnosticsInteractive { ok in
                            guard ok else { return }
                            didExportFeedback = true
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                didExportFeedback = false
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(s.diagnosticsTitle)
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

                Text(s.versionFooter(ToolCatalog.serverVersion))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
    }

    private func generalToggleRow(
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
        .padding(.vertical, 10)
    }
}

// MARK: - Settings · About Tab Content

struct AboutSettingsContentView: View {
    @ObservedObject var model: MenuBarPanelModel

    var body: some View {
        let s = model.strings
        ScrollView {
            VStack(spacing: 14) {
            AgentDJBrandIcon(size: 68, cornerRadius: 15.5)

            VStack(spacing: 4) {
                Text("AgentDJ \(ToolCatalog.serverVersion)")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                Text(
                    s.tr(
                        "面向 macOS 的本机 Apple Music MCP 播放器",
                        "Local Apple Music MCP Player for macOS"
                    )
                    )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 10) {
                aboutBullet(
                    symbol: "lock.shield",
                    title: s.tr("默认私密 · 无账号无统计", "Private by Default · Zero Tracking"),
                    detail: s.tr(
                        "仅通过本机沙盒 Unix 通道通信，不开放任何网络端口。",
                        "Communicates strictly over a sandboxed local Unix socket with zero open ports."
                    )
                    )
                aboutBullet(
                    symbol: "hand.raised",
                    title: s.tr("永不删除资料库内容", "Never Deletes Library Content"),
                    detail: s.tr(
                        "只支持搜索、播放与经你同意的新建/追加，物理不含删除或重命名代码。",
                        "Supports search, playback, and opt-in additions—delete and rename APIs do not exist."
                    )
                    )
                aboutBullet(
                    symbol: "sparkles",
                    title: s.tr(
                        "\(ToolCatalog.allTools.count) 个工具 · \(MCPPromptCatalog.allPrompts.count) 个预设模板 · 实时状态资源",
                        "\(ToolCatalog.allTools.count) Tools · \(MCPPromptCatalog.allPrompts.count) Prompts · Live Now-Playing Resource"
                    ),
                    detail: s.tr(
                        "支持 Codex CLI 与 Antigravity CLI，客户端退出后音乐继续播放。",
                        "Built for Codex CLI and Antigravity CLI; playback continues after your AI client exits."
                    )
                    )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: 460, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.03))
                )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )

            Text(s.versionFooter(ToolCatalog.serverVersion))
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity)
        }
    }

    private func aboutBullet(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
