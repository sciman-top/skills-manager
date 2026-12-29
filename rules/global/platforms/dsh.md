## B. DeepSeek Harness 平台差异
<!-- verified: 2026-11-06 | github.com/deepseek-ai/deepseek-harness (developer preview) -->
### B.1 加载链
- 用户全局链加载 `~/.dsh/AGENTS.md` 与共享槽 `~/.agents/AGENTS.md`（`$DSH_HOME`/`$DSH_AGENTS_HOME`）。本仓只投影 `~/.dsh/AGENTS.md`，共享槽保持空缺以防跨宿主污染。
- 项目链自 `.git` 根向 cwd 逐层加载 `AGENTS.md`/`CLAUDE.md` 及 `*.local.md`；用户级技能复用 `~/.agents/skills`（不另建 `~/.dsh/skills`）。
- 冷技能路由承载面（A.3）：父任务或 DSH 原生能力执行，本仓不指定代理、模型或 effort；`disable-model-invocation` 技能走冷路径。
### B.2 诊断与强制
- 指令预算 64 KiB/链（本仓仍守 130 行/16 KiB）；可从 `~/.dsh/sessions` 核对 `Instructions from: ~/.dsh/AGENTS.md` 证 `host_loaded`。最小诊断：`/permission`、`/plan`。
- dsh 无 hooks 机制；确定性强制面是沙箱模式（默认 fail-closed `read-only`）与审批策略（`ask`/`never`），`/plan` 仅为引导。
### B.3 回退
- 命令不可用、插件差异或权限拦截按 `platform_na` 留痕。
