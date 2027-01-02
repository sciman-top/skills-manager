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

可选宿主通过 `--zcode-user-root`、`--antigravity-user-root`、`--workbuddy-user-root`、`--dsh-user-root` 指定既有用户规则目录。WorkBuddy 优先采用环境变量（`WORKBUDDY_CONFIG_DIR` / `CODEBUDDY_CONFIG_DIR`）选择的根，否则按 `.workbuddy-ai` → `.workbuddy` → `.codebuddy` 顺序采用已有目录，且默认根下存在另一版本（CN/国际版）时自动触发 peer 发现/投影；DeepSeek Harness 优先采用 `$DSH_HOME`（环境变量指向不存在目录时报错），未设置时默认采用已存在的 `~/.dsh`；选定根目录存在即可启用，不要求预先存在规则文件，也不自动创建根目录。apply、resume 和 rollback 必须提供与 plan/receipt 相同的根目录。
WorkBuddy 国内版与国际版必须视为两个独立投影实例：分别使用 `--workbuddy-user-root ~/.workbuddy` 与 `--workbuddy-user-root ~/.workbuddy-ai` 生成各自 plan、receipt、backup 和 rollback（显式指定 `--workbuddy-user-root` 时不触发自动 peer 发现）；一个根的成功不代表另一个根已投影或已加载。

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

执行面沿用宿主原生选择：规则不固定子代理、模型、effort 或执行合同，也不写宿主的 `agents` 目录。冷技能路由（`capability-router`）与项目侧代理桥接均已退休；文件投影、新会话加载和自然流量验收仍须分别记录。

项目根 `AGENTS.md` 由每个仓库独立维护：Claude 用 `CLAUDE.md` 的 `@AGENTS.md` 承接，Antigravity 原生读取 `AGENTS.md`（禁止保留 `.agents/rules/00-project.md` 副本）。各宿主的详细加载链与限制均以 `platforms/<host>.md` 为唯一真源，本节不复述。

用户级宿主差异的唯一事实源是 `platforms/<host>.md` 的 B 节（六份宿主文件的生成源）：Claude Desktop Code tab 与本机配置的关系见 `claude.md`；Codex Personalization/Work Web 不互投见 `codex.md`；ZCode 嵌套规则边界见 `zcode.md`；dsh 全局链、共享槽、64 KiB 预算与沙箱/审批强制面见 `dsh.md`。本节不再复述这些事实，避免双写漂移。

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

若目标仓存在未提交业务改动，核对 `git diff --cached --name-only` 为空后仅用显式路径 `git add -- AGENTS.md CLAUDE.md GEMINI.md` 单独提交规则变更，不混入业务文件。跨仓 CI 健康巡检使用本机工具目录中的 `Get-CiStatus.ps1`（不随控制仓分发）。
