# AgentDJ · M0 技术验证报告（SPIKE）

> 更新日期：2026-12-03
> 实测环境：macOS `27.2.1`（Build `26B131`，Apple Silicon `arm64`）、Xcode `27.2`（Swift `6.4.2`）、官方 `modelcontextprotocol/swift-sdk` `0.12.1`、Codex CLI `0.172.0`、Antigravity CLI（`agy`）`1.5.20`。

---

## 0. 总体结论速览

| 编号 | 验证主题 | 当前结论 | 说明与所缺前提 |
|---|---|---|---|
| **Q1** | 沙盒菜单栏 App 授权并播放中国区曲库歌曲 | **未证实（等待前提 H2、H3、H6）** | H1（付费开发者身份）、H4（测试账号 `canPlayCatalogContent=true`）已就绪；缺开启了 MusicKit App Service 的 Bundle ID 与 `Apple Development` 描述文件（报 `.developerTokenRequestFailed`）及 Xin 亲耳试听确认 |
| **Q2** | 沙盒下 `--stdio` 三端拉起、内部通道鉴权与不提前拉起常驻实例 | **通过** | 终端、Codex CLI、Antigravity CLI 三端均完成 `initialize → tools/list → tools/call`；实测确认前两步不拉起常驻实例（F-ARCH-03），首次 `tools/call` 无焦点后台拉起常驻，桥退出后常驻继续存活（F-ARCH-06）；同时发现并修复了上游 Swift MCP SDK `0.12.1` 对 Codex 握手的解码缺陷 |
| **Q3** | 系统“正在播放”与媒体键联动 | **部分通过（等待前提 H2、H3、H6）** | 沙盒内 `MPNowPlayingInfoCenter` 与 `MPRemoteCommandCenter` 注册实测通过；真机出声态下媒体键与控制中心展示待 H2/H3 就绪后由 Xin 验收 |
| **Q4** | 队列插队、追加、移除、移动与已播保留 | **部分通过（等待前提 H2、H3）** | `queue.insert(_:position: .afterCurrentEntry / .tail)` 及 `queue.entries` 原地增删移动已在 macOS 14+ SDK 编译确认；真实切歌后已播项保留行为待 H2/H3 实测，App 自建 `SetSession` 模型设计成立 |
| **Q5** | 中国区排行榜请求返回数据 | **等待前提（H2、H3）** | `MusicCatalogChartsRequest` 在 macOS 14+ 编译通过；运行期因缺开发者令牌返回 `.developerTokenRequestFailed` |
| **Q6** | 最近播放、常听、资料库按播放次数排序 | **部分通过（等待前提 H2、H3）** | 本地 `MusicLibraryRequest<Song>` 无需云端令牌即可在沙盒内实测读通并支持按 `playCount` 排序；`MusicRecentlyPlayedRequest` 需 H2/H3 令牌；MusicKit 无原生“常听”结构体，需走 `MusicDataRequest` 调 `/v1/me/history/heavy-rotation` |
| **Q7** | 创建歌单、追加、加入资料库、评分 | **部分通过（等待前提 H2、H3 及 PM 事先同意）** | **重大发现**：macOS SDK 中 `MusicLibrary.shared.createPlaylist` / `add(_:to:)` / `add(_:)` 均标为 `@available(macOS, unavailable)`！已编译验证统一改用 `MusicDataRequest` 调用 Apple Music Web API 实现；真实写入按红线待 Xin 同意具体曲目后执行 |
| **Q8** | 官方 Swift MCP SDK 可用性与内部通道选型 ADR | **通过** | 选定方案 ②（沙盒容器内 Unix 域套接字 + 256 位随机令牌常量时间比较 + `LOCAL_PEERCRED` UID 校验），零开放端口，见 `docs/ADR/0001-internal-channel.md` |
| **Q9** | 电台播放 | **等待前提（H2、H3、H6）** | `Station` 搜索与 `player.queue = [station]` 在 macOS 14+ SDK 编译确认；真机出声待 H2/H3 与 Xin 确认 |
| **Q10** | 面板关闭、锁屏连续播放 2 小时防 App Nap | **部分通过（等待前提 H2、H3、H6）** | 沙盒内 `ProcessInfo.beginActivity(.userInitiatedAllowingIdleSystemSleep)` 实测获取 `_NSActivityAssertion` 成功并已接入 `MusicKitMusicService`；2 小时锁屏实听待 H2/H3 就绪后由 Xin 验收 |
| **Q11** | 打开系统声音设置链接有效性 | **当前版本通过（macOS 14/15 未测）** | macOS `27.2.1` 实测 `x-apple.systempreferences:com.apple.Sound-Settings.extension` 成功解析到 `/System/Applications/System Settings.app`；macOS 14、15 标为未测 |
| **Q12** | Codex 与 Antigravity 的 `clientInfo` 及确认弹窗表现 | **通过** | 原样捕获 `codex-mcp-client`（`0.172.0`，只读与非只读均不弹确认直接执行）与 `antigravity-client`（`v1.0.0`，默认连只读工具也拦截询问，配 `mcp(agentdj/*)` 后放行） |

