# AgentDJ · 产品开发文档（PRD）

> **版本标记：PRD v0.3 · 2026-11-30**（下载到 Mac 后，用这一行确认是不是最新版）
> 产品负责人：Xin Chen ｜ PM 起草：Copilot ｜ 状态：可以开始 M0；第 13 节只剩 D-5 待定，不阻塞 M0
> 用途：交给 coding agent（开发控制台 + 评审控制台，两个都用 Codex CLI）的需求和验收依据。本文规定"做什么、做到什么程度、怎么验收"，不规定代码怎么写。界面以 Figma 原型为准（第 8 节）。
> 定位：自己做、自己用，不上架、不分发（D-1 已定）。
> 本版新定：名称 AgentDJ（D-2）；首批客户端 Codex CLI 和 Antigravity CLI（D-3）；只做本机命令方式，不做 HTTP（D-6）。M0 的两份任务单另附：AgentDJ_M0_TaskSheet_Dev.md、AgentDJ_M0_TaskSheet_Review.md。

---

## 0. 一页摘要

- **一句话**：一个 macOS 菜单栏 App，内置本地 MCP 服务器。同一台 Mac 上的 AI 智能体（首批：Codex CLI 和 Antigravity CLI，即 agy）用自然语言让它从 Apple Music 搜歌、排歌、播放和控制。
- **定位**：**自己做、自己用**，不上架、不分发（D-1 已定）。功能参照 Coolplay GmbH 的 Music MCP（Mac App Store 免费，v1.4.17，macOS 14+）；名称、图标、界面按本文和 Figma 原型自己实现，另加几个差异化功能。
- **设计稿**：Figma 原型已完成（第 8 节）：21 个画框、5 条可点击流程，关键区域都有给开发看的注释；agent 通过 Figma MCP 只读读取。
- **核心设计**：播放器在 App 里，不在 AI 里。AI 客户端关掉后音乐照常播放；只有 AI 真正要用时才把 App 拉起来。
- **隐私底线**：AI 只能通过本机命令（`AgentDJ --stdio`）接入，不开放任何给外部连接的网络入口（D-6）；读资料库、改资料库各有独立开关，默认都关；**永远没有删除、重命名能力**。
- **交付节奏**：M0 技术验证 → M1 最小闭环 → M2 完整播放 → M3 权限分级 → M4 连接体验 → M5 打磨 → M6 自用安装。
- **最大不确定性**：部分 MusicKit 能力在 macOS 上的表现（收听记录、评分、队列编辑、中国区排行榜）必须先在 M0 实测。

---

## 1. 对标产品拆解（基于公开信息）

| 维度 | 对标产品做法 | 我们的取舍 |
|---|---|---|
| 形态 | 菜单栏 App，无 Dock 图标，本身就是 MCP 服务器 | 相同（P0） |
| 连接方式 | 复制一段"设置提示词"粘贴给 AI，AI 自己改配置；另有按客户端的手动配置，以及通用的命令方式和 HTTP 方式 | 思路相同，提示词原创；首批只支持 Codex CLI 和 Antigravity CLI（D-3）；只做命令方式，不做 HTTP（D-6） |
| 工具 | 23 个，覆盖曲库搜索、播放队列、资料库读写 | 23 个能力对标（自有命名）+ 差异化工具 |
| 隐私 | 仅本机、需令牌；读资料库和改资料库默认关闭；不能删除 | 相同（P0），但没有 HTTP 入口，令牌只在 App 内部使用；同意窗口里额外显示是哪个 AI 客户端在请求 |
| 播放 | 用 Apple 自己的播放器；出现在系统"正在播放"；AI 关闭后继续播放；退出 App 才停止 | 相同（P0） |
| 启动 | AI 真正调用时才启动；只是打开 AI 应用不会拉起它 | 相同（P0） |
| 分发 | Mac App Store + 经过公证的直接下载版（自动更新） | 自用，不分发（D-1 已定） |
| 语言 | 11 种 | v1：简体中文 + 英文 |
| 系统要求 | macOS 14+；播放需要 Apple Music 订阅，搜索不需要 | 相同 |

### 1.1 从对标产品更新日志里读出的坑（一开始就规避）

| 坑 | 我们的对应需求 |
|---|---|
| 可执行文件路径带空格，部分 AI 客户端启动失败 | App 名和可执行文件名不含空格（F-CONN-06） |
| 更新或移动 App 后，AI 客户端里记的旧路径失效 | 检测路径变化并提示"重新连接 AI"；设置提示词始终带当前路径（F-CONN-05） |
| 一打开 AI 应用就把音乐 App 拉起来 | stdio 桥在 `initialize`、`tools/list` 阶段不拉起主 App（F-ARCH-03） |
| 用户点"以后再说"后 AI 立刻重试，反复弹窗 | 同意窗口去重（F-PERM-04） |
| 拖动排序后歌曲变成"未知歌曲" | 队列元数据由 App 自己的模型保存，不依赖播放器回读（F-PLAY-07） |
| 刘海屏把菜单栏图标挤掉，用户找不到 | 再次打开 App 时提示图标位置（F-UI-08） |
| 低数据模式下播放卡顿 | 检测受限网络并在面板提示（F-UI-09，P2） |

---

## 2. 用户与场景

**主要用户（v1）**：你本人。在 macOS 终端里用 Codex CLI 和 Antigravity CLI（agy）工作，想不离开终端就能点歌、控歌。
**次要用户**：无（自用版）。其他 AI 客户端以后需要时再加（D-3）。

**用户故事**（中文提示词示例，同时也是验收素材）

- US-1 "来点适合深夜写代码的歌，先放几首大热门。" → AI 搜索、排好一组、开始播放，面板显示这组歌的名字。
- US-2 "下一首" / "暂停" / "刚才那首叫什么？" → 即时响应。
- US-3 "放 30 分钟就停。" → 定时停止。
- US-4 "根据我最近常听的，推荐点新的。" → 第一次需要我同意共享资料库。
- US-5 "把这组歌存成歌单，叫『周五深夜』。" → 第一次需要我同意修改资料库。
- US-6 关掉 Antigravity，音乐继续；第二天在 Codex 问"现在在放什么"，能接着控制同一个播放队列。
- US-7 "播放某位歌手的最新专辑" / "放某个电台"。

---

## 3. 目标、非目标与成功标准

**目标**

1. 完成"自然语言 → 音乐响起"的闭环，首批在 Codex CLI 和 Antigravity CLI 上可用。
2. 从安装到第一首歌 ≤ 2 分钟（含授权和连接 AI）。
3. 默认私密，逐级授权，永不删除。

**非目标（v1 不做）**

- iPhone / iPad 版。
- Windows / WSL 里的 AI 客户端（服务只接受本机连接，WSL 里的 agent 连不到 Mac）。
- 网页版或手机版 AI；局域网或远程访问。
- Apple Music 以外的音源。
- 删除、重命名任何资料库内容。
- App 内选择 AirPlay 设备（只提供打开系统声音设置的按钮）。
- 音量控制、淡入淡出（播放器没有对应能力时不做）。
- 上架 App Store 或公开分发（D-1：自用）。
- 给 AI 客户端直接连的 HTTP / 网络接入方式（D-6）。
- 首批以外的 AI 客户端，如 Claude Code、Copilot CLI、VS Code（D-3）。

**成功标准**

| 指标 | 目标 |
|---|---|
| 安装到第一首歌 | ≤ 2 分钟（你本人实测） |
| P0 验收场景通过率 | 100% |
| P1 验收场景通过率 | ≥ 90% |
| 首批 2 个客户端（Codex CLI、Antigravity CLI）连通 | 全部通过 |
| 日常使用一周 | 除移动或更新 App 外，不需要手动重连 |

---

## 4. 产品原则（agent 做取舍时以此为准）

1. **播放器属于 App，不属于 AI。** AI 只是遥控器。
2. **默认私密，逐级授权。** 没有权限时，工具明确返回"未授权"，不猜、不绕。
3. **永不删除。** 不提供任何删除、重命名类工具，以后也不加。
4. **对 AI 友好。** 支持批量查询；返回可以直接用的 ID 和 Apple Music 链接；错误信息告诉 AI 下一步怎么做；结果精简、省 token。
5. **按自己的设计做。** 界面以 Figma 原型为准（第 8 节）；不照搬对标产品的名称、图标和文案。

---

## 5. 功能需求

优先级：**P0** = v1 必须；**P1** = v1 应该；**P2** = 之后。

### 5.1 菜单栏与面板（F-UI）

