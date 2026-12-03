import Foundation
import MCP
import MCPCore
import Music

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
        let transport = StdioTransport()
        try await server.start(transport: transport) { clientInfo, _ in
            await recorder.record(clientInfo)
        }
        await server.waitUntilCompleted()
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