---

## 1. 逐题验证结论、证据与对 PRD 的影响

### Q1：沙盒菜单栏 App 授权并播放中国区曲库歌曲

- **结论**：**未证实 / 等待前提（缺 H2、H3 及 H6；H1、H4 已满足）**
- **证据**：
  1. 沙盒与菜单栏配置已实测生效：`codesign -d --entitlements - build/DerivedData/Build/Products/Debug/AgentDJ.app` 显示 `com.apple.security.app-sandbox = true`、`com.apple.security.network.client = true`，`App/Info.plist` 已设 `LSUIElement = true` 及中英文 `NSAppleMusicUsageDescription`。
  2. 运行内置探针 `./build/DerivedData/Build/Products/Debug/AgentDJ.app/Contents/MacOS/AgentDJ --spike-probe musickit-auth-and-catalog` 原样输出：
     ```text
     authorization_currentStatus=.authorized
     subscription_probe=canPlayCatalogContent=true, canBecomeSubscriber=false
     catalog_search_probe=error: .developerTokenRequestFailed
     ```
     证明本机登录的 Apple ID 已具备有效 Apple Music 订阅（`canPlayCatalogContent=true`，H4 满足）；但因尚未在 Apple Developer 后台为专属 Bundle ID 开启 **MusicKit App Service** 并在本机 Xcode 配置对应 `Apple Development` 证书与描述文件（缺 H2、H3），MusicKit 无法签发开发者令牌（`.developerTokenRequestFailed`）。
  3. 同时实测发现：通过 `NSWorkspace.shared.openApplication` 独立拉起 `AgentDJ.app` 时，macOS TCC 按 `AgentDJ.app` 自身的 Bundle ID 独立计算媒体权限（初始为 `.notDetermined`，返回统一错误码 `[NOT_AUTHORIZED]`），与从已获授权的宿主终端直接运行子进程时的继承表现不同。
- **对 PRD 的影响**：
  - 架构无需变更。建议在 PRD 6.5 / 9.2 补充：开发签名参数统一通过已加入 `.gitignore` 的 `Config/Local.xcconfig` 注入（设置 `PRODUCT_BUNDLE_IDENTIFIER`、`DEVELOPMENT_TEAM`、`CODE_SIGN_STYLE = Automatic`、`CODE_SIGN_IDENTITY = Apple Development`），无需改动受 Git 跟踪的工程文件。

---

### Q2：沙盒下 `--stdio` 从终端、Codex CLI、Antigravity CLI 三端拉起与 F-ARCH-03 验证

