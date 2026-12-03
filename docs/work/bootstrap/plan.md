# AgentDJ 工程骨架与项目规范初始化
分支：chore/bootstrap · 创建：2026-12-03

## 目标 Goal
建立符合本机边界与 SDM 规范的 macOS 沙盒菜单栏 + `--stdio` 双模式最小可构建/可测试工程骨架，归档项目文档并打通本地与 macOS CI 的自动验证入口。

## 范围 Scope
- 归档 `AgentDJ_PRD_v0.3.md`、`AgentDJ_M0_TaskSheet_Dev.md`、`AgentDJ_M0_TaskSheet_Review.md` 至 `docs/`（macOS APFS 默认大小写不敏感，与 SDM `docs/work/` 统一在 `docs/` 下），建立 `docs/ADR/` 目录。
- 在不覆盖现有 SDM 规则段落的前提下，将 PRD 9.3 要求的项目级工程边界补入 `AGENTS.md` 的 `## Project` 段落。
- 更新 `.gitignore`（忽略 `build/`、`.codex/config.toml`、`.agents/mcp_config.json`、`Config/Local.xcconfig` 及构建缓存）。
- 提供确定性 Xcode 工程生成脚本（无需全局安装 Homebrew 工具即可生成 `AgentDJ.xcodeproj`）及 Swift Package 模块（`MCPCore`、`Music`、`Transport`），接入官方 `modelcontextprotocol/swift-sdk`（`0.12.1`）。
- 搭建最小沙盒菜单栏 App（macOS 14.0+，`LSUIElement = YES`，`NSAppleMusicUsageDescription`，App Sandbox），同一可执行文件支持默认菜单栏模式与 `--stdio` 模式，并在 Debug 下支持 `--fake-music` 假实现。
- 提供 `Makefile`（`build` 与 `test`，输出统一落入 `build/`）并更新 `.github/workflows/sdm-verify.yml` 使用 `macos-15` 运行 `verify.sh`。

## 不做 Out of scope
- M0 Q1–Q12 的具体实测、内部通道完整鉴权与 `Docs/SPIKE.md`、`Docs/ADR/0001-internal-channel.md`（将在紧随其后的 `feature/m0-spike` 工作项中完成）。
- PRD 第 5 节其余正式工具、完整面板 UI、本地化及任何删除/重命名资料库代码。

## 首次演示（影响产品取舍时）
在项目根目录运行 `make build` 与 `make test`，可在 `build/` 内完成双模式可执行文件构建，并在 `--stdio --fake-music` 下跑通最小握手与工具枚举测试，不污染 `~/Library/Developer/Xcode/DerivedData` 或全局 AI 客户端配置。

## 验收标准 Acceptance
- [ ] PRD 与两份 M0 任务单已归档至 `Docs/`，提交中无任何令牌、个人资料库数据或 `/Users/...` 本机绝对路径。
- [ ] `AGENTS.md` 包含 PRD 9.3 全部项目边界且完整保留 SDM 规则块；`.gitignore` 包含 `build/`、`.codex/config.toml`、`.agents/mcp_config.json`。
- [ ] `AgentDJ` 同一个可执行文件支持菜单栏常驻模式与 `--stdio` 模式（`LSUIElement = YES`、开启 App Sandbox、依赖仅为官方 Swift MCP SDK 0.12.1）。
- [ ] `bash .agents/skills/sdm/scripts/verify.sh` 本地与 GitHub Actions `macos-15` CI 均全部通过。

## 验证 Verification
- 自动：`bash .agents/skills/sdm/scripts/verify.sh`（调用 `Makefile` 的 `test` 与 `build`，覆盖 Swift 单元/端到端测试与 `xcodebuild` App 包构建）及 GitHub Actions `sdm-verify`。
- 手动：运行 `make build` 检查 `build/` 下生成 `AgentDJ.app`，执行 `AgentDJ --stdio --fake-music` 验证标准输入输出 JSON-RPC 响应。

## 变更记录 Changes
- 2026-12-03 初始化首个 SDM 工作项 `chore/bootstrap`，先搭好可验证骨架与 macOS CI，再在下一工作项独立执行 M0 Q1–Q12 技术验证。
