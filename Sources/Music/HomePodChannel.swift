import CryptoKit
import Darwin
import Foundation
import SRP

// Control-only AirPlay 2, interoperating with apple-protocols 6ab7a66d.
// Each operation owns its connections on one worker thread; no persistent pairing or audio stream.
enum HomePodFailure: Error {
    case transport, malformed, pairing, wrongTarget, grouped, unsupported, rejected, commandRefused, unconfirmed
}

extension Data {
    static func integer<T: FixedWidthInteger>(_ value: T) -> Data {
        Swift.withUnsafeBytes(of: value) { Data($0) }
    }

    func number<T: FixedWidthInteger>(_ type: T.Type, at offset: Int = 0) throws -> T {
        guard offset >= 0, count >= offset + MemoryLayout<T>.size else { throw HomePodFailure.malformed }
        return withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) }
    }

    func plist() throws -> [String: Any] {
        guard let result = try PropertyListSerialization.propertyList(from: self, format: nil) as? [String: Any]
        else { throw HomePodFailure.malformed }
        return result
    }

    static func binaryPlist(_ value: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }
}

struct HomePodCipher {
    private let key: SymmetricKey
    private var count: UInt64 = 0

    init(secret: SymmetricKey, salt: String, purpose: String) {
        key = HKDF<SHA512>.deriveKey(inputKeyMaterial: secret, salt: Data(salt.utf8),
                                     info: Data(purpose.utf8), outputByteCount: 32)
    }

    private mutating func nonce() throws -> ChaChaPoly.Nonce {
        defer { count += 1 }
        return try ChaChaPoly.Nonce(data: Data(count: 4) + Data.integer(count.littleEndian))
    }

    mutating func encode(_ bytes: Data) throws -> Data {
        var out = Data()
        for start in stride(from: 0, to: bytes.count, by: 1024) {
            let chunk = bytes.dropFirst(start).prefix(1024)
            let size = Data.integer(UInt16(chunk.count).littleEndian)
            let box = try ChaChaPoly.seal(chunk, using: key, nonce: nonce(), authenticating: size)
            out += size + box.ciphertext + box.tag
        }
        return out
    }

    mutating func decode(size: Data, payload: Data) throws -> Data {
        guard payload.count > 16, Int(try size.number(UInt16.self).littleEndian) == payload.count - 16
        else { throw HomePodFailure.malformed }
        let box = try ChaChaPoly.SealedBox(nonce: nonce(), ciphertext: payload.dropLast(16), tag: payload.suffix(16))
        return try ChaChaPoly.open(box, using: key, authenticating: size)
    }
}

final class HomePodChannel {
    let fd: Int32
    let deadline: TimeInterval
    var reader: HomePodCipher?
    var writer: HomePodCipher?
    private var pending = Data()
    var buffered: Bool { !pending.isEmpty }

    init(_ host: String, _ port: Int, deadline: TimeInterval) throws {
        guard (1...65535).contains(port) else { throw HomePodFailure.malformed }
        self.deadline = deadline
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(port).bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { throw HomePodFailure.transport }
        fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { throw HomePodFailure.transport }
        var yes: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0
        else { throw HomePodFailure.transport }
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 {
            guard errno == EINPROGRESS else { throw HomePodFailure.transport }
            try ready(Int16(POLLOUT))
            var error: Int32 = 0
            var size: socklen_t = 4
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0, error == 0
            else { throw HomePodFailure.transport }
        }
    }

    deinit { if fd >= 0 { Darwin.close(fd) } }

    private func ready(_ events: Int16) throws {
        var p = pollfd(fd: fd, events: events, revents: 0)
        let left = min(5, deadline - ProcessInfo.processInfo.systemUptime)
        guard left > 0, poll(&p, 1, Int32(left * 1000)) > 0, p.revents & events != 0
        else { throw HomePodFailure.transport }
    }

    func send(_ data: Data) throws {
        let packet = try writer?.encode(data) ?? data
        try packet.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < packet.count {
                try ready(Int16(POLLOUT))
                let n = Darwin.send(fd, base.advanced(by: sent), packet.count - sent, 0)
                guard n > 0 else { throw HomePodFailure.transport }
                sent += n
            }
        }
    }

    private func raw(_ count: Int) throws -> Data {
        var bytes = Data(count: count)
        try bytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < count {
                try ready(Int16(POLLIN))
                let n = recv(fd, base.advanced(by: offset), count - offset, 0)
                guard n > 0 else { throw HomePodFailure.transport }
                offset += n
            }
        }
        return bytes
    }

    func read(_ count: Int) throws -> Data {
        guard count >= 0, count <= 8 * 1024 * 1024 else { throw HomePodFailure.malformed }
        if reader == nil { return try raw(count) }
        while pending.count < count {
            let header = try raw(2)
            let length = Int(try header.number(UInt16.self).littleEndian)
            let body = try raw(length + 16)
            guard let data = try reader?.decode(size: header, payload: body) else { throw HomePodFailure.transport }
            pending += data
        }
        let data = Data(pending.prefix(count))
        pending.removeFirst(count)
        return data
    }

    func response() throws -> (String, [String: String], Data) {
        var header = Data()
        while !header.hasSuffixCRLF {
            guard header.count < 8192 else { throw HomePodFailure.malformed }
            header += try read(1)
        }
        let lines = String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n")
        var fields: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let cut = line.firstIndex(of: ":") else { throw HomePodFailure.malformed }
            fields[line[..<cut].lowercased()] = line[line.index(after: cut)...].trimmingCharacters(in: .whitespaces)
        }
        guard let length = Int(fields["content-length"] ?? "0") else { throw HomePodFailure.malformed }
        return (lines[0], fields, try read(length))
    }
}

