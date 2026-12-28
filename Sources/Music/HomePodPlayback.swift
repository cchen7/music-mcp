import Foundation
import MCPCore

/// A connection controls one player per app. Titles, timestamps and other mutable
/// metadata are not part of its identity.
struct HomePodPlayer: Hashable {
    let bundle: String
    let identifier: String?
    let origin: UInt64?

    init(_ path: Data) throws {
        let route = try MediaFields(path)
        guard let bundle = try route.nested(2)?.text(2), !bundle.isEmpty else {
            throw HomePodFailure.wrongTarget
        }
        self.bundle = bundle
        identifier = try route.nested(3)?.text(1)
        origin = try route.nested(1)?.number(3)
        if let identifier, identifier.isEmpty { throw HomePodFailure.wrongTarget }
    }
}

struct HomePodState {
    static let music = "com.apple.Music"
    private(set) var primary: String?
    private var paths = [String: HomePodPlayer]()
    private var playerStates = [HomePodPlayer: UInt64]()
    private func status(_ bundle: String) -> UInt64? {
        paths[bundle].flatMap { playerStates[$0] }
    }
    var playing: Bool { status(Self.music) == 1 }
    var paused: Bool { status(Self.music) == 2 }
    private(set) var path = MediaFields.blob(2, MediaFields.str(2, music))
    private(set) var canQueue = false
    private(set) var canPause = false
    private(set) var autoplay: Bool?
    private(set) var single = false
    private(set) var volumeOutput = HomePodVolumeOutput()

    private mutating func bind(_ player: HomePodPlayer, route: Data) throws {
        if let bound = paths[player.bundle], bound != player {
            // Do not inherit another player's state, capability bits or command destination.
            throw HomePodFailure.wrongTarget
        }
        paths[player.bundle] = player
        if player.bundle == Self.music, let data = try MediaFields(route).bytes(3) {
            path = MediaFields.blob(2, MediaFields.str(2, Self.music)) + MediaFields.blob(3, data)
        }
    }

    func verify(_ player: HomePodPlayer) throws {
        guard single, player.bundle == Self.music, player == paths[Self.music] else {
            throw HomePodFailure.wrongTarget
        }
    }

    mutating func beginCommand(on player: HomePodPlayer) throws {
        try verify(player)
        // A cached pre-command play/pause state is not an acknowledgment of this request.
        playerStates.removeValue(forKey: player)
    }

    mutating func consume(_ message: MediaFields) throws {
        switch message.number(1) {
        case 15, 37:
            guard let info = try message.nested(20) else { throw HomePodFailure.malformed }
            if [23, 24, 37].contains(where: { (info.number($0) ?? 0) != 0 }) ||
                [28, 44, 48, 54].contains(where: { info.blocks[$0] != nil }) ||
                info.bytes(35)?.isEmpty == false ||
                (info.number(51) ?? 0) > 1 {
                single = false
                throw HomePodFailure.grouped
            }
            let initial = message.number(1) == 15
            volumeOutput.update(info, initial: initial)
            if initial { single = true }
        case 17:
            volumeOutput.capabilities(try message.nested(22))
        case 64:
            let change = try message.nested(68)
            volumeOutput.capabilities(try change?.nested(1), output: change?.text(4))
        case 65:
            guard let outputs = try message.nested(69) else { throw HomePodFailure.malformed }
            if (outputs.blocks[1]?.count ?? 0) > 1 || (outputs.blocks[3]?.count ?? 0) > 1 {
                single = false
                throw HomePodFailure.grouped
            }
        case 46:
            primary = try message.nested(50)?.nested(1)?.text(2)
        case 47:
            guard let route = try message.nested(51)?.bytes(1) else { throw HomePodFailure.wrongTarget }
            let player = try HomePodPlayer(route)
            try bind(player, route: route)
            if primary == nil { primary = player.bundle }
        case 4, 72:
            guard let state = try message.nested(message.number(1) == 4 ? 9 : 75) else { return }
            // Unsolicited queue updates can omit the player route. A shared session
            // invalidates single-speaker control even when the requested reply was valid.
            if message.number(1) == 4, let queue = try state.nested(3), HomePodQueue.isShared(queue) {
                single = false
                throw HomePodFailure.grouped
            }
            guard let route = state.bytes(9) else { return }
            let player = try HomePodPlayer(route)
            // Default command lists may only name the app. They cannot select a player or
            // update its transport state.
            if message.number(1) == 4 || player.identifier != nil {
                try bind(player, route: route)
                if message.number(1) == 4, let value = state.number(6) { playerStates[player] = value }
            }
            guard player.bundle == Self.music else { return }
            let commands = try state.nested(2)
            for data in commands?.blocks[1] ?? [] {
                let info = try MediaFields(data)
                let enabled = info.number(2) == 1
                switch info.number(1) {
                case 48:
                    var types = info.numbers[17] ?? []
                    for packed in info.blocks[17] ?? [] {
                        var i = packed.startIndex
                        while i < packed.endIndex { types.append(try MediaFields.varint(packed, &i)) }
                    }
                    canQueue = enabled && types.contains(3)
                case 2: canPause = enabled
                case 135: if let mode = info.number(26) { autoplay = mode == 3 }
                default: break
                }
            }
        default: break
        }
    }

