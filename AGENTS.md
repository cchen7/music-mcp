# AGENTS.md

## Project

AgentDJ 是一款面向 macOS 14.0+ 的 Apple Music 本机 MCP 播放器（Swift + SwiftUI/AppKit + MusicKit + 官方 `modelcontextprotocol/swift-sdk`）。同一个 `AgentDJ` 可执行文件兼具两种运行模式：默认作为菜单栏常驻实例（`LSUIElement = YES`，拥有播放器与内部鉴权通道），带 `--stdio` 参数作为短生命周期 MCP stdio 桥进程。

本地验证命令（统一输出至项目内 `build/`）：
- 构建 App 包：`make build`
- 运行单元与端到端测试：`make test`
- SDM 门禁校验：`bash .agents/skills/sdm/scripts/verify.sh`

项目硬性工程边界（源自 PRD 9.3）：
- 只在本项目文件夹内创建和修改文件；构建产物与依赖缓存必须放在项目内 `build/`（如 `-derivedDataPath build/DerivedData -clonedSourcePackagesDirPath build/SourcePackages` 与 `--scratch-path build/swiftpm`），macOS 自动创建的沙盒容器或钥匙串条目需在交付文档中写明清理方式。
- 在项目外安装任何工具（Homebrew 包、Xcode 组件等）前必须先征得 PM 同意。
- 不修改本机 AI 客户端全局配置（`~/.codex/config.toml`、`~/.gemini/config/mcp_config.json`）；联调仅使用项目级配置（`.codex/config.toml`、`.agents/mcp_config.json`），且包含本机路径的配置文件必须加入 `.gitignore`、禁止提交。
- 永远不新增删除、重命名资料库内容的工具或代码（测试代码也不允许）。
- 令牌、钥匙串内容、个人资料库数据及 `/Users/...` 本机绝对路径严禁写入日志或 Git 提交。
- `--fake-music` 假实现仅限 `#if DEBUG` 构建可用。
- 每个里程碑结束时更新 `docs/SPIKE.md`（macOS 默认不区分大小写，与 SDM `docs/work/` 共用 `docs/` 目录；及后续 `CHANGELOG.md`），并列出需 PM 亲自验收的清单。
- Figma 严格只读：仅允许使用读取类工具（`get_design_context`、`get_screenshot`、`get_metadata`、`get_variable_defs`），严禁在 Figma 中创建、修改或删除内容；每个画框读取后整理至 `docs/design/` 复用，不重复消耗额度。
- 界面使用 SwiftUI 原生控件、系统字体与系统语义色，不打包第三方中文字体，不手绘系统控件。

<!-- SDM:BEGIN · delivery rules · change only with PM approval -->
## Delivery rules (SDM)

The user is the PM (product owner, not a developer). You own the engineering; these rules govern only the delivery process. Details: `.agents/skills/sdm/SKILL.md` — read it at the start of every work item, when resuming, and before saying "done".

1. One work item = one branch = one PR = one chat: PLAN → ISOLATE → IMPLEMENT → VERIFY → INTEGRATE. Run `bash .agents/skills/sdm/scripts/preflight.sh` at the start of every session.
2. Never commit to main. Before coding, send the PM a 需求回执 (goal / scope / out of scope / acceptance) and wait for "开工". For a tiny, unambiguous change a one-line 回执 is enough.
3. Stay in scope. Decide reversible things yourself; ask the PM before anything irreversible, costly or outside the plan. Record assumptions and unrelated findings in the PR; don't fix unrelated things.
4. Commit each logical checkpoint. Hand off the first reviewable candidate in the shared PR or local plan before stacking dependent work.
5. Run `bash .agents/skills/sdm/scripts/verify.sh` on the final candidate (and check CI on GitHub). Show the evidence and criterion results; record any PM-accepted gap separately for that version. Never weaken the referee — tests, checks, sdm scripts, hooks, CI, these rules — to get green.
6. Ask the PM before force-push, `reset --hard`, rebasing pushed commits, or deleting unmerged work.
7. Review sessions are read-only: review a pinned commit against plan.md; post findings on the PR (local mode: `docs/work/<id>/review.md`).
8. Talk to the PM in Chinese, in plain product language.
<!-- SDM:END -->
