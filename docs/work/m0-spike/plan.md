# AgentDJ M0 技术验证（Q1–Q12 实测、内部通道 ADR 与三端联调）
分支：feature/m0-spike · 创建：2026-12-03

## 目标 Goal
用最小可复现的验证代码完成 PRD 6.4 的 Q1–Q12 技术调研与三端（终端、Codex CLI、Antigravity CLI）沙盒 MCP 联通实测，沉淀 `docs/ADR/0001-internal-channel.md` 与 `docs/SPIKE.md`，明确已完成项、等待前提项（H1–H8）及需 PM 亲自验收的清单。

## 范围 Scope
- **Q8 内部鉴权通道与 ADR**：对比 PRD F-SEC-02 方案 ①（127.0.0.1 端口 + 256 位随机令牌 + Origin 校验）与方案 ②（App 沙盒容器内 Unix 域套接字 + 256 位随机令牌常量时间比较），实现并在沙盒下实测鉴权（无令牌/错误令牌拒绝访问、不开放任何主机 TCP 端口），输出 `docs/ADR/0001-internal-channel.md`。
- **Q2 & Q12 桥接模型与三端联调**：
  - 实现完整 `--stdio` 桥 → 内部通道 → 菜单栏常驻实例架构：`initialize` 与 `tools/list` 由桥直接回答且**不拉起常驻实例**（F-ARCH-03）；首次 `tools/call` 时后台无感拉起常驻实例（`activates = false`，F-ARCH-04）、传递客户端 `clientInfo`（F-ARCH-05），桥退出后常驻实例继续存在（F-ARCH-06）。
  - 使用项目级配置（`.codex/config.toml` 与 `.agents/mcp_config.json`，已进 `.gitignore`，不改全局配置）完成终端、Codex CLI、Antigravity CLI 三种方式的 `initialize → tools/list → tools/call` 原样实测，并记录两款客户端上报的 `clientInfo` 及只读/非只读工具确认行为（Q12）。
- **Q1、Q3–Q7、Q9–Q11 MusicKit 与系统能力验证**：
  - 编写可编译、可复现的 MusicKit / MediaPlayer / 系统设置验证代码（验证 macOS 14+ SDK API 可用性与运行期行为；**Q7 严格遵守事先同意红线，未获 PM 明确曲目同意前绝不写入真实资料库，且绝不包含任何删除/重命名代码**）。
  - 在本机实测可立即验证项（如 Q11 声音设置深链、App Nap 防护机制、MusicKit API 契约与未配齐 MusicKit 开发者描述文件时的真实诊断），对依赖 Apple Developer 后台 Bundle ID + MusicKit App Service（H2/H3）或 PM 亲自听音确认（H4/H6）的问题如实标记“等待前提 / 未证实”，写清所缺前提编号。
- **交付文档与测试**：
  - 完成 `docs/SPIKE.md`（含 Q1–Q12 结论/证据/对 PRD 影响、PM 亲自验收清单、项目外系统残留及清理方法、可复现命令）。
  - 补齐内部通道鉴权（常量时间令牌校验、未授权拒绝）、“握手与列工具不拉起常驻实例”端到端自动化测试。

## 不做 Out of scope
- PRD 第 5 节其余正式工具、完整面板 UI、本地化及 D-5 暂缓能力。
- 未经 PM 事先同意对真实 Apple Music 资料库执行创建歌单/追加/评分写入，以及任何删除/重命名资料库代码。

## 首次演示（影响产品取舍时）
通过终端、Codex CLI、Antigravity CLI 分别调用 `AgentDJ --stdio` 的 `player_status` 与 `player_control`，观察首次 `tools/call` 自动无焦点拉起常驻实例并通过容器内 Unix 域套接字完成鉴权调用，而仅执行 `initialize` 与 `tools/list` 时常驻实例完全不启动。

## 验收标准 Acceptance
- [ ] `docs/ADR/0001-internal-channel.md` 完整比较 F-SEC-02 ① 与 ②，所选方案在沙盒下实测可用，无凭据/错凭据连接被拒绝，主机不暴露任何监听端口。
- [ ] `docs/SPIKE.md` 覆盖 Q1–Q12 全部三要素（结论、原样可复现证据、对 PRD 的影响），等待前提项准确注明 H1–H8 编号，硬门槛证据不足时不虚报“通过”，末尾附项目外残留清理方法与 PM 验收清单。
- [ ] 终端、Codex CLI、Antigravity CLI 三端联调原样记录完整（含 F-ARCH-03 不提前拉起证明与 Q12 `clientInfo` 原样记录），且未修改任何全局客户端配置，提交中无令牌、个人数据或 `/Users/...` 绝对路径。
- [ ] `bash .agents/skills/sdm/scripts/verify.sh` 本地与 GitHub Actions CI 全部通过，并通过独立评审子代理审查。

## 验证 Verification
- 自动：`bash .agents/skills/sdm/scripts/verify.sh`（覆盖单元/端到端测试、内部通道鉴权反例测试、进程级“不提前拉起与自动拉起”测试及 `xcodebuild` 构建）。
- 手动：按 `docs/SPIKE.md` 命令复现三端 `--stdio` 调用，并在补齐 H2/H3 签名后由 PM 按亲自验收清单完成实机听音与交互确认。

## 变更记录 Changes
- 2026-12-03 创建 `feature/m0-spike` 计划，承接 `chore/bootstrap` 开展 M0 全面技术验证。
