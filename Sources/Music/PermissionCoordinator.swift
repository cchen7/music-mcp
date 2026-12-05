import Foundation
import MCPCore

public enum ConsentDecision: String, Codable, Equatable, Sendable {
    case allow
    case decline
}

public enum ConsentOutcome: String, Codable, Equatable, Sendable {
    case allowed
    case declined
    case timedOut = "timed_out"

    public var displayLabel: String {
        switch self {
        case .allowed:
            return "已允许"
        case .declined:
            return "已拒绝（以后再说）"
        case .timedOut:
            return "已超时"
        }
    }
}

public struct ConsentPromptRequest: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let tier: PermissionTier
    public let clientName: String
    public let toolName: String
    public let intentSummary: String
    public let createdAt: Date
    public let expiresAt: Date
    public let durationSeconds: Int

    public init(
        id: UUID = UUID(),
        tier: PermissionTier,
        clientName: String,
        toolName: String,
        intentSummary: String,
        createdAt: Date,
        expiresAt: Date,
        durationSeconds: Int
    ) {
        self.id = id
        self.tier = tier
        self.clientName = clientName
        self.toolName = toolName
        self.intentSummary = intentSummary
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.durationSeconds = durationSeconds
    }
}

public struct ConsentAuditEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let tier: PermissionTier
    public let clientName: String
    public let toolName: String
    public let actionSummary: String
    public let outcome: ConsentOutcome

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        tier: PermissionTier,
        clientName: String,
        toolName: String,
        actionSummary: String,
        outcome: ConsentOutcome
    ) {
        self.id = id
        self.timestamp = timestamp
        self.tier = tier
        self.clientName = clientName
        self.toolName = toolName
        self.actionSummary = actionSummary
        self.outcome = outcome
    }
}

public struct PermissionSnapshot: Codable, Equatable, Hashable, Sendable {
    public let sharingEnabled: Bool
    public let changesEnabled: Bool
    public let activePrompt: ConsentPromptRequest?
    public let recentRequests: [ConsentAuditEntry]

    public init(
        sharingEnabled: Bool,
        changesEnabled: Bool,
        activePrompt: ConsentPromptRequest?,
        recentRequests: [ConsentAuditEntry]
    ) {
        self.sharingEnabled = sharingEnabled
        self.changesEnabled = changesEnabled
        self.activePrompt = activePrompt
        self.recentRequests = recentRequests
    }
}

private struct PersistedPrivacyState: Codable {
    var sharingEnabled: Bool
    var changesEnabled: Bool
    var recentRequests: [ConsentAuditEntry]
}