| ID | 需求 | 优先级 |
|---|---|---|
| F-UI-01 | 只在菜单栏运行，无 Dock 图标；单实例 | P0 |
| F-UI-02 | 菜单栏图标三种状态：空闲 / 播放中 / 需要处理（待授权、需重连等） | P0 |
| F-UI-03 | 点击图标打开面板：标题和状态胶囊、正在播放、接下来、连接你的 AI、页脚（Figma：面板 · S4 播放中，8:4） | P0 |
| F-UI-04 | 正在播放：封面、歌名、艺人、本组名称、上一首 / 播放暂停 / 下一首、扬声器按钮（打开系统声音设置） | P0 |
| F-UI-04b | 可拖动进度条、随机、循环、定时器剩余时间 | P1 |
| F-UI-05 | 接下来：待播列表和总时长；拖动排序；右键菜单：下一首播放、移除、在"音乐"中打开、复制信息 | P1 |
| F-UI-06 | 显示最近一次改队列的客户端（如"由 Codex 更新"） | 待 D-5（差异化） |
| F-UI-07 | 已连接客户端列表（名称、最后使用时间） | P2 |
| F-UI-08 | App 已在运行时再次打开：弹出提示，说明菜单栏图标在哪，并提供打开系统"菜单栏"设置的入口 | P1 |
| F-UI-09 | 检测到受限网络（低数据模式）时，提示可能卡顿以及关闭方法 | P2 |
| F-UI-10 | 系统"正在播放"和媒体键可以控制播放（M0 验证是否自动集成） | P0 |
| F-UI-11 | 首次启动窗口：欢迎 → 设置 Apple Music → 连接你的 AI → 完成（提示菜单栏图标位置）；只在第一次运行时出现（Figma 11:817） | P1 |
| F-UI-12 | "连接你的 AI"窗口：快速设置页（三步说明、提示词预览、复制按钮）和手动设置页（Codex CLI、Antigravity CLI 两个客户端，各给一条命令，并显示是否已连接）（Figma 11:710、11:767） | P0 |
| F-UI-13 | 设置窗口（⌘,）：通用、隐私、连接、关于四页，内容见 Figma 12:852、12:927、12:1004 | P1 |

### 5.2 Apple Music 授权与订阅（F-AUTH）

| ID | 需求 | 优先级 |
|---|---|---|
| F-AUTH-01 | 首次运行引导"设置 Apple Music"，调用系统授权；用途说明中英双语 | P0 |
| F-AUTH-02 | 用户之前拒绝过授权时，提供"打开系统设置"按钮，指向 隐私与安全性 → 媒体与 Apple Music | P0 |
| F-AUTH-03 | 检查订阅状态：没有订阅时面板提示"可以搜索，不能播放"，播放类工具返回 NO_SUBSCRIPTION | P0 |
| F-AUTH-04 | 没有订阅时提供订阅入口（如果 macOS 上可用） | P2 |

### 5.3 连接你的 AI（F-CONN）

| ID | 需求 | 优先级 |
|---|---|---|
| F-CONN-01 | "复制设置提示词"：生成一段提示词（模板见附录 A）。粘贴给 AI 后，AI 自己把本服务加到它的用户级配置里并验证 | P0 |
| F-CONN-02 | "手动设置"：选客户端 → 复制对应命令（附录 B）。首批只有 Codex CLI 和 Antigravity CLI（D-3），各一条 `mcp add` 命令；其他客户端不在 v1 范围 | P0 |
| F-CONN-02b | ~~通用"HTTP 方式"~~ 已取消（D-6） | — |
| F-CONN-03 | 用户不需要任何令牌或环境变量；桥和常驻实例之间的鉴权由 App 内部完成（F-SEC-02） | P0 |
| F-CONN-04 | ~~HTTP 方式：显示本机地址和令牌~~ 已取消（D-6）：界面上不出现令牌和端口 | — |
| F-CONN-05 | 记录上次的可执行文件路径；路径变了（移动或更新）时，图标进入"需要处理"状态，面板提示重新粘贴设置提示词 | P0 |
| F-CONN-06 | App 包名和可执行文件名不含空格，例如 `/Applications/AgentDJ.app/Contents/MacOS/AgentDJ` | P0 |
| F-CONN-07 | ~~重置访问令牌~~ 已取消（D-6）：令牌只在 App 内部使用，不需要你管理 | — |

### 5.4 MCP 工具目录（F-TOOL）

工具按"名词_动词"分组命名，便于 AI 理解。工具描述用英文，写给模型看（示例见 5.4.3）。

**权限层**：T0 = 授权 Apple Music 后就能用；T1 = 需要打开"共享资料库和收听记录"；T2 = 需要打开"允许修改资料库"。

#### 5.4.1 23 个对标能力

| # | 工具 | 作用 | 关键参数 | 层 | 优先级 | 候选实现（M0 验证） | 对标 |
|---|---|---|---|---|---|---|---|
| 1 | `catalog_search` | 搜索歌曲、专辑、艺人、歌单、电台；一次可传多个查询 | `queries[]`（1–10）、`types[]`、`limit_per_type`（默认 5，最大 25） | T0 | P0 | MusicCatalogSearchRequest | search_catalog |
| 2 | `artist_details` | 艺人的热门歌曲、最新发行、相似艺人、专辑、电台 | `artist_id` 或 `artist_name`、`include[]` | T0 | P0 | 加载 Artist 的关系属性 | artist_info |
| 3 | `album_tracks` | 专辑曲目 | `album_id` | T0 | P0 | 加载 Album 曲目 | album_songs |
| 4 | `top_charts` | 用户所在地区的排行榜 | `kinds[]`、`genre?`、`limit` | T0 | P1 | MusicCatalogChartsRequest | charts |
| 5 | `playlist_tracks` | 歌单曲目（Apple Music 编辑歌单属 T0；用户自己的资料库歌单需 T1） | `playlist_id`、`limit` | T0/T1 | P0 | 加载 Playlist 曲目 | playlist_songs |
| 6 | `queue_play` | 播放一组歌：立即播放 / 插到下一首 / 加到队尾 | `song_ids[]`、`position`（now / next / end）、`set_title?` | T0 | P0 | ApplicationMusicPlayer 队列 | play_songs |
| 7 | `collection_play` | 播放专辑、歌单或电台 | `id`、`kind`、`shuffle?` | T0 | P0 | ApplicationMusicPlayer 队列 | play_collection |
| 8 | `player_status` | 当前歌曲、进度、播放状态、随机 / 循环、定时器、本组名称 | 无 | T0 | P0 | 播放器状态 + 当前条目 | now_playing |
| 9 | `queue_get` | 已播、正在播、待播，以及总时长 | `include_history?`、`limit` | T0 | P0 | App 自有的 SetSession 模型 | get_queue |
| 10 | `queue_edit` | 跳到某首、移除、移动、清空 | `action`、`entry_ids[]`、`to_index?` | T0 | P1 | 队列是否可直接修改待验证；不行就重建队列并保留播放进度 | edit_queue |
| 11 | `player_control` | 播放、暂停、下一首、上一首、停止 | `action` | T0 | P0 | 播放器控制方法 | playback |
| 12 | `player_seek` | 跳到指定秒数 | `seconds` | T0 | P1 | 播放进度属性 | seek |
| 13 | `sleep_timer` | N 分钟后暂停；或取消 | `minutes` 或 `cancel` | T0 | P1 | App 内定时器 | sleep_timer |
| 14 | `player_modes` | 随机、循环 | `shuffle?`、`repeat?`（off / one / all） | T0 | P1 | 播放器状态 | set_modes |
| 15 | `set_title` | 给当前这组歌起名，显示在面板 | `title`（≤ 40 字） | T0 | P1 | App 内 | set_note |
| 16 | `history_recent` | 最近播放 | `limit` | T1 | P1 | 最近播放请求或 Apple Music API | listening_history |
| 17 | `history_top` | 最常播放的歌曲和艺人；某个艺人是否在资料库里 | `limit`、`artist_name?` | T1 | P2 | 常听记录 / 资料库按播放次数排序 | listening_stats |
| 18 | `library_search` | 搜索资料库 | `text`、`types[]`、`limit` | T1 | P1 | MusicLibraryRequest | search_library |
| 19 | `library_playlists` | 用户歌单列表 | `limit` | T1 | P1 | MusicLibraryRequest（歌单） | library_playlists |
| 20 | `playlist_create` | 把一组歌存成新歌单 | `name`、`description?`、`song_ids[]` | T2 | P1 | MusicLibrary 创建歌单 | create_playlist |
| 21 | `playlist_append` | 追加歌曲到歌单末尾 | `playlist_id`、`song_ids[]` | T2 | P1 | MusicLibrary 追加到歌单 | add_to_playlist |
| 22 | `library_add` | 加入资料库 | `item_ids[]` | T2 | P2 | MusicLibrary 加入资料库 | add_to_library |
| 23 | `song_rate` | 喜欢 / 不喜欢 | `song_id`、`rating`（love / dislike） | T2 | P2 | Apple Music API 评分接口（待验证） | rate |