- **结论**：**通过**
- **证据**：
  1. **终端启动 + 不提前拉起常驻实例证明（F-ARCH-03 / F-ARCH-04 / F-ARCH-06）**：
     清空沙盒容器状态目录 `~/Library/Containers/dev.agentdj.app/Data/.adj` 并确认无 `AgentDJ` 进程后，启动 `AgentDJ --stdio --fake-music` 依次发送 `initialize`、`tools/list`、`tools/call`，原样记录如下（用户主目录统一脱敏为 `~`）：
     ```text
     [0. before bridge start] pgrep AgentDJ: (none)
     >>> {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-03-26", "capabilities": {}, "clientInfo": {"name": "terminal-manual", "version": "1.0.0"}}}
     <<< {"id":1,"jsonrpc":"2.0","result":{"capabilities":{"tools":{"listChanged":false}},"protocolVersion":"2025-03-26","serverInfo":{"name":"agentdj","version":"0.1.0"}}}
     [1. after initialize] state.json exists = False | processes = 69994 ~/Local/music-mcp/build/DerivedData/Build/Products/Debug/AgentDJ.app/Contents/MacOS/AgentDJ --stdio --fake-music
     >>> {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}}
     <<< {"id":2,"jsonrpc":"2.0","result":{"tools":[{"annotations":{"destructiveHint":false,"idempotentHint":true,"openWorldHint":false,"readOnlyHint":true,"title":"Player Status"},...,"name":"player_status","title":"Player Status"},{"annotations":{"destructiveHint":false,"idempotentHint":false,"openWorldHint":false,"readOnlyHint":false,"title":"Player Control"},...,"name":"player_control","title":"Player Control"}]}}
     [2. after tools/list] state.json exists = False | processes = 69994 ~/Local/music-mcp/build/DerivedData/Build/Products/Debug/AgentDJ.app/Contents/MacOS/AgentDJ --stdio --fake-music
     >>> {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "player_status", "arguments": {}}}
     <<< {"id":3,"jsonrpc":"2.0","result":{"content":[{"text":"{\"authorization_status\":\"authorized\",\"current_track\":{\"album\":\"Kind of Blue\",\"artist\":\"Miles Davis\",\"duration_s\":337,\"explicit\":false,\"id\":\"fake-song-001\",\"kind\":\"song\",\"playable\":true,\"title\":\"Blue in Green\",\"url\":\"https:\\/\\/music.apple.com\\/cn\\/album\\/blue-in-green\\/268443092?i=268443134\"},\"elapsed_s\":0,\"repeat_mode\":\"off\",\"set_title\":\"深夜专注爵士\",\"shuffle\":false,\"state\":\"paused\"}","type":"text"}],"isError":false,"structuredContent":{...}}}
     >>> {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "player_control", "arguments": {"action": "play"}}}
     <<< {"id":4,"jsonrpc":"2.0","result":{"content":[{"text":"{...,\"state\":\"playing\"}","type":"text"}],"isError":false,"structuredContent":{...,"state":"playing"}}}
     [3. after tools/call] resident_pid = 69997 dir_mode = 0o700 state_mode = 0o600 sock_mode = 0o600
     [5. F-ARCH-06 after bridge exit] resident still alive = True | processes = 69997 ~/Local/music-mcp/build/DerivedData/Build/Products/Debug/AgentDJ.app/Contents/MacOS/AgentDJ
     ```
  2. **Codex CLI（`v0.172.0`）联调原样记录（未修改 `~/.codex/config.toml`）**：
     - 实测发现两项关键行为：
       ① 当项目目录存在 `.codex/config.toml` 但尚未在 Codex 中标记为受信任时，Codex 输出警告并禁用项目级及沙盒外 MCP：`warning: Untrusted project-local configuration is disabled. Run codex exec --trust to allow project configuration and MCP servers...`（完全印证任务单第 5 节说明）。
       ② **发现并修复上游 Swift MCP SDK `0.12.1` 兼容性缺陷**：抓包发现 Codex `0.172.0` 发送的 `initialize` 帧包含 `"capabilities":{"experimental":{"codex/auth-change":{}},"elicitation":{"form":{},"url":{}}}`，而 `swift-sdk 0.12.1` 将 `Client.Capabilities.experimental` 误定义为 `[String: String]?`（MCP 规范应为对象字典），导致原版 SDK 直接返回 `-32603 Internal error`。在 `MCPCompatNormalizer` 加入 `initialize` 实验字段无损归一化后，从零常驻进程冷启动实测通过，原样输出如下：
       ```text
       OpenAI Codex v0.172.0
       --------
       approval: on-request
       sandbox: workspace-write [workdir, /tmp, $TMPDIR] (network access enabled)
       --------
       mcp: agentdj/player_status started
       mcp: agentdj/player_status (completed)
       mcp: agentdj/player_control started
       mcp: agentdj/player_control (completed)
       - `player_status` returned `paused` at 0:00 for “Blue in Green” by Miles Davis.
       - `player_control` with `action="play"` returned `playing` for the same track at 0:00.
       CODEX_RESIDENT_HANDSHAKES: {"ok":true,"handshakes":[{"toolName":"player_status","timestamp":"2026-12-03T08:50:36Z","clientVersion":"0.172.0","clientName":"codex-mcp-client"},{"toolName":"player_control","timestamp":"2026-12-03T08:50:38Z","clientVersion":"0.172.0","clientName":"codex-mcp-client"}],"residentPID":72457}
       ```
  3. **Antigravity CLI（`agy v1.5.20`）项目级 `.agents/mcp_config.json` 联调原样记录（未修改 `~/.gemini/config/mcp_config.json`，且复用上面 Codex 拉起的同一常驻进程 `PID 72457` 验证跨客户端共享状态 A4）**：
     ```text
     {"conversation_id":"c577781f-11f0-4b67-8111-0b36b957d77a","status":"SUCCESS","response":"联调结果如下：\n\n1. **`player_status`（切换前）**：曲目《Blue in Green》，状态 `playing`（正在播放）。\n2. **`player_control(action=\"next\")`（下一首后）**：曲目《Waltz for Debby》，状态 `playing`（正在播放）。\n","duration_seconds":54.799588,"num_turns":1}
     ALL_HANDSHAKES: {"ok":true,"handshakes":[{"clientName":"codex-mcp-client","clientVersion":"0.172.0","timestamp":"2026-12-03T08:50:36Z","toolName":"player_status"},{"clientName":"codex-mcp-client","clientVersion":"0.172.0","timestamp":"2026-12-03T08:50:38Z","toolName":"player_control"},{"clientName":"antigravity-client","clientVersion":"v1.0.0","timestamp":"2026-12-03T08:54:37Z","toolName":"player_status"},{"clientName":"antigravity-client","clientVersion":"v1.0.0","timestamp":"2026-12-03T08:54:56Z","toolName":"player_control"}],"residentPID":72457}
     ```
- **对 PRD 的影响**：
  1. **6.5 节补充**：保留 `MCPCompatNormalizer` 对 `initialize.params.capabilities.experimental` 对象值的兼容处理，规避官方 Swift MCP SDK `0.12.1` 解码缺陷。
  2. **6.2 节补充**：macOS App Sandbox 下 `NSWorkspace.shared.openApplication` 会剥离 `OpenConfiguration.arguments` 命令行参数；Debug 假模式标记（或其它桥启动标记）应通过容器内状态目录文件传递，不依赖 `NSWorkspace` 传参。
  3. **附录 B 补充**：说明 `agy mcp list` 仅列出用户级 `~/.gemini/config/mcp_config.json`，项目级 `.agents/mcp_config.json` 在进入项目会话时自动加载但不会出现在 `agy mcp list` 中，避免用户误判未生效；另外 `agy mcp add` 现行语法为 `agy mcp add agentdj -- '<EXECUTABLE_PATH>' --stdio`（与附录 B 一致，已核实）。

---

### Q3：是否自动出现在系统“正在播放”及媒体键可用性

- **结论**：**部分通过 / 等待前提（沙盒接口验证通过；真机联动待 H2、H3、H6 实测）**
- **证据**：运行 `./build/DerivedData/Build/Products/Debug/AgentDJ.app/Contents/MacOS/AgentDJ --spike-probe now-playing-and-remote-commands` 原样输出：
  ```text
  mp_now_playing_info_center_available=MPNowPlayingInfoCenter
  mp_remote_command_toggle_target_registered=true
  mp_remote_command_toggle_enabled=true
  ```
  确认在 `LSUIElement = YES` + App Sandbox 环境下，`MediaPlayer` 框架的 `MPNowPlayingInfoCenter` 与 `MPRemoteCommandCenter` 均可正常注册且不被沙盒拦截。真实播放曲库歌曲时 `ApplicationMusicPlayer` 是否自动上报或需显式补接，待 H2/H3 签名就绪后由 Xin 按第 2 节清单按媒体键实测。
- **对 PRD 的影响**：保持 PRD 6.4 Q3 现行设计，M1 封装播放器时预留 `MPNowPlayingInfoCenter` / `MPRemoteCommandCenter` 补接层即可。

---

### Q4：队列操作（插到下一首、追加到队尾、移除、移动）与已播条目保留

- **结论**：**部分通过 / 等待前提（SDK 接口编译验证通过；真机已播项行为待 H2、H3 实测）**
- **证据**：运行 `AgentDJ --spike-probe queue-and-station-contract` 编译与运行验证：
  ```text
  queue_insert_next=ApplicationMusicPlayer.shared.queue.insert(_:position: .afterCurrentEntry) (compile OK)
  queue_insert_tail=ApplicationMusicPlayer.shared.queue.insert(_:position: .tail) (compile OK)
  queue_entries_mutable=ApplicationMusicPlayer.shared.queue.entries is get/set MutableCollection (remove/move supported in-place on transient entries; full played history still benefits from app-owned SetSession model)
  ```
- **对 PRD 的影响**：完全支持 PRD 5.4.1 #9（`queue_get` 用 App 自有的 `SetSession` 模型维护已播/正在播/待播完整历史）与 #10（`queue_edit` 优先操作 `queue.entries`，不满足时重建队列并恢复播放进度），无需改动 PRD。

---

### Q5：中国区排行榜请求是否返回数据

- **结论**：**等待前提（缺 H2、H3）**
- **证据**：运行 `AgentDJ --spike-probe charts-cn` 原样输出：
  ```text
  api_available_macos14=true (MusicCatalogChartsRequest kinds: mostPlayed/cityTop/dailyGlobalTop)
  runtime_result=error: .developerTokenRequestFailed
  ```
  `MusicCatalogChartsRequest` 在 macOS 14.0+ SDK 原生可用，待配置开启 MusicKit App Service 的 Bundle ID 与开发描述文件（H2、H3）后复跑该命令即可获取中国区返回条数。
- **对 PRD 的影响**：暂无调整。

---

### Q6：最近播放、常听、资料库按播放次数排序各自能否拿到

- **结论**：**部分通过（本地资料库及按播放次数排序已实测可用；最近播放待 H2/H3；“常听”需改走 Apple Music Web API）**
- **证据**：运行 `AgentDJ --spike-probe history-and-library-readonly` 原样输出（严格不输出任何个人曲目名称）：
  ```text
  recently_played_songs_sdk=MusicRecentlyPlayedRequest<Song> (macOS 14.0+ compile OK)
  recently_played_containers_sdk=MusicRecentlyPlayedContainerRequest (macOS 14.0+ compile OK)
  library_sort_by_playCount_sdk=MusicLibraryRequest<Song>.sort(by: \.playCount) (macOS 14.0+ compile OK)
  heavy_rotation_note=No dedicated MusicHeavyRotationRequest struct in MusicKit; requires Apple Music REST API /v1/me/history/heavy-rotation via MusicDataRequest or fallback to MusicLibraryRequest sorted by playCount
  runtime_recently_played_probe=recentlyPlayedSongs_error=.developerTokenRequestFailed
  runtime_local_library_probe=localLibrarySongs_accessible=true (has_at_least_one=true)
  ```
- **对 PRD 的影响**：
  - **建议修改 PRD 5.4.1 第 17 项 `history_top`**：macOS MusicKit 没有原生 `HeavyRotation` 请求结构体，应明确通过 `MusicDataRequest` 请求 `GET https://api.music.apple.com/v1/me/history/heavy-rotation`（获取近期常听歌单/专辑/艺人）并结合本地 `MusicLibraryRequest<Song>` 按 `\.playCount` 降序结果实现。
  - 额外利好：`library_search`（#18）与 `library_playlists`（#19）使用的 `MusicLibraryRequest` 直接读取本机音乐资料库，实测响应极快且不依赖云端曲库查询。

