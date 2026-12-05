import Foundation
import MCPCore
import Music

struct AppStrings {
    let lang: ResolvedUILanguage

    private var isEN: Bool { lang == .english }

    func tr(_ zh: String, _ en: String) -> String {
        isEN ? en : zh
    }

    // MARK: - Status & Menu Bar Accessibility

    func menuBarAccessibilityLabel(for state: MenuBarIconVisualState) -> String {
        switch state {
        case .idle: return tr("AgentDJ，已就绪", "AgentDJ, Ready")
        case .playing: return tr("AgentDJ，播放中", "AgentDJ, Playing")
        case .attention: return tr("AgentDJ，需要处理", "AgentDJ, Action Needed")
        }
    }

    func statusBadgeLabel(for kind: PanelStatusBadgeKind) -> String {
        switch kind {
        case .ready: return tr("已就绪", "Ready")
        case .playing: return tr("播放中", "Playing")
        case .setup: return tr("需要设置", "Setup")
        case .attention: return tr("需要处理", "Action Needed")
        case .searchOnly: return tr("仅可搜索", "Search Only")
        }
    }

    // MARK: - Relative Time & Attribution (F-UI-06)

    func relativeTime(for date: Date, relativeTo now: Date = Date()) -> String {
        let diff = max(0, now.timeIntervalSince(date))
        if diff < 60 {
            return tr("刚刚", "just now")
        }
        let minutes = Int(diff / 60)
        if minutes < 60 {
            return isEN ? "\(minutes)m ago" : "\(minutes) 分钟前"
        }
        let hours = Int(diff / 3600)
        if hours < 24 {
            return isEN ? "\(hours)h ago" : "\(hours) 小时前"
        }
        let days = Int(diff / 86_400)
        return isEN ? "\(days)d ago" : "\(days) 天前"
    }

    func setTitleLabel(_ title: String) -> String {
        isEN ? "Set “\(title)”" : "本组「\(title)」"
    }

    func clientSetAttribution(client: String, modifiedAt: Date?) -> String {
        guard let modifiedAt else { return client }
        return "\(client) · \(relativeTime(for: modifiedAt))"
    }

    func insertedBy(_ client: String) -> String {
        isEN ? "\(client) added" : "\(client) 插入"
    }

    // MARK: - Panel Auth & Banners (S0 / S1 / S2 / S3 / S5 / S7)

    var setupMusicTitle: String { tr("设置 Apple Music", "Set Up Apple Music") }
    var setupMusicBody: String {
        tr(
            "AgentDJ 需要访问 Apple Music，才能替你的 AI 搜索和播放音乐。只在这台 Mac 上运行，不收集任何数据。",
            "AgentDJ needs access to Apple Music so your AI can search and play music on this Mac. Runs locally with zero tracking."
        )
    }
    var authDeniedTitle: String { tr("无法访问 Apple Music", "Apple Music Access Denied") }
    var authDeniedBody: String {
        tr(
            "你之前选了“不允许”。请到 系统设置 › 隐私与安全性 › 媒体与 Apple Music，打开 AgentDJ。",
            "Access was previously denied. Enable AgentDJ in System Settings › Privacy & Security › Media & Apple Music."
        )
    }
    var openSystemSettings: String { tr("打开系统设置", "Open System Settings") }
    var recheck: String { tr("重新检查", "Check Again") }

    var noSubBannerTitle: String { tr("没有检测到 Apple Music 订阅", "No Apple Music Subscription") }
    var noSubBannerBody: String {
        tr(
            "可以搜索，不能播放。订阅后会自动恢复，无需重启。",
            "Catalog search works, but playback requires an active subscription. Recovers automatically once subscribed."
        )
    }
    var noSubCardTitle: String { tr("暂时不能播放", "Playback Unavailable") }
    var noSubCardBody: String {
        tr(
            "你的 AI 仍然可以搜索曲库、查看专辑和歌单。",
            "Your AI can still search songs, albums, and playlists."
        )
    }

    var emptyReadyTitle: String { tr("还没有在播放", "Nothing Playing") }
    var emptyReadyBody: String {
        tr(
            "对你的 AI 说一句，比如：「放点适合写代码的歌」",
            "Ask your AI, for example: “Play something good for coding”"
        )
    }

