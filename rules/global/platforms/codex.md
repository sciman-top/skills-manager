## B. Codex 平台差异
<!-- verified: 2026-10-25 | learn.chatgpt.com/docs/agent-configuration/agents-md -->
### B.1 加载链
- 全局在 `CODEX_HOME`（默认 `~/.codex`）取首个非空 `AGENTS.override.md > AGENTS.md`；项目从 Git root 到 cwd 逐层取一个，越近 cwd 越晚生效；`project_doc_max_bytes` 默认 32 KiB。
- `AGENTS.override.md` 仅短期排障，结束后删除并新会话验证。Personalization 与 Work Web instructions 不与本机 `AGENTS.md` 自动互投；多文件夹仅 primary 启动任务与自动发现。
### B.2 诊断与强制
- 最小诊断：`codex --version` / `--help` 与 `codex debug prompt-input`；不可观察按 `platform_na` 留痕。
- 冷技能路由承载面（A.3）：父任务或 Codex 原生 agent 执行，本仓不写 `~/.codex/agents` 或指定代理名。
- 项目规则仅在 trusted repo 生效；non-managed hook 按哈希 trust，变更后重信任。`.codex/rules/*.rules` 按精确前缀建模并以 `codex execpolicy check` 实测，禁过宽 allowlist。
- Work Web 不继承本机 sandbox/approval；never/full-access/bypass 不取消 R4/R8。Skills 的 `file:` locator 原样读取，失败即停不猜路径。
### B.3 回退
- 其余命令或非交互差异按 `platform_na` 留痕；替代证据不改变共同规则和门禁语义。