private extension Data {
    var hasSuffixCRLF: Bool { suffix(4).elementsEqual([13, 10, 13, 10]) }
}

final class HomePodConnection {
    private let endpoint: HomePodEndpoint
    private let control: HomePodChannel
    private var event: HomePodChannel?
    private let session = String(UInt32.random(in: 1...UInt32.max))
    private let remoteID = String(UInt32.random(in: 1...UInt32.max))
    private let dacpID = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16))
    let client = UUID().uuidString
    let osBuild: String = {
        var count = 0
        guard sysctlbyname("kern.osversion", nil, &count, nil, 0) == 0, count > 1 else { return "unknown" }
        var bytes = [UInt8](repeating: 0, count: count)
        guard sysctlbyname("kern.osversion", &bytes, &count, nil, 0) == 0 else { return "unknown" }
        return String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
    }()
    private var sequence = 0
    private var lastFeedback = ProcessInfo.processInfo.systemUptime

    init(_ endpoint: HomePodEndpoint) throws {
        self.endpoint = endpoint
        control = try HomePodChannel(endpoint.address, endpoint.port, deadline: ProcessInfo.processInfo.systemUptime + 24)
    }

    private func request(_ method: String, _ path: String, _ body: Data = Data(), pairing: Bool = false) throws -> Data {
        sequence += 1
        var fields = [
            "\(method) \(path) RTSP/1.0", "CSeq: \(sequence)", "User-Agent: AirPlay/935.7.1",
            "Active-Remote: \(remoteID)", "DACP-ID: \(dacpID)",
            "X-Apple-ProtocolVersion: 1", "X-Apple-Session-ID: \(session)", "Content-Length: \(body.count)"
        ]
        if pairing {
            fields += ["Content-Type: application/octet-stream", "X-Apple-Client-Name: AgentDJ", "X-Apple-HKP: 4"]
        } else if !body.isEmpty {
            fields.append("Content-Type: application/x-apple-binary-plist")
        }
        try control.send(Data((fields.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body)
        let (status, headers, result) = try control.response()
        guard status.split(separator: " ").dropFirst().first == "200",
              headers["cseq"] == nil || headers["cseq"] == String(sequence) else {
            throw pairing ? HomePodFailure.pairing : HomePodFailure.rejected
        }
        return result
    }

    private func feedback() throws {
        guard ProcessInfo.processInfo.systemUptime - lastFeedback >= 1.8 else { return }
        _ = try request("POST", "/feedback")
        lastFeedback = ProcessInfo.processInfo.systemUptime
    }

    // Service the reverse RTSP event channel while waiting for a correlated media response.
    func waitForFrame(_ data: HomePodChannel, until end: TimeInterval) throws -> Bool {
        guard let event else { throw HomePodFailure.transport }
        while ProcessInfo.processInfo.systemUptime < min(end, control.deadline) {
            try feedback()
            var polls = [data, event].map { pollfd(fd: $0.fd, events: Int16(POLLIN), revents: 0) }
            let count = poll(&polls, 2, data.buffered || event.buffered ? 0 : 100)
            guard count >= 0 else { throw HomePodFailure.transport }
            if event.buffered || polls[1].revents != 0 {
                let (_, fields, _) = try event.response()
                let seq = UInt32(fields["cseq"] ?? "") ?? 0
                try event.send(Data("RTSP/1.0 200 OK\r\nCSeq: \(seq)\r\nAudio-Latency: 0\r\nContent-Length: 0\r\n\r\n".utf8))
            }
            if data.buffered || polls[0].revents != 0 { return true }
        }
        return false
    }

    static func fields(_ data: Data, state: UInt8) throws -> [UInt8: Data] {
        var rest = data[...]
        var output = [UInt8: Data]()
        while !rest.isEmpty {
            guard let type = rest.popFirst(), let length = rest.popFirst(), rest.count >= length
            else { throw HomePodFailure.malformed }
            output[type, default: Data()] += rest.prefix(Int(length))
            rest = rest.dropFirst(Int(length))
        }
        guard output[6] == Data([state]), output[7] == nil else { throw HomePodFailure.pairing }
        return output
    }

    private static func tlv(_ type: UInt8, _ bytes: [UInt8]) -> Data {
        var encoded = Data()
        var rest = bytes[...]
        while !rest.isEmpty {
            let piece = rest.prefix(255)
            encoded += [type, UInt8(piece.count)]
            encoded += piece
            rest = rest.dropFirst(piece.count)
        }
        return encoded
    }

    private func pair() throws -> SymmetricKey {
        // HAP transient pairing only. Never retry refusals or create a persistent accessory identity.
        _ = try request("POST", "/pair-pin-start", pairing: true)
        let start = Data([0,1,0, 6,1,1, 19,1,16])
        let challenge = try Self.fields(request("POST", "/pair-setup", start, pairing: true), state: 2)
        guard let salt = challenge[2], salt.count == 16, let server = challenge[3], server.count == 384
        else { throw HomePodFailure.pairing }
        let srp = SRPClient<SHA512>(configuration: SRPConfiguration(.N3072, padGeneratorForProof: false))
        let keys = srp.generateKeys()
        let peer = SRPKey(server)
        let secret = try srp.calculateSharedSecret(username: "Pair-Setup", password: "3939", salt: Array(salt),
                                                   clientKeys: keys, serverPublicKey: peer)
        let proof = srp.calculateClientProof(username: "Pair-Setup", salt: Array(salt),
                                            clientPublicKey: keys.public, serverPublicKey: peer, sharedSecret: secret)
        let reply = Data([6,1,3]) + Self.tlv(3, keys.public.bytes) + Self.tlv(4, proof)
        let final = try Self.fields(request("POST", "/pair-setup", reply, pairing: true), state: 4)
        guard let verification = final[4] else { throw HomePodFailure.pairing }
        try srp.verifyServerProof(serverProof: Array(verification), clientProof: proof,
                                  clientPublicKey: keys.public, sharedSecret: secret)
        return SymmetricKey(data: SHA512.hash(data: secret.bytes))
    }

    func open() throws -> HomePodChannel {
        let info = try request("GET", "/info").plist()
        guard let model = info["model"] as? String, model.hasPrefix("AudioAccessory"),
              info["name"] as? String == endpoint.name else { throw HomePodFailure.wrongTarget }
        let secret = try pair()
        control.reader = HomePodCipher(secret: secret, salt: "Control-Salt", purpose: "Control-Read-Encryption-Key")
        control.writer = HomePodCipher(secret: secret, salt: "Control-Salt", purpose: "Control-Write-Encryption-Key")
        let uuid = UUID().uuidString
        let os = ProcessInfo.processInfo.operatingSystemVersion
        // Per-session locally administered identifier. Do not transmit the Mac's hardware address.
        let address = (["02"] + (0..<5).map { _ in String(format: "%02X", UInt8.random(in: 0...255)) })
            .joined(separator: ":")
        let setup: [String: Any] = [
            "deviceID": client, "name": "AgentDJ", "model": "Mac", "osName": "macOS",
            "macAddress": address,
            "osBuildVersion": osBuild, "osVersion": "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            "sessionUUID": uuid, "sessionCorrelationUUID": uuid,
            "sourceVersion": info["sourceVersion"] as? String ?? "935.7.1",
            "isRemoteControlOnly": true, "timingProtocol": "None",
            "features": Int64(312235194264570368), "featuresEx": "AMqDQEFIVQQ="
        ]
        let ports = try request("SETUP", "/\(session)", .binaryPlist(setup)).plist()
        guard let eventPort = ports["eventPort"] as? Int else { throw HomePodFailure.transport }
        let events = try HomePodChannel(endpoint.address, eventPort, deadline: control.deadline)
        events.reader = HomePodCipher(secret: secret, salt: "Events-Salt", purpose: "Events-Write-Encryption-Key")
        events.writer = HomePodCipher(secret: secret, salt: "Events-Salt", purpose: "Events-Read-Encryption-Key")
        event = events
        _ = try request("RECORD", "/\(session)")
        let seed = Int64.random(in: 1...Int64.max)
        let stream: [String: Any] = [
            "type": 130, "controlType": 2, "channelID": UUID().uuidString, "clientUUID": UUID().uuidString,
            "seed": seed, "wantsDedicatedSocket": true, "clientTypeUUID": "1910A70F-DBC0-4242-AF95-115DB30604E1"
        ]
        let result = try request("SETUP", "/\(session)", .binaryPlist(["streams": [stream]])).plist()
        guard let streams = result["streams"] as? [[String: Any]], let port = streams.first?["dataPort"] as? Int
        else { throw HomePodFailure.transport }
        let data = try HomePodChannel(endpoint.address, port, deadline: control.deadline)
        let salt = "DataStream-Salt\(seed)"
        data.reader = HomePodCipher(secret: secret, salt: salt, purpose: "DataStream-Input-Encryption-Key")
        data.writer = HomePodCipher(secret: secret, salt: salt, purpose: "DataStream-Output-Encryption-Key")
        return data
    }
}