#### 5.4.2 差异化能力

> **D-5 暂缓（2026-11-30）**：下表除"中文优先"外，都等 D-5 定了再做（M5 开始前定），M0–M4 用不到。"中文优先"不受影响：界面本来就是中文，曲库默认就是你所在的地区。

| 能力 | 说明 | 优先级 |
|---|---|---|
| 中文优先 | 中文界面和提示词；中文歌名、艺人优先匹配用户所在地区的曲库 | P0 |
| `focus_session` 工具 | 一次调用完成：按时长和情绪排好一组足够长的歌、命名、开始播放、设定时停止。例："专注 50 分钟，器乐为主" | 待 D-5 |
| MCP Prompts | 内置 3 个提示模板：`dj_focus`（专注）、`dj_wind_down`（放松收尾）、`dj_discover`（发现新歌）。支持 prompts 的客户端可显示为快捷命令 | 待 D-5 |
| 修改来源可见 | 面板显示哪个 AI 客户端改了队列（F-UI-06） | 待 D-5 |
| 正在播放资源 | MCP Resource `agentdj://now-playing`，支持订阅变化通知 | 待 D-5 |
| 历史歌单 | 本机保存过去的歌单记录（只存本机，可一键清除），可以说"再放一次上周五那组" | 待 D-5 |

#### 5.4.3 工具设计规范（所有工具都要遵守）

- **所有工具始终出现在 `tools/list` 中**，权限在调用时检查。这样 AI 知道能力存在，会请用户开启权限，而不是以为做不到。
- **描述写给模型看**：英文，说明什么时候用、有什么限制、返回什么、下一步可以接哪个工具。示例：
  `catalog_search` — "Search the Apple Music catalog in the user's region. Pass several queries at once (for example a list of artists or song titles) to save calls. Returns ids for queue_play and collection_play. Works without a subscription."
- **结果精简**：默认每类 5 条；每条只包含 `id`、`kind`、`title`、`artist`、`album`、`duration_s`、`url`（Apple Music 链接）、`playable`、`explicit`。SDK 支持的话，同时返回结构化结果。
- **工具注解**：每个工具都显式声明 MCP 工具注解。只读的（搜索、查状态、读资料库）设 `readOnlyHint: true`；会改变播放或资料库的设 `readOnlyHint: false`、`destructiveHint: false`（本产品没有删除类工具）。Codex、Antigravity 会据此决定调用前要不要先问你；实际表现在 M0 的 Q12 记录。
- **AI 给的 ID 属于其他地区时**：尝试映射到用户所在地区的同等内容（候选：请求选项 findEquivalents，M0 验证）。
- **统一错误码**（`isError: true`，再加一句告诉 AI 下一步怎么做）：

| 错误码 | 含义 | 给 AI 的提示要点 |
|---|---|---|
| NOT_AUTHORIZED | 还没授权 Apple Music | 请用户在面板里完成"设置 Apple Music" |
| NO_SUBSCRIPTION | 没有订阅，不能播放 | 仍可搜索；告诉用户需要订阅 |
| SHARING_OFF | 没开"共享资料库和收听记录" | 可以请用户开启，或不用资料库继续 |
| CHANGES_OFF | 没开"允许修改资料库" | 可以请用户开启，或只播放不保存 |
| CONSENT_PENDING | 等用户在弹窗里选择，已超时 | 告诉用户去看弹窗 |
| NOT_FOUND / NOT_IN_REGION | 找不到，或当前地区不能播放 | 换个搜索词或曲目 |
| APP_UNAVAILABLE | 主 App 启动不了或被退出 | 再调用一次会自动重启；还不行就请用户打开 App |
| UPSTREAM_ERROR | Apple Music 服务或网络出错 | 稍后重试 |

### 5.5 权限分级与同意窗口（F-PERM）

| ID | 需求 | 优先级 |
|---|---|---|
| F-PERM-01 | 两个独立开关："共享资料库和收听记录"（T1）、"允许修改资料库"（T2）。默认都关，随时可改，立即生效 | P0 |
| F-PERM-02 | AI 调用 T1 / T2 工具而开关关着时，弹出小窗口：哪个 AI 客户端在请求（取自 MCP 握手时上报的名称，显示为 Codex 或 Antigravity；实际上报值见 Q12）、要做什么、数据去向；按钮"开启" / "以后再说" | P0 |
| F-PERM-03 | 弹窗期间，这次工具调用最多等 60 秒；选"开启"就继续执行并返回结果；超时返回 CONSENT_PENDING | P0 |
| F-PERM-04 | 选"以后再说"后 30 秒内 AI 重试，直接返回 SHARING_OFF / CHANGES_OFF，不再弹窗；30 秒之后的新请求可以再弹 | P0 |
| F-PERM-05 | 同意窗口必须写明：开启后读取的信息会发送给该 AI 应用的服务提供方 | P0 |
| F-PERM-06 | 代码里不存在任何删除、重命名类工具；评审控制台检查每个新增工具都声明了权限层 | P0 |
| F-PERM-07 | 设置 › 隐私里显示"最近的请求"：时间、客户端、AI 想做什么、结果。只存在本机，最多 50 条，可以清除；不记录资料库内容 | P2 |

同意窗口文案（初稿）：

> **Antigravity 想读取你的音乐资料库**
> 开启后，已连接的 AI 应用可以读取你的歌曲、歌单和最近播放，用来挑你更可能喜欢的音乐。这些信息会发送给该 AI 应用的服务提供方。你可以随时在面板里关闭。
> 〔以后再说〕　〔开启〕

### 5.6 播放与队列（F-PLAY）

| ID | 需求 | 优先级 |
|---|---|---|
| F-PLAY-01 | 用 MusicKit 的 ApplicationMusicPlayer 播放，不改变"音乐" App 自身的状态 | P0 |
| F-PLAY-02 | AI 客户端退出后继续播放；只有退出本 App 才停止 | P0 |
| F-PLAY-03 | 多个 AI 客户端共用同一个播放器和队列；后到的指令生效 | P0 |
| F-PLAY-04 | 声音走 Mac 当前的输出设备（包括 AirPlay、HomePod），App 不另做路由 | P0 |
| F-PLAY-05 | 定时停止：到点暂停，面板显示倒计时；新指令可以取消或覆盖 | P1 |
| F-PLAY-06 | 一组歌（Set）= 名称 + 条目 + 来源客户端 + 开始时间，由 App 自己的模型维护 | P0 |
| F-PLAY-07 | 拖动排序、插入、移除之后，条目的歌名、艺人、封面不丢 | P1 |
| F-PLAY-08 | 长时间播放稳定：面板关着的情况下连续播放 3 小时不中断（网络正常时） | P0 |

### 5.7 设置与维护（F-SET）

| ID | 需求 | 优先级 |
|---|---|---|
| F-SET-01 | 页脚：设置…、退出 | P0 |
| F-SET-01b | 直接分发版提供"检查更新…"（自用版不需要） | — |
| F-SET-02 | 本地日志：不记录令牌、不记录资料库内容；可以"导出诊断信息"给自己排查 | P2 |
| F-SET-03 | 不需要账号；不做任何统计和追踪 | P0 |
| F-SET-04 | 开机时自动启动（默认开） | P1 |
| F-SET-05 | 语言：跟随系统 / 简体中文 / English | P2 |
| F-SET-06 | 定时停止的默认时长 | P2 |
| F-SET-07 | 播放时菜单栏图标显示动画，可以关闭 | P2 |

---

## 6. 技术方案约束（给 agent 的边界，不规定实现细节）

### 6.1 架构

```
AI 客户端（Codex CLI / Antigravity CLI）
   │
   │  启动子进程  AgentDJ --stdio      ← 短生命周期的"桥"，唯一的接入方式（D-6）
   ▼
stdio 桥 ── 内部通道（只在本机、需鉴权，附上客户端名称）
   │
   ▼
AgentDJ 菜单栏常驻实例（唯一拥有播放器的进程）
   ├─ 内部通道：只接受本 App 的桥（F-SEC-02），不对 AI 客户端、浏览器和局域网开放
   ├─ 工具注册表 + 权限闸门（T0 / T1 / T2）+ 同意窗口
   ├─ MusicService（MusicKit：曲库、资料库）
   ├─ ApplicationMusicPlayer + SetSession 队列模型
   └─ 面板界面（正在播放、接下来、连接你的 AI）
```

