import Foundation
import MCP

public enum AgentDJErrorCode: String, Codable, Sendable {
    case notAuthorized = "NOT_AUTHORIZED"
    case noSubscription = "NO_SUBSCRIPTION"
    case sharingOff = "SHARING_OFF"
    case changesOff = "CHANGES_OFF"
    case consentPending = "CONSENT_PENDING"
    case notFound = "NOT_FOUND"
    case notInRegion = "NOT_IN_REGION"
    case appUnavailable = "APP_UNAVAILABLE"
    case upstreamError = "UPSTREAM_ERROR"
    case invalidArguments = "INVALID_ARGUMENTS"
}

public struct AgentDJToolError: Error, Codable, Equatable, Sendable {
    public let code: AgentDJErrorCode
    public let message: String
    public let hint: String

    public init(code: AgentDJErrorCode, message: String, hint: String) {
        self.code = code
        self.message = message
        self.hint = hint
    }

    public func toCallToolResult() -> CallTool.Result {
        let payload: Value = .object([
            "error": .string(code.rawValue),
            "message": .string(message),
            "hint": .string(hint)
        ])
        let text = "[\(code.rawValue)] \(message) Next: \(hint)"
        return CallTool.Result(
            content: [.text(text: text, annotations: nil, _meta: nil)],
            structuredContent: Optional.some(payload),
            isError: true
        )
    }
}

public enum PlaybackAction: String, Codable, CaseIterable, Sendable {
    case play
    case pause
    case next
    case previous
    case stop
}

public enum ToolCatalog {
    public static let serverName = "agentdj"
    public static let serverVersion = "0.1.0"

    public static let playerStatus = Tool(
        name: "player_status",
        title: "Player Status",
        description:
            "Read the current Apple Music playback state, active track, elapsed progress, shuffle/repeat modes, sleep timer, and active set title on this Mac. Works without modifying playback or requiring library sharing. Call player_control next to play, pause, skip, or stop.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([:]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Player Status",
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false
        )
    )

    public static let playerControl = Tool(
        name: "player_control",
        title: "Player Control",
        description:
            "Control Apple Music playback on this Mac: play, pause, skip to the next or previous track, or stop playback. Requires Apple Music authorization and an active subscription for catalog playback. Call player_status afterward to inspect the updated state.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "action": .object([
                    "type": .string("string"),
                    "description": .string("Playback action to perform: play, pause, next, previous, or stop."),
                    "enum": .array(PlaybackAction.allCases.map { .string($0.rawValue) })
                ])
            ]),
            "required": .array([.string("action")]),
            "additionalProperties": .bool(false)
        ]),
        annotations: .init(
            title: "Player Control",
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: false,
            openWorldHint: false
        )
    )

    public static let allTools: [Tool] = [
        playerStatus,
        playerControl
    ]
}
