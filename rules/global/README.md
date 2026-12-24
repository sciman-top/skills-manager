# 全局规则维护

`common.md` 是共同规则的唯一源，包含 `1/A/C/D` 节和独立一行的 `{{PLATFORM}}` 占位符。`platforms/<host>.md` 只保存该宿主的 B 节。发布版本与日期在共同源中维护。

`build.ps1` 确定性生成 Codex、Claude、ZCode、Antigravity、WorkBuddy 和 DeepSeek Harness 的宿主文件，同时生成 `skills.ps1`。全部输入先完成结构和预算校验，再写入生成文件；`build.ps1 -Check` 只读检查漂移。

```powershell
./build.ps1
./build.ps1 -Check
./skills.ps1 global-rules-check --json
./skills.ps1 global-rules-plan --out reports/global-rule-projection/plan.json --json
./skills.ps1 global-rules-apply --plan reports/global-rule-projection/plan.json --token <plan-token> --out reports/global-rule-projection/receipt.json --json
```

可选宿主通过 `--zcode-user-root`、`--antigravity-user-root`、`--workbuddy-user-root`、`--dsh-user-root` 指定既有用户规则目录。WorkBuddy 优先采用环境变量选择的根，否则采用已有 `.workbuddy-ai` 或 `.codebuddy`；DeepSeek Harness 优先采用 `$DSH_HOME`（环境变量指向不存在目录时报错），未设置时默认采用已存在的 `~/.dsh`；选定根目录存在即可启用，不要求预先存在规则文件，也不自动创建根目录。apply、resume 和 rollback 必须提供与 plan/receipt 相同的根目录。
WorkBuddy 国内版与国际版必须视为两个独立投影实例：分别使用 `--workbuddy-user-root ~/.workbuddy` 与 `--workbuddy-user-root ~/.workbuddy-ai` 生成各自 plan、receipt、backup 和 rollback；一个根的成功不代表另一个根已投影或已加载。

`global-rules-check` 检查 WorkBuddy 时可通过 `--workbuddy-user-root` 显式指定用户根。

投影只写约定的宿主规则文件，保留 source/target hash、token、备份和回滚 receipt。文件相等最多证明 `filesystem_projected`；加载与实际验收仍需独立宿主证据。

### 预算与排查

