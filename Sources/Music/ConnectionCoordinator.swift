import Darwin
import Foundation
import MCPCore

public struct ConnectedClientRecord: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: String { displayName.lowercased() }
    public let displayName: String
    public let rawClientName: String
    public let lastSeenAt: Date
    public let lastToolName: String

    public init(
        displayName: String,
        rawClientName: String,
        lastSeenAt: Date,
        lastToolName: String
    ) {
        self.displayName = displayName
        self.rawClientName = rawClientName
        self.lastSeenAt = lastSeenAt
        self.lastToolName = lastToolName
    }
}

public struct ConnectionSnapshot: Codable, Equatable, Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let currentExecutablePath: String
    public let needsReconnect: Bool
    public let hasCompletedOnboarding: Bool
    public let connectedClients: [ConnectedClientRecord]

    public init(
        currentExecutablePath: String,
        needsReconnect: Bool,
        hasCompletedOnboarding: Bool,
        connectedClients: [ConnectedClientRecord]
    ) {
        self.currentExecutablePath = currentExecutablePath
        self.needsReconnect = needsReconnect
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.connectedClients = connectedClients
    }

    public var description: String {
        "ConnectionSnapshot(needsReconnect: \(needsReconnect), hasCompletedOnboarding: \(hasCompletedOnboarding), connectedClients: \(connectedClients.count), path: <redacted>)"
    }

    public var debugDescription: String {
        description
    }
}

private struct PersistedConnectionState: Codable {
    var acknowledgedExecutablePath: String?
    var hasCompletedOnboarding: Bool
    var connectedClients: [ConnectedClientRecord]
}

public actor ConnectionCoordinator {
    public static let activeClientRetentionSeconds: TimeInterval = 30 * 24 * 3600

    private let storageFileURL: URL?
    private let currentExecutablePath: String
    private let clock: @Sendable () -> Date
    private var onStateChanged: (@Sendable (ConnectionSnapshot) -> Void)?

    private var acknowledgedExecutablePath: String?
    private var needsReconnect: Bool
    private var hasCompletedOnboarding: Bool
    private var connectedClients: [ConnectedClientRecord]

    public init(
        storageFileURL: URL? = nil,
        currentExecutablePath: String,
        clock: @escaping @Sendable () -> Date = { Date() },
        onStateChanged: (@Sendable (ConnectionSnapshot) -> Void)? = nil
    ) {
        self.storageFileURL = storageFileURL
        self.currentExecutablePath = currentExecutablePath
        self.clock = clock
        self.onStateChanged = onStateChanged

        let now = clock()
        if let storageFileURL,
           let data = try? Data(contentsOf: storageFileURL),
           let decoded = try? JSONDecoder().decode(PersistedConnectionState.self, from: data)
        {
            self.acknowledgedExecutablePath = decoded.acknowledgedExecutablePath
            self.hasCompletedOnboarding = decoded.hasCompletedOnboarding
            self.connectedClients = Self.pruneAndSort(decoded.connectedClients, now: now)
            if let lastPath = decoded.acknowledgedExecutablePath, !lastPath.isEmpty, lastPath != currentExecutablePath {
                self.needsReconnect = true
            } else {
                self.needsReconnect = false
                if decoded.acknowledgedExecutablePath == nil {
                    self.acknowledgedExecutablePath = currentExecutablePath
                }
            }
        } else {
            self.acknowledgedExecutablePath = currentExecutablePath
            self.needsReconnect = false
            self.hasCompletedOnboarding = false
            self.connectedClients = []
            if let storageFileURL {
                let initial = PersistedConnectionState(
                    acknowledgedExecutablePath: currentExecutablePath,
                    hasCompletedOnboarding: false,
                    connectedClients: []
                )
                if let encoded = try? JSONEncoder().encode(initial) {
                    try? encoded.write(to: storageFileURL, options: .atomic)
                    _ = chmod(storageFileURL.path, mode_t(0o600))
                }
            }
        }
    }

    public func setStateObserver(_ observer: (@Sendable (ConnectionSnapshot) -> Void)?) {
        self.onStateChanged = observer
        observer?(snapshot())
    }

    public func snapshot() -> ConnectionSnapshot {
        ConnectionSnapshot(
            currentExecutablePath: currentExecutablePath,
            needsReconnect: needsReconnect,
            hasCompletedOnboarding: hasCompletedOnboarding,
            connectedClients: Self.pruneAndSort(connectedClients, now: clock())
        )
    }

    public func setupPrompt() -> String {
        ConnectionTemplates.setupPrompt(executablePath: currentExecutablePath)
    }

    public func manualCommand(for client: SupportedMCPClient) -> String {
        client.addCommand(executablePath: currentExecutablePath)
    }

    public func acknowledgeCurrentExecutablePath() {
        let changed = (acknowledgedExecutablePath != currentExecutablePath) || needsReconnect
        acknowledgedExecutablePath = currentExecutablePath
        needsReconnect = false
        if changed {
            persist()
            notifyChanged()
        }
    }

    public func markOnboardingCompleted() {
        guard !hasCompletedOnboarding else { return }
        hasCompletedOnboarding = true
        persist()
        notifyChanged()
    }

    public func recordClientActivity(
        rawClientName: String?,
        toolName: String,
        bridgeExecutablePath: String? = nil
    ) {
        guard let trimmedRaw = rawClientName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmedRaw.isEmpty,
              trimmedRaw.lowercased() != "unknown"
        else {
            return
        }
        guard let friendly = ClientDisplayName.format(trimmedRaw) else { return }

        let now = clock()
        var updated = Self.pruneAndSort(connectedClients, now: now)
        updated.removeAll { $0.displayName.caseInsensitiveCompare(friendly) == .orderedSame }
        updated.insert(
            ConnectedClientRecord(
                displayName: friendly,
                rawClientName: trimmedRaw,
                lastSeenAt: now,
                lastToolName: toolName
            ),
            at: 0
        )
        connectedClients = updated

        if let bridgePath = bridgeExecutablePath, !bridgePath.isEmpty {
            if bridgePath == currentExecutablePath {
                acknowledgedExecutablePath = currentExecutablePath
                needsReconnect = false
            } else {
                needsReconnect = true
            }
        } else {
            acknowledgedExecutablePath = currentExecutablePath
            needsReconnect = false
        }

        persist()
        notifyChanged()
    }

    private static func pruneAndSort(_ list: [ConnectedClientRecord], now: Date) -> [ConnectedClientRecord] {
        var seenKeys = Set<String>()
        var kept: [ConnectedClientRecord] = []
        let sorted = list.sorted { $0.lastSeenAt > $1.lastSeenAt }
        for item in sorted {
            guard now.timeIntervalSince(item.lastSeenAt) <= activeClientRetentionSeconds else {
                continue
            }
            let key = item.displayName.lowercased()
            if seenKeys.insert(key).inserted {
                kept.append(item)
            }
        }
        return kept
    }

    private func persist() {
        guard let storageFileURL else { return }
        let state = PersistedConnectionState(
            acknowledgedExecutablePath: acknowledgedExecutablePath,
            hasCompletedOnboarding: hasCompletedOnboarding,
            connectedClients: connectedClients
        )
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: storageFileURL, options: .atomic)
        _ = chmod(storageFileURL.path, mode_t(0o600))
    }

    private func notifyChanged() {
        onStateChanged?(snapshot())
    }
}
