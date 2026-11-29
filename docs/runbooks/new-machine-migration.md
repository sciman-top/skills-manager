# 新机配置复现 Runbook

**定位**：在一台新电脑（或重置后的机器）上复现本机全部宿主配置：提示词（全局规则 + 项目契约）、记忆、技能、MCP、插件与凭据。分发形态是「资料包 + 提示词」：资料包 = 私用全量快照 + 非受管面离线包；提示词 = §6 的迁移提示词，发给新机首个 AI 会话执行。
**边界**：本篇管冷启动整机复现；两台机器间的日常增量同步见 [dual-machine-rule-sync.md](dual-machine-rule-sync.md)；交付物格式见 [INSTALLATION_AND_MIGRATION.md](../INSTALLATION_AND_MIGRATION.md)。规则投影细节（plan/apply/回滚）与 host_loaded 探针方法复用 dual-machine-rule-sync.md §3–§4，本篇不复制为第二真源。
**核实日期**：2026-11-29（首版；钉值随宿主版本与账号状态演进，使用前逐项核对）。

## 1. 不可逾越的红线
- 宿主目录（`~/.codex`、`~/.claude`、`~/.zcode`、`~/.gemini`、`~/.workbuddy-ai`、`~/.dsh`）禁止整目录手拷：提示词与技能必须经受管投影（`global-rules-apply`、`构建生效`），保住 receipt/回滚链与预算校验。快照"不自动覆盖宿主已生效全局规则"是有意设计。
- 快照与 `MIGRATION-MCP-CREDENTIALS.json` 是明文凭据：只走局域网直拷/U 盘，禁公共网盘、公共 Release、任何云同步。
- 网络层先行：v2rayN 沿用旧机同一出口节点，不换出口/UA；live 探测失败 fail-closed 不重试；敏感账号（WorkBuddy/Antigravity/ChatGPT）双机并发活跃前先确认并存策略。
- `audit-targets.local.json` 是本机覆盖，永不提交、永不同步；新机重新扫描生成。

## 2. 旧机装配资料包
1. `.\scripts\release\build-release.ps1 -Version <version>`，再 `.\skills.ps1 迁移 --mode private-all --version <version>`；产物在 `artifacts/deliveries/<version>/private-snapshot/`（含完整 `agent/`、物化来源、`rules/global/`、MCP `env`/`headers` 明文 companion）。快照不含 Git 历史，仓库另走 clone。
2. 非受管面离线包（手工收集，与快照同介质）：按 §5 清单收集宿主目录/文件，另含 `~/.zcode/cli/memories/` 整目录与 T3 mint 脚本（`~/mcp-t3-backup-20261128/`）。

## 3. 新机基础层（人工一次性）
- 工具链：pwsh 7、git、node、corepack pnpm@11.28.5（dsh 桌面用）、gh CLI。
- 宿主 App：ZCode、Codex、Antigravity、WorkBuddy（仅 CN 版，intl 已退役勿装回）、dsh、T3 CLI；claude 可选。
- v2rayN 就绪并沿用同一出口节点 → 逐宿主登录 → `gh auth login` → clone 控制仓与 vps-ssh-launcher（Codex 模型目录/压缩阈值契约与校验脚本所在仓）→ 解压快照。

## 4. 控制面恢复执行序（新机）
按序执行，证据先于断言：
1. 快照目录 `.\skills.ps1 migration-apply`（暂不动宿主 MCP 加 `--skip-mcp`）。`migration-apply`/`doctor --strict` 只证明 repo/filesystem 层，不得外推 `host_loaded`。
2. `pwsh -NoProfile -File build.ps1`；`.\skills.ps1 global-rules-check` 应 `pass=True, findings=0`。
3. `global-rules-plan --out reports/global-rule-projection/plan.json` → 用 plan 输出的 `apply.required_token` 执行 `global-rules-apply`（六宿主槽位）；中断后仅可用同一 plan、receipt、roots 加 `--resume` 续跑；重跑 check 留证。
4. `.\skills.ps1 构建生效 -DryRun` 预演写集 → 确认后实投技能/MCP，收 receipt。
5. `~/.zcode/cli/memories/` 整拷到位（同路径同哈希，勿改内容）。
6. `.\skills.ps1 审查目标 扫描` 重新发现目标仓，生成新机 `audit-targets.local.json`（缺失目录保留登记默认禁用）。

## 5. 逐宿主非受管面清单（钉值）
投影面之外、必须手工恢复的状态：