本仓使用 16 KiB/130 行的保守预算，并为 Antigravity 保留 12,000 字符的旧版兼容预算。JSON 的 `host_char_limit` 沿用该兼容口径。2026-10-25 查阅的 [Antigravity Rules](https://antigravity.google/docs/rules) 给出展开内联后单文件 24,000 bytes、全局与 `always_on` 合计 20,000 tokens。确认实际加载仍需宿主证据。

如果用例 `retains the conservative Antigravity compatibility ceiling` 在检查 `16384` 时失败，先看测试填充到 12,001 字符后的 UTF-8 字节数。填充样本须小于 16 KiB，才能独立验证字符上限。规则增长导致样本越界时，先检查 `common.md` 与 `platforms/antigravity.md` 是否有可精简的措辞。案例见 [PR #249](https://github.com/sciman-top/skills-manager/pull/249)。

从仓库根目录运行该用例。

```powershell
pwsh -NoProfile -File tests/run.ps1 -TestPath tests/Unit/GlobalRuleProjection.Tests.ps1 -TestName '*retains the conservative Antigravity compatibility ceiling*'
```

### 宿主边界

执行面沿用宿主原生选择：规则只声明冷发现、读取授权与依赖闭包，不固定子代理、模型、effort 或执行合同，也不写宿主的 `agents` 目录。项目侧代理桥接与执行许可已退休；文件投影、新会话加载和自然流量验收仍须分别记录。

项目根 `AGENTS.md` 继续由每个仓库独立维护。Claude 用 `CLAUDE.md` 的 `@AGENTS.md` 引用承接；Antigravity 原生读取 `AGENTS.md`，仓根已有 `AGENTS.md` 时**禁止**保留 `.agents/rules/00-project.md` 内联副本（否则会双倍注入）。仅在确需独立条件规则目录时使用 `.agents/rules/*.md`，必须包含合法 `trigger: always_on/model_decision/glob/manual` 前言，内联用 `@[label](relpath)` 语法（例如在项目 `.agents/rules/*.md` 内写指向 `../../AGENTS.md` 的链接；全局 `GEMINI.md` 内勿写字面 `@../../AGENTS.md` 示例，以免宿主 `rules.go` 相对 `~/.gemini/` 误解析 `C:\Users\AGENTS.md`）；裸 `@文件` 只表示路径引用。依据：[Antigravity Rules](https://antigravity.google/docs/rules)（2026-10-08 读取）与本机 Antigravity 实测。WorkBuddy 静态报告列出候选文件、遮蔽和独立目录组，明确未检查的仓外祖先、imports、解析及条件激活，不宣称完整加载。已退役的旧 `~/.codebuddy` 目录（无活跃 `CODEBUDDY.md/.mdc` 且存在 `CODEBUDDY.md.retired*` 标记）不再作为活跃 peer 触发误报。

Claude Desktop 的 Code tab 使用 Claude Code 本机规则；普通 Chat 与 Cowork 的 Customize instructions 是独立 profile 配置，不属于本文件投影。依据：[Claude Code memory](https://code.claude.com/docs/en/memory)、[Claude Desktop](https://code.claude.com/docs/en/desktop)（2026-10-17 读取）。

Codex 的本机 `AGENTS.md`、ChatGPT Personalization 与 Work Web instructions 分属不同配置面，不因本机投影而自动互投。ZCode 仅自动拼接用户全局与当前 Workspace 根 `AGENTS.md`，不展开嵌套规则或 import；子目录的必要边界应在根规则给出按需读取入口。依据：[Codex instructions](https://developers.openai.com/codex/guides/agents-md)、[ZCode Agent](https://zcode.z.ai/cn/docs/agents)（2026-10-25 读取）。

DeepSeek Harness（dsh）的用户全局链按序加载 `~/.dsh/AGENTS.md` 与共享槽 `~/.agents/AGENTS.md`（64 KiB/链独立预算）；本仓只投影前者，共享槽保持空缺——内容不同的文件不去重会双渲染，宿主专属差异入共享槽会泄漏给其它读取方。项目链由 dsh 原生消费各仓 `AGENTS.md`（`.git` 根向下逐层 + `AGENTS.local.md` 叠加），目标仓无需新增适配器；技能面经既有 `~/.agents/skills` 投影天然覆盖，不注册独立 skills target 以免双载。宿主无 hooks 机制：确定性强制面是沙箱模式（部署默认 fail-closed `read-only`）与审批策略（`ask`/`never`，缺应答器以拒绝方式关闭），`/permission` 预设捆绑两旋钮；`/plan` 计划模式仅引导非强制。契约依据：dsh 内置插件文档 `@deepseek-ai/dsh-agent-instructions`、`@deepseek-ai/dsh-skill-filesystem` 与 `@deepseek-ai/dsh-permission-presets` 等（安装包 app.asar 提取，2026-11-05/06 读取）；官方仓 [deepseek-ai/deepseek-harness](https://github.com/deepseek-ai/deepseek-harness)（2026-11-06 读取；developer preview，契约可能随版变更）。

### 跨仓复核与漂移巡检

`common.md` 升级版本号后，按 C.1 须同批次核对全部目标仓的 `AGENTS.md`（不含只读外置目录 `external`），防止出现版本号滞后、缺失最小适配器（`CLAUDE.md` / `GEMINI.md`）或残留 Antigravity 违规双加载副本（`.agents/rules/00-project.md`）。先运行以下只读巡检定位偏差，再逐仓更新并以 `./skills.ps1 rule-audit --repo <repo> --json` 复核：

```powershell
Get-ChildItem 'D:\CODE' -Directory | Where-Object { $_.Name -ne 'external' } | ForEach-Object {
  $p = $_.FullName; $a = Join-Path $p 'AGENTS.md'
  [PSCustomObject]@{
    Repo   = $_.Name
    Lines  = if (Test-Path $a) { (Get-Content $a).Count } else { 0 }
    Rev    = if (Test-Path $a) { (Select-String -Path $a -Pattern '全局规则复核.*' | Select-Object -First 1).Matches.Value } else { '' }
    CLAUDE = Test-Path (Join-Path $p 'CLAUDE.md')
    GEMINI = Test-Path (Join-Path $p 'GEMINI.md')
    Dup00  = Test-Path (Join-Path $p '.agents\rules\00-project.md')
  }
} | Format-Table -AutoSize
```

若目标仓存在未提交业务改动，核对 `git diff --cached --name-only` 为空后仅用显式路径 `git add -- AGENTS.md CLAUDE.md GEMINI.md` 单独提交规则变更，不混入业务文件。

同一轮顺手核对各仓 CI 健康：`pwsh -NoProfile -File docs/hygiene-forensics/Get-CiStatus.ps1 -RepoPath <repo> -Commits 10`。同一检查在连续多个提交上失败即门禁已失效（之后每个提交都静默继承红），巡检报告须列出并按父提交归因，不得因「不是本轮引起」略过。只由 PR 事件触发的仓（如本仓）在分支提交上没有检查记录，以已合并 PR 的检查为准。