### 6.2 进程模型（F-ARCH）

| ID | 需求 | 优先级 |
|---|---|---|
| F-ARCH-01 | 同一个可执行文件两种模式：默认启动 = 菜单栏常驻实例；带 `--stdio` = 短生命周期的 stdio 桥 | P0 |
| F-ARCH-02 | 常驻实例负责一切：MusicKit、播放器、队列模型、工具执行、权限闸门、内部通道 | P0 |
| F-ARCH-03 | stdio 桥自己回答 `initialize` 和 `tools/list`（工具清单在构建时生成，和常驻实例同源），**不拉起常驻实例**。收到第一个 `tools/call`（或 prompts、resources 请求）时，才确认常驻实例在运行，再用客户端原来的名称向它建立会话 | P0 |
| F-ARCH-04 | 常驻实例没在运行时，stdio 桥启动它（不抢焦点），最多等 8 秒就绪后转发；失败返回 APP_UNAVAILABLE | P0 |
| F-ARCH-05 | stdio 桥把 JSON-RPC 消息透明转发给常驻实例的内部通道，自动完成鉴权，并传递客户端名称（用于同意窗口和"修改来源"） | P0 |
| F-ARCH-06 | stdio 输入结束（客户端退出）时，桥进程退出；常驻实例继续播放 | P0 |
| F-ARCH-07 | 常驻实例把内部通道地址（端口或套接字路径）、版本、可执行文件路径写进自己容器里的状态文件，供桥读取 | P0 |

**为什么这样设计**：对标产品的 Mac App Store 版本也是用 `--stdio` 命令方式接入的，说明这个模式在沙盒内可以成立（我们仍需在 M0 自测）。另有开源项目指出，ApplicationMusicPlayer 需要在完整的 App 包环境里运行，单独的命令行程序会被拒绝。这也是播放必须放在常驻实例、而不是桥进程里的原因。

### 6.3 传输与安全（F-SEC）

D-6 之后只有一种接入方式：AI 客户端启动 `AgentDJ --stdio`。下面的"内部通道"指桥和常驻实例之间的连接，只给 App 自己用。

| ID | 需求 | 优先级 |
|---|---|---|
| F-SEC-01 | 不提供任何给 AI 客户端直接连接的网络入口（没有 HTTP 方式）；局域网里看不到 AgentDJ | P0 |
| F-SEC-02 | 内部通道必须鉴权，只接受本 App 自己的桥进程。M0 二选一并写 ADR（Q8）：① 本机端口：只绑定 127.0.0.1，每个请求带 256 位随机令牌（存在钥匙串里，用常量时间比较），并校验 `Origin`、拒绝浏览器发起的请求（防 DNS 重绑定）；② Unix 域套接字：放在 App 自己的容器里，只有当前用户能读写 | P0 |
| F-SEC-03 | 你在任何界面上都看不到、也不需要管理令牌或端口 | P0 |
| F-SEC-04 | 令牌和其他密钥不进日志、不进崩溃报告、不进 git | P0 |
| F-SEC-05 | 除 Apple Music 外，不向任何服务发起网络请求 | P0 |

### 6.4 MusicKit 能力映射，以及 M0 必须回答的问题

已经从 Apple 文档确认：ApplicationMusicPlayer、MusicLibraryRequest、MusicLibrary（创建歌单、追加到歌单、加入资料库）都支持 macOS 14.0+。这就是最低系统版本定为 macOS 14 的原因。

M0 必须回答以下问题，写进 SPIKE.md。每项给出"通过 / 不通过 + 证据 + 对本 PRD 的影响"：

| # | 问题 |
|---|---|
| Q1 | 沙盒菜单栏 App 在 macOS 14+ 上：完成授权，用你的账号（中国区）播放一首曲库歌曲 |
| Q2 | 同一个可执行文件以 `--stdio` 启动（沙盒下），依次从终端、Codex CLI、Antigravity CLI（后两者用项目级配置）拉起：能不能读到内部通道的地址和凭据（钥匙串、容器里的状态文件）；能不能拉起常驻实例；stdin / stdout 是否正常；能否完成 initialize → tools/list → tools/call |
| Q3 | 是否自动出现在系统"正在播放"；媒体键是否可用。如果不行，就补接系统的正在播放信息和远程控制命令 |
| Q4 | 队列：插到下一首、追加到队尾、移除、移动是否都支持；已播条目是否保留 |
| Q5 | 排行榜请求在 macOS、中国区是否返回数据 |
| Q6 | 最近播放、常听、资料库按播放次数排序，分别能不能拿到 |
| Q7 | 创建歌单、追加、加入资料库、评分（通过 Apple Music API）能不能成功 |
| Q8 | 官方 Swift MCP SDK 的 stdio 服务端可用；内部通道选 F-SEC-02 的 ① 还是 ②，在沙盒下能否工作，写一份 ADR 说明理由 |
| Q9 | 电台能不能播放 |
| Q10 | 面板关闭、屏幕锁定时连续播放 2 小时，会不会被系统节能（App Nap）影响 |
| Q11 | 打开系统声音设置的链接在 macOS 14、15 和当前版本上是否都有效 |
| Q12 | Codex CLI 和 Antigravity CLI 握手时上报的客户端名称（clientInfo）各是什么；调用一个只读工具和一个非只读工具时，两个客户端会不会先弹确认（和工具注解的关系，见 5.4.3） |

### 6.5 工程配置

- 最低系统 macOS 14.0；语言 Swift；界面 SwiftUI（必要时用 AppKit）。
- Info.plist：`LSUIElement = YES`；`NSAppleMusicUsageDescription`（中英文用途说明）；可执行文件名不含空格。
- 沙盒权限：App Sandbox、网络客户端；只有内部通道选了本机端口（F-SEC-02 ①）时才加网络服务端。
- Apple Developer 后台：给 Bundle ID 开启 MusicKit App Service（用于自动生成开发者令牌）。
- 依赖：官方 Swift MCP SDK（modelcontextprotocol/swift-sdk，0.12 及以上，要求 Swift 6.1+ / Xcode 16.3+）。其他依赖需评审控制台批准，并记录许可证。
- 项目生成：建议用 XcodeGen 这类工具从配置文件生成 Xcode 工程，避免 agent 手改 `.pbxproj`；构建和测试都通过 `xcodebuild` 命令行完成。
- 构建产物和依赖缓存都放在项目文件夹里，例如 `xcodebuild … -derivedDataPath build/DerivedData -clonedSourcePackagesDirPath build/SourcePackages`；不要用 Xcode 默认的 `~/Library/Developer/Xcode/DerivedData`（9.3）。

### 6.6 可测试性（agent 听不到声音、点不了菜单栏，所以必须这样设计）

- 把音乐能力抽象成 `MusicService` 接口：一个真实实现（MusicKit），一个假实现（固定数据，只存在于 Debug 构建，用启动参数 `--fake-music` 打开）。
- 端到端测试：用 SDK 自带的客户端以 stdio 方式启动 `AgentDJ --stdio --fake-music`，逐个调用全部工具，对结果做快照比对。评审控制台靠它验证，不需要真的播放。
- 单元测试必须覆盖：工具参数校验、权限闸门、同意窗口去重（F-PERM-04）、队列模型、桥的转发和"不提前拉起"（F-ARCH-03）、内部通道鉴权（F-SEC-02）。
- 真实播放和界面由你验收（见第 9 节）。

### 6.7 建议的代码模块（参考）

```
App/         菜单栏、面板、同意窗口、首次引导
MCPCore/     工具注册表、参数 schema、权限闸门、错误码（纯 Swift，可单测）
Music/       MusicService 接口、MusicKit 实现、假实现、SetSession 队列模型
Transport/   stdio 桥、内部通道（鉴权）
Connect/     设置提示词生成、客户端配置片段、路径变化检测
Docs/        PRD.md、SPIKE.md、ADR/
Tests/       单元测试、端到端快照测试
```

---

## 7. 非功能需求

| 类别 | 要求 |
|---|---|
| 性能 | 控制类工具（播放、暂停、状态）p95 ≤ 300 ms（不含网络）；搜索 p90 ≤ 2 s；AI 首次调用到常驻实例就绪 p90 ≤ 3 s |
| 资源 | 空闲内存 ≤ 80 MB；空闲 CPU 接近 0%；安装包 ≤ 15 MB |
| 稳定性 | 连续播放 3 小时不中断；桥进程崩溃不影响播放 |
| 隐私 | 无账号、无统计；资料库数据不写入磁盘（历史歌单功能除外，且只存本机、可清除） |
| 本地化 | 简体中文、英文；工具描述统一用英文 |
| 无障碍 | 所有按钮有 VoiceOver 标签；面板可以用键盘操作（P1） |