---

### Q7：创建歌单、追加、加入资料库、评分（通过 Apple Music API）能否成功

- **结论**：**部分通过 / 等待前提（定位到 macOS SDK 关键不可用接口并验证 Web API 替代方案；真实写入待 H2/H3 及 Xin 事先同意）**
- **证据**：
  1. **编译器实测证据**：在 macOS 14.0+ 目标下调用 `MusicLibrary.shared.createPlaylist(...)`、`MusicLibrary.shared.add(_:to:)`、`MusicLibrary.shared.add(_:)` 时，Apple 官方 `MusicKit.swiftmodule` 直接报错拒绝编译：
     ```text
     error: 'createPlaylist(name:description:authorDisplayName:items:)' is unavailable in macOS
     error: 'add(_:to:)' is unavailable in macOS
     error: 'add' is unavailable in macOS (@available(macOS, unavailable))
     ```
  2. **替代方案编译验证**：运行 `AgentDJ --spike-probe library-write-compile-contract` 原样输出：
     ```text
     native_musiclibrary_write_macos=@available(macOS, unavailable) — MusicLibrary.shared.createPlaylist / add(_:to:) / add(_:) are unavailable on macOS SDK!
     apple_music_api_via_musicdatarequest=SUPPORTED (MusicDataRequest compile OK for POST /v1/me/library/playlists, POST .../tracks, POST /v1/me/library?ids[songs]=..., PUT /v1/me/ratings/songs/{id})
     live_execution=SKIPPED_BY_RULE (never mutate real library without prior PM approval + H2/H3)
     ```
  3. **真实资料库写入申请（供 Xin 确认）**：待 H2/H3 就绪后，拟新建名为 **`AgentDJ 测试（验证后请手动删除）`** 的歌单、追加 1 首指定测试曲目并对其执行一次喜欢（`value: 1`）评分；在得到你明确同意前，代码不会对你的真实资料库做任何写入。