    static func checkResult(_ reply: MediaFields) throws {
        let nested = try reply.nested(6)
        guard (reply.number(1) ?? 0) == 0, (nested?.number(2) ?? 0) == 0, nested?.bytes(5) == nil,
              (reply.numbers[2] ?? []).allSatisfy({ $0 == 0 }) else { throw HomePodFailure.commandRefused }
        // Repeated handler statuses may also be packed into a length-delimited field.
        for block in reply.blocks[2] ?? [] {
            var cursor = block.startIndex
            while cursor < block.endIndex {
                guard try MediaFields.varint(block, &cursor) == 0 else { throw HomePodFailure.commandRefused }
            }
        }
        for status in nested?.blocks[3] ?? [] {
            let item = try MediaFields(status)
            guard (item.number(1) ?? 0) == 0, item.bytes(4) == nil else { throw HomePodFailure.commandRefused }
        }
    }
}

struct HomePodQueue {
    let path: Data
    let player: HomePodPlayer
    let entries: [[String]]
    let position: Double?

    static func isShared(_ queue: MediaFields) -> Bool { queue.blocks[8] != nil }

    init(_ state: MediaFields) throws {
        guard let route = state.bytes(9),
              let queue = try state.nested(3), let path = queue.bytes(5),
              (queue.number(1) ?? 0) == 0 else { throw HomePodFailure.wrongTarget }
        player = try HomePodPlayer(path)
        guard player.bundle == HomePodState.music, try HomePodPlayer(route) == player else {
            throw HomePodFailure.wrongTarget
        }
        guard !Self.isShared(queue) else { throw HomePodFailure.grouped }
        self.path = path
        let items = try (queue.blocks[2] ?? []).map { try MediaFields($0).nested(2) }
        entries = items.map { item in
            // A lyrics identifier can refer to a different recording.
            let storeIDs = [54, 55].compactMap { item?.number($0) }.filter { $0 > 0 }.map(String.init)
            if !storeIDs.isEmpty { return storeIDs }
            if let id = item?.number(103), id > 0 { return [String(id)] }
            return [item?.text(44)].compactMap { $0 }
        }
        let info = try state.nested(1)
        let metadata = items.first ?? nil
        let elapsed = (metadata?.number(35) ?? info?.number(4)).map(Double.init(bitPattern:))
        if let elapsed, elapsed.isFinite, elapsed >= 0 {
            // Display-time extrapolation on the Mac cannot establish remote progress.
            position = elapsed
        } else {
            position = nil
        }
    }

    func matches(_ ids: [String]) -> Bool {
        entries.count >= ids.count && !ids.isEmpty && zip(entries, ids).allSatisfy { $0.contains($1) }
    }
}

public struct HomePodReceipt: Codable, Equatable, Sendable {
    public let state: String
    public let speaker_state: String?
    public let volume: Int?
    public let progress_verified: Bool?
    public let message: String?
    public let resolved_song_ids: [String]
    public let elapsed_s: Double?
    public let autoplay: Bool?

    init(state: String, resolved_song_ids: [String], elapsed_s: Double?, autoplay: Bool?, volume: Int? = nil) {
        self.state = state
        self.volume = volume
        self.resolved_song_ids = resolved_song_ids
        self.elapsed_s = elapsed_s
        self.autoplay = autoplay
        speaker_state = state == "queue_confirmed" ? "playing" : state
        progress_verified = state == "paused" ? nil : elapsed_s != nil
        message = state == "queue_confirmed" ? "已投送，音箱报告播放中，进度未确认" : nil
    }

    init(volume: Int) {
        self.volume = volume
        state = "volume_confirmed"
        speaker_state = nil
        resolved_song_ids = []
        progress_verified = nil
        message = nil
        elapsed_s = nil
        autoplay = nil
    }
}

extension HomePodState {
    func permits(_ request: HomePodRequest) throws {
        guard single else { throw HomePodFailure.grouped }
        switch request {
        case .volume: break
        case .pause:
            guard primary == Self.music, paused || canPause else { throw HomePodFailure.unsupported }
        case .play(_, let replace, _):
            guard canQueue else { throw HomePodFailure.unsupported }
            if !replace {
                if playing || primary.flatMap(status) == 1 {
                    throw AgentDJToolError(code: .invalidArguments, message: "The HomePod is already playing.",
                                           hint: "Only set replace_playing when the user wants to interrupt current playback.")
                }
                // Only paused and stopped are safe. In particular, interrupted and seeking
                // sessions may resume without a new play request.
                let idle: [UInt64] = [2, 3]
                guard let primary, let current = status(primary), idle.contains(current) else {
                    throw HomePodFailure.unsupported
                }
                if let target = status(Self.music), !idle.contains(target) {
                    throw HomePodFailure.unsupported
                }
            }
        }
    }
}

/// Require consecutive observations from the correct player. A good response followed by an
/// unrelated queue, a pause or a missing position must not count toward playback confirmation.
struct HomePodProgress {
    let ids: [String]
    private var previous: Double?
    private var matches = 0