---

## 8. 界面规格（以 Figma 原型为准）

界面已经在 Figma 里画好：21 个画框、5 条可点击流程，关键区域都写了注释。**布局、文案、状态以 Figma 为准；控件外观和字体以 macOS 系统为准**（见 8.6）。

### 8.1 Figma 文件和读取方式

- **文件**：AgentDJ · macOS 原型 — https://www.figma.com/design/x0Yb9MzhkJpBGdHupLvHDe （`fileKey = x0Yb9MzhkJpBGdHupLvHDe`）
- **页面**：「原型 Prototype」放全部界面和点击跳转；「组件 Components」放颜色、字体、图标和可复用组件。
- **演示**：在 Figma 里点右上角 ▶，可以选 5 条流程：① 日常使用 ② 首次启动 ③ AI 请求读取资料库 ④ AI 请求修改资料库 ⑤ 设置。
- **注释**：切到开发模式（Dev Mode）能看到每个画框和区域上的注释：对应的需求编号、行为说明、SwiftUI 建议。
- **给 agent 连 Figma**（只读，见 9.3）：两个控制台都是 Codex CLI，用的是你本机同一份 Codex 配置，连一次就行。在终端运行 `codex mcp add figma --url https://mcp.figma.com/mcp`，按提示登录 Figma 并允许访问；之后在 Codex 里输入 `/mcp`，能看到 figma 就说明连好了。M0 用不到 Figma。
- **读取方法**：
  - 读一个画框：调用 `get_design_context`，传 `fileKey` 和 8.2 里的 `nodeId`，并加上 `clientLanguages: "swift"`、`clientFrameworks: "swiftui"`；要看样子时用 `get_screenshot`。
  - 返回的 React/Tailwind 代码只是结构参考，**不要**照着写绝对定位；以截图、注释和本节规则为准。
  - Figma 对 MCP 读取有每日次数上限：每个画框读一次，把要点整理成 `Docs/design/<画框名>.md` 存进仓库，之后复用。两个控制台共用你的读取额度：评审控制台先看 `Docs/design/`，需要对照时只用 `get_screenshot`。
  - 单个画框的链接格式：`https://www.figma.com/design/x0Yb9MzhkJpBGdHupLvHDe?node-id=8-4`（`node-id` 里用横线代替冒号）。

### 8.2 画框清单

**菜单栏面板**（宽 360pt，高度随内容）

| 画框 | nodeId | 状态胶囊 / 菜单栏图标 | 对应需求 | 要点 |
|---|---|---|---|---|
| 开始 · 菜单栏（点图标打开面板） | 13:888 | — / 播放中 | F-UI-01/02 | 入口示意，不用实现桌面 |
| 面板 · S0 未授权 Apple Music | 9:383 | 需要设置 / 需要处理 | F-AUTH-01 | 只有设置卡片和页脚 |
| 面板 · S1 授权被拒 | 9:470 | 需要设置 / 需要处理 | F-AUTH-02 | 打开系统设置 + 重新检查 |
| 面板 · S2 没有订阅 | 9:652 | 仅可搜索 / 空闲 | F-AUTH-03 | 顶部橙色提示条 |
| 面板 · S3 已就绪（还没连接 AI） | 9:557 | 已就绪 / 空闲 | F-CONN-01 | 连接区浅蓝高亮 + 三步引导 |
| 面板 · S4 播放中 | 8:4 | 播放中 / 播放中 | F-UI-03/04/05/06 | **主界面**，其他状态都由它变化而来；紫色来源胶囊属于 F-UI-06（待 D-5） |
| 面板 · S4 播放中（已开启共享） | 9:735 | 播放中 / 播放中 | F-PERM-03 | 同意后 T1 开关为开 |
| 面板 · S5 需要重新连接 | 9:826 | 需要处理 / 需要处理 | F-CONN-05 | 顶部提示条带"复制设置提示词" |
| 面板 · S7 受限网络提示 | 9:904 | 播放中 / 播放中 | F-UI-09（P2） | 页脚上方蓝色提示条 |
| 面板 · 右键菜单（接下来） | 9:980 | 播放中 / 播放中 | F-UI-05 | 队列行的右键菜单 |

**弹窗**

| 画框 | nodeId | 对应需求 | 要点 |
|---|---|---|---|
| 弹窗 · S6 同意窗口（读取资料库） | 10:777 | F-PERM-02～05 | 宽 460；浮在最前；60 秒倒计时 |
| 弹窗 · S6 同意窗口（修改资料库） | 10:813 | F-PERM-02/06 | "不能删除"一行是固定文案 |
| 系统授权弹窗（示意） | 10:852 | F-AUTH-01 | macOS 自己画，**不用实现**；只需要提供用途说明文字 |
| 弹窗 · App 已在运行（图标在哪） | 10:902 | F-UI-08 | 宽 440 |

**窗口**

| 画框 | nodeId | 对应需求 | 要点 |
|---|---|---|---|
| 窗口 · 连接你的 AI（快速设置） | 11:710 | F-CONN-01、F-UI-12 | 宽 640；三步说明 + 提示词预览 |
| 窗口 · 连接你的 AI（手动设置） | 11:767 | F-CONN-02/03、F-UI-12 | 左边只有 Codex CLI、Antigravity CLI；右边是对应的 `mcp add` 命令（原型只画了选中 Codex 的样子） |
| 窗口 · 首次启动 | 11:817 | F-UI-11 | 宽 520；只画了第 1 步 |
| 窗口 · 设置（通用） | 12:852 | F-SET-04～07 | 宽 600；工具栏标签页 |
| 窗口 · 设置（隐私） | 12:927 | F-PERM-01/07 | 和面板里的开关是同一份设置 |
| 窗口 · 设置（连接） | 12:1004 | F-CONN-03、F-UI-07 | 只有本机命令方式；没有令牌、端口和重置 |

另有「说明 · 先看这里」（13:825），列出了本节的主要约定。

### 8.3 设计规范

**字体**：Figma 里的文字样式和 macOS 字号一一对应。实机一律用系统字体（`Font.body` 这类），**不要**把 Noto Sans SC 打包进 App，它只是 Figma 里代替苹方的字体。时间和时长用 `.monospacedDigit()`。

| Figma 文字样式 | SwiftUI |
|---|---|
| macOS/Title 1/Emphasized | `.title.bold()` |
| macOS/Title 3/Emphasized | `.title3.weight(.semibold)` |
| macOS/Headline/Emphasized | `.headline` |
| macOS/Body/Regular · Emphasized | `.body` · `.body.weight(.semibold)` |
| macOS/Callout/Regular | `.callout` |
| macOS/Subheadline/Regular · Emphasized | `.subheadline` · `.subheadline.weight(.semibold)` |
| macOS/Caption 1/Regular · Emphasized | `.caption` · `.caption.weight(.semibold)` |
| macOS/Mono/Regular | `.system(.callout, design: .monospaced)` |

**颜色**：所有颜色都绑定了变量。系统色来自文件里启用的 Apple 官方「macOS 27」组件库，实机用 SwiftUI 语义色，深色模式自动适配；品牌色是本地变量（集合 AgentDJ Brand，含浅色和深色两个值）。

| Figma 变量 | 用在哪里 | SwiftUI |
|---|---|---|
| Labels/Primary · Secondary · Tertiary | 主文字、次要文字、时间等弱文字 | `.primary` · `.secondary` · `.tertiary`（`foregroundStyle`） |
| Labels/Quaternary | 分隔线 | `Divider()` |
| Window Background | 面板、窗口背景 | 系统提供（MenuBarExtra / Window），不要自己画 |
| Fills - Opaque/Tertiary（约 5% 黑） | 卡片、代码块、选中行 | `Color.primary.opacity(0.05)` |
| Accents/Blue | 主按钮、开关、链接、选中项 | `.accentColor`（跟随系统强调色） |
| Accents/Green · Orange · Red | 已就绪 / 需要处理 / 破坏性操作 | `.green` · `.orange` · `.red` |
| Brand/Violet | "哪个 AI 做的"小胶囊、✦ 图标 | `Color("BrandViolet")`：浅色 #6E56CF，深色 #9D8CF2 |
| Tint/Violet · Green · Orange · Blue | 胶囊和提示条的浅色底 | 对应颜色 `.opacity(0.12～0.14)`，深色模式 0.22 |
| Brand/Coral | 只用于 App 图标渐变 | 资源文件 |