- **对 PRD 的影响**：
  - **必须修订 PRD 5.4.1 第 20、21、22 项及 6.4 节首段**：删去“`MusicLibrary`（创建歌单、追加到歌单、加入资料库）都支持 macOS 14.0+”的表述，改为全部 T2 写工具（#20 `playlist_create`、#21 `playlist_append`、#22 `library_add`、#23 `song_rate`）统一基于 `MusicDataRequest` 调用 Apple Music Web API（`/v1/me/library/playlists`、`/v1/me/library/playlists/{id}/tracks`、`/v1/me/library?ids[songs]=...`、`/v1/me/ratings/songs/{id}`）。

---

### Q8：官方 Swift MCP SDK 可用性与内部通道选型（ADR）

- **结论**：**通过**
- **证据**：
  1. 完整选型对比与安全论证已写入 `docs/ADR/0001-internal-channel.md`（选定方案 ② 沙盒容器内 Unix 域套接字 `.adj/s` + 256 位随机令牌常量时间比较 + `LOCAL_PEERCRED` UID 校验）。
  2. 自动化测试 `InternalChannelTests`（验证 256 位令牌常量时间比对、`0o700`/`0o600` 权限位、日志 `<redacted>` 脱敏、空令牌与伪造令牌均被拒并返回 `UNAUTHORIZED`）与进程级测试 `Scripts/smoke_stdio.py` 全部通过。
  3. 常驻进程端口扫描实测：`lsof -Pan -p <resident_pid> -iTCP` 退出码为 `1`、输出为空（满足 PRD 10.2 S1）。
