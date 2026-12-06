# Antigravity 命令安全守卫（PreToolUse guard）

**状态**: v2.4（2026-12-06 更新） | **真源**: [assets/antigravity-hooks/pre-tool-safety.ps1](../../assets/antigravity-hooks/pre-tool-safety.ps1) | **部署**: [scripts/deploy-antigravity-hook.ps1](../../scripts/deploy-antigravity-hook.ps1)

## 1. 它是什么

Antigravity（Google agent IDE）在 Windows 上的 `PreToolUse` hook（`~/.gemini/config/hooks.json` 的 `safety-guard` 项，matcher=`run_command`），用 PowerShell 7 AST 静态分析每条 `run_command`，输出 `allow/deny/ask` 决策。存在理由：AG 原生权限规则在 Windows 上对不可解析命令仅 exact 匹配（官方 /docs/permissions），多行 pwsh 载荷正则闸失效；本 hook 保留多行/编码嵌套灾难命令的确定性 `deny` 闸门与完整审计。判定是纯静态分析，从不执行被检命令。

## 2. 分级机制（v2）

| 层级 | 判定 | 覆盖 |
|---|---|---|
| 灾难 | `deny`（硬拦） | diskpart、format 盘符、rm -rf 根目录 |
| 作用域内降级 | `allow`（审计后放行） | git 破坏类（reset --hard/clean -f/branch -D/checkout -- .，`git push --force` 永不降级）与递归删除，仅当：cwd/`-C` 目标/删除目标全部落在 **scratch 作用域**（`$env:TEMP`、`~/.gemini/antigravity/brain`、`~/.gemini/antigravity/scratch`、含 `.ag-scratch-authorized` 标记的目录）；或删除目标是 **workspace 内构建构件**（node_modules/dist/__pycache__ 等 18 类） |
| 危险 | `ask`（尊重 Always-Allow 缓存；全局 `command(*)` 下不再弹窗，关闭 `command(*)` 时可选选项 2/3） | 作用域外的 git 破坏类、递归删除、force push、iex/`& $var` 动态调用、curl|bash 式 cradle、HKLM/HKU 注册表写、sc config/delete、schtasks 写、shutdown/bcdedit、Machine 级 execution-policy |
| 不可静态分析 | `ask`（尊重 Always-Allow 缓存） | 嵌套>4 的 wrapper、不可解码的 EncodedCommand、动态调用、守卫内部异常、payload 损坏，以及含编码/混淆标记（`-EncodedCommand`/`-enc`/`-ec`/`FromBase64String`）或 `cmd /c` 嵌套 `pwsh` 的不可解析命令；无危险/混淆标记的普通 PowerShell 语法/引号错误放行并记录 `unparseable-passthrough`（交宿主 `pwsh.exe` 自身直接报 `ParserError` 退出，避免无意义的确认弹窗） |

路径判定前先做 reparse 解析（junction/symlink 逐级 ResolveLinkTarget），junction 指向正式仓时不会被 scratch 前缀匹配骗过（契约测试有专例）。

## 3. 原生权限层配套（~/.gemini/config/config.json）

官方语义：hook `allow` 只是"委托默认策略"，**不压制原生 ask 规则**（rules always take precedence）。因此 2026-12-03 起原生 `globalPermissionGrants.ask` 收窄为 1 条（`git push --force` 兜底），9 条关键词 ask regex（git reset --hard / Remove-Item -Recurse 等）移除——这些类别由 hook 按上下文接管；`deny` 4 条灾难命令保留。回滚见 §5。

## 4. 本地白名单与审计

- **本地用户白名单**：`~/.gemini/config/hooks/guard-allowlist.txt`（测试可用 `AG_GUARD_ALLOWLIST` 重定向）。在未开启 `command(*)` 时可用于提前放行指定命令（v2.4 起全局 `command(*)` 下 `ask` 已直接放行）：
  - 空行与 `#` 开头注释行忽略；
  - 普通行或 `exact:<cmd>`：归一化空白后与完整命令精确匹配（防拼接追加恶意命令绕过）；
  - `regex:<pattern>`：对完整命令做正则匹配（建议用 `^...$` 锚定；非法正则自动忽略）；
  - **永不绕过 `deny` 灾难硬阻断**；命中时审计日志记 `note: "allowlist:<kind>:L<line>"`，删行即撤销。
- **审计**：每次判定追加 JSONL 到 `~/.gemini/config/hooks/guard-audit.jsonl`（5MB 轮转 `.old`），含时间戳、守卫版本、规则名、截断命令、cwd；写失败不影响判定。测试可用 `AG_GUARD_AUDIT_LOG` 环境变量重定向。

## 5. 部署与回滚

```powershell
# 核对漂移（只读）
pwsh -File scripts/deploy-antigravity-hook.ps1 -Check
# 部署（自动时间戳备份 + 哈希核对 + hooks.json 接线检查）
pwsh -File scripts/deploy-antigravity-hook.ps1
# 回滚脚本到最近备份（下一条命令即生效，无需重启 AG）
pwsh -File scripts/deploy-antigravity-hook.ps1 -Rollback
```

- 一键全关：`~/.gemini/config/hooks.json` 的 `safety-guard` 加 `"enabled": false`（官方开关）。
- config.json ask 收窄回滚：恢复 `~/.gemini/config/config.json.bak-20261203-guard-v2`（需关闭 AG 后写，language_server 运行中会覆写），或 Settings UI 逐条加回。
- 契约测试：`tests/run.ps1 -TestPath tests/Unit/AntigravityGuardContract.Tests.ps1`（11 个 `It` 块：矩阵 + 场景 + 语法错放行/混淆拦截 + `-Force`/单引号/通用参数回归 + UTF-8/BOM/嵌套 ScriptBlock 回归 + 本地白名单与 `deny` 不可绕过回归，junction/标记预授权/可撤销性含专项）。改守卫必跑。

## 6. 已知边界

- stdin/stdout 采用原始 UTF-8 字节读写（忽略 Windows 控制台 CP936 代码页、剥离可选 UTF-8 BOM；非法 UTF-8 字节返回 `ask` 并记录 `payload-parse-error`）。

- MSYS 风格路径（`/c/Users/...`）作删除目标时不参与降级（保守方向=仍弹窗）；git 内部状态（reflog 可恢复性）无法静态判定，用作用域≈可抛弃性近似。
- `.ag-scratch-authorized` 是显式预授权通道：内容建议写日期+用途，删文件即撤销。
- 原生层 exact 匹配限制（官方）：Windows 单行简单命令 native regex 有效，多行载荷只有本 hook 保护——勿移除 hooks.json 接线。
- 交付包 `artifacts/deliveries/v2026.11.29.2` 内含旧版守卫快照（pre-wrapper-fix），历史冻结不动；新机迁移应改用本部署脚本。