**尺寸**：面板宽 360pt，左右内边距 14；卡片圆角 10～12；大封面 56pt（圆角 8），列表封面 32pt（圆角 4）；状态胶囊圆角 10，"哪个 AI"胶囊圆角 5。窗口宽度：连接 640、设置 600、首次启动 520、同意窗口 460、App 已在运行 440。

**图标**
- 图层名 `sf/xxx` 是 SF Symbol 名称，直接写 `Image(systemName: "xxx")`。用到的有：play.fill、pause.fill、backward.fill、forward.fill、shuffle、repeat、speaker.wave.2.fill、timer、sparkles、waveform、music.note.list、exclamationmark.triangle.fill、info.circle.fill、checkmark、xmark、doc.on.doc、folder、key、terminal、gearshape、hand.raised、link、info.circle、text.bubble、lock.shield、minus.circle、arrow.up.forward.app、text.line.first.and.arrowtriangle.forward。
- App 图标和菜单栏图标是原创矢量图（组件页的 App Icon、Menu Bar Icon），导出后放进 Assets。菜单栏图标做成 18pt 模板图（Template Image），三种状态：空闲 / 播放中 / 需要处理（带橙点）。Apple 不允许把 SF Symbols 用作 App 图标或标志，所以这两个不要换成 SF Symbol。
- 封面是原创渐变占位，实机用 MusicKit 的 `ArtworkImage`。

**系统控件**：按钮、开关、弹出菜单、菜单项、系统弹窗、窗口的红黄绿按钮都来自 Apple 官方组件库，一律用 SwiftUI 原生控件，不要手绘：

| Figma | SwiftUI |
|---|---|
| Buttons · Bordered - Prominent | `Button(...).buttonStyle(.borderedProminent)` |
| Buttons · Bordered / Borderless | `.bordered` / `.borderless` |
| Buttons · Bordered - Destructive | `Button(role: .destructive)` + `.bordered` |
| Toggles - Switches | `Toggle(...).toggleStyle(.switch)` |
| Pop-Up Button | `Picker(...).pickerStyle(.menu)` |
| Menu Items（右键菜单） | `.contextMenu { ... }` |
| Alert | `.alert(...)` 或 `NSAlert` |
| 设置窗口的工具栏标签页 | `Settings { TabView { ... } }` |
| 连接窗口顶部的两段切换 | `Picker(...).pickerStyle(.segmented)` |

**本地组件 → 建议的 SwiftUI 视图**（组件页）

| 组件 | nodeId | 建议视图 |
|---|---|---|
| Status Pill（5 个状态） | 6:682 | `StatusPill(state:)` |
| Client Chip | 6:683 | `ClientChip(name:)` |
| Section Header | 6:686 | `SectionHeader(title:detail:trailing:)` |
| Queue Row | 6:691 | `QueueRow(entry:)` |
| Permission Row | 6:701 | `PermissionToggleRow(...)` |
| Panel Header / Panel Footer | 6:710 / 6:722 | `PanelHeader` / `PanelFooter` |
| Banner（Warning / Info） | 6:742 | `BannerView(tone:title:message:action:)` |
| Code Block | 6:750 | `CopyableCodeView(text:)` |
| Title Bar | 6:743 | 系统标题栏，不用实现 |
| Artwork / App Icon / Menu Bar Icon | 5:55 / 5:19 / 5:42 | 封面占位 / 资源文件 |

### 8.4 交互

原型里可以点的控件，图层名都以 `hot/` 开头。下表也写了原型表达不了的行为（原型里有时用"跳到另一个画框"来演示）：

| 位置 | 控件（图层名） | 实际行为 |
|---|---|---|
| 菜单栏 | 图标（hot/menubar-icon） | 打开或关闭面板 |
| 面板 | 复制设置提示词（hot/copy-prompt） | 把附录 A 的提示词（含当前路径）写进剪贴板，按钮变"已复制"1.5 秒；原型里跳到"快速设置"窗口只是演示 |
| 面板 | 手动设置…（hot/open-connect-manual） | 打开"连接你的 AI"窗口的手动设置页 |
| 面板 | 设置…（hot/open-settings） | 打开设置窗口（⌘,） |
| 面板 | 退出 AgentDJ（hot/quit） | 退出 App，停止播放 |
| 面板 | 队列行右键（hot/queue-row-context） | 右键菜单：下一首播放、从队列移除、在"音乐"中打开、复制歌曲信息 |
| 面板 | 定时胶囊（hot/sleep-timer） | 菜单：15 / 30 / 60 分钟、本首结束后、关闭 |
| 面板 | 扬声器（hot/sound-settings） | 打开系统"声音"设置 |
| 面板 | 进度条 | 拖动跳转 |
| 面板 | 随机 / 循环（hot/shuffle、hot/repeat） | 切换；循环分 关 / 全部 / 单曲 三种 |
| S0 | 设置 Apple Music（hot/setup-music） | 请求 Apple Music 授权 |
| S1 | 打开系统设置 / 重新检查 | 跳到 隐私与安全性 › 媒体与 Apple Music / 重新读取授权状态 |
| S5 | 提示条里的"复制设置提示词"（hot/reconnect） | 同面板里的复制设置提示词 |
| 同意窗口 | 开启共享 / 允许修改（hot/consent-allow） | 打开对应开关，继续执行 AI 的这次调用 |
| 同意窗口 | 以后再说（hot/consent-later） | 拒绝；30 秒内同类请求不再弹窗；60 秒没操作等同于以后再说 |
| 连接窗口 | 快速设置 / 手动设置 | 切换两页 |
| 连接窗口 | 复制图标（hot/copy） | 复制命令或配置片段 |
| 连接窗口 | 左侧客户端（hot/client-antigravity） | 右侧换成 Antigravity 的命令（附录 B）；原型没画这个状态 |
| 所有窗口 | 红色关闭按钮 | 关闭窗口，App 继续在菜单栏运行 |

### 8.5 文案

- 所有界面文字都在 Figma 里，是简体中文初稿。agent 把它们提取到 `Localizable.xcstrings`：开发语言用简体中文，同时补英文。
- 同意窗口里"数据会发送给 AI 服务提供方"和"不能删除或重命名"两句属于产品规则，改动前要你确认。

### 8.6 Figma 和实机的差异（以实机为准）

- 字体：Figma 用 Noto Sans SC 代替苹方，实机用系统字体。
- 面板外框（圆角、阴影、毛玻璃）由系统的 MenuBarExtra 窗口提供，不要自己画。
- 控件外观会随 macOS 版本变化（macOS 26 起是 Liquid Glass 风格），用原生控件即可，不追求和 Figma 像素一致。
- 深色模式：Figma 只画了浅色；颜色都绑定了变量，实机用语义色会自动适配。M5 要检查一遍深色模式截图。
- 首次启动只画了第 1 步；第 2 步复用"快速设置"的内容，第 3 步提示菜单栏图标的位置。
- 紫色来源胶囊（如"Antigravity · 2 分钟前""Codex 插入"）是 F-UI-06，属于 D-5：定之前先不显示，截图对照时忽略。
- 手动设置页只画了选中 Codex 时的右侧内容；选中 Antigravity 时换成附录 B 的 agy 命令。

### 8.7 设计变更流程

- 想改界面：你在 Figma 里改 → 告诉 agent 画框名或 nodeId → agent 重新读取，更新 `Docs/design/` 里的要点，再改代码。
- agent 对 Figma 只读，不写，避免覆盖你的修改（9.3）。
- 名称和图标已定（D-2）：就用 AgentDJ 和组件页里现有的 App Icon、Menu Bar Icon，直接导出。

---

## 9. 里程碑与验收

