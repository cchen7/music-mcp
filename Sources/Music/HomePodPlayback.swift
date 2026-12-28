import Foundation
import MCPCore

struct HomePodState {
    static let music = "com.apple.Music"
    private(set) var primary: String?
    private var playerStates = [String: UInt64]()
    var hasActivePlayback: Bool { playing || primary.map { playerStates[$0] == 1 } == true }
    private(set) var path = MediaFields.blob(2, MediaFields.str(2, music))
    private(set) var playing = false
    private(set) var paused = false
    private(set) var canQueue = false
    private(set) var canPause = false
    private(set) var autoplay: Bool?
    private(set) var single = false

    mutating func consume(_ message: MediaFields) throws {
        switch message.number(1) {
        case 15, 37:
            guard let info = try message.nested(20) else { throw HomePodFailure.malformed }
            if [23, 24, 37].contains(where: { (info.number($0) ?? 0) != 0 }) ||
                [28, 44, 48, 54].contains(where: { info.blocks[$0] != nil }) ||
                info.bytes(35)?.isEmpty == false ||
                (info.number(51) ?? 0) > 1 {
                throw HomePodFailure.grouped
            }
            if message.number(1) == 15 { single = true }
        case 65:
            guard let outputs = try message.nested(69) else { throw HomePodFailure.malformed }
            if (outputs.blocks[1]?.count ?? 0) > 1 || (outputs.blocks[3]?.count ?? 0) > 1 {
                throw HomePodFailure.grouped
            }
        case 46:
            primary = try message.nested(50)?.nested(1)?.text(2)
        case 47:
            if primary == nil { primary = try message.nested(51)?.nested(1)?.nested(2)?.text(2) }
        case 4, 72:
            guard let state = try message.nested(message.number(1) == 4 ? 9 : 75),
                  let route = state.bytes(9), let bundle = try MediaFields(route).nested(2)?.text(2) else { return }
            if let value = state.number(6) { playerStates[bundle] = value }
            guard bundle == Self.music else { return }
            if let value = state.number(6) {
                playing = value == 1
                paused = value == 2
            }
            if let player = try MediaFields(route).bytes(3) {
                path = MediaFields.blob(2, MediaFields.str(2, Self.music)) + MediaFields.blob(3, player)
            }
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
    let entries: [[String]]
    let position: Double?

    init(_ state: MediaFields) throws {
        guard try state.nested(9)?.nested(2)?.text(2) == HomePodState.music,
              let queue = try state.nested(3), let path = queue.bytes(5),
              try MediaFields(path).nested(2)?.text(2) == HomePodState.music,
              (queue.number(1) ?? 0) == 0 else { throw HomePodFailure.wrongTarget }
        guard queue.blocks[8] == nil else { throw HomePodFailure.grouped }
        self.path = path
        let items = try (queue.blocks[2] ?? []).map { try MediaFields($0).nested(2) }
        entries = items.map { item in
            var ids = [54, 55, 103, 104].compactMap { item?.number($0) }.filter { $0 > 0 }.map(String.init)
            if let id = item?.text(44) { ids.append(id) }
            return ids
        }
        let info = try state.nested(1)
        let metadata = items.first ?? nil
        let elapsed = (metadata?.number(35) ?? info?.number(4)).map(Double.init(bitPattern:))
        let timestamp = (metadata?.number(74) ?? info?.number(8)).map(Double.init(bitPattern:))
        let rate = (metadata?.number(39) ?? info?.number(5)).map { Double(Float(bitPattern: UInt32(truncatingIfNeeded: $0))) }
        if let elapsed, elapsed.isFinite, elapsed >= 0 {
            let delta = timestamp.map { Date().timeIntervalSinceReferenceDate - $0 } ?? 0
            let advance = (0...86400).contains(delta) && rate == 1 ? delta : 0
            position = elapsed + advance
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
    public let resolved_song_ids: [String]
    public let elapsed_s: Double?
    public let autoplay: Bool?
}

extension HomePodState {
    func permits(_ request: HomePodRequest) throws {
        guard single else { throw HomePodFailure.grouped }
        switch request {
        case .pause:
            guard primary == Self.music, paused || canPause else { throw HomePodFailure.unsupported }
        case .play(_, let replace):
            guard canQueue else { throw HomePodFailure.unsupported }
            if hasActivePlayback && !replace {
                throw AgentDJToolError(code: .invalidArguments, message: "The HomePod is already playing.",
                                       hint: "Only set replace_playing when the user wants to interrupt current playback.")
            }
            if !replace {
                guard let primary, let status = playerStates[primary], status != 0 else {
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

    init(ids: [String]) { self.ids = ids }

    mutating func observe(_ queue: HomePodQueue, state: HomePodState) -> Double? {
        guard state.primary == HomePodState.music, state.playing, queue.matches(ids),
              let position = queue.position else {
            previous = nil
            return nil
        }
        defer { previous = position }
        guard let previous, position > previous + 0.1 else { return nil }
        return position
    }
}

enum HomePodRequest: Sendable {
    case play([String], replace: Bool)
    case pause

    func perform(on speaker: String) async throws -> HomePodReceipt {
        let endpoint = try await HomePodEndpoint.unique(named: speaker, in: HomePodDiscovery.discover())
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try execute(endpoint) })
            }
        }
    }

    private func execute(_ endpoint: HomePodEndpoint) throws -> HomePodReceipt {
        var sent = false
        do {
            let remote = try HomePodMessages(endpoint)
            let initial = try remote.queue(length: 1)
            try remote.playback.permits(self)
            switch self {
            case .play(let ids, _):
                let payload = try HomePodEndpoint.catalogQueue(ids)
                sent = true
                try remote.command(48, path: initial.path, playlist: payload)
                // AutoPlay may extend the tail. Verify the requested prefix and two observations
                // of the same first track before claiming that the speaker started.
                var progress = HomePodProgress(ids: ids)
                for _ in 0..<7 {
                    Thread.sleep(forTimeInterval: 1.05)
                    let queue = try remote.queue(length: ids.count)
                    let state = remote.playback
                    if let position = progress.observe(queue, state: state) {
                        return HomePodReceipt(state: "playing", resolved_song_ids: ids, elapsed_s: position,
                                              autoplay: state.autoplay)
                    }
                }
            case .pause:
                if !remote.playback.paused {
                    sent = true
                    try remote.command(2, path: initial.path)
                }
                for _ in 0..<4 {
                    Thread.sleep(forTimeInterval: 0.5)
                    _ = try remote.queue(length: 1)
                    if remote.playback.paused && remote.playback.primary == HomePodState.music {
                        return HomePodReceipt(state: "paused", resolved_song_ids: [], elapsed_s: nil, autoplay: nil)
                    }
                }
            }
            throw HomePodFailure.unconfirmed
        } catch let error as AgentDJToolError {
            throw error
        } catch HomePodFailure.commandRefused {
            throw AgentDJToolError(code: .upstreamError, message: "The HomePod declined the Apple Music command.",
                                   hint: "Check the speaker's Apple Music access. Do not switch to Mac playback.")
        } catch {
            if sent {
                throw AgentDJToolError.unconfirmedHomePod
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
