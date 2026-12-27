import Foundation
import MCPCore

struct HomePodState {
    static let music = "com.apple.Music"
    private(set) var primary: String?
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
                  let route = state.bytes(9), try MediaFields(route).nested(2)?.text(2) == Self.music else { return }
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
              (reply.numbers[2] ?? []).allSatisfy({ $0 == 0 }) else { throw HomePodFailure.rejected }
        for status in nested?.blocks[3] ?? [] {
            let item = try MediaFields(status)
            guard (item.number(1) ?? 0) == 0, item.bytes(4) == nil else { throw HomePodFailure.rejected }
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
