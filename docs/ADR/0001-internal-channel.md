# ADR 0001：桥与菜单栏常驻实例之间的内部鉴权通道选型

- **状态**：已采纳（M0 实测验证通过）
- **日期**：2026-12-03
- **关联需求**：PRD 6.2（F-ARCH-01～07）、6.3（F-SEC-01～05）、6.4（Q2、Q8）、10.2（S1～S3）

## 1. 背景与问题

按决策 D-6，AgentDJ 仅提供单一接入方式：AI 客户端（Codex CLI、Antigravity CLI 等）通过子进程启动短生命周期的 `AgentDJ --stdio` 桥进程；真正的 MusicKit 播放器、队列状态与权限闸门运行在唯一的菜单栏常驻实例 `AgentDJ.app` 中。

桥进程与常驻实例之间需要一条仅限本机、具备严格鉴权、在 macOS App Sandbox（`com.apple.security.app-sandbox = true`）下可靠工作的内部 IPC 通道。PRD F-SEC-02 给出了两个候选方案：

- **方案 ①（本机回环端口）**：仅绑定 `127.0.0.1` 随机端口，每次请求携带 256 位随机令牌（存于钥匙串、常量时间比较），并校验 HTTP `Origin` 头拒绝浏览器请求（防 DNS 重绑定）。
- **方案 ②（容器内 Unix 域套接字）**：将 `AF_UNIX` 套接字与状态文件放在 App 自身的沙盒容器目录内，仅当前系统用户可读写，并配合会话凭据鉴权。

## 2. 方案对比

| 维度 | 方案 ①：`127.0.0.1` 本机端口 + 令牌 + `Origin` 校验 | 方案 ②（增强版）：沙盒容器内 Unix 域套接字 + 256 位随机令牌 + 对端 UID 校验 |
|---|---|---|
| **网络暴露面（PRD S1）** | 进程持有本机 TCP 监听端口；一旦绑定地址配置失误可能暴露给局域网 | **零 TCP/UDP 端口**（`lsof -iTCP` 完全为空），物理上不存在局域网扫描或端口冲突面 |
| **浏览器 / DNS 重绑定攻击面（PRD S2）** | 浏览器可通过 `fetch` / WebSocket 触达 `127.0.0.1`，必须依赖 `Origin` / `Sec-Fetch-*` 拦截 | 浏览器无法发起 `AF_UNIX` 文件套接字连接，天然免疫跨站请求与 DNS 重绑定 |
| **所需沙盒权限（PRD 6.5）** | 必须额外申请 `com.apple.security.network.server` | **无需 `network.server`**，仅保留访问 Apple Music 必需的 `network.client` |
| **本机其他进程隔离与鉴权（PRD S3）** | 依赖 256 位随机令牌常量时间比对 | **三层纵深防御**：① 容器目录 `0700` + 套接字/状态文件 `0600` 文件权限；② 内核 `getsockopt(..., LOCAL_PEERCRED)` 强校验对端 `uid == getuid()`；③ 每次常驻启动轮换 256 位随机令牌（`SecRandomCopyBytes`）并执行常量时间比较 |
| **macOS 路径长度与沙盒共享限制** | 无 `sun_path` 长度限制；但若使用传统文件钥匙串存动态令牌，开发期每次重编（CDHash 变化）易触发系统钥匙串授权弹窗 | `sockaddr_un.sun_path` 上限 104 字节；实测放在容器根目录短路径 `~/Library/Containers/<BundleID>/Data/.adj/s` 仅约 60 字节，且同一可执行文件的常驻模式与 `--stdio` 模式共享同一沙盒容器，无需钥匙串弹窗即可安全读取 `0600` 状态文件 |

## 3. 决策

采纳 **方案 ②（增强版）：App 沙盒容器内 Unix 域套接字 + 256 位随机令牌常量时间鉴权 + 内核 `LOCAL_PEERCRED` UID 校验**。

具体实现约束（见 `Sources/Transport/InternalChannel.swift`）：

1. **存储位置与权限位**：
   - 默认目录为当前沙盒容器主目录下的 `.adj/`（即 `~/Library/Containers/<BundleID>/Data/.adj/`），创建时强制 `0700`。
   - 套接字文件为 `.adj/s`（绑定后强制 `chmod 0600`，短文件名规避 `sockaddr_un.sun_path` 104 字节上限）。
   - 状态文件为 `.adj/state.json`（原子写入后强制 `chmod 0600`），记录 `socketPath`、`pid`、`version`、`executablePath` 及当次启动生成的 256 位（32 字节）密码学随机十六进制令牌。
2. **双重身份鉴别**：
   - 服务端接受连接后，先调用 `getsockopt(fd, 0, LOCAL_PEERCRED, ...)` 校验对端有效用户 ID 与当前进程 `getuid()` 一致；
   - 再使用无分支常量时间比较 `ConstantTime.equals` 校验请求帧携带的 256 位令牌；任一不通过立即返回 `{"ok":false,"errorCode":"UNAUTHORIZED"}` 并断开连接。
3. **日志与序列化脱敏（F-SEC-04）**：
   - `ChannelStateFile` 自定义 `description` 与 `debugDescription`，始终将 `token` 渲染为 `<redacted>`，防止调试打印或错误日志泄露凭据。

## 4. 沙盒实测证据

在本机 macOS `27.2.1`（arm64）对开启了 `com.apple.security.app-sandbox = true`（且**未**开启 `com.apple.security.network.server`）的 `AgentDJ.app` 实测结果如下：

1. **沙盒容器隔离生效**：
   - `AgentDJ --spike-probe sandbox-and-keychain` 返回 `container_id=dev.agentdj.app`、`home_redacted=~/Library/Containers/dev.agentdj.app/Data`、`is_sandbox_container=true`。
   - 向容器外路径（如 `/tmp/...`）创建套接字目录被 `sandboxd` 立即拦截（`NSPOSIXErrorDomain Code=1 "Operation not permitted"`），证明沙盒边界真实生效。
2. **套接字权限与零开放端口（S1）**：
   - 常驻实例启动后实测权限位：`dir_mode = 0o700`、`state_mode = 0o600`、`sock_mode = 0o600`。
   - 执行 `lsof -Pan -p <resident_pid> -iTCP` 退出码为 `1`、输出为空，确认进程未监听任何 TCP 端口。
3. **无凭据 / 伪造凭据拦截（S3）**：
   - `InternalChannelTests.testUnixDomainSocketAuthRejectsUnauthenticatedAndAllowsValidClient` 与 `Scripts/smoke_stdio.py` 对真实套接字发送空令牌和伪造 64 位十六进制令牌，均被服务端拒绝并返回 `errorCode == "UNAUTHORIZED"`。
4. **三端跨进程联通（Q2）**：
   - 终端、Codex CLI `0.172.0`、Antigravity CLI `1.5.20` 启动 `AgentDJ --stdio` 后，首次 `tools/call` 均能读取同一沙盒容器内的 `state.json`、后台无焦点拉起 `AgentDJ.app` 并完成鉴权调用。
