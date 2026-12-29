## B. Claude 平台差异
<!-- verified: 2026-10-17 | code.claude.com/docs/en/memory, code.claude.com/docs/en/desktop -->
### B.1 加载链
- 用户规则根为 `CLAUDE_CONFIG_DIR`（默认 `~/.claude`）下的 `CLAUDE.md`；项目规则位于根 `CLAUDE.md`（首行 `@AGENTS.md`，import 最多递归四跳）或 `.claude/CLAUDE.md`，个人偏好放 gitignored `CLAUDE.local.md`。
- `.claude/rules/` 无 `paths` 常驻，带 `paths` 按 Read 延迟触发；关键安全规则不得只放延迟规则中。内置 Explore/Plan 子代理不自动继承完整 `CLAUDE.md`，委派时显式传递必要约束。
- Claude Desktop Code tab 与 Claude Code CLI 共用本机 `~/.claude/CLAUDE.md`；普通 Chat、Cowork 与 Web/Cloud profile 独立于本机用户文件。`--bare` / `--safe-mode` 跳过普通 customization，不作规则已加载证据。
### B.2 诊断与强制
- 最小诊断：`claude --version` / `--help`、`/context`、`/memory`、`/status`、`/permissions`、`/hooks`、`InstructionsLoaded`；终端 `claude doctor` 只读，交互 `/doctor` 可能修复，勿混用。
- 冷技能路由承载面（A.3）：父任务或 Claude 原生 Agent 执行，本仓不写 `~/.claude/agents` 或指定代理名。
- `CLAUDE.md` 不是权限配置；敏感文件阻断、工具限制与 hooks 放 `.claude/settings.json` 或 CI。native Windows 不支持内建 Bash sandbox，按 `platform_na` 留痕并以 permissions/`PreToolUse`/CI 补位。
- 终端命令默认用内置 `Bash`/`PowerShell` 工具；Desktop 终端面板 `run_in_terminal` 逐条弹窗且 bypass 不豁免，仅用户要求时使用。bypass permissions 不提供 prompt-injection 防护。
### B.3 回退
- 命令缺失、trust/import 拦截或非交互限制失败按 `platform_na` 留痕；`claude -p` 会跳过 trust 对话且可能静默忽略无效 settings，不能单独证明规则生效。