    var reconnectBannerTitle: String { tr("AgentDJ 的位置变了", "AgentDJ Moved to a New Location") }
    var reconnectBannerBody: String {
        tr(
            "你移动或更新了 App，AI 里记的旧路径已失效。复制新的设置提示词，粘贴给每个 AI 即可。",
            "The app moved or updated, so older paths saved in your AI clients are outdated. Copy the new setup prompt and paste it to each AI."
        )
    }

    var lowDataBannerTitle: String { tr("当前网络开启了「低数据模式」", "Low Data Mode Is Active") }
    var lowDataBannerBody: String {
        tr(
            "播放可能卡顿。可以在 系统设置 › 网络 里为这个网络关闭低数据模式。",
            "Streaming may stutter. Turn off Low Data Mode for this network in System Settings › Network."
        )
    }
    var openNetworkSettings: String { tr("打开网络设置", "Open Network Settings") }

    // MARK: - Now Playing & Up Next

    func queuePosition(pos: Int, count: Int) -> String {
        isEN ? "Track \(pos) of \(count)" : "第 \(pos) 首，共 \(count) 首"
    }

    var progressAccessibilityLabel: String { tr("播放进度", "Playback Progress") }
    func progressAccessibilityValue(elapsed: String, remaining: String) -> String {
        isEN ? "\(elapsed), \(remaining) remaining" : "\(elapsed)，剩余 \(remaining)"
    }

    var previousTrack: String { tr("上一首", "Previous Track") }
    var nextTrack: String { tr("下一首", "Next Track") }
    var play: String { tr("播放", "Play") }
    var pause: String { tr("暂停", "Pause") }
    var soundOutputSettings: String { tr("声音输出设置", "Sound Output Settings") }
    var openSoundSettingsHelp: String { tr("打开系统声音设置", "Open macOS Sound Settings") }

    func shuffleHelp(isOn: Bool) -> String {
        isOn ? tr("关闭随机播放", "Turn Off Shuffle") : tr("开启随机播放", "Turn On Shuffle")
    }
    func shuffleAccessibility(isOn: Bool) -> String {
        isOn ? tr("随机播放，已开启", "Shuffle, On") : tr("随机播放，已关闭", "Shuffle, Off")
    }
    var repeatHelp: String { tr("切换循环模式（关 / 全部 / 单曲）", "Cycle Repeat Mode (Off / All / One)") }
    func repeatAccessibility(mode: String) -> String {
        switch mode {
        case "one": return tr("循环模式：单曲循环", "Repeat: One")
        case "all": return tr("循环模式：列表循环", "Repeat: All")
        default: return tr("循环模式：关闭", "Repeat: Off")
        }
    }

    var sleepTimerHelp: String { tr("定时停止播放", "Sleep Timer") }
    func sleepTimerAccessibility(remainingFormatted: String?) -> String {
        if let rem = remainingFormatted {
            return isEN ? "Sleep timer, \(rem) remaining" : "睡眠定时，剩余 \(rem)"
        }
        return tr("睡眠定时", "Sleep Timer")
    }

    func sleepOptionLabel(_ option: DefaultSleepTimerOption) -> String {
        switch option {
        case .fifteenMinutes: return tr("15 分钟", "15 Minutes")
        case .thirtyMinutes: return tr("30 分钟", "30 Minutes")
        case .sixtyMinutes: return tr("60 分钟", "60 Minutes")
        case .endOfTrack: return tr("本首结束后", "End of Track")
        }
    }
    func quickDefaultSleepLabel(_ option: DefaultSleepTimerOption) -> String {
        let base = sleepOptionLabel(option)
        return isEN ? "Start Default (\(base))" : "按默认开启（\(base)）"
    }
    var turnOffTimer: String { tr("关闭", "Turn Off") }

    var upNextTitle: String { tr("接下来", "Up Next") }
    func upNextSummary(count: Int, minutes: Int) -> String {
        isEN ? "\(count) tracks · \(minutes) min" : "\(count) 首 · \(minutes) 分钟"
    }
    var collapseList: String { tr("收起", "Less") }
    var showAllList: String { tr("全部", "All") }

