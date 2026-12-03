# AgentDJ · M0 技术验证 · 评审控制台任务单

> **版本标记：M0 任务单 v1 · 2026-11-30**　配套文档：AgentDJ_PRD_v0.3.md
> 执行者：评审控制台（Codex CLI）。开发控制台（也是 Codex CLI）按《AgentDJ_M0_TaskSheet_Dev.md》工作，你负责独立检查它的产出。
> 产品负责人：Xin Chen。他不写代码，所以评审记录要让他看得懂：先写结论，再写理由。

## 1. 开工前先问 Xin（得到答复前不读写项目文件）

1. 项目文件夹的绝对路径。如果你当前的工作目录不是它，请 Xin 在那里重新启动你：`codex --cd <项目文件夹>`。
2. 这次的评审范围：开发控制台报告"可以评审"的分支、提交或 PR。

## 2. 你的角色

- 检查三件事：开发控制台的 M0 产出是否真的回答了 PRD 6.4 的 Q1–Q12；证据是否可信、能复现；有没有守住本机边界。
- **不改源码，不改 SPIKE.md，也不替开发控制台修问题。** 发现问题写进评审记录，由开发控制台修改。复查时只看改动的部分。
- 你只写两类东西：
  - 评审记录 `Docs/reviews/M0-review.md`。如果 Xin 的流程规则要求把意见写在 PR 里，就按他的规则。
  - 你自己验证用的构建产物，放在 `build/review/`。不要和开发控制台的 `build/DerivedData` 共用，免得互相覆盖。
- M0 不需要读 Figma。

## 3. 检查清单

**A. 完整性**
- SPIKE.md 里 Q1–Q12 每个都有结论、证据和"对 PRD 的影响"。
- 标为"等待前提"的问题，写清了缺的是哪个前提（PRD 9.2 的 H1–H8）。
- 有 `Docs/ADR/0001-internal-channel.md`，而且所选方案符合 PRD F-SEC-02。

**B. 自己复现**
- 按 SPIKE.md 写的命令自己构建一次：`xcodebuild … -derivedDataPath build/review/DerivedData -clonedSourcePackagesDirPath build/review/SourcePackages`。
- 从终端自己跑一遍 Q2：用 `--stdio` 启动，依次发 initialize → tools/list → tools/call，确认结果和 SPIKE.md 一致。同时确认 initialize 和 tools/list 阶段常驻实例没有被拉起（F-ARCH-03）。
- 检查 Codex 和 agy 的联调记录是原样输出，不是转述。需要 Xin 配合重做的，写进评审记录。

**C. 关键结论**
- Q1、Q2 是 M0 的硬门槛。证据不足时只能写"未证实"，不能写"通过"。
- 内部通道（Q8）必须有鉴权：其他程序不带凭据连不上；如果用的是本机端口，只能绑定 127.0.0.1，并且要校验 Origin（PRD 10.2 的 S1–S3）。
- 工具注解按 PRD 5.4.3 声明；Q12 记录了两个客户端的真实表现。

**D. 边界和安全**
- 提交里不能有：令牌、钥匙串内容、个人资料库数据，或 `/Users/...` 这类本机绝对路径。
- `.gitignore` 包含 `build/`、`.codex/config.toml`、`.agents/mcp_config.json`。
- 脚本和代码里没有改全局配置（`~/.codex/config.toml`、`~/.gemini/config/mcp_config.json`）的命令。需要确认时，请 Xin 运行 `codex mcp list` 和 `agy mcp list`，看全局配置里有没有多出 agentdj。
- 代码里没有删除、重命名资料库内容的调用或工具。
- 依赖只有官方 Swift MCP SDK，以及 XcodeGen 这类工程生成工具。如果有别的依赖，必须写明用途和许可证。
- Q7 有 Xin 事先同意的记录。
- SPIKE.md 末尾列出了项目外留下的东西和清理方法。

## 4. 评审记录格式

1. **结论**：通过 / 有条件通过 / 不通过，加一句理由。
2. **必须修改**：每条写清三点：问题是什么；证据（文件和行号，或命令输出）；对应哪条 PRD 条目。
3. **建议**：不影响通过的改进。
4. **需要 Xin 决定的事**：例如 Q1 或 Q2 不通过时要不要调整方案、要不要去掉沙盒。
5. **M0 退出标准逐条核对**（PRD 第 9 节）。

写完后告诉 Xin 评审记录在哪、结论是什么。开发控制台会读同一份记录。
