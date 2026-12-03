import Darwin
import Foundation
import MCP
import MCPCore
import Music

public enum MCPCompatNormalizer {
    /// Works around modelcontextprotocol/swift-sdk 0.12.1 typing Client.Capabilities.experimental
    /// as `[String: String]?` instead of MCP's `Record<string, object>` (which rejects Codex CLI 0.172.0).
    public static func normalizeIncomingFrame(_ data: Data) -> Data {
        guard var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (root["method"] as? String) == "initialize",
              var params = root["params"] as? [String: Any],
              var capabilities = params["capabilities"] as? [String: Any],
              let experimental = capabilities["experimental"] as? [String: Any]
        else {
            return data
        }

        var coerced: [String: String] = [:]
        var mutated = false
        for (key, value) in experimental {
            if let str = value as? String {
                coerced[key] = str
            } else if JSONSerialization.isValidJSONObject(value),
                      let json = try? JSONSerialization.data(withJSONObject: value),
                      let jsonStr = String(data: json, encoding: .utf8)
            {
                coerced[key] = jsonStr
                mutated = true
            } else {
                coerced[key] = String(describing: value)
                mutated = true
            }
        }
        guard mutated else { return data }
        capabilities["experimental"] = coerced
        params["capabilities"] = capabilities
        root["params"] = params
        return (try? JSONSerialization.data(withJSONObject: root)) ?? data
    }
}

public actor ClientHandshakeRecorder {
    public private(set) var lastClientInfo: Client.Info?

    public init() {}

    public func record(_ info: Client.Info) {
        self.lastClientInfo = info
    }
}

public enum ToolDispatcher {
    public static func execute(
        params: CallTool.Parameters,
        service: any MusicService
    ) async -> CallTool.Result {
        do {
            let snapshot: PlayerStatusSnapshot
            switch params.name {
            case ToolCatalog.playerStatus.name:
                snapshot = try await service.playerStatus()
            case ToolCatalog.playerControl.name:
                guard let rawAction = params.arguments?["action"]?.stringValue,
                      let action = PlaybackAction(rawValue: rawAction)
                else {
                    return AgentDJToolError(
                        code: .invalidArguments,
                        message: "Missing or invalid 'action' parameter for player_control.",
                        hint: "Pass action as one of: play, pause, next, previous, stop."
                    ).toCallToolResult()
                }
                snapshot = try await service.playerControl(action: action)
            default:
                return AgentDJToolError(
                    code: .invalidArguments,
                    message: "Unknown tool '\(params.name)'.",
                    hint: "Call tools/list to inspect supported AgentDJ tools."
                ).toCallToolResult()
            }

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let jsonData = try encoder.encode(snapshot)
            let jsonString = String(data: jsonData, encoding: .utf8) ?? "{}"
            return try CallTool.Result(
                content: [.text(text: jsonString, annotations: nil, _meta: nil)],
                structuredContent: snapshot,
                isError: false
            )
        } catch let toolError as AgentDJToolError {
            return toolError.toCallToolResult()
        } catch {
            return AgentDJToolError(
                code: .upstreamError,
                message: "Unexpected playback service failure: \(error.localizedDescription)",
                hint: "Retry once or check AgentDJ in the menu bar."
            ).toCallToolResult()
        }
    }
}

public enum MCPServerFactory {
    public static func makeServer(
        recorder: ClientHandshakeRecorder = ClientHandshakeRecorder(),
        callHandler: @escaping @Sendable (CallTool.Parameters, Client.Info?) async -> CallTool.Result
    ) async -> Server {
        let server = Server(
            name: ToolCatalog.serverName,
            version: ToolCatalog.serverVersion,
            capabilities: .init(tools: .init(listChanged: false))
        )
        await server.withMethodHandler(ListTools.self) { _ in
            ListTools.Result(tools: ToolCatalog.allTools)
        }
        await server.withMethodHandler(CallTool.self) { params in
            let info = await recorder.lastClientInfo
            return await callHandler(params, info)
        }
        return server
    }

    public static func runStdioWithHandler(
        callHandler: @escaping @Sendable (CallTool.Parameters, Client.Info?) async -> CallTool.Result
    ) async throws {
        let recorder = ClientHandshakeRecorder()
        let server = await makeServer(recorder: recorder, callHandler: callHandler)
        let (bridgeSide, serverSide) = await InMemoryTransport.createConnectedPair()
        try await bridgeSide.connect()
        try await server.start(transport: serverSide) { clientInfo, _ in
            await recorder.record(clientInfo)
        }

        let outboundTask = Task {
            do {
                for try await payload in await bridgeSide.receive() {
                    var framed = payload
                    if framed.last != 0x0A {
                        framed.append(0x0A)
                    }
                    framed.withUnsafeBytes { rawBuf in
                        guard let base = rawBuf.baseAddress else { return }
                        var written = 0
                        while written < rawBuf.count {
                            let n = Darwin.write(STDOUT_FILENO, base.advanced(by: written), rawBuf.count - written)
                            if n <= 0 { break }
                            written += n
                        }
                    }
                }
            } catch {}
        }

        let (stdinLines, stdinContinuation) = AsyncStream<Data>.makeStream()
        let readerThread = Thread {
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while true {
                let n = Darwin.read(STDIN_FILENO, &chunk, chunk.count)
                if n > 0 {
                    buffer.append(contentsOf: chunk[0..<n])
                    while let nlIndex = buffer.firstIndex(of: 0x0A) {
                        let line = Data(buffer[buffer.startIndex..<nlIndex])
                        buffer.removeSubrange(buffer.startIndex...nlIndex)
                        if !line.isEmpty {
                            stdinContinuation.yield(line)
                        }
                    }
                } else if n == 0 {
                    if !buffer.isEmpty {
                        stdinContinuation.yield(buffer)
                    }
                    break
                } else if errno != EINTR {
                    break
                }
            }
            stdinContinuation.finish()
        }
        readerThread.name = "dev.agentdj.stdio.reader"
        readerThread.start()

        for await rawLine in stdinLines {
            let normalized = MCPCompatNormalizer.normalizeIncomingFrame(rawLine)
            try? await bridgeSide.send(normalized)
        }

        await bridgeSide.disconnect()
        await server.stop()
        _ = await outboundTask.result
    }

    public static func runStdio(
        serviceProvider: @escaping @Sendable (Client.Info?) async throws -> any MusicService
    ) async throws {
        try await runStdioWithHandler { params, clientInfo in
            do {
                let service = try await serviceProvider(clientInfo)
                return await ToolDispatcher.execute(params: params, service: service)
            } catch let toolError as AgentDJToolError {
                return toolError.toCallToolResult()
            } catch {
                return AgentDJToolError(
                    code: .appUnavailable,
                    message: "Failed to connect to AgentDJ resident app: \(error.localizedDescription)",
                    hint: "Call the tool again to retry auto-launch, or open AgentDJ manually."
                ).toCallToolResult()
            }
        }
    }
}
