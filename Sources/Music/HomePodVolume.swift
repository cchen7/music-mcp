import Foundation
import MCPCore

/// Kept separate from the Mac player. Percentages are whole points, including delta.
public enum HomePodVolume: Sendable, Equatable {
    case read
    case set(Int)
    case adjust(Int)

    func target(from current: Int) throws -> Int {
        switch self {
        case .read: return current
        case .set(let value) where (0...100).contains(value): return value
        case .adjust(let delta) where (-100...100).contains(delta) && delta != 0:
            return min(100, max(0, current + delta))
        default: throw AgentDJToolError.invalidHomePodVolume
        }
    }

    static func setBody(_ value: Int, output: String) throws -> Data {
        guard (0...100).contains(value), !output.isEmpty else { throw HomePodFailure.malformed }
        // SetVolume uses a little-endian fixed32 float in [0, 1], not a varint.
        let bits = (Float(value) / 100).bitPattern.littleEndian
        return Data([0x0d]) + Data.integer(bits) + MediaFields.str(2, output)
    }

    static func percent(from reply: MediaFields) throws -> Int {
        guard reply.number(1) == 50, (reply.number(4) ?? 0) == 0,
              reply.blocks[54]?.count == 1, let result = try reply.nested(54),
              result.fixed32.contains(1), result.numbers[1]?.count == 1, result.bytes(1) == nil,
              let bits = result.number(1), let raw = UInt32(exactly: bits) else { throw HomePodFailure.malformed }
        let level = Float(bitPattern: raw)
        guard level.isFinite, (0...1).contains(level) else { throw HomePodFailure.malformed }
        return Int((level * 100).rounded())
    }
}

/// Bind volume to the receiver identified during discovery. Never follow a new route
/// or a group leader's other outputs, even for a volume-only request.
struct HomePodVolumeOutput {
    private var name: String?
    private var uid: String?
    private var usesFallback = false
    private var invalidated = false
    private var absolute = false

    mutating func update(_ info: MediaFields, initial: Bool) {
        let device = info.text(19).flatMap { $0.isEmpty ? nil : $0 }
        if initial && name == nil {
            name = info.text(2)
            usesFallback = device == nil
            uid = device ?? info.text(1)
        }
        if let changed = info.text(2), changed != name { invalidated = true }
        if let device, device != uid { invalidated = true }
        if usesFallback, let fallback = info.text(1), fallback != uid { invalidated = true }
    }

    mutating func capabilities(_ info: MediaFields?, output: String? = nil) {
        if let output, !output.isEmpty, output != uid { return }
        absolute = info?.number(1) == 1 && (info?.number(2) == 2 || info?.number(2) == 3)
    }

    func identifier(writing: Bool) throws -> String {
        guard !invalidated, let uid, !uid.isEmpty, let name, !name.isEmpty else {
            throw HomePodFailure.wrongTarget
        }
        if writing && !absolute { throw HomePodFailure.unsupported }
        return uid
    }
}

protocol HomePodSession: AnyObject {
    var playback: HomePodState { get }
    func queue(length: Int) throws -> HomePodQueue
    func command(_ command: UInt64, path: Data, playlist: Data?) throws
    func readVolume(output: String) throws -> Int
    func writeVolume(_ percent: Int, output: String) throws
}

extension HomePodSession {
    /// Serialize read, optional write and verification on the same connection.
    /// The read may itself deliver notifications that revoke permission to write.
    func applyVolume(_ operation: HomePodVolume, for request: HomePodRequest,
                     didWrite: inout Bool, wait: (TimeInterval) -> Void) throws -> Int {
        let uid = try playback.volumeOutput.identifier(writing: false)
        func read() throws -> Int {
            let value = try readVolume(output: uid)
            try playback.permits(request)
            guard try playback.volumeOutput.identifier(writing: false) == uid else {
                throw HomePodFailure.wrongTarget
            }
            return value
        }
        let current = try read()
        let target = try operation.target(from: current)
        if current == target { return current }
        guard try playback.volumeOutput.identifier(writing: true) == uid else {
            throw HomePodFailure.wrongTarget
        }
        didWrite = true
        try writeVolume(target, output: uid)
        for _ in 0..<3 {
            wait(0.25)
            if try read() == target { return target }
        }
        throw HomePodFailure.unconfirmed
    }
}
