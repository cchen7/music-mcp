import Foundation
import MCP

public enum MCPPromptCatalog {
    public static let djFocusName = "dj_focus"
    public static let djWindDownName = "dj_wind_down"
    public static let djDiscoverName = "dj_discover"

    public static let djFocus = Prompt(
        name: djFocusName,
        title: "专注时段 · Focus Session",
        description: "Queue enough tracks for a focused work block and automatically pause when time is up.",
        arguments: [
            Prompt.Argument(
                name: "duration_minutes",
                title: "Duration (minutes)",
                description: "Target session duration in minutes (default: 50).",
                required: false
            ),
            Prompt.Argument(
                name: "mood",
                title: "Mood or style",
                description: "Musical mood, genre, or artists (default: instrumental ambient coding).",
                required: false
            )
        ]
    )

    public static let djWindDown = Prompt(
        name: djWindDownName,
        title: "放松收尾 · Wind Down",
        description: "Play calm evening or bedtime music and arm a gentle sleep timer.",
        arguments: [
            Prompt.Argument(
                name: "minutes",
                title: "Sleep timer (minutes)",
                description: "Minutes until playback pauses automatically (default: 30).",
                required: false
            ),
            Prompt.Argument(
                name: "style",
                title: "Style",
                description: "Preferred calm music style (default: soft acoustic piano & ambient).",
                required: false
            )
        ]
    )

    public static let djDiscover = Prompt(
        name: djDiscoverName,
        title: "发现新歌 · Discover Music",
        description: "Curate fresh catalog tracks inspired by recent listening history or a seed artist.",
        arguments: [
            Prompt.Argument(
                name: "seed",
                title: "Seed artist or genre",
                description: "Optional artist or genre to anchor recommendations.",
                required: false
            )
        ]
    )

    public static let allPrompts: [Prompt] = [
        djFocus,
        djWindDown,
        djDiscover
    ]

    public static func renderPrompt(_ params: GetPrompt.Parameters) throws -> GetPrompt.Result {
        let args = params.arguments ?? [:]
        switch params.name {
        case djFocusName:
            let rawMinutes = args["duration_minutes"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let minutes = (rawMinutes?.isEmpty == false) ? rawMinutes! : "50"
            let rawMood = args["mood"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let mood = (rawMood?.isEmpty == false) ? rawMood! : "器乐 专注 轻音乐"
            let instruction = """
            请帮我开启一段 \(minutes) 分钟的专注音乐时段（风格：\(mood)）。
            直接使用 `focus_session` 工具一次排好足够时长的曲目、设置合适的本组标题、开始播放并设定 \(minutes) 分钟自动暂停；完成后用一句话告诉我正在放什么和预计总时长。
            """
            return GetPrompt.Result(
                description: djFocus.description,
                messages: [.user(.text(text: instruction))]
            )

        case djWindDownName:
            let rawMinutes = args["minutes"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let minutes = (rawMinutes?.isEmpty == false) ? rawMinutes! : "30"
            let rawStyle = args["style"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let style = (rawStyle?.isEmpty == false) ? rawStyle! : "柔和钢琴 舒缓夜曲"
            let instruction = """
            现在准备休息放松，请用 `focus_session`（`duration_minutes: \(minutes)`，风格：\(style)，组名设为「睡前放松」）帮我排一组舒缓不突兀的曲目并开启 \(minutes) 分钟睡眠定时。
            """
            return GetPrompt.Result(
                description: djWindDown.description,
                messages: [.user(.text(text: instruction))]
            )

        case djDiscoverName:
            let seed = args["seed"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let seedClause = seed.isEmpty
                ? "先尝试调用 `history_top` 或 `history_recent` 了解我最近常听的口味（若未开启资料库共享不必强求，直接询问或挑口碑佳作）"
                : "围绕「\(seed)」用 `artist_details`（含 `similar_artists` 和 `top_songs`）与 `catalog_search` 挖掘相近曲目"
            let instruction = """
            请帮我发现一组新鲜好听的歌：\(seedClause)，挑选 6–10 首可播放的曲目，调用 `queue_play`（`position: "now"`，组名设为「新歌探索」）开始播放，并简要介绍为什么挑这几首。
            """
            return GetPrompt.Result(
                description: djDiscover.description,
                messages: [.user(.text(text: instruction))]
            )

        default:
            throw MCPError.invalidParams("Unknown prompt '\(params.name)'. Available prompts: dj_focus, dj_wind_down, dj_discover.")
        }
    }
}

public enum MCPResourceCatalog {
    public static let nowPlayingURI = "agentdj://now-playing"

    public static let nowPlayingResource = Resource(
        name: "now-playing",
        uri: nowPlayingURI,
        title: "正在播放与待播队列 · Now Playing",
        description: "Live Apple Music playback status, current track, set title, AI client attribution, sleep timer, and upcoming queue.",
        mimeType: "application/json",
        annotations: Resource.Annotations(audience: [.assistant, .user], priority: 0.9)
    )

    public static let allResources: [Resource] = [
        nowPlayingResource
    ]
}