    var ctxPlayNext: String { tr("下一首播放", "Play Next") }
    var ctxRemoveFromQueue: String { tr("从队列移除", "Remove from Queue") }
    var ctxOpenInMusic: String { tr("在“音乐”中打开", "Open in Music") }
    var ctxCopyTrackInfo: String { tr("复制歌曲信息", "Copy Song Info") }

    // MARK: - Connect & Permissions

    var connectYourAI: String { tr("连接你的 AI", "Connect Your AI") }
    var notConnectedYet: String { tr("还没有连接", "Not connected") }
    var notConnectedShort: String { tr("暂未连接", "None yet") }
    func connectedCount(_ count: Int) -> String {
        isEN ? "\(count) connected" : "已连接 \(count) 个"
    }
    var threeStepGuide: String {
        tr(
            "三步连上：复制设置提示词 → 粘贴给你的 AI → 让它放一首歌试试",
            "3 steps: Copy Setup Prompt → Paste to your AI → Ask it to play a song"
        )
    }
    var copySetupPrompt: String { tr("复制设置提示词", "Copy Setup Prompt") }
    var copied: String { tr("已复制", "Copied") }
    var manualSetupEllipsis: String { tr("手动设置…", "Manual Setup…") }
    var connectYourAIEllipsis: String { tr("连接你的 AI…", "Connect Your AI…") }

    var sharingTitle: String { tr("共享资料库和收听记录", "Share Library & Listening History") }
    var sharingSubtitle: String {
        tr("允许 AI 读取你的歌单、资料库和最近播放", "Allow AI to read your playlists, library, and recent plays")
    }
    var changesTitle: String { tr("允许修改资料库", "Allow Library Changes") }
    var changesSubtitle: String {
        tr("新建歌单、添加歌曲和评分；不会删除任何内容", "Create playlists, add songs, and rate; never deletes anything")
    }

    var settingsEllipsis: String { tr("设置…", "Settings…") }
    var quitAgentDJ: String { tr("退出 AgentDJ", "Quit AgentDJ") }

    // MARK: - Settings Tabs & General / Privacy / Connection / About

    func settingsTabTitle(_ tab: AgentDJSettingsTab) -> String {
        switch tab {
        case .general: return tr("通用", "General")
        case .privacy: return tr("隐私", "Privacy")
        case .connection: return tr("连接", "Connection")
        case .about: return tr("关于", "About")
        }
    }

    var launchAtLoginTitle: String { tr("开机时自动启动", "Launch at Login") }
    var launchAtLoginSubtitle: String { tr("登录后在后台运行，不弹出窗口", "Runs quietly in the menu bar after login") }
    var animateIconTitle: String { tr("播放时在菜单栏显示动画", "Animate Menu Bar Icon While Playing") }
    var animateIconSubtitle: String { tr("关闭后图标保持静止", "Keep the menu bar icon static when turned off") }
    var languageTitle: String { tr("语言", "Language") }
    var languageSubtitle: String { tr("界面文字和设置提示词里的说明", "Interface text and setup instructions") }
    func languageOptionLabel(_ pref: AppLanguagePreference) -> String {
        switch pref {
        case .system: return tr("跟随系统", "System Default")
        case .zhHans: return "简体中文"
        case .english: return "English"
        }
    }
    var defaultSleepTitle: String { tr("定时停止的默认时长", "Default Sleep Timer") }
    var defaultSleepSubtitle: String { tr("在面板里点定时胶囊时的默认值", "Default duration highlighted in the sleep timer menu") }
    var diagnosticsTitle: String { tr("诊断信息", "Diagnostics") }
    var diagnosticsSubtitle: String {
        tr("导出最近 7 天的日志，不含资料库内容和密钥", "Export last 7 days of activity without library content or secrets")
    }
    var exportEllipsis: String { tr("导出…", "Export…") }
    var exportedFeedback: String { tr("已导出", "Exported") }
    func versionFooter(_ version: String) -> String {
        isEN
            ? "AgentDJ \(version) (Personal Edition) · Requires macOS 14 or later"
            : "AgentDJ \(version)（自用版）· 需要 macOS 14 或更高版本"
    }