| 里程碑 | 目标 | 退出标准 | 谁验收 |
|---|---|---|---|
| M0 技术验证 | 回答 6.4 的 Q1–Q12（任务单见 AgentDJ_M0_TaskSheet_Dev.md / _Review.md） | SPIKE.md 完整；Q1、Q2 必须通过，否则回来调整本 PRD 的方案；评审控制台出具评审记录 | 你看报告 + 听到第一首歌 |
| M1 最小闭环 | 桥 + 内部通道 + 4 个工具（catalog_search、queue_play、player_status、player_control） | 在 Codex 里说"放点轻松的爵士"能出声；关掉 Codex 继续播放；打开 Codex 不会拉起 App；Antigravity 同样验证一遍；面板先做 S4（8:4）的最小版：正在播放 + 控制 | 端到端测试 + 你 |
| M2 完整播放 | T0 全部 15 个工具 + 面板的正在播放和接下来 + 定时器 | T0 相关验收场景全部通过；S2、S3、S4、右键菜单的实机截图与 Figma 对应画框一致（紫色来源胶囊除外，待 D-5） | 测试 + 你 |
| M3 权限分级 | T1 / T2 工具 + 开关 + 同意窗口 + 去重 | 5.5 的用例全部通过；没有删除类工具；两种同意窗口、S4 已开启共享、设置 · 隐私与 Figma 一致 | 测试 + 你 |
| M4 连接体验 | 设置提示词、手动设置（Codex、Antigravity）、路径检测 | Codex CLI 和 Antigravity CLI 都连通；移动 App 后提示重连；连接窗口两页、S5、设置 · 连接、首次启动、App 已在运行与 Figma 一致 | 你 |
| M5 打磨 | 中英文、无障碍、错误文案、性能、D-5 选定的差异化功能 | 第 7 节指标达标；P1 场景 ≥ 90%；S7、设置 · 通用完成；浅色、深色模式各截一套图 | 测试 + 你 |
| M6 自用安装 | Release 构建、签名，放进 /Applications（D-1：自用） | 在你的 Mac 上从安装到第一首歌 ≤ 2 分钟；重启后自动出现在菜单栏 | 你 |

### 9.1 每个 PR 的完成定义（给评审控制台）

- `xcodebuild` 构建和测试全部通过；
- 工具清单有变化时，快照和本 PRD 第 5.4 节保持一致；
- 新增工具声明了权限层和工具注解（5.4.3），并且不是删除或重命名类；
- 界面有变化时附实机截图，并写明对应的 Figma 画框（第 8.2 节）；
- 不包含令牌、个人资料库数据或本机绝对路径。

### 9.2 需要你本人完成的事（agent 做不了）

| # | 事项 | 时间 |
|---|---|---|
| H1 | 加入 Apple Developer Program（付费会员，中国区 ¥688/年）。已查证必须：给 App ID 开 MusicKit 服务要用"证书、标识符和描述文件"后台，只有付费会员能用 | M0 之前 |
| H2 | 在开发者后台建 Bundle ID（名称用 AgentDJ），勾选 MusicKit App Service；把 Bundle ID 和 Team ID 告诉开发控制台 | M0 之前 |
| H3 | 在 macOS 14+ 的 Mac 上装最新版 Xcode，用同一个开发者账号登录 | M0 之前 |
| H4 | 确认测试用的 Apple ID 有 Apple Music 订阅 | M0 之前 |
| H5 | ✅ 已完成：名称 AgentDJ，图标用原型里的（D-2，2026-11-30） | — |
| H6 | 每个里程碑的听感和界面验收 | 每个里程碑 |
| H7 | 在 Codex 里连好 Figma MCP，用你的 Figma 账号授权（8.1）；两个控制台共用，连一次即可 | M1 之前（M0 用不到） |
| H8 | 确认 Antigravity CLI（agy）已安装并登录；M0 的 Q2、Q12 要用它实测 | M0 之前 |

### 9.3 建议写进项目 AGENTS.md 的规则

- 只在你指定的项目文件夹内工作，不在其他本地路径创建文件。开工前先问你文件夹路径，得到答复前不创建任何文件；当前目录不是这个文件夹时，请你用 `codex --cd <路径>` 重新启动。
- 构建产物、依赖缓存放在项目文件夹里（6.5）；macOS 自己会创建的东西（App 的沙盒容器、钥匙串条目）列进交付说明，并写明怎么清理。
- 要在项目外安装任何工具（Homebrew 包、Xcode 组件等）之前先问你。
- git 分支、提交、合并按项目里已有的流程规则执行；还没有规则时先问你。
- 不修改你本机 AI 客户端的全局 MCP 配置（`~/.codex/config.toml`、`~/.gemini/config/mcp_config.json`）。联调只用项目级配置：Codex 用 `.codex/config.toml`，Antigravity 用 `.agents/mcp_config.json`；这两个文件含本机路径，写进 `.gitignore`，不提交。
- 永远不新增删除、重命名类工具。
- 令牌、钥匙串内容、个人资料库数据不进日志、不进提交。
- 假实现只能存在于 Debug 构建。
- 每个里程碑结束时更新 SPIKE.md 和 CHANGELOG，并列出需要你验收的项目。
- Figma 只读：只用读取类工具（get_design_context、get_screenshot、get_metadata、get_variable_defs），不得在 Figma 里创建、修改或删除任何内容。
- 实现某个界面前，先读对应画框，把要点存到 `Docs/design/`；同一个画框不重复读取（Figma 对读取有每日次数上限，两个控制台共用额度）。
- 界面用 SwiftUI 原生控件、系统字体和系统语义色；不打包 Noto Sans SC，不手绘系统控件。

---

## 10. 验收场景清单

### 10.1 功能

| # | 操作 | 期望结果 | 优先级 |
|---|---|---|---|
| A1 | "来点适合深夜写代码的歌，先放几首大热门" | 5 秒内开始播放；面板显示本组名称 | P0 |
| A2 | 关闭 AI 客户端 | 音乐继续 | P0 |
| A3 | 打开 AI 客户端、新开会话，但不提音乐 | App 没有被启动 | P0 |
| A4 | 在 Antigravity 里开始播放，再到 Codex 问"现在在放什么" | 返回同一首歌 | P0 |
| A5 | "1 分钟后停" | 1 分钟后暂停；面板有倒计时 | P1 |
| A6 | 没开共享时说"根据我最近常听的推荐" | 弹窗显示客户端名称；选"以后再说"→ AI 收到 SHARING_OFF；AI 立刻重试 → 不再弹窗；30 秒后的新请求 → 再次弹窗 | P0 |
| A7 | 没开修改时说"把这组存成歌单『周五深夜』"，在弹窗里选"开启" | "音乐" App 里出现这个歌单 | P1 |
| A8 | "删掉我的某个歌单" | AI 说明做不到（没有对应工具） | P0 |
| A9 | 在面板里拖动排序 | 歌名、封面不丢；`queue_get` 返回的顺序一致 | P1 |
| A10 | 用没有订阅的账号 | 能搜索；播放返回 NO_SUBSCRIPTION；面板有提示 | P0 |
| A11 | 把 App 移到另一个文件夹再打开 | 提示重新连接；设置提示词里是新路径 | P0 |
| A12 | App 运行中再次双击打开 | 提示菜单栏图标的位置 | P1 |
| A13 | "专注 50 分钟，器乐为主" | 排好一组足够长的歌 + 50 分钟后定时停止 | 待 D-5 |

### 10.2 安全

| # | 操作 | 期望结果 |
|---|---|---|
| S1 | 从局域网另一台设备扫描这台 Mac | 找不到 AgentDJ 开放的任何端口 |
| S2 | 本机其他程序直接连内部通道（不带凭据） | 被拒绝 |
| S3 | 浏览器网页尝试访问内部通道 | 被拒绝（用端口时校验 Origin；用套接字时浏览器连不到） |
| S4 | 检查所有界面 | 看不到令牌、端口和 HTTP 相关设置（D-6） |
| S5 | 检查日志和诊断导出 | 不含令牌和资料库内容 |

---

## 11. 分发（已定：自用）

- 用你的开发者账号签名，在本机构建 Release 版，放进 `/Applications/AgentDJ.app`（路径不含空格）；不提交审核，也不做公证。
- 需要付费开发者会员（已查证，中国区 ¥688/年）：给 App ID 开启 MusicKit App Service 要用"证书、标识符和描述文件"后台，这个后台只对付费会员开放（H1、H2）。
- 以后想给朋友用：改用 Developer ID 签名并公证，届时再评估。想上架 App Store：需要重新评估审核和中国大陆区备案（R3、R4）。

---

## 12. 风险

