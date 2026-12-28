import Foundation

/// The small subset of protobuf wire types used by Media Remote. Keep unknown fields in their
/// original bytes when echoing an opaque player path. Never log arbitrary receiver data.
struct MediaFields {
    private(set) var numbers: [Int: [UInt64]] = [:]
    private(set) var blocks: [Int: [Data]] = [:]
    private(set) var fixed32 = Set<Int>()

    init(_ data: Data) throws {
        var cursor = data.startIndex
        var remainingFields = 16_384
        while cursor < data.endIndex {
            let key = try Self.varint(data, &cursor)
            let field = Int(key >> 3)
            guard (1...536_870_911).contains(field), remainingFields > 0 else { throw HomePodFailure.malformed }
            remainingFields -= 1
            switch key & 7 {
            case 0:
                numbers[field, default: []].append(try Self.varint(data, &cursor))
            case 1:
                let value = try data.number(UInt64.self, at: cursor - data.startIndex)
                numbers[field, default: []].append(UInt64(littleEndian: value))
                cursor += 8
            case 2:
                blocks[field, default: []].append(try Self.block(data, &cursor))
            case 5:
                let value = try data.number(UInt32.self, at: cursor - data.startIndex)
                fixed32.insert(field)
                numbers[field, default: []].append(UInt64(UInt32(littleEndian: value)))
                cursor += 4
            default:
                throw HomePodFailure.malformed
            }
        }
    }

    func number(_ field: Int) -> UInt64? { numbers[field]?.last }
    func bytes(_ field: Int) -> Data? { blocks[field]?.last }
    func text(_ field: Int) -> String? { bytes(field).flatMap { String(data: $0, encoding: .utf8) } }
    func nested(_ field: Int) throws -> Self? { try bytes(field).map(Self.init) }

    static func varint(_ data: Data, _ cursor: inout Int) throws -> UInt64 {
        var value: UInt64 = 0
        for shift in stride(from: 0, through: 63, by: 7) {
            guard cursor < data.endIndex else { throw HomePodFailure.malformed }
            let byte = data[cursor]
            cursor += 1
            guard shift < 63 || byte <= 1 else { throw HomePodFailure.malformed }
            value |= UInt64(byte & 127) << shift
            if byte < 128 { return value }
        }
        throw HomePodFailure.malformed
    }

    static func block(_ data: Data, _ cursor: inout Int) throws -> Data {
        let size = try varint(data, &cursor)
        guard size <= UInt64(data.endIndex - cursor) else { throw HomePodFailure.malformed }
        let start = cursor
        cursor += Int(size)
        return data.subdata(in: start..<cursor)
    }

    static func encoded(_ value: UInt64) -> Data {
        var value = value
        var bytes = Data()
        while value > 127 {
            bytes.append(UInt8(value & 127) | 128)
            value >>= 7
        }
        bytes.append(UInt8(value))
        return bytes
    }

    static func int(_ field: Int, _ value: UInt64) -> Data {
        encoded(UInt64(field << 3)) + encoded(value)
    }

    static func blob(_ field: Int, _ value: Data) -> Data {
        encoded(UInt64(field << 3 | 2)) + encoded(UInt64(value.count)) + value
    }

    static func str(_ field: Int, _ value: String) -> Data { blob(field, Data(value.utf8)) }

    static func double(_ field: Int, _ value: Double) -> Data {
        encoded(UInt64(field << 3 | 1)) + Data.integer(value.bitPattern.littleEndian)
    }

    static func envelope(_ type: UInt64, _ field: Int, _ body: Data, id: String) -> Data {
        int(1, type) + str(2, id) + int(4, 0) + str(85, UUID().uuidString) + blob(field, body)
    }
}

extension HomePodState {
    /// A matching response can be followed by a state change in the same packet.
    /// Apply every notification before allowing the caller to use the response.
    mutating func consumeBatch(_ data: Data, matching identifier: String?) throws -> MediaFields? {
        var cursor = data.startIndex
        var match: MediaFields?
        while cursor < data.endIndex {
            let frame = try MediaFields(MediaFields.block(data, &cursor))
            if frame.number(1) == 38, try frame.nested(42)?.number(1) == 3 {
                throw HomePodFailure.rejected
            }
            try consume(frame)
            if let identifier, frame.text(2) == identifier { match = frame }
        }
        if let match, (match.number(4) ?? 0) != 0 { throw HomePodFailure.rejected }
        return match
    }
}

final class HomePodMessages: HomePodSession {
    private let stream: HomePodChannel
    private let connection: HomePodConnection
    private var sequence = UInt64.random(in: 0x1_00000000...0x1_ffffffff)
    private(set) var playback = HomePodState()

