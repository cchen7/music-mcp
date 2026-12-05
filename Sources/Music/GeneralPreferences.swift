import Darwin
import Foundation
import MCPCore

public enum ResolvedUILanguage: String, Codable, Equatable, Hashable, Sendable {
    case zhHans = "zh-Hans"
    case english = "en"
}

public enum AppLanguagePreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case zhHans = "zh-Hans"
    case english = "en"

    public var id: String { rawValue }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedUILanguage {
        switch self {
        case .zhHans:
            return .zhHans
        case .english:
            return .english
        case .system:
            guard let first = preferredLanguages.first?.lowercased() else {
                return .zhHans
            }
            if first.hasPrefix("zh") {
                return .zhHans
            }
            if first.hasPrefix("en") {
                return .english
            }
            return .zhHans
        }
    }
}

public enum DefaultSleepTimerOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case fifteenMinutes = "15m"
    case thirtyMinutes = "30m"
    case sixtyMinutes = "60m"
    case endOfTrack = "end_of_track"

    public var id: String { rawValue }

    public var sleepTimerCommand: SleepTimerCommand {
        switch self {
        case .fifteenMinutes: return .minutes(15)
        case .thirtyMinutes: return .minutes(30)
        case .sixtyMinutes: return .minutes(60)
        case .endOfTrack: return .endOfTrack
        }
    }
}

public struct GeneralPreferencesSnapshot: Codable, Equatable, Hashable, Sendable {
    public var launchAtLogin: Bool
    public var animateMenuBarIcon: Bool
    public var language: AppLanguagePreference
    public var defaultSleepTimer: DefaultSleepTimerOption

    public init(
        launchAtLogin: Bool = true,
        animateMenuBarIcon: Bool = true,
        language: AppLanguagePreference = .system,
        defaultSleepTimer: DefaultSleepTimerOption = .thirtyMinutes
    ) {
        self.launchAtLogin = launchAtLogin
        self.animateMenuBarIcon = animateMenuBarIcon
        self.language = language
        self.defaultSleepTimer = defaultSleepTimer
    }

    public var resolvedLanguage: ResolvedUILanguage {
        language.resolved()
    }
}

public actor GeneralPreferencesCoordinator {
    private let storageFileURL: URL?
    private var state: GeneralPreferencesSnapshot
    private var onStateChanged: (@Sendable (GeneralPreferencesSnapshot) -> Void)?

    public init(
        storageFileURL: URL? = nil,
        onStateChanged: (@Sendable (GeneralPreferencesSnapshot) -> Void)? = nil
    ) {
        self.storageFileURL = storageFileURL
        self.onStateChanged = onStateChanged

        if let storageFileURL,
           let data = try? Data(contentsOf: storageFileURL),
           let decoded = try? JSONDecoder().decode(GeneralPreferencesSnapshot.self, from: data)
        {
            self.state = decoded
        } else {
            self.state = GeneralPreferencesSnapshot()
            if let storageFileURL, let encoded = try? JSONEncoder().encode(self.state) {
                try? encoded.write(to: storageFileURL, options: .atomic)
                _ = chmod(storageFileURL.path, mode_t(0o600))
            }
        }
    }

    public func setStateObserver(_ observer: (@Sendable (GeneralPreferencesSnapshot) -> Void)?) {
        self.onStateChanged = observer
        observer?(state)
    }

    public func snapshot() -> GeneralPreferencesSnapshot {
        state
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        guard state.launchAtLogin != enabled else { return }
        state.launchAtLogin = enabled
        persistAndNotify()
    }

    public func setAnimateMenuBarIcon(_ enabled: Bool) {
        guard state.animateMenuBarIcon != enabled else { return }
        state.animateMenuBarIcon = enabled
        persistAndNotify()
    }

    public func setLanguage(_ language: AppLanguagePreference) {
        guard state.language != language else { return }
        state.language = language
        persistAndNotify()
    }

    public func setDefaultSleepTimer(_ option: DefaultSleepTimerOption) {
        guard state.defaultSleepTimer != option else { return }
        state.defaultSleepTimer = option
        persistAndNotify()
    }

    private func persistAndNotify() {
        if let storageFileURL, let data = try? JSONEncoder().encode(state) {
            try? data.write(to: storageFileURL, options: .atomic)
            _ = chmod(storageFileURL.path, mode_t(0o600))
        }
        onStateChanged?(state)
    }
}

// MARK: - Sanitized 7-Day Diagnostic Report Builder (F-SET-02 & S5: Zero Tokens, Zero Paths, Zero Library Data)

public struct DiagnosticReport: Codable, Equatable, Sendable {
    public struct RuntimeFlags: Codable, Equatable, Sendable {
        public let authorization_status: String
        public let can_play_catalog: Bool?
        public let playback_state: String
        public let network_constrained: Bool
        public let needs_reconnect: Bool
        public let sharing_enabled: Bool
        public let changes_enabled: Bool
        public let launch_at_login: Bool
        public let animate_menubar_icon: Bool
        public let language_preference: String
        public let default_sleep_timer: String
        public let tool_count: Int
        public let prompt_count: Int
        public let resource_count: Int
    }

