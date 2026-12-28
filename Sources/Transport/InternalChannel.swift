import Darwin
import Foundation
import MCP
import MCPCore
import Music
import Security

public enum ConstantTime {
    public static func equals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        var diff: UInt8 = (a.count == b.count) ? 0 : 1
        let maxCount = max(a.count, b.count)
        for idx in 0..<maxCount {
            let byteA: UInt8 = idx < a.count ? a[idx] : 0
            let byteB: UInt8 = idx < b.count ? b[idx] : 0
            diff |= (byteA ^ byteB)
        }
        return diff == 0 && !a.isEmpty
    }

    public static func generateToken256Hex() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

public struct ChannelStateFile: Codable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let socketPath: String
    public let pid: Int32
    public let version: String
    public let executablePath: String
    public let token: String

    public init(socketPath: String, pid: Int32, version: String, executablePath: String, token: String) {
        self.socketPath = socketPath
        self.pid = pid
        self.version = version
        self.executablePath = executablePath
        self.token = token
    }

    public var description: String {
        "ChannelStateFile(socketPath: \(socketPath), pid: \(pid), version: \(version), token: <redacted>)"
    }

    public var debugDescription: String { description }
}

public struct HandshakeRecord: Codable, Equatable, Sendable {
    public let clientName: String
    public let clientVersion: String
    public let toolName: String
    public let timestamp: String

    public init(clientName: String, clientVersion: String, toolName: String, timestamp: String) {
        self.clientName = clientName
        self.clientVersion = clientVersion
        self.toolName = toolName
        self.timestamp = timestamp
    }
}

public enum IPCRequestKind: String, Codable, Sendable {
    case ping
    case callTool = "call_tool"
    case readResource = "read_resource"
    case notifyReopen = "notify_reopen"
    case recentHandshakes = "recent_handshakes"
    case playDemo = "play_demo"
    case getPermissionState = "get_permission_state"
    case setPermissionState = "set_permission_state"
    case resolveActiveConsent = "resolve_active_consent"
    case getConnectionState = "get_connection_state"
    case acknowledgeConnectionPath = "acknowledge_connection_path"
    case shutdown
}

public struct IPCRequest: Codable, Sendable {
    public let token: String
    public let kind: IPCRequestKind
    public let clientName: String?
    public let clientVersion: String?
    public let bridgeExecutablePath: String?
    public let toolName: String?
    public let resourceURI: String?
    public let arguments: [String: Value]?
    public let sharingEnabled: Bool?
    public let changesEnabled: Bool?
    public let consentDecision: String?

    public init(
        token: String,
        kind: IPCRequestKind,
        clientName: String? = nil,
        clientVersion: String? = nil,
        bridgeExecutablePath: String? = nil,
        toolName: String? = nil,
        resourceURI: String? = nil,
        arguments: [String: Value]? = nil,
        sharingEnabled: Bool? = nil,
        changesEnabled: Bool? = nil,
        consentDecision: String? = nil
    ) {
        self.token = token
        self.kind = kind
        self.clientName = clientName
        self.clientVersion = clientVersion
        self.bridgeExecutablePath = bridgeExecutablePath
        self.toolName = toolName
        self.resourceURI = resourceURI
        self.arguments = arguments
        self.sharingEnabled = sharingEnabled
        self.changesEnabled = changesEnabled
        self.consentDecision = consentDecision
    }
}

public struct IPCResponse: Codable, Sendable {
    public let ok: Bool
    public let errorCode: String?
    public let errorMessage: String?
    public let toolResult: CallTool.Result?
    public let resourceResult: ReadResource.Result?
    public let handshakes: [HandshakeRecord]?
    public let permissionSnapshot: PermissionSnapshot?
    public let connectionSnapshot: ConnectionSnapshot?
    public let reopenCount: Int?
    public let residentPID: Int32?

    public init(
        ok: Bool,
        errorCode: String? = nil,
        errorMessage: String? = nil,
        toolResult: CallTool.Result? = nil,
        resourceResult: ReadResource.Result? = nil,
        handshakes: [HandshakeRecord]? = nil,
        permissionSnapshot: PermissionSnapshot? = nil,
        connectionSnapshot: ConnectionSnapshot? = nil,
        reopenCount: Int? = nil,
        residentPID: Int32? = nil
    ) {
        self.ok = ok
        self.errorCode = errorCode
        self.errorMessage = errorMessage
        self.toolResult = toolResult
        self.resourceResult = resourceResult
        self.handshakes = handshakes
        self.permissionSnapshot = permissionSnapshot
        self.connectionSnapshot = connectionSnapshot
        self.reopenCount = reopenCount
        self.residentPID = residentPID
    }
}

