## B. Antigravity 平台差异
<!-- verified: 2026-10-25 | antigravity.google/docs/rules | 当前文档；本机版本限制需单独核验 -->
### B.1 加载链
- 受管全局真源投影到 `~/.gemini/GEMINI.md`；宿主也读取 `~/.gemini/` 及其 `config/` 中的 AGENTS.md/GEMINI.md 和全局 rules，额外文件可能叠加规则，不能仅凭受管文件相等证明整个加载面。
- 宿主原生沿文件目录到 workspace 根读取 `AGENTS.md`/`GEMINI.md`、`.agents/` 同名文件及 `.agents/rules/*.md`；仓根已有 `AGENTS.md` 时直接依赖原生读取，**禁止**再保留 `.agents/rules/00-project.md` 内联副本（否则会与根 `AGENTS.md` 双倍注入）。仅在确需独立条件/子目录规则时使用 `.agents/rules/*.md`：须含合法 YAML `trigger: always_on/model_decision/glob/manual`，内联用 `@` 加 `[label](relpath)` 链接语法（裸 `@` 加路径仅引用不内联；全局文件内禁写连字符面量，避免 `rules.go` 每次工具调用都按 `~/.gemini/` 解析相对路径报错）。仓根 `GEMINI.md` 的 `@AGENTS.md` 保留作 Gemini CLI 兼容引用，不据此证明 Antigravity 已内联。
- 当前官方限制为单文件 24,000 bytes（展开内联后），全局与 `always_on` 合计 20,000 tokens，超预算可降级为按需读取；本仓另保留 12,000 字符旧版兼容预算及 16 KiB/130 行项目预算，不将兼容预算称为当前宿主硬限。根规则保持短小，低频说明下沉现有文档。
- `.agents/rules/*.md` 缺 frontmatter 或 trigger 非 `always_on/model_decision/glob/manual` 会被静默丢弃；model_decision 需 description，glob 需 globs/glob。规则目录只扫描直接子文件；条件规则和显式登记以宿主设置为准，文件存在不等于已加载。
### B.2 诊断与强制
- 最小诊断用当前 Antigravity/CLI help 与规则面板；优先新 workspace 会话核对实际加载，不可观察时按 `platform_na` 记替代证据与复测条件。
- `@` 引用仅限受控、仓库内、可审查的规则承接；禁引凭据、私有状态、网络内容或仓外未审查文件。
- 权限与危险操作用宿主 approval/policy、hooks、checkpoint/restore 或 CI；GEMINI.md 只写行为与验收。查证先定位再读取：按可用工具用原生搜索或只读 `rg` 等命令返回匹配位置，再用 `read_file` 的 `StartLine/EndLine` 读取必要片段；`run_command` 探查须过滤或截断输出（如 `rg -m`、`Select-Object -First`），避免单次 stdout 灌入大量原文；不要用连续通读大文件代替搜索，也不为避免 shell 而改为批量整文件读取。委派按 A.2/B.2 的独立切片与收益判断，不以文件数量自动触发；不以 token 阈值或每轮压缩代替修复输入膨胀。涉及凭据/认证/远端日志的探查合并为单次脱敏执行。
- 改规则后需新会话或宿主 reload/refresh 复核；静态一致最多证明 `repo_verified/filesystem_projected`。
- 未经当前任务授权不重启/停止/杀掉/启动 Antigravity，不改账号、provider、模型、权限、会话或 MCP。
### B.3 回退
- `.agents/rules/` 或 `@` 不可用时保留项目根 `AGENTS.md` 与兼容文件，不把未验证回退路径升级为 `host_loaded`。
