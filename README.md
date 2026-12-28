<div align="center">

<img src="App/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="96" height="96" alt="AgentDJ Icon" />

# AgentDJ

**住在 macOS 菜单栏里的 Apple Music 原生 AI 点歌台**  
**The Native Apple Music Menu-Bar Player Built for Your Local AI**

[简体中文](#-为什么做-agentdj) · [English](#-why-we-built-agentdj)

![macOS 14.0+](https://img.shields.io/badge/macOS-14.0%2B-111827?style=flat-square&logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![MCP Stdio](https://img.shields.io/badge/MCP-27%20Tools%20%C2%B7%203%20Prompts%20%C2%B7%201%20Resource-6E56CF?style=flat-square)
![Zero Open Ports](https://img.shields.io/badge/Network-Zero%20Open%20Ports-10B981?style=flat-square)
[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](LICENSE)

</div>

<br />

<p align="center">
  <img src="Screenshots/hero-now-playing.png" width="880" alt="AgentDJ Translucent Menu Bar Now Playing Panel in Light and Dark Mode" />
</p>

---

## 🎧 为什么做 AgentDJ

每天在终端和编辑器里跟 **Codex**、**Antigravity** 一起写代码时，我们其实经常想顺口说一句：

> *「帮我放 50 分钟适合深夜写代码的器乐，到点自动停。」*  
> *「刚才这组歌很对味，帮我存成歌单『周五深夜』。」*

但市面上已有的音乐脚本或早期 MCP 插件，实际用起来总有几个让人皱眉的痛点：
- **抢占你的「音乐」App**：一用脚本点歌，你原本在系统「音乐」里听到一半的专辑队列就被冲掉了；
- **关掉终端歌就断了**：播放器绑在短命的命令行进程上，退出一次会话音乐就戛然而止；
- **连接门槛高**：要自己找配置文件路径、填端口、管访问令牌；App 挪个文件夹就彻底失联；
- **权限一刀切，让人不敢开**：要么完全读不到你的听歌口味，要么一旦授权就怕 AI 误删自己攒了好几年的珍藏歌单。

所以我们从头设计了 **AgentDJ**——一款原生生长在 macOS 菜单栏里的 Apple Music 播放器与 MCP 服务。它遵守五条很朴素的产品原则：

1. **播放器属于你，AI 只是遥控器。**
2. **不用管令牌和端口，复制一段话就能连上。**
3. **谁点的歌、谁插的队，打开面板一目了然。**
4. **默认私密，用到时再问你，随时能关。**
5. **永不删除——代码里物理不存在任何删除或重命名接口。**

---

## ✨ 核心体验亮点

### 1. 常驻菜单栏的半透明播放器，不打扰、不断歌

AgentDJ 常驻屏幕右上角的菜单栏，不占 Dock 栏位置。

- **独立播放队列**：基于原生 `MusicKit` 构建自有队列模型，**不会覆盖或打乱你系统「音乐」App 里原有的播放状态**；同时完整接入 macOS 控制中心与键盘媒体键。
- **按需懒唤醒，退端不断歌**：打开 AI 客户端但没聊到音乐时，AgentDJ 安静休眠绝不自启；一旦点歌，关掉终端或切换不同 AI 客户端，音乐都会稳稳继续播放。
- **一眼看清 AI 动态**：面板自带原生毛玻璃半透明质感（自动适配浅色/深色模式与中英双语实时切换），不仅支持进度条拖拽、「接下来」队列拖拽排序与睡眠定时，还会用紫色胶囊标出 **「✦ Codex · 刚刚」** 或 **「✦ Antigravity 插入」**——多个 AI 轮流当 DJ 也井井有条。

### 2. 零令牌、零端口，三步连上你的 AI

<p align="center">
  <img src="Screenshots/connect-your-ai.png" width="740" alt="AgentDJ Connect Your AI Window" />
</p>

我们砍掉了所有需要用户理解的 HTTP 端口、环境变量和访问令牌。同一个 `AgentDJ` 可执行文件兼具**菜单栏播放器**与**短生命周期 `--stdio` 桥**两种身份，在沙盒容器内部通过鉴权 Unix 套接字通信，局域网内不暴露任何端口。

- **快速设置（推荐）**：点一下 **「复制设置提示词」** → 粘贴给 Codex 或 Antigravity → AI 会自动把配置写进它的用户级设置并调用 `player_status` 自检汇报。
- **路径变更自动感知**：如果你把 `AgentDJ.app` 从下载目录拖进了 `/Applications`，下次启动时菜单栏图标会自动亮起橙点提醒更新路径，一键复制新提示词即可恢复。

### 3. 三层渐进式隐私护栏，物理级「永不删除」

<p align="center">
  <img src="Screenshots/privacy-and-settings.png" width="880" alt="AgentDJ S6 Consent Prompt and Privacy Settings" />
</p>

把个人音乐资料库交给大模型之前，你应该拥有完全的知情权与控制权：

- **T0 · 开箱即用**：曲库批量搜索、艺人/专辑/排行榜探索、播放控制、队列编排与一键专注时段，完成 Apple Music 基础授权即可使用，不触碰任何个人历史。
- **T1 · 共享资料库与收听记录（默认关闭）** & **T2 · 允许修改资料库（默认关闭）**：当 AI 首次尝试读取常听记录或帮你新建歌单时，AgentDJ 会在桌面最前方弹出 **60 秒倒计时同意卡**，明确告知是哪个 AI 在请求、数据会发送给对应的 AI 服务提供方；点「允许」当次调用无缝继续，点「以后再说」则 30 秒内静默去重绝不连环弹窗。
- **物理级防误删承诺**：即使你打开了全部权限开关，AgentDJ **在代码层面也没有实现任何删除歌单、移除曲目或重命名的接口**。再也不用担心一句话说错让 AI 删光你的心血歌单。

---

## 💬 你可以这样跟 AI 说

连好之后，不需要记任何指令，直接用平时说话的方式点歌即可：

- **沉浸工作**：*「来一段 50 分钟适合深夜写代码的器乐，到点自动停。」*（一次调用 `focus_session` 自动搜歌、凑够时长、起名并挂好睡眠定时）
- **顺手插歌**：*「别切现在这首，找两首坂本龙一的钢琴曲插到下一首播放。」*
- **口味挖掘**：*「看看我最近常听的歌和艺人，按这个感觉帮我挑 8 首没听过的新歌。」*
- **留存歌单**：*「刚刚排的这组爵士很棒，帮我新建一个歌单叫『周六雨夜』存起来，再给正在放的这首点个喜欢。」*

---

## 在 HomePod 独立播放（1.1.1）

**普通点歌和暂停始终控制 Mac。** 要在音箱上播放，可以对 Codex 说「选 8 首晚餐爵士，按顺序在书房的 HomePod 播放」。音箱会自行从 Apple Music 取流，Mac 休眠后仍可继续播放。

1. 确保 Mac 和 HomePod 在同一局域网，Apple Music 订阅有效，音箱允许本机控制。按系统提示允许 AgentDJ 访问本地网络。
2. 可以直接说出音箱的准确名称，也可以点菜单栏面板右上方的 HomePod 图标选默认音箱。选择只保存在本机，不立即播放或切换系统输出。若列表为空，请检查本地网络权限后点刷新。
3. 说「在 HomePod 放点爵士」会使用默认音箱。说「暂停 HomePod」会暂停该音箱上的 Apple Music。若指定了另一台音箱，暂停时也请说出那台音箱的名称。

投送会替换目标音箱的临时队列，不会保存资料库歌单。启用自动连播时，音箱可能在队尾追加推荐内容。若已有音乐在播，需明确要求替换。当前仅支持本地 IPv4 网络中可唯一识别、允许临时连接的单台 HomePod，暂不支持多房间、立体声组合或共享会话。设备名、分组或播放结果无法确认时，请先检查音箱，避免重复投送。

调用方用 `catalog_search` 选择可播歌曲，向 `homepod_play` 传入有序的 `song_ids`（1–50 首）。三项 HomePod 工具都要求传入 `speaker` 或 `use_default: true`，二者选一。只有用户明确允许打断现有播放时才传 `replace_playing: true`。菜单栏播放状态、`player_status` 和 `queue_get` 仍对应 Mac。

**音量控制**（1.1.1）

| 对 Codex 说 | 行为 |
| --- | --- |
| 在书房 HomePod 放钢琴曲，音量 50 | `homepod_play` 传入 `volume: 50`，回读确认后才投送。省略时不改音量。 |
| 书房 HomePod 音量多少 | `homepod_volume` 只传目标，查询当前音量。 |
| 把书房 HomePod 音量调到 40% | 传入 `volume: 40`，不切歌。 |
| 把书房 HomePod 调低 5 个百分点 | 传入 `delta: -5`，例如从 40% 调到 35%。 |

`volume` 为 0–100 的整数百分比。`delta` 为 −100 至 100 的非零整数百分点，调节结果限制在 0–100。两者互斥。单独控制音量返回 `volume_confirmed` 和实测的 `volume`。不改变静音开关或 Mac 音量。音量确认后若播放失败，已调音量可能保留。结果不明时先查询，不要重复调节。

音箱名需精确匹配，不能带首尾空白。升级后若提示版本不一致，请先退出正在运行的菜单栏实例，打开新版 AgentDJ 并重新连接 AI 客户端。

| 投送结果 | 如何理解 |
| --- | --- |
| `playing` | 音箱报告正在播放、曲序正确，且连续读到的播放位置已经前进。 |
| `queue_confirmed` | 已投送，音箱报告播放中，进度未确认。此时 `progress_verified` 为 `false`，不返回秒数。不要自动重发。 |
| 错误或无法确认 | 检查设备、播放状态与连接。若命令可能已送达，先核对音箱，避免重复投送或改在 Mac 播放。 |

该功能通过 Swift 实现，使用非公开的设备控制协议，兼容性可能随系统更新而变化。无需辅助功能权限、Node 或 Bun。[第三方许可](App/ThirdPartyNotices.txt)

## 🧩 MCP 能力全景（27 Tools · 3 Prompts · 1 Resource）

| 分层 | 类别 | 包含工具 / 资源 |
| :--- | :--- | :--- |
| **T0**（基础曲库与播放） | 曲库探索（5） | `catalog_search`（并发多词搜索，无订阅可用）· `artist_details` · `album_tracks` · `top_charts` · `playlist_tracks` |
| **T0**（明确请求 HomePod） | 单台音箱（3） | `homepod_play`（下发有序曲目并验证）· `homepod_pause`（暂停并验证）· `homepod_volume`（查询或调节音量） |
| **T0**（队列与控制） | 播放编排（11） | `focus_session`（一键定时专注歌单）· `queue_play` · `collection_play` · `player_status` · `queue_get` · `queue_edit` · `player_control` · `player_seek` · `sleep_timer` · `player_modes` · `set_title` |
| **T1**（需开启资料库共享） | 历史与资料库只读（4） | `history_recent` · `history_top` · `library_search` · `library_playlists` |
| **T2**（需开启资料库修改） | 增量写入，永不删除（4） | `playlist_create` · `playlist_append` · `library_add` · `song_rate` |
| **MCP 扩展** | 快捷模板与实时状态 | **Prompts**：`dj_focus` · `dj_wind_down` · `dj_discover`<br>**Resource**：`agentdj://now-playing`（支持 `resources/subscribe` 状态变更推送） |

---

## 🚀 下载与安装

### 方式一：直接下载 DMG 安装包（推荐）

前往 [**GitHub Releases**](../../releases/latest) 下载最新发布的 **AgentDJ DMG**（通用架构 `arm64 + x86_64`，经 Apple Developer ID 签名与官方公证装订，需 **macOS 14.0+**）。
1. 双击打开 `.dmg`，将 **`AgentDJ.app`** 拖入右侧 **`Applications`** 文件夹并启动；
2. 点开右上角菜单栏中的 **AgentDJ** 图标完成 Apple Music 授权，点击 **「复制设置提示词」** 粘贴给你的 **Codex CLI** 或 **Antigravity CLI（`agy`）** 即可开播。

### 方式二：从源码自行构建

需要 **macOS 14.0+**、**Xcode 16.3+**（Swift 6.0+）以及开启了 **MusicKit App Service** 的 Apple Developer 签名配置：

```bash
# 1. 在 Config/Local.xcconfig 填入你自己的唯一 Bundle ID（需在开发者后台勾选 MusicKit）与签名信息：
#    PRODUCT_BUNDLE_IDENTIFIER = <YOUR_BUNDLE_ID>   # 例如 com.yourname.agentdj
#    DEVELOPMENT_TEAM = <YOUR_TEAM_ID>
#    CODE_SIGN_STYLE = Automatic
#    CODE_SIGN_IDENTITY = Apple Development

# 2. 运行全套单元测试与跨进程端到端校验
make test

# 3. 构建 Release 正式包（或运行 make dmg 生成磁盘映像）并放入 /Applications
make build-release
cp -R build/DerivedData/Build/Products/Release/AgentDJ.app /Applications/AgentDJ.app
open /Applications/AgentDJ.app
```

手动配置客户端命令（可选）：

```bash
# Codex CLI
codex mcp add agentdj -- '/Applications/AgentDJ.app/Contents/MacOS/AgentDJ' --stdio

# Antigravity CLI
agy mcp add agentdj -- '/Applications/AgentDJ.app/Contents/MacOS/AgentDJ' --stdio
```

<br />

---

<br />

## 🎧 Why We Built AgentDJ

When you spend hours pair-programming with **Codex** or **Antigravity** on your Mac, asking for music should feel as effortless as talking to a friend in the studio:

> *“Put on 50 minutes of warm instrumental Rhodes for coding and pause automatically when time's up.”*  
> *“This set is great—save it as a new playlist called ‘Late Night Ship’.”*

Yet existing Apple Music scripts and early MCP wrappers kept breaking the flow:
- **They hijack your Music.app queue**—wiping out whatever album you were listening to on your own;
- **Music dies with the terminal**—quit your CLI session and playback stops mid-measure;
- **Painful setup**—hunting down TOML/JSON config files, juggling ports or bearer tokens, and breaking silently whenever you move the app;
- **All-or-nothing privacy**—either the AI knows nothing about your taste, or you worry a misunderstood prompt might delete a playlist you've curated for years.

**AgentDJ** rethinks the experience from first principles as a native, translucent macOS menu-bar player with an embedded MCP bridge:

1. **The player belongs to you; AI is just the remote.**
2. **Zero tokens, zero open ports—connect by pasting one prompt.**
3. **Transparent attribution—always see which AI queued or added a track.**
4. **Private by default, with live 60-second consent cards when needed.**
5. **Physically non-destructive—delete and rename APIs do not exist in the codebase.**

---

## ✨ Product Highlights

- **Independent, Persistent Playback** uses MusicKit's `ApplicationMusicPlayer` and AgentDJ's own queue. Your Music app queue stays untouched, media keys and macOS Control Center work out of the box, and playback continues after all AI clients exit.
- **Translucent Native macOS Craft**: Built 100% with SwiftUI & AppKit semantic controls. Features real-time **Simplified Chinese / English** switching (no restart required), draggable progress scrubbing, drag-to-reorder Up Next queue, sleep timer presets, Low Data Mode detection, and purple attribution chips (`✦ Codex · just now`, `✦ Antigravity added`).
- **One-Paste Setup & Move Detection**: One binary serves as both the menu-bar app and the short-lived `--stdio` MCP bridge over an authenticated, sandboxed Unix domain socket (`0700`/`0600` permissions + peer UID verification). If you ever move `AgentDJ.app`, it detects the path change automatically and prompts you with an updated setup snippet.
- **3-Tier Privacy & Non-Destructive Guarantee**:
  - **Tier 0 (Ready immediately)**: Batch catalog search, charts, artist/album exploration, queue editing, playback controls, and one-call `focus_session`.
  - **Tier 1 (Library & History Read — Off by default)** & **Tier 2 (Additive Library Writes — Off by default)**: Trigger a floating 60-second consent window naming the requesting AI client and disclosing service-provider data sharing, with 30-second decline deduplication.
  - **Zero Delete Code**: Even with every switch enabled, no tool or code path exists to delete playlists, remove tracks from playlists, or rename library items.

---

## HomePod playback in 1.1.1

**General play and pause requests always control the Mac.** Try “Pick eight dinner jazz tracks and play them on the HomePod named Studio.” The speaker streams from Apple Music and can keep playing while the Mac sleeps.

Use an active Apple Music subscription and one HomePod on the same local IPv4 network. Allow Local Network access for AgentDJ. Optionally select a default using the HomePod icon in the menu bar panel. This preference stays on the Mac and only applies to explicit HomePod requests. If you specify another speaker, name it again when pausing.

Send 1–50 ordered catalog song IDs to `homepod_play`. All three HomePod tools require either `speaker` or `use_default: true`. Use `replace_playing: true` only with explicit permission to interrupt playback. A new selection replaces the temporary queue. AutoPlay may append recommendations. Library playlists and Mac playback are unchanged.

**Volume in 1.1.1.** Try “Play piano music on the Studio HomePod at 50%.” Pass `volume: 50` directly to `homepod_play` to verify the requested level before starting the queue. Omit it to leave the volume unchanged.

Use `homepod_volume` with the target alone to read the level. Supply either `volume` (0–100) or `delta` (nonzero, −100 to 100 percentage points) as an integer. Relative changes stop at 0 and 100. The result includes `volume_confirmed` and the measured `volume`. This does not change the queue, mute switch or Mac volume. If playback fails, the volume change may still apply. Check the current level before adjusting again.

Match the speaker name exactly, without surrounding whitespace. After an upgrade, quit the old menu bar app, open the new version and reconnect the AI client if the bridge reports a version mismatch.

`playing` confirms the requested order and advancing position reported by the speaker. `queue_confirmed` means the speaker reports playback with the correct queue, but progress is unverified. In that case `progress_verified` is false and elapsed time is omitted. Never automatically resend or start playback on the Mac when the outcome is uncertain.

The speaker must allow temporary connections. Group playback, stereo pairs and shared sessions are unsupported. This Swift implementation relies on an undocumented device protocol and may need updates for new OS versions. It requires no Accessibility permission, Node or Bun. [Third-party notices](App/ThirdPartyNotices.txt)

## 🚀 Quick Start

1. Download the latest **AgentDJ DMG** from [**GitHub Releases**](../../releases/latest) (Universal `arm64 + x86_64`, Apple Developer ID signed & notarized, macOS 14.0+), drag **`AgentDJ.app`** into **`Applications`**, and launch it.
2. **Or Build from Source**: Create a local `Config/Local.xcconfig` (gitignored) with your Apple Developer Team ID and a Bundle ID with **MusicKit App Service** enabled, then run:
   ```bash
   make test
   make build-release   # or `make dmg` to package build/dmg/AgentDJ-1.1.1.dmg
   cp -R build/DerivedData/Build/Products/Release/AgentDJ.app /Applications/AgentDJ.app
   open /Applications/AgentDJ.app
   ```
3. **Connect Your AI**: Click the **AgentDJ** icon in the macOS menu bar → click **Copy Setup Prompt** → paste it into **Codex** or **Antigravity**, or run manually:
   ```bash
   codex mcp add agentdj -- '/Applications/AgentDJ.app/Contents/MacOS/AgentDJ' --stdio
   agy mcp add agentdj -- '/Applications/AgentDJ.app/Contents/MacOS/AgentDJ' --stdio
   ```

---

<p align="center">
  <sub>Released under the <a href="LICENSE">MITNC-1.0</a>. Apple Music and macOS are trademarks of Apple Inc. AgentDJ is an independent project and is not affiliated with or endorsed by Apple Inc.</sub>
</p>