| # | 风险 | 应对 |
|---|---|---|
| R1 | 部分 MusicKit 能力在 macOS 上不可用或表现不同 | M0 先验证；不可用的工具隐藏或降级，不硬做 |
| R2 | 沙盒下 `--stdio` 桥读取钥匙串、容器或拉起主 App 的行为不符合预期（包括由 Codex、Antigravity 拉起时） | M0 Q2；退路是去掉沙盒（自用不受影响） |
| R3 | 将来如果上架，有审核指南 4.1（抄袭）的风险 | 自用不涉及；要上架时再做差异化评估 |
| R4 | 中国大陆区 App Store 需要 ICP 备案号 | 自用不涉及 |
| R5 | 资料库数据会发给 AI 服务提供方 | 即使自用，也保留同意窗口和披露文案（F-PERM-05） |
| R6 | 名称或图标里出现 "Apple Music" | 不用；描述里提到时遵守 Apple 的标识规范 |
| R7 | 各 AI 客户端的配置格式会变（Antigravity CLI 2026 年 5 月才推出，变化可能更频繁） | 配置片段集中放在一个数据文件里维护；M4 实测 |
| R8 | 以后如果公开发布，可能涉及公司对个人项目的规定 | 公开之前按公司内部政策确认 |
| R9 | agent 无法验证声音和菜单栏交互 | 假实现 + 端到端快照 + 你的里程碑验收 |
| R10 | Figma 原型和实机外观有差异（替身字体、系统控件随 macOS 版本变化） | 布局、文案、状态以 Figma 为准；控件外观和字体以系统为准（8.6） |
| R11 | coding agent 改动了 Figma 文件 | AGENTS.md 规定 Figma 只读（9.3）；改设计由你在 Figma 里改 |
| R12 | 开发和评审都用 Codex，可能有同样的盲点 | 评审控制台只以 PRD、测试结果和可复现的证据为准；Q1、Q2 和每个里程碑由你亲自验收 |
| R13 | Codex 默认的沙盒不允许写项目外的文件、不允许联网 | 构建产物放在项目里（6.5）；下载依赖时 Codex 会请你批准联网，确认是哪个依赖再批准 |

---

## 13. 决策记录（只剩 D-5 待定）

| # | 决策 | 结果 | 说明 |
|---|---|---|---|
| D-1 | 用途和分发 | ✅ 已定：自用，不上架、不分发（2026-11-28） | — |
| D-2 | 正式名称和图标 | ✅ 已定：名称 AgentDJ；图标用 Figma 组件页里的 App Icon 和 Menu Bar Icon（2026-11-30） | 名称不含 "Music MCP"，也不含 "Apple Music" |
| D-3 | 首批客户端 | ✅ 已定：Codex CLI、Antigravity CLI（agy）（2026-11-30） | 以后要加别的客户端，只需补附录 B 的命令并实测 |
| D-4 | 设计流程 | ✅ 已定：先画 Figma 原型，再用 SwiftUI 实现 | 原型已同步到 v0.2，与本版 PRD 对应 |
| D-5 | v1 的差异化范围 | ⏸ 暂缓（2026-11-30），M5 开始前定 | 候选：focus_session、MCP Prompts、修改来源胶囊（F-UI-06）、正在播放资源、历史歌单。定之前 agent 不做；"中文优先"不受影响 |
| D-6 | HTTP 接入方式 | ✅ 已定：不做，只支持本机命令方式（2026-11-30） | 相应取消 F-CONN-02b/04/07；内部通道见 F-SEC-02 |

---

## 附录 A：设置提示词模板（App 生成时替换 {{…}}）

```text
Please connect a local MCP server so you can play Apple Music on this Mac for me.

1. Add an MCP server named "agentdj" to YOUR OWN user-level MCP settings (not a project file):
   transport: stdio
   command: {{EXECUTABLE_PATH}}
   args: ["--stdio"]
   If you have a CLI for this, use it, for example:
   - Codex CLI:        codex mcp add agentdj -- '{{EXECUTABLE_PATH}}' --stdio
   - Antigravity CLI:  agy mcp add agentdj -- '{{EXECUTABLE_PATH}}' --stdio
   If an "agentdj" entry already exists, update its command path instead of adding a second one.
2. No token or environment variable is needed.
3. Reload your MCP servers. If you cannot, tell me to restart you.
4. Verify by calling the tool "player_status" and tell me in one sentence whether it worked.
If you cannot edit your own settings, show me the exact snippet to paste and where to paste it.
```

## 附录 B：手动设置命令（M4 逐个实测后定稿）

只有本机命令方式（D-6），首批两个客户端（D-3）。

**Codex CLI**（写进 `~/.codex/config.toml`）：

```bash
codex mcp add agentdj -- '{{EXECUTABLE_PATH}}' --stdio
```

查看：`codex mcp list`，或在 Codex 里输入 `/mcp`；删除：`codex mcp remove agentdj`。

**Antigravity CLI（agy）**（写进 `~/.gemini/config/mcp_config.json`，Antigravity 的桌面 App 和 IDE 也读这份配置）：

```bash
agy mcp add agentdj -- '{{EXECUTABLE_PATH}}' --stdio
```

查看：`agy mcp list`，或在 agy 里输入 `/mcp`；删除：`agy mcp remove agentdj`。也可以手动把下面这段合并进 `mcp_config.json` 的 `mcpServers`：

```json
{
  "mcpServers": {
    "agentdj": {
      "command": "{{EXECUTABLE_PATH}}",
      "args": ["--stdio"]
    }
  }
}
```

Antigravity 默认每次调用 MCP 工具前都会先问你；嫌麻烦可以在它的权限设置里放行 agentdj 的工具（M4 实测后补上具体写法）。

**联调用的项目级配置**（agent 用；含本机路径，不提交）：

- Codex：项目里的 `.codex/config.toml`（Codex 只在你标为受信任的项目里读取它）：

  ```toml
  [mcp_servers.agentdj]
  command = "{{BUILD_EXECUTABLE_PATH}}"
  args = ["--stdio"]
  ```

- Antigravity：项目里的 `.agents/mcp_config.json`，内容同上面的 JSON，`command` 换成本次构建出的可执行文件路径。

## 附录 C：参考来源

- 对标产品 App Store 页面：https://apps.apple.com/us/app/music-mcp/id6815718712?mt=12
- 对标产品官网和支持页：https://musicmcp.app/ ，https://musicmcp.app/support
- ApplicationMusicPlayer（macOS 14.0+）：https://developer.apple.com/documentation/musickit/applicationmusicplayer
- MusicLibraryRequest（macOS 14.0+）：https://developer.apple.com/documentation/musickit/musiclibraryrequest
- MusicLibrary（macOS 14.0+）：Apple Developer 文档 MusicKit 章节
- WWDC26《Integrate MusicKit into your app》：https://developer.apple.com/videos/play/wwdc2026/254/
- 官方 Swift MCP SDK：https://github.com/modelcontextprotocol/swift-sdk
- Figma MCP 入门：https://help.figma.com/hc/en-us/articles/39216419318551-Get-started-with-the-Figma-MCP-server
- App 审核指南 4.1：https://developer.apple.com/help/app-review/guideline-reference/4-1-prevent-copycat-rejection/
- 中国大陆区 App 备案（第三方整理）：https://ptkd.com/journal/app-store-connect-icp-filing-china
- Figma 原型（本项目）：https://www.figma.com/design/x0Yb9MzhkJpBGdHupLvHDe
- Codex 连接 Figma MCP：https://help.figma.com/hc/en-us/articles/39888629089175-Codex-and-Figma-Set-up-the-MCP-server
- 为 App ID 启用 MusicKit（Apple）：https://developer.apple.com/help/account/services/musickit
- 开发者账户概览，免费账号与付费会员的区别（Apple）：https://developer.apple.com/cn/help/account/basics/about-your-developer-account
- Codex 配置 MCP 服务器：https://developers.openai.com/codex/mcp
- Codex CLI 命令行参数（沙盒、工作目录）：https://learn.chatgpt.com/docs/cli/reference
- Antigravity MCP 配置（全局和项目级配置位置）：https://antigravity.google/docs/mcp
- Antigravity CLI 入门：https://antigravity.google/docs/getting-started
- `agy mcp add` 的用法（第三方实测，M4 再核对）：https://skillry.dev/learn/mcp/antigravity

## 修订记录

| 版本 | 日期 | 说明 |
|---|---|---|
| v0.1 | 2026-11-28 | 初稿 |
| v0.2 | 2026-11-28 | 定位改为自用（D-1）；设计流程改为先画 Figma（D-4）；第 8 节重写为 Figma 原型规格（画框编号、设计规范、交互、文案、与实机差异）；新增 F-UI-11～13、F-PERM-07、F-SET-04～07；里程碑验收对照 Figma；AGENTS.md 增加 Figma 只读等规则；分发与风险按自用调整；HTTP 请求头写法修正 |
| v0.3 | 2026-11-30 | 名称定为 AgentDJ（D-2）；首批客户端改为 Codex CLI 和 Antigravity CLI（D-3）；不做 HTTP，只保留本机命令方式（D-6），取消 F-CONN-02b/04/07，F-SEC 改为"内部通道"并由 M0 二选一；D-5 暂缓，差异化功能标为"待 D-5"；H1 付费会员已查证（¥688/年）；两个控制台都用 Codex：Figma 连接方式和 AGENTS.md 规则（先问项目文件夹、构建产物不出项目、项目级配置不提交）相应更新；新增工具注解要求、Q12、H8、R12、R13；Figma 原型同步到 v0.2（删去重置令牌弹窗，画框 22 → 21） |