    init(_ endpoint: HomePodEndpoint, volumeUpdates: Bool = false) throws {
        let connection = try HomePodConnection(endpoint)
        self.connection = connection
        stream = try connection.open()
        let id = UUID().uuidString
        typealias F = MediaFields
        let info = [
            F.str(1, connection.client), F.str(2, "AgentDJ"), F.str(3, "Mac"),
            F.str(4, connection.osBuild), F.str(5, Bundle.main.bundleIdentifier ?? "dev.agentdj.app"), F.str(6, "2"),
            F.int(7, 1), F.int(8, 139), F.int(9, 1), F.int(10, 1), F.str(12, "com.apple.Music"),
            F.int(13, 1), F.int(14, 1),
            F.int(17, 3), F.int(21, 9), F.int(22, 1), F.int(24, 0), F.int(29, 0),
            F.int(37, 0), F.int(38, 1), F.str(39, "Mac"), F.int(46, 0),
            F.int(49, 1), F.str(50, "AgentDJ")
        ].reduce(Data(), +)
        try send(F.envelope(15, 20, info, id: id))
        let response = try reply(id)
        guard let receiver = try response.nested(20), receiver.text(2) == endpoint.name else {
            throw HomePodFailure.wrongTarget
        }
        try send(F.envelope(38, 42, F.int(1, 2), id: UUID().uuidString))
        // Request zero-size artwork in queue reads and discard any push artwork.
        let updates = Self.clientUpdates(volume: volumeUpdates)
        try send(F.envelope(16, 21, updates, id: UUID().uuidString))
        try send(F.envelope(3, 8, Data(), id: UUID().uuidString))
        _ = try receive(nil, until: ProcessInfo.processInfo.systemUptime + 1.6)
    }

    static func clientUpdates(volume: Bool) -> Data {
        // Without volume updates some receivers never announce absolute control support.
        typealias F = MediaFields
        return F.int(1, 1) + F.int(2, 1) + F.int(3, volume ? 1 : 0) + F.int(4, 0) + F.int(5, 0) + F.int(6, 1)
    }

    private func header(_ size: Int, command: String, sequence: UInt64) -> Data {
        let verb = Data(command.utf8)
        var header = Data.integer(UInt32(32 + size).bigEndian) + verb + Data(count: 8)
        header += command == "sync" ? Data("comm".utf8) : Data(count: 4)
        header += Data.integer(sequence.bigEndian) + Data(count: 4)
        return header
    }

    private func send(_ message: Data) throws {
        let prefixed = MediaFields.encoded(UInt64(message.count)) + message
        let body = try Data.binaryPlist(["params": ["data": prefixed]])
        try stream.send(header(body.count, command: "sync", sequence: sequence) + body)
        sequence += 1
    }

    private func reply(_ identifier: String) throws -> MediaFields {
        guard let response = try receive(identifier, until: ProcessInfo.processInfo.systemUptime + 6) else {
            throw HomePodFailure.transport
        }
        return response
    }

    private func receive(_ identifier: String?, until deadline: TimeInterval) throws -> MediaFields? {
        while try connection.waitForFrame(stream, until: deadline) {
            let head = try stream.read(32)
            let total = Int(try head.number(UInt32.self).bigEndian)
            guard (32...8_388_608).contains(total) else { throw HomePodFailure.malformed }
            let payload = try stream.read(total - 32)
            if head[4..<8].elementsEqual("sync".utf8) {
                let number = try head.number(UInt64.self, at: 20).bigEndian
                try stream.send(header(0, command: "rply", sequence: number))
            }
            guard !payload.isEmpty, let params = try payload.plist()["params"] as? [String: Any],
                  let data = params["data"] as? Data else { continue }
            if let match = try playback.consumeBatch(data, matching: identifier) { return match }
        }
        return nil
    }

    static func queueRequest(length: Int, path: Data) -> Data {
        typealias F = MediaFields
        return [
            F.int(1, 0), F.int(2, UInt64(length)), F.int(3, 1), F.double(4, 0), F.double(5, 0),
            F.int(6, 0), F.int(7, 0), F.int(8, 1), F.int(9, 0), F.int(13, 1),
            F.blob(14, path), F.int(17, 0), F.int(18, 0), F.int(22, 0)
        ].reduce(Data(), +)
    }

    func queue(length: Int) throws -> HomePodQueue {
        let id = UUID().uuidString
        let options = Self.queueRequest(length: length, path: playback.path)
        try send(MediaFields.envelope(32, 37, options, id: id))
        let response = try reply(id)
        guard let state = try response.nested(9) else { throw HomePodFailure.malformed }
        let queue = try HomePodQueue(state)
        try playback.verify(queue.player)
        return queue
    }

    func readVolume(output: String) throws -> Int {
        let id = UUID().uuidString
        try send(MediaFields.envelope(49, 53, MediaFields.str(1, output), id: id))
        return try HomePodVolume.percent(from: reply(id))
    }

    func writeVolume(_ percent: Int, output: String) throws {
        let id = UUID().uuidString
        let body = try HomePodVolume.setBody(percent, output: output)
        try send(MediaFields.envelope(51, 55, body, id: id))
        // A successful exchange is not evidence of the new level. Always read it back.
        _ = try reply(id)
    }

    func command(_ command: UInt64, path: Data, playlist: Data? = nil) throws {
        typealias F = MediaFields
        try playback.beginCommand(on: HomePodPlayer(path))
        let id = UUID().uuidString
        var options = F.str(16, HomePodState.music)
        if let playlist { options += F.blob(15, playlist) }
        let body = F.int(1, command) + F.blob(2, options) + F.blob(3, path)
        try send(F.envelope(1, 6, body, id: id))
        let response = try reply(id)
        guard let result = try response.nested(7) else { throw HomePodFailure.unconfirmed }
        try HomePodState.checkResult(result)
    }
}