public enum InternalChannelPaths {
    public static func defaultDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".adj", isDirectory: true)
    }

    public static func socketURL(in directory: URL) -> URL {
        directory.appendingPathComponent("s", isDirectory: false)
    }

    public static func stateFileURL(in directory: URL) -> URL {
        directory.appendingPathComponent("state.json", isDirectory: false)
    }

    public static func privacyStateFileURL(in directory: URL) -> URL {
        directory.appendingPathComponent("privacy.json", isDirectory: false)
    }

    public static func connectionStateFileURL(in directory: URL) -> URL {
        directory.appendingPathComponent("connection.json", isDirectory: false)
    }

    public static func generalPreferencesFileURL(in directory: URL) -> URL {
        directory.appendingPathComponent("preferences.json", isDirectory: false)
    }
}

public enum InternalChannelError: Error, LocalizedError, Sendable {
    case socketPathTooLong(String)
    case systemCallFailed(String, Int32)
    case unauthorized(String)
    case connectionFailed(String)
    case malformedResponse
    case residentLaunchTimedOut

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let path):
            return "Unix socket path exceeds macOS sun_path limit: \(path.count) bytes"
        case .systemCallFailed(let fn, let err):
            return "\(fn) failed with errno \(err)"
        case .unauthorized(let msg):
            return "Internal channel unauthorized: \(msg)"
        case .connectionFailed(let msg):
            return "Internal channel connection failed: \(msg)"
        case .malformedResponse:
            return "Malformed response from internal channel"
        case .residentLaunchTimedOut:
            return "Timed out waiting 8s for AgentDJ resident instance to become ready"
        }
    }
}

private actor HandshakeStore {
    private var records: [HandshakeRecord] = []
    private(set) var reopenCount: Int = 0

    func append(_ record: HandshakeRecord) {
        records.append(record)
        if records.count > 50 {
            records.removeFirst(records.count - 50)
        }
    }

    func incrementReopen() -> Int {
        reopenCount += 1
        return reopenCount
    }

    func all() -> [HandshakeRecord] {
        records
    }
}

public final class InternalChannelServer: @unchecked Sendable {
    public let directoryURL: URL
    public let socketURL: URL
    public let stateFileURL: URL

    private let service: any MusicService
    public let permissionCoordinator: PermissionCoordinator?
    public let connectionCoordinator: ConnectionCoordinator?
    private let token: String
    private let onShutdownRequested: (@Sendable () -> Void)?
    private let onToolExecuted: (@Sendable () -> Void)?
    private let onReopenRequested: (@Sendable () -> Void)?
    private let handshakeStore = HandshakeStore()
    private var listenFD: Int32 = -1
    private let acceptQueue = DispatchQueue(label: "dev.agentdj.ipc.accept", qos: .userInitiated)
    private let lock = NSLock()
    private var stopped = false

    public init(
        directoryURL: URL = InternalChannelPaths.defaultDirectory(),
        service: any MusicService,
        permissionCoordinator: PermissionCoordinator? = nil,
        connectionCoordinator: ConnectionCoordinator? = nil,
        onShutdownRequested: (@Sendable () -> Void)? = nil,
        onToolExecuted: (@Sendable () -> Void)? = nil,
        onReopenRequested: (@Sendable () -> Void)? = nil
    ) throws {
        self.directoryURL = directoryURL
        self.socketURL = InternalChannelPaths.socketURL(in: directoryURL)
        self.stateFileURL = InternalChannelPaths.stateFileURL(in: directoryURL)
        self.service = service
        self.permissionCoordinator = permissionCoordinator
        self.connectionCoordinator = connectionCoordinator
        self.token = try ConstantTime.generateToken256Hex()
        self.onShutdownRequested = onShutdownRequested
        self.onToolExecuted = onToolExecuted
        self.onReopenRequested = onReopenRequested
    }