    var privacySectionHeader: String { tr("给 AI 的权限", "AI Permissions") }
    var noDeleteBannerTitle: String { tr("AgentDJ 没有删除或重命名功能", "No Delete or Rename Capabilities") }
    var noDeleteBannerBody: String {
        tr(
            "即使打开上面的全部开关，AI 也不能删除歌单、移除歌曲或重命名任何内容——App 里没有这类代码。",
            "Even with all switches enabled, AI cannot delete playlists, remove tracks, or rename anything—those APIs do not exist in AgentDJ."
        )
    }
    var recentRequestsHeader: String { tr("最近的请求", "Recent Requests") }
    var clearHistory: String { tr("清除记录", "Clear") }
    var emptyRecentRequests: String { tr("还没有权限请求记录", "No permission requests yet") }
    var localAuditFootnote: String { tr("记录只保存在这台 Mac 上，最多 50 条。", "Stored locally on this Mac only (up to 50 entries).") }

    var connectionMethodHeader: String { tr("连接方式", "Connection Method") }
    var localStdioNoTokenTitle: String { tr("本机命令 · 不需要令牌", "Local Command · No Token Required") }
    var localStdioNoTokenSubtitle: String {
        tr("复制设置提示词粘贴给 AI，或按客户端手动设置。", "Copy the setup prompt for your AI, or configure each client manually.")
    }
    var connectedAIHeader: String { tr("已连接的 AI", "Connected AI Clients") }
    var noConnectedAIYet: String { tr("还没有 AI 客户端连接过", "No AI clients have connected yet") }
    func lastUsedLabel(_ relTime: String) -> String {
        isEN ? "Last used · \(relTime)" : "最近使用 · \(relTime)"
    }

    // MARK: - Connect Window / Onboarding / Already Running

    func connectTabLabel(_ tab: ConnectWindowTab) -> String {
        switch tab {
        case .quick: return tr("快速设置（推荐）", "Quick Setup (Recommended)")
        case .manual: return tr("手动设置", "Manual Setup")
        }
    }

    var step1Title: String { tr("复制设置提示词", "Copy Setup Prompt") }
    var step1Body: String { tr("点下面的按钮。提示词里已经带上这台 Mac 上的路径。", "Click the button below. Your Mac's executable path is pre-filled.") }
    var step2Title: String { tr("粘贴给你的 AI", "Paste to Your AI") }
    var step2Body: String { tr("目前支持 Codex 和 Antigravity（agy）。", "Supports Codex CLI and Antigravity CLI (agy).") }
    var step3Title: String { tr("让它放一首歌", "Ask for a Song") }
    var step3Body: String { tr("AI 会自己改好配置，再调用 player_status 验证。", "Your AI updates its config and calls player_status to verify.") }
    var promptPreviewHeader: String { tr("设置提示词预览", "Setup Prompt Preview") }
    var promptEnglishNote: String { tr("提示词用英文，AI 执行更稳定", "Prompt is in English for reliable AI execution") }
    var connectedPrefix: String { tr("已连接：", "Connected:") }

    func manualConnectedStatus(relTime: String, lastTool: String) -> String {
        isEN
            ? "Connected · Last call \(relTime) (\(lastTool))"
            : "已连接 · 最近一次调用 \(relTime)（\(lastTool)）"
    }
    var manualNotConnectedYet: String { tr("尚未收到该客户端的调用", "No calls received from this client yet") }
    var runInTerminal: String { tr("在终端里运行：", "Run in Terminal:") }
    func verificationHint(for client: SupportedMCPClient) -> String {
        let name = client == .codexCLI ? "Codex" : "Antigravity"
        return isEN
            ? "Then ask \(name) “What's playing right now?”—if you get a reply, you're all set."
            : "然后在 \(name) 里问一句「现在在放什么？」，能看到回答就说明连好了。"
    }
    func noTokenFootnote(for client: SupportedMCPClient) -> String {
        isEN
            ? "No token or environment variable is needed. If an entry already exists, run \(client.removeCommand) first."
            : "不需要令牌，也不用设置环境变量。如果之前加过同名服务器，先运行 \(client.removeCommand) 删掉再加。"
    }