| 宿主 | 手工项 |
| --- | --- |
| zcode | App + login；`~/.zcode/cli/config.json` 对齐 enabledPlugins（android-emulator=false、computer-use 保留）与 mcp.servers（不在 skills.json 管辖）；memory 走 §4.5 |
| codex | 安装 + apikey auth；config.toml 交投影接管，勿手拷；压缩阈值钉值（真源与校验= vps-ssh-launcher `docs/runbooks/codex-model-catalog-change.md`）：`cockpit-model-catalog.json` + `cockpit-model-catalog.meta.json` 成对拷（hash 须一致）、`.cockpit-experimental-model-catalog-config.json`（version=4 + migrations 标记，整拷连带默认推理档/展示名）、`.cockpit-experimental-model-catalog-enabled` 与 `.cockpit-experimental-model-catalog-user-customized` 两标记；Cockpit「实验性模型管理」开关保持开启（关闭=按设计删编辑器/标记/受管目录，2026-11-28 钉值丢失根因）；`config.toml` 顶层不得出现 `model_context_window`/`model_auto_compact_token_limit`；恢复后跑 `verify-codex-model-context.ps1` + `cockpit_model_catalog_context.py` 双校验，`CONTEXT_VERIFY=PASS` 后重启 desktop |
| Antigravity | `~/.gemini/config/config.json` EAGER + read_url(*) + url(*)；deny/ask disk 护栏；代理 DLL v2.4 链（主副本 port=10808，ensure 自愈源=主副本）；`ui.load_notify=none` 双 config + ensure 指纹 ui_notify 守护；汉化=官方扩展路线 zh-cn 1.106.0（asar 路线已废弃勿重开）；Cockpit Tools 整拷 `~/.antigravity_cockpit`（webdav_sync 关、debugLogs 关、UI 代理 127.0.0.1:10808） |
| workbuddy | 仅 CN 版；登录；T3 双面 `~/.workbuddy/mcp.json` + `~/.codebuddy/.mcp.json`（serverUrl + headers）；`~/.codebuddy` 应用数据随包 |
| dsh | 桌面 = Electron 独占 CLI 永拒 → 手工 deps + bundles + corepack pnpm@11.28.5；插件面以 `.dsh/profiles/` 整拷为准（package.json/pnpm-workspace/cordis 补丁 + node_modules 随包），不按历史钉值重装——dsh-ops/task-board 已不在役（2026-11-29 盘面实勘，desktop 实装 thinking-levels 4.6.0/at-file/diff-approval/free-search/smart-compaction）；整拷 `.dsh/` 时排除 `AGENTS.md`（走 global-rules-apply）与 `dsh-runtimes/`（App 安装再生）；Bearer key 凭据在 `.dsh/.credentials.yaml` |
| T3 | CLI 安装；复用现有 4 个独立 token（自 mint 时点约 30 天有效）；到期用 mint 脚本轮换；勿登记 target、勿用 transport 键、勿走受管 MCP |
| claude（可选） | relay 接线：provider-profiles + relay-token（deny 自护，勿读值）；settings `model="haiku"` 别名面 |

## 6. 迁移提示词（发给新机首个 AI 会话）
clone 后文档已在位，提示词只做执行序骨架并内联红线，细节以两篇 runbook 为准：

```text
角色：为新机器复现 skills-manager 控制面宿主配置。先读 docs/runbooks/new-machine-migration.md（全篇）与 docs/runbooks/dual-machine-rule-sync.md §3–§4，然后按序执行，证据先于断言。
1. 按 new-machine-migration.md §4 执行控制面恢复（migration-apply → build → global-rules plan/apply → 构建生效 -DryRun 预演后实投 → memory 整拷 → 审查目标扫描）。
2. 按 §5 清单逐宿主恢复非受管面，钉值不动，逐项留证。
3. 按 dual-machine-rule-sync.md §4 逐宿主 host_loaded 探针；filesystem_projected 不外推 host_loaded，live_accepted 留自然验收；无入口宿主按 platform_na 留痕（原因/替代验证/复测条件），不为获取证据改账号、重启宿主或重复重试。
红线（内联遵守）：禁整目录手拷 ~/.codex、~/.claude、~/.zcode、~/.gemini、~/.workbuddy-ai、~/.dsh 宿主状态；凭据只经离线介质；同一出口节点、不换 UA、live 探测失败 fail-closed 不重试；敏感账号双机并发活跃前先问；不回退用户/并发改动，来源不明先停；不合并依赖、不写第二规则面。
收口：报告验证命令与结果、未验证项、Removed: N/A。
```

## 7. 验收与证据
- `doctor`；逐宿主 fresh 会话 host_loaded 探针（方法与探针原文见 dual-machine-rule-sync.md §4）。
- 收口报告写明：验证命令与结果、未验证项、`Removed:` 行（常规迁移写 `N/A`）。
- 回滚：规则面 `global-rules-rollback --receipt ... --token <receipt.rollback.required_token>`；仓内变更 `git revert` 对应切片。