    public func start() throws {
        let fm = FileManager.default
        try fm.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: Int16(0o700))]
        )
        _ = chmod(directoryURL.path, mode_t(0o700))

        let sockPath = socketURL.path
        unlink(sockPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw InternalChannelError.systemCallFailed("socket", errno)
        }

        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = try makeSockAddrUn(path: sockPath)
        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, addrLen)
            }
        }
        guard bindResult == 0 else {
            let err = errno
            Darwin.close(fd)
            throw InternalChannelError.systemCallFailed("bind", err)
        }

        _ = chmod(sockPath, mode_t(0o600))

        guard Darwin.listen(fd, 16) == 0 else {
            let err = errno
            Darwin.close(fd)
            unlink(sockPath)
            throw InternalChannelError.systemCallFailed("listen", err)
        }

        self.listenFD = fd

        let execPath = Bundle.main.executableURL?.resolvingSymlinksInPath().path
            ?? CommandLine.arguments.first
            ?? "AgentDJ"
        let state = ChannelStateFile(
            socketPath: sockPath,
            pid: getpid(),
            version: ToolCatalog.serverVersion,
            executablePath: execPath,
            token: token
        )
        let stateData = try JSONEncoder().encode(state)
        try stateData.write(to: stateFileURL, options: .atomic)
        _ = chmod(stateFileURL.path, mode_t(0o600))

        acceptQueue.async { [weak self] in
            self?.acceptLoop(listenFD: fd)
        }
    }

    public func stop() {
        lock.lock()
        if stopped {
            lock.unlock()
            return
        }
        stopped = true
        let fd = listenFD
        listenFD = -1
        lock.unlock()

        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
        unlink(socketURL.path)
        try? FileManager.default.removeItem(at: stateFileURL)
    }

    deinit {
        stop()
    }

    public func recentHandshakesSnapshot() async -> [HandshakeRecord] {
        await handshakeStore.all()
    }

    private func acceptLoop(listenFD: Int32) {
        while true {
            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(listenFD, $0, &clientLen)
                }
            }
            if clientFD < 0 {
                let err = errno
                if err == EINTR { continue }
                break
            }
            var noSigPipe: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            configureSocketTimeouts(fd: clientFD, seconds: 5)
            Task.detached { [weak self] in
                guard let self else {
                    Darwin.close(clientFD)
                    return
                }
                await self.handleClient(fd: clientFD)
            }
        }
    }

    private func verifyPeerUID(fd: Int32) -> Bool {
        var cred = xucred()
        var len = socklen_t(MemoryLayout<xucred>.size)
        let rc = getsockopt(fd, 0, LOCAL_PEERCRED, &cred, &len)
        guard rc == 0, cred.cr_version == XUCRED_VERSION else {
            return false
        }
        return cred.cr_uid == getuid()
    }

    private func handleClient(fd: Int32) async {
        defer { Darwin.close(fd) }

        guard verifyPeerUID(fd: fd) else {
            let denied = IPCResponse(ok: false, errorCode: "UNAUTHORIZED", errorMessage: "Peer UID mismatch")
            sendResponse(denied, fd: fd)
            return
        }

        guard let lineData = readLine(fd: fd, maxBytes: 1_048_576),
              let request = try? JSONDecoder().decode(IPCRequest.self, from: lineData)
        else {
            let bad = IPCResponse(ok: false, errorCode: "BAD_REQUEST", errorMessage: "Invalid IPC request frame")
            sendResponse(bad, fd: fd)
            return
        }

        guard ConstantTime.equals(request.token, token) else {
            let unauthorized = IPCResponse(ok: false, errorCode: "UNAUTHORIZED", errorMessage: "Invalid channel token")
            sendResponse(unauthorized, fd: fd)
            return
        }

        switch request.kind {
        case .ping:
            sendResponse(IPCResponse(ok: true, residentPID: getpid()), fd: fd)

        case .notifyReopen:
            let count = await handshakeStore.incrementReopen()
            onReopenRequested?()
            sendResponse(IPCResponse(ok: true, reopenCount: count, residentPID: getpid()), fd: fd)

        case .callTool:
            let toolName = request.toolName ?? ""
            let clientName = request.clientName ?? "unknown"
            let clientVersion = request.clientVersion ?? "unknown"
            let iso = ISO8601DateFormatter().string(from: Date())
            await handshakeStore.append(
                HandshakeRecord(
                    clientName: clientName,
                    clientVersion: clientVersion,
                    toolName: toolName,
                    timestamp: iso
                )
            )
            await connectionCoordinator?.recordClientActivity(
                rawClientName: clientName,
                toolName: toolName,
                bridgeExecutablePath: request.bridgeExecutablePath
            )
            let result = await ToolDispatcher.execute(
                params: CallTool.Parameters(name: toolName, arguments: request.arguments),
                service: service,
                permissionCoordinator: permissionCoordinator,
                clientInfo: Client.Info(name: clientName, version: clientVersion)
            )
            sendResponse(IPCResponse(ok: true, toolResult: result, residentPID: getpid()), fd: fd)
            onToolExecuted?()

        case .readResource:
            let uri = request.resourceURI ?? ""
            if let clientName = request.clientName {
                await connectionCoordinator?.recordClientActivity(
                    rawClientName: clientName,
                    toolName: "resources/read",
                    bridgeExecutablePath: request.bridgeExecutablePath
                )
            }
            guard uri == MCPResourceCatalog.nowPlayingURI else {
                sendResponse(
                    IPCResponse(
                        ok: false,
                        errorCode: "INVALID_PARAMS",
                        errorMessage: "Unknown resource URI '\(uri)'.",
                        residentPID: getpid()
                    ),
                    fd: fd
                )
                return
            }
            let payload = await service.nowPlayingResourcePayload()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let json = String(data: (try? encoder.encode(payload)) ?? Data("{}".utf8), encoding: .utf8) ?? "{}"
            let res = ReadResource.Result(
                contents: [.text(json, uri: MCPResourceCatalog.nowPlayingURI, mimeType: "application/json")]
            )
            sendResponse(IPCResponse(ok: true, resourceResult: res, residentPID: getpid()), fd: fd)

        case .getConnectionState:
            #if DEBUG
            let snap = await connectionCoordinator?.snapshot()
            let reopens = await handshakeStore.reopenCount
            sendResponse(
                IPCResponse(ok: true, connectionSnapshot: snap, reopenCount: reopens, residentPID: getpid()),
                fd: fd
            )
            #else
            sendResponse(IPCResponse(ok: false, errorCode: "FORBIDDEN", errorMessage: "Debug-only command"), fd: fd)
            #endif

        case .acknowledgeConnectionPath:
            #if DEBUG
            await connectionCoordinator?.acknowledgeCurrentExecutablePath()
            let snap = await connectionCoordinator?.snapshot()
            let reopens = await handshakeStore.reopenCount
            sendResponse(
                IPCResponse(ok: true, connectionSnapshot: snap, reopenCount: reopens, residentPID: getpid()),
                fd: fd
            )
            #else
            sendResponse(IPCResponse(ok: false, errorCode: "FORBIDDEN", errorMessage: "Debug-only command"), fd: fd)
            #endif

        case .getPermissionState:
            #if DEBUG
            let snap = await permissionCoordinator?.snapshot()
            sendResponse(IPCResponse(ok: true, permissionSnapshot: snap, residentPID: getpid()), fd: fd)
            #else
            sendResponse(IPCResponse(ok: false, errorCode: "FORBIDDEN", errorMessage: "Debug-only command"), fd: fd)
            #endif

        case .setPermissionState:
            #if DEBUG
            if let sharing = request.sharingEnabled {
                await permissionCoordinator?.setSharingEnabled(sharing)
            }
            if let changes = request.changesEnabled {
                await permissionCoordinator?.setChangesEnabled(changes)
            }
            let snap = await permissionCoordinator?.snapshot()
            sendResponse(IPCResponse(ok: true, permissionSnapshot: snap, residentPID: getpid()), fd: fd)
            #else
            sendResponse(IPCResponse(ok: false, errorCode: "FORBIDDEN", errorMessage: "Debug-only command"), fd: fd)
            #endif

        case .resolveActiveConsent:
            #if DEBUG
            if let rawDec = request.consentDecision,
               let dec = ConsentDecision(rawValue: rawDec)
            {
                await permissionCoordinator?.resolveActivePrompt(decision: dec)
            }
            let snap = await permissionCoordinator?.snapshot()
            sendResponse(IPCResponse(ok: true, permissionSnapshot: snap, residentPID: getpid()), fd: fd)
            #else
            sendResponse(IPCResponse(ok: false, errorCode: "FORBIDDEN", errorMessage: "Debug-only command"), fd: fd)
            #endif

        case .recentHandshakes:
            #if DEBUG
            let records = await handshakeStore.all()
            sendResponse(IPCResponse(ok: true, handshakes: records, residentPID: getpid()), fd: fd)
            #else
            sendResponse(IPCResponse(ok: false, errorCode: "FORBIDDEN", errorMessage: "Debug-only command"), fd: fd)
            #endif

        case .playDemo:
            #if DEBUG
            if let mkService = service as? MusicKitMusicService {
                do {
                    let snap = try await mkService.playCatalogDemo()
                    let json = String(data: (try? JSONEncoder().encode(snap)) ?? Data(), encoding: .utf8) ?? "{}"
                    let toolRes = try? CallTool.Result(
                        content: [.text(text: json, annotations: nil, _meta: nil)],
                        structuredContent: snap,
                        isError: false
                    )
                    sendResponse(IPCResponse(ok: true, toolResult: toolRes, residentPID: getpid()), fd: fd)
                } catch let err as AgentDJToolError {
                    sendResponse(IPCResponse(ok: true, toolResult: err.toCallToolResult(), residentPID: getpid()), fd: fd)
                } catch {
                    sendResponse(IPCResponse(ok: false, errorCode: "UPSTREAM_ERROR", errorMessage: "\(error)"), fd: fd)
                }
            } else {
                let res = await ToolDispatcher.execute(
                    params: CallTool.Parameters(name: "player_control", arguments: ["action": .string("play")]),
                    service: service
                )
                sendResponse(IPCResponse(ok: true, toolResult: res, residentPID: getpid()), fd: fd)
            }
            #else
            sendResponse(IPCResponse(ok: false, errorCode: "FORBIDDEN", errorMessage: "Debug-only command"), fd: fd)
            #endif

        case .shutdown:
            #if DEBUG
            sendResponse(IPCResponse(ok: true, residentPID: getpid()), fd: fd)
            onShutdownRequested?()
            #else
            sendResponse(IPCResponse(ok: false, errorCode: "FORBIDDEN", errorMessage: "Debug-only command"), fd: fd)
            #endif
        }
    }

    private func sendResponse(_ response: IPCResponse, fd: Int32) {
        guard var data = try? JSONEncoder().encode(response) else { return }
        data.append(0x0A)
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var sent = 0
            while sent < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: sent), rawBuf.count - sent)
                if n <= 0 { break }
                sent += n
            }
        }
    }
}