public actor PermissionCoordinator {
    public static let maxAuditEntries = 50

    private let storageFileURL: URL?
    private let consentTimeoutSeconds: Double
    private let declineCooldownSeconds: Double
    private let clock: @Sendable () -> Date
    private var onStateChanged: (@Sendable (PermissionSnapshot) -> Void)?

    private var sharingEnabled: Bool = false
    private var changesEnabled: Bool = false
    private var recentRequests: [ConsentAuditEntry] = []
    private var lastDeclinedAt: [PermissionTier: Date] = [:]

    private struct ActivePromptContext {
        let request: ConsentPromptRequest
        var waiters: [CheckedContinuation<ConsentOutcome, Never>]
        var timeoutTask: Task<Void, Never>?
    }

    private struct QueuedTierWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var activeContext: ActivePromptContext?
    private var promptQueue: [QueuedTierWaiter] = []
    private var presenterAttached: Bool

    public init(
        storageFileURL: URL? = nil,
        consentTimeoutSeconds: Double = 60.0,
        declineCooldownSeconds: Double = 30.0,
        presenterAttached: Bool = true,
        clock: @escaping @Sendable () -> Date = { Date() },
        onStateChanged: (@Sendable (PermissionSnapshot) -> Void)? = nil
    ) {
        self.storageFileURL = storageFileURL
        self.consentTimeoutSeconds = max(0.05, consentTimeoutSeconds)
        self.declineCooldownSeconds = max(0.0, declineCooldownSeconds)
        self.presenterAttached = presenterAttached
        self.clock = clock
        self.onStateChanged = onStateChanged

        if let storageFileURL,
           let data = try? Data(contentsOf: storageFileURL),
           let decoded = try? JSONDecoder().decode(PersistedPrivacyState.self, from: data)
        {
            self.sharingEnabled = decoded.sharingEnabled
            self.changesEnabled = decoded.changesEnabled
            self.recentRequests = Array(decoded.recentRequests.prefix(Self.maxAuditEntries))
        }
    }

    public func setStateObserver(
        presenterAttached: Bool = true,
        observer: (@Sendable (PermissionSnapshot) -> Void)?
    ) {
        self.presenterAttached = presenterAttached
        self.onStateChanged = observer
        let current = snapshot()
        observer?(current)
    }

    public func snapshot() -> PermissionSnapshot {
        PermissionSnapshot(
            sharingEnabled: sharingEnabled,
            changesEnabled: changesEnabled,
            activePrompt: activeContext?.request,
            recentRequests: recentRequests
        )
    }

    public func isTierEnabled(_ tier: PermissionTier) -> Bool {
        switch tier {
        case .t0: return true
        case .t1: return sharingEnabled
        case .t2: return changesEnabled
        }
    }

    public func setSharingEnabled(_ enabled: Bool) {
        guard sharingEnabled != enabled else { return }
        sharingEnabled = enabled
        lastDeclinedAt[.t1] = nil
        persist()
        if enabled, activeContext?.request.tier == .t1 {
            finishActivePrompt(with: .allowed, recordAuditForPrompt: true)
        } else {
            notifyChanged()
        }
    }

    public func setChangesEnabled(_ enabled: Bool) {
        guard changesEnabled != enabled else { return }
        changesEnabled = enabled
        lastDeclinedAt[.t2] = nil
        persist()
        if enabled, activeContext?.request.tier == .t2 {
            finishActivePrompt(with: .allowed, recordAuditForPrompt: true)
        } else {
            notifyChanged()
        }
    }

    public func clearRecentRequests() {
        guard !recentRequests.isEmpty else { return }
        recentRequests.removeAll()
        persist()
        notifyChanged()
    }

    public func resolveActivePrompt(id: UUID? = nil, decision: ConsentDecision) {
        guard let current = activeContext else { return }
        if let id, current.request.id != id {
            return
        }
        switch decision {
        case .allow:
            switch current.request.tier {
            case .t1:
                sharingEnabled = true
                lastDeclinedAt[.t1] = nil
            case .t2:
                changesEnabled = true
                lastDeclinedAt[.t2] = nil
            case .t0:
                break
            }
            persist()
            finishActivePrompt(with: .allowed, recordAuditForPrompt: true)
        case .decline:
            lastDeclinedAt[current.request.tier] = clock()
            finishActivePrompt(with: .declined, recordAuditForPrompt: true)
        }
    }

    public func authorize(
        tier: PermissionTier,
        toolName: String,
        rawClientName: String?,
        sanitizedIntent: String
    ) async throws {
        guard tier != .t0 else { return }

        let clientDisplay = ClientDisplayName.format(rawClientName) ?? "本机 AI"
        let arrivalTime = clock()

        if isTierEnabled(tier) {
            appendAudit(
                ConsentAuditEntry(
                    timestamp: arrivalTime,
                    tier: tier,
                    clientName: clientDisplay,
                    toolName: toolName,
                    actionSummary: sanitizedIntent,
                    outcome: .allowed
                )
            )
            return
        }

        if let declinedAt = lastDeclinedAt[tier],
           arrivalTime.timeIntervalSince(declinedAt) < declineCooldownSeconds
        {
            throw Self.makeTierDisabledError(tier: tier)
        }

        if !presenterAttached {
            appendAudit(
                ConsentAuditEntry(
                    timestamp: arrivalTime,
                    tier: tier,
                    clientName: clientDisplay,
                    toolName: toolName,
                    actionSummary: sanitizedIntent,
                    outcome: .declined
                )
            )
            throw Self.makeTierDisabledError(tier: tier)
        }

        // If another tier's prompt is currently displayed, wait up to consentTimeoutSeconds for our turn.
        while let existing = activeContext, existing.request.tier != tier {
            let elapsedWaiting = clock().timeIntervalSince(arrivalTime)
            let remainingBudget = consentTimeoutSeconds - elapsedWaiting
            if remainingBudget <= 0.02 {
                throw Self.makeConsentPendingError(tier: tier)
            }
            let turnGranted = await waitForPromptSlot(timeoutSeconds: remainingBudget)
            if !turnGranted {
                throw Self.makeConsentPendingError(tier: tier)
            }
            if isTierEnabled(tier) {
                appendAudit(
                    ConsentAuditEntry(
                        timestamp: clock(),
                        tier: tier,
                        clientName: clientDisplay,
                        toolName: toolName,
                        actionSummary: sanitizedIntent,
                        outcome: .allowed
                    )
                )
                return
            }
            if let declinedAt = lastDeclinedAt[tier],
               clock().timeIntervalSince(declinedAt) < declineCooldownSeconds
            {
                throw Self.makeTierDisabledError(tier: tier)
            }
        }

        // Coalesce onto an already-open prompt for the exact same tier if present.
        if activeContext?.request.tier == tier {
            let outcome = await withCheckedContinuation { (cont: CheckedContinuation<ConsentOutcome, Never>) in
                activeContext?.waiters.append(cont)
            }
            appendAudit(
                ConsentAuditEntry(
                    timestamp: clock(),
                    tier: tier,
                    clientName: clientDisplay,
                    toolName: toolName,
                    actionSummary: sanitizedIntent,
                    outcome: outcome
                )
            )
            try handleOutcome(outcome, for: tier)
            return
        }

        // Start a brand-new 60s consent prompt for this tier.
        let startedAt = clock()
        let wholeSeconds = max(1, Int(consentTimeoutSeconds.rounded()))
        let req = ConsentPromptRequest(
            tier: tier,
            clientName: clientDisplay,
            toolName: toolName,
            intentSummary: sanitizedIntent,
            createdAt: startedAt,
            expiresAt: startedAt.addingTimeInterval(consentTimeoutSeconds),
            durationSeconds: wholeSeconds
        )

        let promptID = req.id
        let timeoutSeconds = consentTimeoutSeconds
        let outcome = await withCheckedContinuation { (cont: CheckedContinuation<ConsentOutcome, Never>) in
            let timerTask = Task { [weak self] in
                let nanos = UInt64(max(0.02, timeoutSeconds) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled, let self else { return }
                await self.handlePromptTimeout(promptID: promptID)
            }
            self.activeContext = ActivePromptContext(
                request: req,
                waiters: [cont],
                timeoutTask: timerTask
            )
            self.notifyChanged()
        }

        try handleOutcome(outcome, for: tier)
    }

    private func handlePromptTimeout(promptID: UUID) {
        guard let current = activeContext, current.request.id == promptID else { return }
        lastDeclinedAt[current.request.tier] = clock()
        finishActivePrompt(with: .timedOut, recordAuditForPrompt: true)
    }

    private func finishActivePrompt(with outcome: ConsentOutcome, recordAuditForPrompt: Bool) {
        guard let finished = activeContext else { return }
        finished.timeoutTask?.cancel()
        activeContext = nil

        if recordAuditForPrompt {
            let entry = ConsentAuditEntry(
                timestamp: clock(),
                tier: finished.request.tier,
                clientName: finished.request.clientName,
                toolName: finished.request.toolName,
                actionSummary: finished.request.intentSummary,
                outcome: outcome
            )
            recentRequests.insert(entry, at: 0)
            if recentRequests.count > Self.maxAuditEntries {
                recentRequests.removeLast(recentRequests.count - Self.maxAuditEntries)
            }
            persist()
        }

        notifyChanged()

        for waiter in finished.waiters {
            waiter.resume(returning: outcome)
        }

        if !promptQueue.isEmpty {
            let queued = promptQueue
            promptQueue.removeAll()
            for item in queued {
                item.continuation.resume(returning: true)
            }
        }
    }

    private func waitForPromptSlot(timeoutSeconds: Double) async -> Bool {
        let waiterID = UUID()
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            promptQueue.append(QueuedTierWaiter(id: waiterID, continuation: cont))
            Task { [weak self] in
                let nanos = UInt64(max(0.02, timeoutSeconds) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled, let self else { return }
                await self.expireQueuedWaiter(id: waiterID)
            }
        }
    }

    private func expireQueuedWaiter(id: UUID) {
        guard let idx = promptQueue.firstIndex(where: { $0.id == id }) else { return }
        let removed = promptQueue.remove(at: idx)
        removed.continuation.resume(returning: false)
    }

    private func handleOutcome(_ outcome: ConsentOutcome, for tier: PermissionTier) throws {
        switch outcome {
        case .allowed:
            return
        case .declined:
            throw Self.makeTierDisabledError(tier: tier)
        case .timedOut:
            throw Self.makeConsentPendingError(tier: tier)
        }
    }

    private func appendAudit(_ entry: ConsentAuditEntry) {
        recentRequests.insert(entry, at: 0)
        if recentRequests.count > Self.maxAuditEntries {
            recentRequests.removeLast(recentRequests.count - Self.maxAuditEntries)
        }
        persist()
        notifyChanged()
    }

    private func persist() {
        guard let storageFileURL else { return }
        let state = PersistedPrivacyState(
            sharingEnabled: sharingEnabled,
            changesEnabled: changesEnabled,
            recentRequests: recentRequests
        )
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: storageFileURL, options: .atomic)
        _ = chmod(storageFileURL.path, mode_t(0o600))
    }

    private func notifyChanged() {
        guard let onStateChanged else { return }
        let snap = snapshot()
        onStateChanged(snap)
    }

    public static func makeTierDisabledError(tier: PermissionTier) -> AgentDJToolError {
        switch tier {
        case .t1:
            return AgentDJToolError(
                code: .sharingOff,
                message: "Library and listening history sharing ('共享资料库和收听记录') is turned off.",
                hint: "Ask the user to enable '共享资料库和收听记录' in AgentDJ, or continue using catalog search and playback tools without personal library data."
            )
        case .t2:
            return AgentDJToolError(
                code: .changesOff,
                message: "Library modification permission ('允许修改资料库') is turned off.",
                hint: "Ask the user to enable '允许修改资料库' in AgentDJ, or play the songs directly with queue_play without saving to the library."
            )
        case .t0:
            return AgentDJToolError(
                code: .notAuthorized,
                message: "Apple Music authorization is required.",
                hint: "Open AgentDJ in the macOS menu bar and complete Apple Music setup."
            )
        }
    }

    public static func makeConsentPendingError(tier: PermissionTier) -> AgentDJToolError {
        let permissionName = (tier == .t2) ? "允许修改资料库" : "共享资料库和收听记录"
        return AgentDJToolError(
            code: .consentPending,
            message: "Timed out waiting 60s for the user to respond to the '\(permissionName)' consent prompt.",
            hint: "Tell the user to check the AgentDJ consent prompt or toggle '\(permissionName)' in the AgentDJ menu bar panel, then retry."
        )
    }

    /// Produces a privacy-safe, content-free summary for UI & local audit logs (F-PERM-07 / S5: never logs library content).
    public static func sanitizedIntent(toolName: String, itemCount: Int? = nil) -> String {
        switch toolName {
        case "history_recent":
            return "读取最近播放"
        case "history_top":
            return "查看常听音乐与艺人"
        case "library_search":
            return "搜索资料库"
        case "library_playlists":
            return "查看歌单列表"
        case "playlist_tracks":
            return "读取个人歌单曲目"
        case "album_tracks":
            return "读取资料库专辑曲目"
        case "artist_details":
            return "读取资料库艺人详情"
        case "collection_play":
            return "播放个人资料库集合"
        case "playlist_create":
            if let itemCount, itemCount > 0 {
                return "新建歌单（\(itemCount) 首）"
            }
            return "新建歌单"
        case "playlist_append":
            if let itemCount, itemCount > 0 {
                return "向歌单追加歌曲（\(itemCount) 首）"
            }
            return "向歌单追加歌曲"
        case "library_add":
            if let itemCount, itemCount > 0 {
                return "加入资料库（\(itemCount) 项）"
            }
            return "加入资料库"
        case "song_rate":
            return "标记歌曲喜欢 / 不喜欢"
        default:
            return "访问音乐资料库"
        }
    }
}
