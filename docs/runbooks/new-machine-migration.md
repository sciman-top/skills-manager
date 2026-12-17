# 新机配置复现 Runbook

**定位**：在一台新电脑（或重置后的机器）上复现本机全部宿主配置：提示词（全局规则 + 项目契约）、记忆、技能、MCP、插件与凭据。分发形态是「资料包 + 提示词」：资料包 = 私用全量快照 + 非受管面离线包；提示词 = §6 的迁移提示词，发给新机首个 AI 会话执行。
**边界**：本篇管冷启动整机复现；两台机器间的日常增量同步见 [dual-machine-rule-sync.md](dual-machine-rule-sync.md)；交付物格式见 [INSTALLATION_AND_MIGRATION.md](../INSTALLATION_AND_MIGRATION.md)。规则投影细节（plan/apply/回滚）与 host_loaded 探针方法复用 dual-machine-rule-sync.md §3–§4，本篇不复制为第二真源。
**核实日期**：2026-12-18（按当前源码与本机实测复核；钉值随宿主版本与账号状态演进，使用前逐项核对）。

## 1. 不可逾越的红线
- 宿主目录（`~/.codex`、`~/.claude`、`~/.zcode`、`~/.gemini`、`~/.workbuddy-ai`、`~/.dsh`）禁止整目录手拷：提示词与技能必须经受管投影（`global-rules-apply`、`构建生效`），保住 receipt/回滚链与预算校验。快照"不自动覆盖宿主已生效全局规则"是有意设计。
- 快照与 `MIGRATION-MCP-CREDENTIALS.json` 是明文凭据：只走局域网直拷/U 盘，禁公共网盘、公共 Release、任何云同步。
- 网络与凭据隔离先行：v2rayN 沿用旧机同一固定出口节点（禁负载均衡/自动切节点、阻断 UDP/443 QUIC、`DomainStrategy=IPIfNonMatch` 禁留 `AsIs` 以防未收录国内新域名绕海外、仅留单源计划任务自启并清 `HKCU\...\Run` 重复项），不换出口/UA；禁设全局 `ALL_PROXY`（仅留 `HTTP_PROXY`/`HTTPS_PROXY` + 统一 `NO_PROXY` 防跨运行时冲突）；`NO_PROXY`、Windows `ProxyOverride`（避 `;;` 拼写错）与 v2rayN `SystemProxyExceptions` 显式放行国内 AI 及自建中转域名（`trae.cn / marscode.cn / volces.com / volcengine.com / volcengineapi.com / bytedance.com / bigmodel.cn / zhipuai.cn / z.ai / chatglm.cn / workbuddy / codebuddy / lkeap.cloud.tencent.com / myqcloud.com / tencent.com / qq.com / weixin.qq.com` 及自建中转主机）；用户级环境变量禁放通用 `GEMINI_API_KEY` / `OPENAI_BASE_URL`（项目私有 Key 用专属变量名如 `PHYSICSVIZLAB_GEMINI_API_KEY` 隔离）；live 探测失败 fail-closed 不重试；两台电脑同出口**轮流**使用同一海外 OAuth 账号时各自原生登录、不互拷 Token 文件，禁止双机并发活跃。
- `audit-targets.local.json` 是本机覆盖，永不提交、永不同步；新机按实际路径编写覆盖后再扫描，扫描不会自动发现目录或生成该文件。

## 2. 旧机装配资料包
1. `.\scripts\release\build-release.ps1 -Version <version>`，再 `.\skills.ps1 迁移 --mode private-all --version <version>`；产物在 `artifacts/deliveries/<version>/private-snapshot/`（含完整 `agent/`、物化来源、`rules/global/`、MCP `env`/`headers` 明文 companion）。快照不含 Git 历史，仓库另走 clone。
2. 非受管面离线包（手工收集，与快照同介质）：按 §5 清单收集宿主目录/文件，另含 `~/.zcode/cli/memories/` 整目录、`~/.t3/workflows/` 工作流定义及经脱敏审查的 T3 provider/运行设置。旧 T3 mint 脚本（`~/mcp-t3-backup-20261128/`）仅作历史参考，不携旧 bearer token 作为新机默认凭据。

## 3. 新机基础层（人工一次性）
- 工具链：pwsh 7、git、node、corepack pnpm@11.28.5（dsh 桌面用）、gh CLI。
- 宿主 App：ZCode、Codex、Antigravity、WorkBuddy（仅 CN 版，intl 已退役勿装回）、dsh、T3 CLI；claude 可选。
- v2rayN 就绪并沿用同一出口节点 → 逐宿主登录 → `gh auth login` → clone 控制仓与 vps-ssh-launcher（Codex 模型目录/压缩阈值契约与校验脚本所在仓）→ 解压快照。

