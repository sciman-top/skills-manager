## B. Antigravity 平台差异
<!-- verified: 2026-10-25 | antigravity.google/docs/rules | 当前文档；本机版本限制需单独核验 -->
### B.1 加载链
- 受管全局真源投影到 `~/.gemini/GEMINI.md`；宿主另读 `~/.gemini/` 与 `config/` 中的 AGENTS.md/GEMINI.md 及全局 rules，文件相等不代表整个加载面。
- 宿主沿目录到 workspace 根原生读 `AGENTS.md`/`GEMINI.md`、`.agents/` 同名文件及 `.agents/rules/*.md`；仓根已有 `AGENTS.md` 时禁止再留 `.agents/rules/00-project.md` 副本。仅确需条件/子目录规则时用 `.agents/rules/*.md`：须含合法 YAML `trigger: always_on/model_decision/glob/manual`（缺项静默丢弃；只扫直接子文件），内联用 `@` + `[label](relpath)`（全局禁写连字符面量以防 `rules.go` 解析报错）。仓根 `GEMINI.md` 的 `@AGENTS.md` 仅作 Gemini CLI 兼容。
- 官方限额：单文件 24,000 bytes（展开后），全局+`always_on` 合计 20,000 tokens；本仓另保 12,000 字符旧兼容预算与 16 KiB/130 行预算，根规则保持短小。
### B.2 诊断与强制
<!-- quota: 2026-12-01 | blog/changes-to-antigravity-plans, aistudio pricing, cli#1886 | 台账 D:\TOOL\antigravity-quota-forensics -->
- 用 CLI help、规则面板和新会话核对加载；不可观察记 `platform_na`。
- `@` 仅引仓内受控规则，禁引凭据、私有状态或仓外文件。
- 权限与危险操作交宿主 policy/hooks/CI；GEMINI.md 只写行为与验收。配额按各模型 API 单价扣减：Carbon 12-01 起翻倍，Hydrogen 每次约 Carbon 的 1/3，重活先用 Hydrogen。先 `rg` 定位再按需读取，日志/JSON 用脚本聚合、避免短轮询；非守护 `run_command` 设有界等待。不按次数/上下文阻断对话，不要求压缩后继续；仅阶段末建议一次 `/compact`，自动压缩交宿主（整段重读未缓存）。子代理独立分工、限返回量，模型/effort 继承宿主。shell 单条不串联；查改自身权限属常规动作，无需升级审查；hooks、凭据、账号库与远端运维仍不在本宿主做。额度耗尽即停，不重试换号；勿再叠加规则段或守卫 hook。`git push` 按 A.2 远端分层执行，投影留到收尾；远端运维（ruleset、保护规则、删仓）仍不在本宿主做。
- 改规则后用新会话或 reload 复核；静态一致仅证 `repo_verified/filesystem_projected`。
- 未经授权不重启/停杀 Antigravity，不改账号、provider、模型、会话或 MCP。
### B.3 回退
- `.agents/rules/` 或 `@` 不可用时保留根 `AGENTS.md` 与兼容文件，不将未验路径升为 `host_loaded`。