    var onboardingWelcomeTitle: String { tr("欢迎使用 AgentDJ", "Welcome to AgentDJ") }
    var onboardingWelcomeSubtitle: String {
        tr("让你的 AI 助手替你挑歌、排队、播放 Apple Music。", "Let your AI assistant pick, queue, and play Apple Music on this Mac.")
    }
    var onboardingFeat1Title: String { tr("用一句话点歌", "Play Music in One Sentence") }
    var onboardingFeat1Detail: String { tr("「来点适合写代码的，45 分钟左右」", "“Play 45 minutes of instrumental music for coding”") }
    var onboardingFeat2Title: String { tr("只在这台 Mac 上运行", "Runs Locally on This Mac") }
    var onboardingFeat2Detail: String { tr("读取或修改资料库之前，先征得你同意", "Asks your permission before reading or changing your library") }
    var onboardingFeat3Title: String { tr("连上你常用的 AI", "Works with Your Favorite AI") }
    var onboardingFeat3Detail: String { tr("Codex、Antigravity（agy）", "Codex CLI & Antigravity CLI (agy)") }
    var onboardingSubCaption: String { tr("播放需要 Apple Music 订阅；没有订阅也能搜索。", "Playback requires Apple Music; catalog search works without one.") }
    var onboardingConnectSubtitle: String {
        tr("复制下面的设置提示词粘贴给 Codex 或 Antigravity，AI 会自动完成配置。", "Copy the setup prompt below and paste it into Codex or Antigravity.")
    }
    var onboardingMenuBarTitle: String { tr("准备就绪，它在屏幕右上角", "All Set — Look in the Menu Bar") }
    var onboardingMenuBarBody: String {
        tr(
            "AgentDJ 常驻在 macOS 菜单栏，没有 Dock 图标。退出 AI 客户端或关闭窗口后，音乐都会继续播放。",
            "AgentDJ lives in the macOS menu bar with no Dock icon. Music keeps playing even after you close windows or quit your AI client."
        )
    }
    var nextStep: String { tr("下一步", "Next") }
    var startUsing: String { tr("开始使用", "Get Started") }

    var alreadyRunningTitle: String { tr("AgentDJ 已经在运行", "AgentDJ Is Already Running") }
    var alreadyRunningBody: String {
        tr(
            "它在屏幕右上角的菜单栏里。如果看不到图标，可能被刘海或其他菜单栏图标挡住了。",
            "Look for its icon on the right side of the macOS menu bar. If hidden, it may be behind the camera housing or other icons."
        )
    }
    var openMenuBarSettings: String { tr("打开菜单栏设置", "Open Menu Bar Settings") }
    var okButton: String { tr("好", "OK") }
    var copyCommandHelp: String { tr("复制命令", "Copy Command") }
    var copyCommandAccessibility: String { tr("复制命令", "Copy Command") }
    var copiedCommandAccessibility: String { tr("已复制命令", "Command Copied") }
    var menuBarSampleClock: String { tr("周六 22:30", "Sat 22:30") }

    func localizedClientName(_ raw: String) -> String {
        if raw == "本机 AI" {
            return tr("本机 AI", "Local AI")
        }
        return raw
    }

    func localizedConsentOutcome(_ outcome: ConsentOutcome) -> String {
        switch outcome {
        case .allowed:
            return tr("已允许", "Allowed")
        case .declined:
            return tr("已拒绝（以后再说）", "Declined (Not Now)")
        case .timedOut:
            return tr("已超时", "Timed Out")
        }
    }

    func localizedAuditIntent(toolName: String, rawSummary: String) -> String {
        guard isEN else { return rawSummary }
        let digits = rawSummary.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }
        switch toolName {
        case "history_recent":
            return "Read recent listening history"
        case "history_top":
            return "Read top songs and artists"
        case "library_search":
            return "Search personal library"
        case "library_playlists":
            return "List personal playlists"
        case "playlist_tracks":
            return "Read personal playlist tracks"
        case "album_tracks":
            return "Read library album tracks"
        case "artist_details":
            return "Read library artist details"
        case "collection_play":
            return "Play personal library collection"
        case "playlist_create":
            if let digits, digits > 0 {
                return "Create playlist (\(digits) songs)"
            }
            return "Create playlist"
        case "playlist_append":
            if let digits, digits > 0 {
                return "Append songs to playlist (\(digits) songs)"
            }
            return "Append songs to playlist"
        case "library_add":
            if let digits, digits > 0 {
                return "Add to library (\(digits) items)"
            }
            return "Add to library"
        case "song_rate":
            return "Rate song (Love / Dislike)"
        default:
            return "Access music library"
        }
    }
}
