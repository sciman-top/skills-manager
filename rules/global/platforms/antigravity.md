## B. Antigravity 平台差异
<!-- verified: 2026-10-25 | antigravity.google/docs/rules | 当前文档；本机版本限制需单独核验 -->
### B.1 加载链
- 受管全局真源投影到 `~/.gemini/GEMINI.md`；宿主另读 `~/.gemini/` 与 `config/` 中的 AGENTS.md/GEMINI.md 及全局 rules，文件相等不代表整个加载面。
- 宿主沿目录到 workspace 根原生读 `AGENTS.md`/`GEMINI.md`、`.agents/` 同名文件及 `.agents/rules/*.md`；仓根已有 `AGENTS.md` 时禁止再留 `.agents/rules/00-project.md` 副本。仅确需条件/子目录规则时用 `.agents/rules/*.md`：须含合法 YAML `trigger: always_on/model_decision/glob/manual`（缺项静默丢弃；只扫直接子文件），内联用 `@` + `[label](relpath)`（全局禁写连字符面量以防 `rules.go` 解析报错）。仓根 `GEMINI.md` 的 `@AGENTS.md` 仅作 Gemini CLI 兼容。
- 官方限额：单文件 24,000 bytes（展开后），全局+`always_on` 合计 20,000 tokens；本仓另保 12,000 字符旧兼容预算与 16 KiB/130 行预算，根规则保持短小。
### B.2 诊断与强制
<!-- B.2 quota line verified 2026-12-01: antigravity.google/docs/learn/context-and-tokens, /docs/commands/compact, /docs/subagents; local per-call ledger 1868 model calls -->
- 最小诊断用 Antigravity/CLI help 与规则面板，优先新会话核对加载；不可观察记 `platform_na`。
- `@` 仅引仓内受控规则，禁引凭据、私有状态或仓外文件。
- 权限与危险操作交宿主 policy/hooks/CI；GEMINI.md 只写行为与验收。配额≈步数×上下文，每步全量重读：先 `rg` 取行号，再按 `StartLine/EndLine` 读≤150 行，单次 stdout≤40 行；单轮累计>300 行或需通读>100KB 文件时交 `research` 子代理（`invoke_subagent`）代读，主会话只收≤40 行结论加 file:line。`run_command` 一条只做一件事，不串联，不包 `pwsh -Command`；凭据、`git push`、远端运维不在本宿主做。一会话一阶段（约 40 步），阶段毕出交接摘要即停；空闲>5 分钟后新开短会话。同会话不切模型/推理档；额度耗尽先裸 `/compact` 再换模型；规则投影留到会话收尾。不以压缩代替控输入。
- 改规则须新会话或 reload 复核；静态一致仅证 `repo_verified/filesystem_projected`。
- 未经授权不重启/停杀 Antigravity，不改账号、provider、模型、权限、会话或 MCP。
### B.3 回退
- `.agents/rules/` 或 `@` 不可用时保留根 `AGENTS.md` 与兼容文件，不将未验路径升为 `host_loaded`。