- **对 PRD 的影响**：
  - PRD 6.3 F-SEC-02 正式收敛为方案 ②（叠加 256 位随机令牌常量时间比较）；6.5 节明确**无需**勾选 `com.apple.security.network.server` 权限。

---

### Q9：电台能否播放

- **结论**：**等待前提（缺 H2、H3、H6）**
- **证据**：`AgentDJ --spike-probe queue-and-station-contract` 已验证 `Station` 类型与 `ApplicationMusicPlayer.shared.queue = [station]` 在 macOS 14.0+ SDK 编译通过：`station_queue_init=ApplicationMusicPlayer.shared.queue = [station] (compile OK)`；真机流媒体播放待 H2/H3 签名就绪后由 Xin 试听确认。
- **对 PRD 的影响**：暂无调整。

---

### Q10：面板关闭、屏幕锁定时连续播放 2 小时是否受 App Nap 影响

- **结论**：**部分通过 / 等待前提（防 App Nap 机制已在沙盒内实测接入；2 小时锁屏实听待 H2/H3、H6 验收）**
- **证据**：运行 `AgentDJ --spike-probe app-nap-activity` 原样输出：
  ```text
  begin_activity_succeeded=true
  activity_token_type=_NSActivityAssertion
  options=userInitiatedAllowingIdleSystemSleep
  ```
  `Sources/Music/MusicKitService.swift` 已在播放状态自动持有该断言并在暂停/停止时释放，防止系统对隐藏窗口的 `LSUIElement` 菜单栏应用启用 App Nap 节流。
