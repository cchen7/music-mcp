import Foundation

public enum SupportedMCPClient: String, Codable, CaseIterable, Identifiable, Sendable {
    case codexCLI = "codex"
    case antigravityCLI = "antigravity"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .codexCLI: return "Codex CLI"
        case .antigravityCLI: return "Antigravity CLI"
        }
    }

    public var matchedDisplayName: String {
        switch self {
        case .codexCLI: return "Codex"
        case .antigravityCLI: return "Antigravity"
        }
    }

    public var cliBinaryName: String {
        switch self {
        case .codexCLI: return "codex"
        case .antigravityCLI: return "agy"
        }
    }

    public func addCommand(executablePath: String) -> String {
        let quoted = ConnectionTemplates.shellSingleQuoted(executablePath)
        return "\(cliBinaryName) mcp add \(ToolCatalog.serverName) -- \(quoted) --stdio"
    }

    public var removeCommand: String {
        "\(cliBinaryName) mcp remove \(ToolCatalog.serverName)"
    }

    public var verificationHint: String {
        switch self {
        case .codexCLI:
            return "然后在 Codex 里问一句「现在在放什么？」，能看到回答就说明连好了。"
        case .antigravityCLI:
            return "然后在 Antigravity 里问一句「现在在放什么？」，能看到回答就说明连好了。"
        }
    }

    public var noTokenFootnote: String {
        "不需要令牌，也不用设置环境变量。如果之前加过同名服务器，先运行 \(removeCommand) 删掉再加。"
    }
}

public enum ConnectionTemplates {
    /// Safely quotes a file path for POSIX shells (`zsh`/`bash`) using single quotes.
    public static func shellSingleQuoted(_ rawPath: String) -> String {
        let escaped = rawPath.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    /// Generates the Appendix A English setup prompt with the live executable path substituted.
    public static func setupPrompt(executablePath: String) -> String {
        let codexCmd = SupportedMCPClient.codexCLI.addCommand(executablePath: executablePath)
        let agyCmd = SupportedMCPClient.antigravityCLI.addCommand(executablePath: executablePath)
        return """
        Please connect a local MCP server so you can play Apple Music on this Mac for me.

        1. Add an MCP server named "\(ToolCatalog.serverName)" to YOUR OWN user-level MCP settings (not a project file):
           transport: stdio
           command: \(executablePath)
           args: ["--stdio"]
           If you have a CLI for this, use it, for example:
           - Codex CLI:        \(codexCmd)
           - Antigravity CLI:  \(agyCmd)
           If an "\(ToolCatalog.serverName)" entry already exists, update its command path instead of adding a second one.
        2. No token or environment variable is needed.
        3. Reload your MCP servers. If you cannot, tell me to restart you.
        4. Verify by calling the tool "player_status" and tell me in one sentence whether it worked.
        If you cannot edit your own settings, show me the exact snippet to paste and where to paste it.
        """
    }
}