## 4. 控制面恢复执行序（新机）
按序执行，证据先于断言。以下区分 clone 控制仓与解压快照目录，不混用两个根：
1. **首次外写之前**：记录控制仓 revision、快照 manifest/完整性与目标路径；备份将被写入的宿主配置、技能槽及现有链接目标。先在预定长期保留的源目录运行 `pwsh -NoProfile -File build.ps1`，再运行 `.\skills.ps1 构建生效 -DryRun` 预演技能写集；MCP 另用 `.\skills.ps1 同步MCP -DryRun` 预演。检查源配置中的旧用户名、绝对路径及新机账号差异。
2. **选择恢复入口**：常规开发真源使用 clone 控制仓，按其已审查配置恢复来源并完成最低门禁；宿主正式投影要求 clean Git commit。私用快照是恢复输入，不替代 Git 历史。`migration-apply` 没有 dry-run：它会恢复凭据、调用 `install.ps1 -Mode CurrentUser -SkipRebuildLocked`，进而 build 并执行 `构建生效`；`--skip-mcp` 只跳过显式 `同步MCP`，不会跳过技能外写。不得先运行它再补做预演。
   默认在恢复凭据前检查投影来源；无 Git/dirty 来源会被阻断，需恢复凭据而将改脏配置的受管投影也须显式选择恢复路径。完成备份与写集预演并明确接受快照来源风险后，可执行 `migration-apply --allow-unverified-host-projection`（可叠加 `--skip-mcp`）；该选项沿用现有 `unverified_override`，不创建 Git 历史。保留结果中的 override 标记及投影 receipt，后续回到 clone 真源。未选择该路径时保留现场，不重复调用。新机完整迁移仍须按 §7 验收。
3. 在选定控制仓执行 `.\skills.ps1 global-rules-check`（应 `pass=True, findings=0`），按 dual-machine-rule-sync.md §3 的 plan/token/apply 流程投影全局规则，再重跑 check 留证。
4. 从已确认的长期源路径，按第 1 步预演的写集实投技能；需要时显式同步 MCP，保留输出、技能投影 receipt 与配置备份。核对宿主 junction/link 最终指向该源目录；若仍指向解压目录，不得删除、移动该目录。`migration-apply`、`doctor --strict` 与文件相等只证明 repo/filesystem 层，不得外推 `host_loaded`。
5. `~/.zcode/cli/memories/` 在备份新机现有内容后整拷到位（同路径同哈希，勿改内容）。
6. 在 clone 控制仓使用共享 `audit-targets.json`，按新机目录编写 `audit-targets.local.json` 的 `target_overrides`（仅已有目标名的 `path`/`enabled`；不存在的目录显式 `enabled=false`），再运行 `.\skills.ps1 审查目标 扫描`。该命令消费登记和本机覆盖，不搜索新目录、不生成覆盖文件；快照不保证携带共享目标登记。新增目标按现有登记流程审查。凭据不得进入公共 Git 提交。

## 5. 逐宿主非受管面清单（钉值）
投影面之外、必须手工恢复的状态：