    init(ids: [String]) { self.ids = ids }

    mutating func observe(_ queue: HomePodQueue, state: HomePodState) -> Double? {
        guard state.primary == HomePodState.music, state.playing, queue.matches(ids) else {
            previous = nil
            matches = 0
            return nil
        }
        matches += 1
        defer { previous = queue.position }
        guard let previous, let position = queue.position, position > previous + 0.1 else { return nil }
        return position
    }

    mutating func receipt(for queue: HomePodQueue, state: HomePodState, volume: Int? = nil) -> HomePodReceipt? {
        if let position = observe(queue, state: state) {
            return HomePodReceipt(state: "playing", resolved_song_ids: ids, elapsed_s: position,
                                  autoplay: state.autoplay, volume: volume)
        }
        // Some speakers only publish the initial position until pause or track change.
        guard matches >= 3 else { return nil }
        return HomePodReceipt(state: "queue_confirmed", resolved_song_ids: ids, elapsed_s: nil,
                              autoplay: state.autoplay, volume: volume)
    }
}

enum HomePodRequest: Sendable {
    case play([String], replace: Bool, volume: Int? = nil)
    case pause
    case volume(HomePodVolume)

    var requestsVolume: Bool {
        switch self {
        case .volume, .play(_, _, .some): return true
        default: return false
        }
    }

    func perform(on speaker: String) async throws -> HomePodReceipt {
        let endpoint = try await HomePodEndpoint.unique(named: speaker, in: HomePodDiscovery.discover())
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    try execute { try HomePodMessages(endpoint, volumeUpdates: requestsVolume) }
                })
            }
        }
    }

    func execute(wait: (TimeInterval) -> Void = Thread.sleep(forTimeInterval:),
                 connect: () throws -> any HomePodSession) throws -> HomePodReceipt {
        var sent = false
        var volumeWritten = false
        do {
            let remote = try connect()
            switch self {
            case .volume(let change):
                try remote.playback.permits(self)
                let level = try remote.applyVolume(change, for: self, didWrite: &volumeWritten, wait: wait)
                return HomePodReceipt(volume: level)
            case .play(let ids, _, let volume):
                let payload = try HomePodEndpoint.catalogQueue(ids)
                let initial = try remote.queue(length: 1)
                try remote.playback.permits(self)
                let confirmed = try volume.map {
                    try remote.applyVolume(.set($0), for: self, didWrite: &volumeWritten, wait: wait)
                }
                sent = true
                try remote.command(48, path: initial.path, playlist: payload)
                // AutoPlay may extend the tail. Verify the requested prefix and two observations
                // of the same first track before claiming that the speaker started.
                var progress = HomePodProgress(ids: ids)
                for _ in 0..<7 {
                    wait(1.05)
                    let queue = try remote.queue(length: ids.count)
                    if let receipt = progress.receipt(for: queue, state: remote.playback, volume: confirmed) { return receipt }
                }
            case .pause:
                let initial = try remote.queue(length: 1)
                try remote.playback.permits(self)
                if !remote.playback.paused {
                    sent = true
                    try remote.command(2, path: initial.path, playlist: nil)
                }
                for _ in 0..<4 {
                    wait(0.5)
                    _ = try remote.queue(length: 1)
                    if remote.playback.paused && remote.playback.primary == HomePodState.music {
                        return HomePodReceipt(state: "paused", resolved_song_ids: [], elapsed_s: nil, autoplay: nil)
                    }
                }
            }
            throw HomePodFailure.unconfirmed
        } catch where volumeWritten && !sent {
            throw AgentDJToolError.unconfirmedHomePodVolume
        } catch let error as AgentDJToolError {
            throw error
        } catch HomePodFailure.commandRefused {
            throw AgentDJToolError(code: .upstreamError, message: "The HomePod declined the Apple Music command.",
                                   hint: volumeWritten ? "The volume changed. Check Apple Music access before retrying." :
                                       "Check the speaker's Apple Music access. Do not switch to Mac playback.")
        } catch {
            if sent {
                if volumeWritten {
                    throw AgentDJToolError(code: .upstreamError,
                                           message: "HomePod volume changed, but playback could not be confirmed.",
                                           hint: AgentDJToolError.unconfirmedHomePod.hint)
                }
                throw AgentDJToolError.unconfirmedHomePod
            }
            if case .volume = self {
                throw AgentDJToolError(code: .appUnavailable, message: "No HomePod volume change was sent.",
                                       hint: "Check the selected single speaker, connection and volume controls.")
            }
            let hint: String
            switch error as? HomePodFailure {
            case .grouped: hint = "Select a single HomePod outside a group or shared session."
            case .wrongTarget: hint = "Verify the speaker name and its Apple Music player."
            case .pairing: hint = "Check AirPlay access for the HomePod. Permanent pairing is not supported."
            case .unsupported: hint = "The HomePod did not offer the requested Apple Music command."
            default: hint = "Check that the speaker is on the local network and allows AirPlay control."
            }
            throw AgentDJToolError(code: .appUnavailable, message: "No HomePod playback command was sent.", hint: hint)
        }
    }
}
