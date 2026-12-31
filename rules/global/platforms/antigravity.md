## B. Antigravity 平台差异
<!-- verified: 2026-10-25 | antigravity.google/docs/rules -->
### B.1 加载链
- 受管全局真源投影到 `~/.gemini/GEMINI.md`；宿主另读 `~/.gemini/` 与 `config/` 中的 AGENTS.md/GEMINI.md 及全局 rules，文件相等不代表整个加载面。
- 宿主沿目录到 workspace 根原生读 `AGENTS.md`/`GEMINI.md`、`.agents/` 同名文件及 `.agents/rules/*.md`；仓根已有 `AGENTS.md` 时禁止再留 `.agents/rules/00-project.md` 副本。仅确需条件/子目录规则时用 `.agents/rules/*.md`：须含合法 YAML `trigger: always_on/model_decision/glob/manual`（缺项静默丢弃；只扫直接子文件），内联用 `@` + `[label](relpath)`（全局禁写连字符面量以防 `rules.go` 解析报错）。仓根 `GEMINI.md` 的 `@AGENTS.md` 仅作历史兼容（本机不使用独立 Gemini CLI；Antigravity 用 App 与 `agy` CLI，独立 Gemini 仅用 Gemini App）。
- 官方限额：单文件 24,000 bytes（展开后），全局+`always_on` 合计 20,000 tokens；本仓另保 12,000 字符旧兼容与 16 KiB/130 行预算。
### B.2 诊断与强制
- 用 CLI help、规则面板和新会话核对加载；不可观察记 `platform_na`。
- `@` 仅引仓内受控规则，禁引凭据、私有状态或仓外文件。
- 权限与危险操作交宿主 policy/hooks/CI；GEMINI.md 只写行为与验收。额度耗尽即停，不重试换号；仅阶段末按需建议 `/compact`，不按轮次强行阻断对话。
### B.3 回退
- `.agents/rules/` 或 `@` 不可用时保留根 `AGENTS.md` 与兼容文件，不将未验路径升为 `host_loaded`。