| 宿主 | 手工项 |
| --- | --- |
| zcode | App + login；`~/.zcode/cli/config.json` 对齐 `plugins.enabledPlugins`（android-emulator=false、computer-use=false，2026-11-30 实勘）与 mcp.servers（不在 skills.json 管辖）；memory 走 §4.5 |
| codex | 安装 + apikey auth；`config.toml` 仅受管 skill/MCP 片段由投影维护，非受管 model/provider/features/权限/T3/hook 等仍由 Codex 自管（保持 `request_max_retries = 0`、`default_subagent_reasoning_effort = "medium"` 防重试风暴与子代理限流放大）；按项审查恢复旧机配置并校正新机路径，不整份覆盖新机配置；压缩阈值钉值（真源与校验= vps-ssh-launcher `docs/runbooks/codex-model-catalog-change.md`）：`cockpit-model-catalog.json` + `cockpit-model-catalog.meta.json` 成对拷（hash 须一致）、`.cockpit-experimental-model-catalog-config.json`（version=4 + migrations 标记，整拷连带默认推理档/展示名）、`.cockpit-experimental-model-catalog-enabled` 与 `.cockpit-experimental-model-catalog-user-customized` 两标记；Cockpit「实验性模型管理」开关保持开启（关闭=按设计删编辑器/标记/受管目录，2026-11-28 钉值丢失根因）；`config.toml` 顶层不得出现 `model_context_window`/`model_auto_compact_token_limit`；恢复后跑 `verify-codex-model-context.ps1` + `cockpit_model_catalog_context.py` 双校验，`CONTEXT_VERIFY=PASS` 后重启 desktop |
| Antigravity | `~/.gemini/config/config.json` EAGER + read_url(*) + url(*)；deny/ask disk 护栏；`44.9.1+` 已原生继承系统代理与 `HTTP_PROXY`/`HTTPS_PROXY`（无认证 `127.0.0.1:10808`），**退役代理 DLL v2.4 链与 `app.asar` 汉化注入**（保持原版无注入客户端、`AntigravityPatchesAutoRestore` 禁用；原 `ensure-patches.ps1` 仅作应急回退）；Cockpit Tools 整拷 `~/.antigravity_cockpit` 但须硬化防风控：`*_auto_refresh_minutes=-1`、`token_keeper_enabled=false`、`app_auto_launch_enabled=false`、`auto_switch_*_enabled=false`、`workbuddy_ai_share_sessions_on_switch=false`（防切号共享会话关联风控）、`antigravity_desktop_quota_capsule_enabled=false`、`diagnostics_error_reporting_enabled=false`、`auto_backup_retention_days=3`（定期归档清理 `*_recycle_bin`/`*_tombstones`，活跃池不硬删）、移除 `HKCU\...\Run` 自启、`global_proxy_no_proxy` 补齐国内 AI 与中转域名、`codex_proxy_direct_hosts` 按 JSON 数组填入自建中转主机、webdav_sync 关、debugLogs 关；修改 `config.json` 须先停进程并用保类型工具（如 Python `json`，禁 PowerShell `ConvertTo-Json` 破坏空数组触发 `invalid-shape`），重启后核对无 `invalid-shape`；Windows 防火墙阻断 TCP `19528` 局域网入站（防 `0.0.0.0:19528` 暴露）；海外 OAuth 绝不进 CPA/本地反代池（国内 WorkBuddy/Trae CN 按需独立保留） |
| workbuddy | 仅 CN 版；登录；T3 双面 `~/.workbuddy/mcp.json` + `~/.codebuddy/.mcp.json`（当前 5.12.1 为 `type="http"` + `url` + `headers`；Antigravity 的 legacy `serverUrl` 不据此替换）；`~/.codebuddy` 应用数据随包 |
| dsh | 桌面 = Electron 独占 CLI 永拒 → 手工 deps + bundles + corepack pnpm@11.28.5；插件面以 `.dsh/profiles/` 整拷为准（package.json/pnpm-workspace/cordis 补丁 + node_modules 随包），不按历史钉值重装——dsh-ops/task-board 已不在役（2026-11-29 盘面实勘，desktop 实装 thinking-levels 4.6.0/at-file/diff-approval/free-search/smart-compaction）；整拷 `.dsh/` 时排除 `AGENTS.md`（走 global-rules-apply）与 `dsh-runtimes/`（App 安装再生）；Bearer key 凭据在 `.dsh/.credentials.yaml` |
| T3 | 安装匹配版本的 desktop/CLI；恢复 `~/.t3/workflows/` 和经逐项审查的 `userdata/settings.json` 中 provider instances、工作流开关与执行模式，重建本机 CLI 路径/隔离配置及技能、规则链接；校正项目路径、baseRef 和 worktree 路径，不盲拷数据库、缓存或旧机绝对路径。按当前 `t3 service --help` 选择本机服务生命周期并验证监听，再对新服务器重新配对，为每个宿主单独签发凭据；旧 token 有时效且绑定原服务器，不作为新机默认值。MCP 留在宿主自管面，勿登记 target、勿走受管 MCP。工作流成功注册不等于跨 provider 执行或只读隔离通过；实施与审查应使用独立工作区并检查完整提交范围 |
| claude（可选） | relay 接线：provider-profiles + relay-token（deny 自护，勿读值）；settings `model="haiku"` 别名面 |

## 6. 迁移提示词（发给新机首个 AI 会话）
clone 后文档已在位，提示词只做执行序骨架并内联红线，细节以两篇 runbook 为准：

```text
角色：为新机器复现 skills-manager 控制面宿主配置。先读 docs/runbooks/new-machine-migration.md（全篇）与 docs/runbooks/dual-machine-rule-sync.md §3–§4，然后按序执行，证据先于断言。
1. 按 new-machine-migration.md §4 执行控制面恢复（先备份/路径与写集预演 → 选择有证据支持的恢复入口，快照风险恢复须显式选项并记录授权 → global-rules plan/apply → 从长期源路径实投技能及显式 MCP → memory 整拷 → 按登记编写新机本地覆盖后扫描）。
2. 按 §5 清单逐宿主恢复非受管面，逐项核对当前版本、账号与本机路径后恢复并留证；T3 新机重新配对，不复用旧机 token。
3. 按 dual-machine-rule-sync.md §4 逐宿主 host_loaded 探针；filesystem_projected 不外推 host_loaded，live_accepted 留自然验收；无入口宿主按 platform_na 留痕（原因/替代验证/复测条件），不为获取证据改账号、重启宿主或重复重试。
红线（内联遵守）：禁整目录手拷 ~/.codex、~/.claude、~/.zcode、~/.gemini、~/.workbuddy-ai、~/.dsh 宿主状态；凭据只经离线介质；同一出口节点、不换 UA、live 探测失败 fail-closed 不重试；敏感账号双机并发活跃前先问；不回退用户/并发改动，来源不明先停；不合并依赖、不写第二规则面。
收口：报告验证命令与结果、未验证项、Removed: N/A。
```

## 7. 验收与证据
- `doctor`；逐宿主 fresh 会话 host_loaded 探针（方法与探针原文见 dual-machine-rule-sync.md §4）。
- 收口报告写明：验证命令与结果、未验证项、`Removed:` 行（常规迁移写 `N/A`）。
- 回滚：规则面 `global-rules-rollback --receipt ... --token <receipt.rollback.required_token>`；技能按投影 receipt 与备份恢复，MCP 按首次外写前配置备份恢复；宿主自管配置仅撤销本次文件切片，保留并发内容；仓内变更 `git revert` 对应切片。