    public struct ClientSummary: Codable, Equatable, Sendable {
        public let display_name: String
        public let last_seen_at: String
        public let last_tool_name: String
    }

    public struct PermissionEvent: Codable, Equatable, Sendable {
        public let timestamp: String
        public let client_name: String
        public let tier: String
        public let outcome: String
    }

    public struct ToolCallMeta: Codable, Equatable, Sendable {
        public let timestamp: String
        public let client_name: String
        public let tool_name: String
    }

    public let schema_version: Int
    public let generated_at: String
    public let retention_window_days: Int
    public let app_version: String
    public let macos_version: String
    public let executable_location_category: String
    public let runtime_flags: RuntimeFlags
    public let connected_clients_7d: [ClientSummary]
    public let permission_events_7d: [PermissionEvent]
    public let recent_tool_calls_7d: [ToolCallMeta]
}

public enum DiagnosticReportBuilder {
    public static let retentionSeconds: TimeInterval = 7 * 24 * 3600

    public static func classifyExecutableLocation(_ rawPath: String) -> String {
        if rawPath.hasPrefix("/Applications/") {
            return "system_applications"
        }
        if rawPath.contains("/DerivedData/") || rawPath.contains("/build/") {
            return "local_build_redacted"
        }
        return "custom_location_redacted"
    }

    public static func build(
        now: Date = Date(),
        macosVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        uiState: ResidentUIState,
        permissionSnapshot: PermissionSnapshot,
        connectionSnapshot: ConnectionSnapshot,
        generalPreferences: GeneralPreferencesSnapshot,
        networkConstrained: Bool,
        recentIPCCalls: [(timestampISO: String, rawClientName: String, toolName: String)]
    ) -> DiagnosticReport {
        let iso = ISO8601DateFormatter()

        let clients7d: [DiagnosticReport.ClientSummary] = connectionSnapshot.connectedClients
            .filter { now.timeIntervalSince($0.lastSeenAt) <= retentionSeconds }
            .map {
                DiagnosticReport.ClientSummary(
                    display_name: Self.sanitizeClientName($0.displayName),
                    last_seen_at: iso.string(from: $0.lastSeenAt),
                    last_tool_name: Self.sanitizeToolName($0.lastToolName)
                )
            }

        let permEvents7d: [DiagnosticReport.PermissionEvent] = permissionSnapshot.recentRequests
            .filter { now.timeIntervalSince($0.timestamp) <= retentionSeconds }
            .map {
                DiagnosticReport.PermissionEvent(
                    timestamp: iso.string(from: $0.timestamp),
                    client_name: Self.sanitizeClientName($0.clientName),
                    tier: $0.tier.rawValue,
                    outcome: $0.outcome.rawValue
                )
            }

        let calls7d: [DiagnosticReport.ToolCallMeta] = recentIPCCalls.compactMap { entry in
            guard let parsedDate = iso.date(from: entry.timestampISO),
                  now.timeIntervalSince(parsedDate) <= retentionSeconds
            else {
                return nil
            }
            return DiagnosticReport.ToolCallMeta(
                timestamp: entry.timestampISO,
                client_name: Self.sanitizeClientName(entry.rawClientName),
                tool_name: Self.sanitizeToolName(entry.toolName)
            )
        }

        let flags = DiagnosticReport.RuntimeFlags(
            authorization_status: uiState.authorizationStatus,
            can_play_catalog: uiState.canPlayCatalog,
            playback_state: uiState.playbackState,
            network_constrained: networkConstrained,
            needs_reconnect: connectionSnapshot.needsReconnect,
            sharing_enabled: permissionSnapshot.sharingEnabled,
            changes_enabled: permissionSnapshot.changesEnabled,
            launch_at_login: generalPreferences.launchAtLogin,
            animate_menubar_icon: generalPreferences.animateMenuBarIcon,
            language_preference: generalPreferences.language.rawValue,
            default_sleep_timer: generalPreferences.defaultSleepTimer.rawValue,
            tool_count: ToolCatalog.allTools.count,
            prompt_count: MCPPromptCatalog.allPrompts.count,
            resource_count: MCPResourceCatalog.allResources.count
        )

        return DiagnosticReport(
            schema_version: 1,
            generated_at: iso.string(from: now),
            retention_window_days: 7,
            app_version: ToolCatalog.serverVersion,
            macos_version: macosVersion,
            executable_location_category: classifyExecutableLocation(connectionSnapshot.currentExecutablePath),
            runtime_flags: flags,
            connected_clients_7d: clients7d,
            permission_events_7d: permEvents7d,
            recent_tool_calls_7d: calls7d
        )
    }

    public static func encodeJSON(_ report: DiagnosticReport) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(report)
    }

    private static func sanitizeToolName(_ raw: String) -> String {
        let knownNames = Set(ToolCatalog.allTools.map(\.name)).union(["resources/read"])
        return knownNames.contains(raw) ? raw : "custom_or_unknown"
    }

    private static func sanitizeClientName(_ raw: String?) -> String {
        guard let formatted = ClientDisplayName.format(raw) else {
            return "Custom MCP Client"
        }
        switch formatted {
        case "Codex", "Antigravity":
            return formatted
        default:
            return "Custom MCP Client"
        }
    }
}