- **对 PRD 的影响**：建议在 PRD 7（稳定性）补充实现约束：播放期间持有 `.userInitiatedAllowingIdleSystemSleep` 活动断言，停止播放立即释放，以兼顾后台连续播放与空闲零功耗。

---

### Q11：打开系统声音设置链接在 macOS 14、15 和当前版本上是否有效

- **结论**：**本机系统版本（macOS `27.2.1`）通过；macOS 14、macOS 15 未测**
- **证据**：运行 `AgentDJ --spike-probe sound-settings-url` 原样输出：
  ```text
  macos_version=版本27.2.1（版号26B131）
  tested_url=x-apple.systempreferences:com.apple.Sound-Settings.extension
  resolved_handler_app=/System/Applications/System Settings.app
  sound_settings_appex_exists=false
  ```
  本机 `NSWorkspace.shared.urlForApplication(toOpen:)` 将 `x-apple.systempreferences:com.apple.Sound-Settings.extension` 准确解析至 `/System/Applications/System Settings.app`；macOS 14 与 macOS 15 无实机环境，按任务单规则标为**未测**。
- **对 PRD 的影响**：保留该 URL，并在 `NSWorkspace.shared.open(url)` 返回 `false` 时回退打开 `URL(fileURLWithPath: "/System/Applications/System Settings.app")`。

---

### Q12：两个客户端上报的 `clientInfo` 及只读/非只读工具确认表现

- **结论**：**通过**
- **证据**：
  1. **握手 `clientInfo` 原样记录**：
     - **Codex CLI（`v0.172.0`）**：`initialize` 原始报文携带 `"clientInfo":{"name":"codex-mcp-client","title":"Codex","version":"0.172.0"}`，常驻实例 `recent_handshakes` 原样记录 `clientName: "codex-mcp-client", clientVersion: "0.172.0"`。
     - **Antigravity CLI（`agy v1.5.20`）**：常驻实例 `recent_handshakes` 原样记录 `clientName: "antigravity-client", clientVersion: "v1.0.0"`。
  2. **调用只读工具（`player_status`，`readOnlyHint: true`）与非只读工具（`player_control`，`readOnlyHint: false, destructiveHint: false`）的确认弹窗行为对比**：
     - **Codex CLI（默认 `approval: on-request` 模式）**：调用 `player_status` **不弹确认**；调用声明了 `destructiveHint: false` 与 `openWorldHint: false` 的 `player_control` **同样不弹确认、直接自动完成调用**。
     - **Antigravity CLI（默认权限模式）**：**忽略 `readOnlyHint: true`**，默认对任何未显式放行的 MCP 工具（哪怕是只读的 `player_status`）均先拦截并请求用户确认（非交互模式下原样返回：`a tool required the "mcp" permission that headless mode cannot prompt for, so it was auto-denied. Add an allow-rule under permissions.allow in settings.json (e.g. mcp(<target>))`）；当会话配置加入 `"permissions": {"allow": ["mcp(agentdj/*)"]}` 后，`player_status` 与 `player_control` 均不再弹确认。
- **对 PRD 的影响**：
  1. **5.3 / 5.5 节补充客户端显示名映射**：面板“已连接客户端”胶囊与 T1/T2 同意窗口不能直接照搬原始 `clientInfo.name`（否则会显示 `codex-mcp-client` 或 `antigravity-client`），应优先映射为友好名称：`codex-mcp-client` → `Codex`、`antigravity-client` → `Antigravity`。
  2. **5.5 节权限护栏印证**：因为 Codex 在默认模式下会直接放行 `destructiveHint: false` 的非只读工具（包括未来的 T2 歌单创建/追加工具），**AgentDJ 决不能依赖 AI 客户端自身的弹窗来做 T1/T2 权限把关**，必须在常驻实例内自行实现 PRD 5.5 的权限开关与原生同意弹窗（现有 PRD 设计完全正确）。
  3. **附录 B 补齐实测配置写法**：Antigravity 免每次确认的 `settings.json` 规则实测确认为 `"permissions": {"allow": ["mcp(agentdj/*)"]}`。

---

## 2. 给 Xin 的亲自验收清单（待 H2/H3 签名配齐后一次做完）