public struct InternalChannelClient: Sendable {
    public let directoryURL: URL

    public init(directoryURL: URL = InternalChannelPaths.defaultDirectory()) {
        self.directoryURL = directoryURL
    }

    public func readStateFile() throws -> ChannelStateFile {
        let url = InternalChannelPaths.stateFileURL(in: directoryURL)
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(ChannelStateFile.self, from: data)
    }

    public func sendRaw(
        socketPath: String,
        request: IPCRequest,
        timeoutSeconds: Int = 30
    ) throws -> IPCResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw InternalChannelError.systemCallFailed("socket", errno)
        }
        defer { Darwin.close(fd) }

        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        configureSocketTimeouts(fd: fd, seconds: timeoutSeconds)

        var addr = try makeSockAddrUn(path: socketPath)
        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, addrLen)
            }
        }
        guard rc == 0 else {
            throw InternalChannelError.connectionFailed("errno=\(errno)")
        }

        var payload = try JSONEncoder().encode(request)
        payload.append(0x0A)
        let writeOK: Bool = payload.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return false }
            var sent = 0
            while sent < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: sent), rawBuf.count - sent)
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
        guard writeOK else {
            throw InternalChannelError.connectionFailed("write failed")
        }

        guard let replyData = readLine(fd: fd, maxBytes: 16 * 1_048_576),
              let response = try? JSONDecoder().decode(IPCResponse.self, from: replyData)
        else {
            throw InternalChannelError.malformedResponse
        }
        return response
    }

    public func ping() -> Bool {
        guard let state = try? readStateFile(),
              let res = try? sendRaw(
                socketPath: state.socketPath,
                request: IPCRequest(token: state.token, kind: .ping),
                timeoutSeconds: 3
              )
        else {
            return false
        }
        return res.ok
    }

    public func notifyReopenIfRunning() -> Bool {
        guard let state = try? readStateFile(),
              state.pid != getpid(),
              let res = try? sendRaw(
                socketPath: state.socketPath,
                request: IPCRequest(token: state.token, kind: .notifyReopen),
                timeoutSeconds: 3
              )
        else {
            return false
        }
        return res.ok
    }

    public func callTool(
        params: CallTool.Parameters,
        clientInfo: Client.Info?
    ) throws -> CallTool.Result {
        let state = try readStateFile()
        if let error = ToolDispatcher.routingError(params, residentVersion: state.version) {
            return error.toCallToolResult()
        }
        let bridgePath: String = {
            #if DEBUG
            if let overridePath = ProcessInfo.processInfo.environment["AGENTDJ_TEST_BRIDGE_EXEC_PATH"],
               !overridePath.isEmpty
            {
                return overridePath
            }
            #endif
            return (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
                .resolvingSymlinksInPath()
                .path
        }()
        let response = try sendRaw(
            socketPath: state.socketPath,
            request: IPCRequest(
                token: state.token,
                kind: .callTool,
                clientName: clientInfo?.name,
                clientVersion: clientInfo?.version,
                bridgeExecutablePath: bridgePath,
                toolName: params.name,
                arguments: params.arguments
            ),
            timeoutSeconds: 75
        )
        if !response.ok {
            if response.errorCode == "UNAUTHORIZED" {
                throw InternalChannelError.unauthorized(response.errorMessage ?? "Unauthorized")
            }
            throw InternalChannelError.connectionFailed(response.errorMessage ?? "IPC error")
        }
        guard let result = response.toolResult else {
            throw InternalChannelError.malformedResponse
        }
        return result
    }

    public func readResource(
        uri: String,
        clientInfo: Client.Info?,
        recordActivity: Bool = true
    ) throws -> ReadResource.Result {
        let state = try readStateFile()
        let bridgePath: String = {
            #if DEBUG
            if let overridePath = ProcessInfo.processInfo.environment["AGENTDJ_TEST_BRIDGE_EXEC_PATH"],
               !overridePath.isEmpty
            {
                return overridePath
            }
            #endif
            return (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
                .resolvingSymlinksInPath()
                .path
        }()
        let response = try sendRaw(
            socketPath: state.socketPath,
            request: IPCRequest(
                token: state.token,
                kind: .readResource,
                clientName: recordActivity ? clientInfo?.name : nil,
                clientVersion: recordActivity ? clientInfo?.version : nil,
                bridgeExecutablePath: recordActivity ? bridgePath : nil,
                resourceURI: uri
            ),
            timeoutSeconds: 15
        )
        if !response.ok {
            if response.errorCode == "INVALID_PARAMS" {
                throw MCPError.invalidParams(response.errorMessage ?? "Unknown resource URI")
            }
            if response.errorCode == "UNAUTHORIZED" {
                throw InternalChannelError.unauthorized(response.errorMessage ?? "Unauthorized")
            }
            throw InternalChannelError.connectionFailed(response.errorMessage ?? "IPC error")
        }
        guard let result = response.resourceResult else {
            throw InternalChannelError.malformedResponse
        }
        return result
    }
}

public struct ResidentAutoLauncher: Sendable {
    public let directoryURL: URL
    public let launchHandler: @Sendable () async throws -> Void

    public init(
        directoryURL: URL = InternalChannelPaths.defaultDirectory(),
        launchHandler: @escaping @Sendable () async throws -> Void
    ) {
        self.directoryURL = directoryURL
        self.launchHandler = launchHandler
    }

    /// A lost IPC reply cannot distinguish a failed command from a completed one.
    static func homePodChannelFailure(_ params: CallTool.Parameters) -> AgentDJToolError? {
        let hasVolume = params.arguments?["volume"] != nil
        switch params.name {
        case ToolCatalog.homePodVolume.name:
            if hasVolume || params.arguments?["delta"] != nil { return .unconfirmedHomePodVolume }
            return AgentDJToolError(code: .appUnavailable, message: "Could not read HomePod volume.",
                                    hint: "Reconnect AgentDJ and check the speaker.")
        case ToolCatalog.homePodPlay.name where hasVolume:
            return AgentDJToolError(code: .upstreamError, message: "HomePod volume and playback are unconfirmed.",
                                    hint: "Check the speaker and query its volume. Do not automatically retry or switch to Mac playback.")
        case ToolCatalog.homePodPlay.name, ToolCatalog.homePodPause.name:
            return .unconfirmedHomePod
        default: return nil
        }
    }

    public func ensureRunningAndCall(
        params: CallTool.Parameters,
        clientInfo: Client.Info?
    ) async -> CallTool.Result {
        if let error = ToolDispatcher.routingError(params) { return error.toCallToolResult() }
        let client = InternalChannelClient(directoryURL: directoryURL)
        if !client.ping() {
            do {
                try await launchHandler()
            } catch {
                return AgentDJToolError(
                    code: .appUnavailable,
                    message: "Failed to launch AgentDJ resident app: \(error.localizedDescription)",
                    hint: "Retry calling the tool once, or open AgentDJ manually."
                ).toCallToolResult()
            }

            let deadline = ContinuousClock.now + .seconds(8)
            var ready = false
            while ContinuousClock.now < deadline {
                if client.ping() {
                    ready = true
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard ready else {
                return AgentDJToolError(
                    code: .appUnavailable,
                    message: InternalChannelError.residentLaunchTimedOut.localizedDescription,
                    hint: "Retry calling the tool once, or open AgentDJ manually."
                ).toCallToolResult()
            }
        }

        do {
            return try client.callTool(params: params, clientInfo: clientInfo)
        } catch {
            if let failure = Self.homePodChannelFailure(params) {
                return failure.toCallToolResult()
            }
            return AgentDJToolError(
                code: .appUnavailable,
                message: "AgentDJ resident channel call failed: \(error.localizedDescription)",
                hint: "Retry calling the tool once, or open AgentDJ manually."
            ).toCallToolResult()
        }
    }

    public func ensureRunningAndReadResource(
        uri: String,
        clientInfo: Client.Info?
    ) async throws -> ReadResource.Result {
        guard uri == MCPResourceCatalog.nowPlayingURI else {
            throw MCPError.invalidParams("Unknown resource URI '\(uri)'. Available URI: \(MCPResourceCatalog.nowPlayingURI).")
        }
        let client = InternalChannelClient(directoryURL: directoryURL)
        if !client.ping() {
            try await launchHandler()
            let deadline = ContinuousClock.now + .seconds(8)
            var ready = false
            while ContinuousClock.now < deadline {
                if client.ping() {
                    ready = true
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard ready else {
                throw InternalChannelError.residentLaunchTimedOut
            }
        }
        return try client.readResource(uri: uri, clientInfo: clientInfo, recordActivity: true)
    }

    public func pollNowPlayingJSONIfRunning() -> String? {
        let client = InternalChannelClient(directoryURL: directoryURL)
        guard client.ping(),
              let res = try? client.readResource(uri: MCPResourceCatalog.nowPlayingURI, clientInfo: nil, recordActivity: false)
        else {
            return nil
        }
        return res.contents.first?.text
    }
}

private func configureSocketTimeouts(fd: Int32, seconds: Int) {
    var tv = timeval(tv_sec: seconds, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
}

private func makeSockAddrUn(path: String) throws -> sockaddr_un {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let utf8 = Array(path.utf8)
    let maxBytes = MemoryLayout.size(ofValue: addr.sun_path) - 1
    guard utf8.count <= maxBytes else {
        throw InternalChannelError.socketPathTooLong(path)
    }
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &addr.sun_path) { buf in
        buf.initializeMemory(as: UInt8.self, repeating: 0)
        for (i, byte) in utf8.enumerated() {
            buf[i] = byte
        }
    }
    return addr
}

private func readLine(fd: Int32, maxBytes: Int) -> Data? {
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 16_384)
    while data.count <= maxBytes {
        let n = Darwin.read(fd, &chunk, chunk.count)
        if n == 0 {
            return data.isEmpty ? nil : data
        }
        if n < 0 {
            if errno == EINTR { continue }
            return nil
        }
        if let newlineIdx = chunk[0..<n].firstIndex(of: 0x0A) {
            if data.count + newlineIdx > maxBytes {
                return nil
            }
            if newlineIdx > 0 {
                data.append(contentsOf: chunk[0..<newlineIdx])
            }
            return data
        }
        if data.count + n > maxBytes {
            return nil
        }
        data.append(contentsOf: chunk[0..<n])
    }
    return nil
}