| 序号 | 对应问题 | 你怎么操作 | 看到 / 听到什么算通过 |
|---|---|---|---|
| 1 | **前提配齐（H2 / H3）** | 在 Apple Developer 后台新建 Bundle ID（勾选 MusicKit App Service），在项目内新建 `Config/Local.xcconfig` 填入你的 `PRODUCT_BUNDLE_IDENTIFIER`、`DEVELOPMENT_TEAM`、`CODE_SIGN_STYLE = Automatic`、`CODE_SIGN_IDENTITY = Apple Development`，运行 `make build` | 构建成功，且 `./build/DerivedData/Build/Products/Debug/AgentDJ.app/Contents/MacOS/AgentDJ --spike-probe musickit-auth-and-catalog` 不再报 `.developerTokenRequestFailed` |
| 2 | **Q1 第一首歌出声** | 启动编译出的 `AgentDJ.app`，允许“媒体与 Apple Music”系统授权，播放一首中国区曲库歌曲 | 耳机/扬声器正常出声，无报错 |
| 3 | **Q3 系统控制中心与媒体键** | 播放过程中点开 macOS 右上角控制中心查看“正在播放”卡片，并按键盘上的播放/暂停、下一首键 | 卡片显示曲目信息（或明确需启用 `MPNowPlayingInfoCenter` 补接），键盘媒体键能暂停/恢复播放 |
| 4 | **Q7 真实资料库写测试确认** | 先回复同意测试计划（新建歌单名：`AgentDJ 测试（验证后请手动删除）`、追加 1 首歌并点喜欢），执行测试后打开系统“音乐”App 查看 | “音乐”App 左侧出现该歌单及曲目；确认后请你在“音乐”App 中手动删除该测试歌单 |
| 5 | **Q9 电台播放** | 触发播放一个 Apple Music 电台（Station） | 电台正常出声播放 |
| 6 | **Q10 锁屏连续播放 2 小时** | 开始播放一组歌单后关闭面板、锁定 Mac 屏幕（保持接电源或合盖外接音频），静置 2 小时后解锁 | 2 小时期间播放未因 App Nap 中断，进程日志连续正常 |

---

## 3. 项目文件夹外留下的系统痕迹与清理方法

整个构建与测试产物均严格收束在项目内 `build/` 目录中，未修改 `~/.codex/config.toml` 或 `~/.gemini/config/mcp_config.json`。macOS 系统自身自动生成的项目外条目如下：

1. **App 沙盒容器目录**：
   - 位置：`~/Library/Containers/dev.agentdj.app`（若你在 `Config/Local.xcconfig` 自定义了 Bundle ID，则为 `~/Library/Containers/<你的BundleID>`），内部通道状态目录位于其中的 `Data/.adj/`。
   - 清理方法：先退出菜单栏中的 `AgentDJ`，再在终端执行：
     ```bash
     rm -rf ~/Library/Containers/dev.agentdj.app
     ```
2. **Apple Music / 媒体资料库系统隐私授权记录（TCC）**：
   - 位置：系统设置 → 隐私与安全性 → 媒体与 Apple Music。
   - 清理方法：在终端重置该 Bundle ID 的授权记录：
     ```bash
     tccutil reset MediaLibrary dev.agentdj.app
     ```
3. **钥匙串条目**：
   - 当前 M0 内部通道采用每次启动内存生成并写入 `0600` 容器状态文件的会话令牌，**未向系统钥匙串写入任何持久化条目**，无需清理。

---

## 4. 可复现的构建与验证命令

在项目根目录执行：

```bash
# 1. 构建沙盒菜单栏 + --stdio 双模式 App 包（产物均在 build/ 内）
make build

# 2. 运行全部单元测试（含内部通道鉴权反例、Codex 握手兼容）与进程级懒启动冒烟测试
make test

# 3. 评审控制台独立目录复现构建与测试（不覆盖 build/DerivedData）
DERIVED_DATA=build/review/DerivedData \
SOURCE_PACKAGES=build/review/SourcePackages \
SWIFTPM_SCRATCH=build/review/swiftpm \
SWIFTPM_CACHE=build/review/swiftpm-cache \
make test

# 4. 运行只读系统与 MusicKit 探针套件（不改动真实资料库）
./build/DerivedData/Build/Products/Debug/AgentDJ.app/Contents/MacOS/AgentDJ --spike-probe all-safe

# 5. 运行 SDM 门禁校验
bash .agents/skills/sdm/scripts/verify.sh
```
