# risk-forensics 工具包

账号/风控/限流排查的可复用只读取证脚本。2026-12-17/18 全渠道风控审查轮实战验证后原样沉淀（与实战使用版本哈希一致），全部为纯标准库、按参数传路径、**只读不写**（trim_keys.py 例外：显式传入目标文件才会改写，需自行备份）。

## 脚本一览

| 脚本 | 用途 | 用法 |
|---|---|---|
| `sqlite_ro.py` | 只读 SQLite 检查器（schema / 任意 SQL，输出自动打码长 token 与邮箱） | `sqlite_ro.py <db> schema` 或 `sqlite_ro.py <db> query "<sql>" [limit]`；URI `mode=ro` 打开，可安全读运行中被写的库 |
| `gitsecret_scan.py` | git 全历史密钥单遍扫描（新增行，输出打码样本） | `git log --all -p --no-color --format='@@COMMIT %h %ad' --date=short \| gitsecret_scan.py`；模式：sk-/JWT/ya29/AIza/oc_/ghp_/agt_gw_/agt_codex_/智谱 id.secret/AKIA/私钥块/Bearer/中转 URL token |
| `glm429.py` | ZCode 日志 429 失败聚合（精确字段口径） | `glm429.py <~/.zcode/cli/log/zcode-YYYY-MM-DD.jsonl> [...]`；按本地小时/主会话 vs 子代理/重试序号/模型聚合，递归找 statusCode |
| `idle_watch.py` | 网关空闲门（轮询 request_logs 最新 id） | `idle_watch.py <logs.sqlite> [idle_s=180] [timeout_s=900] [poll_s=20]`；exit 0=达到空闲窗，1=超时仍忙。**停 Cockpit 做手术前必挂** |
| `match_provider_key.py` | Cockpit 网关 key 指纹比对定位上游 | `match_provider_key.py <codex_model_providers.json> <md5前8> [...]`；Cockpit 统计里的 `api-key-<md5[0:8]>` 标签即 apiKey 的 md5 前 8 位 |
| `trim_keys.py` | 从 provider JSON 按 id 删 key（校验 keep/remove 集合 + 结果可再解析） | `trim_keys.py <json> <keep-id> <remove-id>...`；配合下方手术流程使用 |
| `v2rayn-ai-routing-rules.template.json` | v2rayN 显式 AI 分流规则模板（国内外 AI 隔离 + 阻断 QUIC） | 在现有 `V4-绕过大陆(Whitelist)` 中「追加」导入并置顶于 `geoip:cn`/`geosite:cn` 之前；按需补充自有直连中转 |

## Cockpit 手术安全流程（模板，勿盲跑）

1. `idle_watch.py` 等网关连续空闲 ≥3 分钟（用户 Codex 活跃时**绝不**停 Cockpit）。
2. 备份目标 JSON + `config.json`（`.bak-<用途>-<时间戳>`），快照 `~/.codex/config.toml` 与 `auth.json` 哈希。
3. `taskkill /F /T /IM cockpit-tools.exe` —— **注意 /T 树杀会把 Cockpit 拉起的 Antigravity 桌面连带杀掉**，事后必须复查 AG 进程并用 `Start-Process` 恢复（2026-12-18 实战教训）。
4. `trim_keys.py` 改 JSON → 双重解析校验 → 重启 Cockpit → 等 5288 复活 ≤90s。
5. 后验：磁盘内容未复活；日志 `get_general_config` 行必须**全为 -1**（否则=回落默认配置失效模式，见下）；`~/.codex` 哈希比对（config.toml 可能被其接管规范化补写 bearer 行=正常）。

## 实战确认的关键事实（2026-12-18）

- **Cockpit 主窗口打开期间每 30 秒用当前账号令牌向 Google 拉一次配额**（quota_observations 每行=一次真实 loadCodeAssist/fetchAvailableModels/retrieveUserQuotaSummary）；窗口关闭即零，托盘常驻不触发。缓解=切号后关主窗口。
- **Cockpit 配置文件损坏即静默回落默认配置**（auto_refresh=10 全平台 + 应用内代理关闭）；每次重启后核对日志 `get_general_config` 全 -1。
- **Cockpit 日志按进程启动日期命名**（非日历日）——读"今天日志"须取 mtime 最新的 `app.log.*`。
- **数字类日志信号必须用精确字段口径 + 看命中上下文**：AG main.log 的"429"全是毫秒时间戳；Codex rollout 的 error 串是会话文本自污染；ZCode 裸 grep "429" 假阳性而 `"statusCode":429` 才是真限流——两个方向都会错。
- **ZCode 模型重试可调**：默认 `{maxAttempts:11, baseDelayMs:2000, backoffFactor:2, maxDelayMs:60000}`；环境变量 `ZCODE_MODEL_RETRY_MAX_RETRIES / _BASE_DELAY_MS / _BACKOFF_FACTOR / _MAX_DELAY_MS`（运行时内置，未见官方文档）。
- **w32tm：命令成功≠同步成功**——`/resync` exit=0 但 time.windows.com 的 NTP（UDP 123）可能实际不通；改源 `w32tm /config /manualpeerlist:'ntp.aliyun.com,0x9' /syncfromflags:manual /update`（提权）后立即生效；偏差复核用 `curl -sI https://www.baidu.com` 的 Date 头逐秒比对。
- **git 全历史密钥扫描要单遍**：多遍 `git log -p | grep` 在千级提交仓会超时；`gitsecret_scan.py` 单遍流式处理 1400+ 提交秒级完成。
- **Cockpit 停/启权限与网关恢复口径**：停进程用 `Stop-Process -Name cockpit-tools -Force`（不带 `/T`，免误杀 Antigravity）；重启**必须用普通用户态**（勿在管理员终端直接 `Start-Process` 拉起）。当 `codex_auto_restore_takeover_on_launch=false` 时，重启后单供应商本地网关（如 `5288`）不会自启，须在 UI 点对应活跃 API 卡片底部的 `▷` 恢复（勿误启空的「API 服务」卡片）。`ws_port`（`19528`）默认监听 `0.0.0.0`，须配 Windows 防火墙入站阻断并轮换默认 `report_token`。
- **v2rayN AI 分流顺序与激活校验**：导入规则时须双击**现有**白名单规则集选「追加」（切勿新建空规则集直接保存），并将「国内 AI 直连 / 自有直连中转 / 海外 AI 代理」置于 `geoip:cn` 与 `geosite:cn` 之前，去重 `udp:443` 阻断；重启内核后必须核对 `binConfigs\config.json` 确认底部路由下拉框已切到目标规则集。注意：直接改 `guiNConfig.json` 的 `RoutingBasicItem.DomainStrategy` 后仅重启 `v2rayN.exe` 进程**不会**立即覆写 `binConfigs\config.json`，须在界面点「重启服务」或切换节点/路由触发重新生成。
- **直连白名单全链路对齐**：除 `NO_PROXY`（含 RFC1918 私网段、删空值 `ALL_PROXY`/`NODE_USE_ENV_PROXY`）、`v2rayN` 路由直连规则与 `SystemProxyExceptions`、Cockpit `codex_proxy_direct_hosts` 外，还须同步核对 `WinINET ProxyOverride`、`ag-split\config.json` 的 `direct` 域名列表、`~/.zcode/v2/setting.json` 的 `httpProxyNoProxy` 以及 `~/.codex/config.toml` 的 `[shell_environment_policy.set]`（其硬编码 `NO_PROXY` 会覆盖用户级环境变量）；新增海外 IP 网关（如 GCP 段）不在白名单内时默认走 `v2rayN` 代理，确需裸连才同步加入。
- **Antigravity 注入排查须连查自动恢复任务**：即使当前安装目录无 `version.dll` 与汉化 `app.asar` 残留，也必须同步排查 `AntigravityPatchesAutoRestore`（`PT30M` 周期计划任务），否则 Antigravity 关闭后会被后台任务重新回注。
- **Cockpit 重启后须复核进程存活**：重启 `cockpit-tools.exe` 后除核对最新 `app.log.*` 的 `get_general_config` 全 `-1` 外，还需数秒后复核 `Get-Process -Name cockpit-tools` 确认未静默退出；Windows 防火墙若存在多条 `Allow Public` 入站规则，除禁用原规则外建议新增高优先级 `Block` 入站规则覆盖 `19528,19529`。
- **WorkBuddy CN 容灾域名与兜底 IP 防双 IP 劈叉**：`~/.workbuddy/failover.json` 实际包含 `copilot.tencent.com`、`wb.tencentbuddy.com` 及兜底 IP `162.14.3.241`；若直连白名单遗漏这三项，会导致主业务直连而健康检查/容灾切换走海外代理，须同步纳入 `NO_PROXY`、`WinINET/WinHTTP`、`ag-split`、`v2rayN` 模板、ZCode、Codex 与 Cockpit。
- **Codex 子 Shell 代理绕过与配置降智**：`~/.codex/config.toml` 的 `[shell_environment_policy.set]` 若硬编码 `10809/10808` 会直接绕过 `ag-split` (`10810`) 分流器，应统一指向 `10810`；同时默认 `model_reasoning_effort = "low"` 与全开办公类内置插件会引发体感降智与上下文膨胀。
- **看门狗外网探针节流与 PS7 JSON 时间解析坑**：`ensure-split.ps1` 每 3 分钟向 `ipinfo.io/ip` 发外网探测（480 次/天）易触发限流误报，应将本地端口/注册表自愈（3m）与外网探针（20m 节流窗，`-ForceEgressProbe` 可强制触发）解耦；另 PowerShell 7 的 `ConvertFrom-Json` 会将 ISO8601 字符串直接反序列化为 `[datetime]`，再调 `[datetime]::Parse()` 会抛错导致节流失效，须先判 `-is [datetime]`。
- **v2rayN 系统代理例外表的真源是 `guiNConfig.json`**（`SystemProxyItem.SystemProxyExceptions`）：v2rayN 由登录任务以 `RunLevel=Highest` 拉起，退出时用内存态重写该配置、启动时照它回写注册表 `ProxyOverride`——只改注册表、或趁其运行时改配置，重启后全部丢失（2026-12-18 实证：新加 14 条例外首次重启即被冲掉，看门狗随即报"例外表缺少…"）。唯一持久改法 = 提权停 v2rayN → 文本级追加 → 经原登录任务拉起；改完必须跨一次**真重启**复核（注册表回写条数 + ensure-split「全部就绪」）才算验收。
- **Cockpit 账号计数只信 `*\accounts\*.json` 信封文件**（`.bak`/`.json.lock` 不算）；顶层 `codex_accounts.json` 等索引可能停更（实测 mtime 停在数周前、仍列着已删账号），拿它数账号会把已删账号判成在池。
- **`quota_observations.observed_at` 是毫秒 epoch**：按秒写过滤条件会把全表算进结果；先 `/1000` 再 `datetime(...,'unixepoch')`。
- **Cockpit 运行中独占写 `app.log.*`**：.NET `[IO.File]::ReadLines` 直接报"正由另一进程使用"，须 `FileStream(Read, FileShare ReadWrite|Delete)` 流式读取；`Get-Content` 默认共享模式可用。
- **标称"只读"的脚本先核对默认输出参数**：`workbuddy-risk-selfcheck.ps1` 头部写"只读"，但 `$OutFile` 带默认值，跑一次就写 `selfcheck-report-ps1.txt`——跑任何自检脚本前先确认它往哪里写。
- **PowerShell 过滤防火墙规则别写 `Where-Object Enabled`**：`Enabled` 是枚举，`False` 作为非零枚举值也是真值，会把禁用规则误报成启用；须 `-eq 'True'` 比较或直接看 `.Enabled` 字面值。
- **`token_keeper_enabled=false` 实证有效**：关闭后 Cockpit 运行 3h21m 零后台刷新（对照开启时约 32 次/小时）；但已被上游吊销 refresh token 的死号仍会在被使用时打出 401，死号要移除而非仅关保活。
- **CRLF 文件查"混合换行"要查孤立换行符**：相邻行之间天然出现 `\n\r` 序列，按序列判断必然误报；正则用孤立 LF（`(?<!\r)\n`）与孤立 CR（`\r(?!\n)`）。
- **Windows（msys 环境）没有 `stdbuf`**：需要无缓冲读子进程输出时，改用 pwsh 直读管道或 Python `-u`，勿照搬 Linux 配方。

### 2026-12-24 追加（全渠道风控复核轮）

- **Cockpit 1.6.8 切号与轮询的日志口径**：切号行签名 `[AG Switch] run=N stage=start|close|launch`，`stage=close` 行数≈完成次数；`stage=finish transaction=failed reason=client_version` 是客户端版本校验失败（非账号错误），界面连点会重复触发上游调用。配额轮询量看 `quota_observations` 按日计数：主窗口开着的 30 秒节流之外，关到托盘后实测 4–12 次/日。
- **Cockpit 账号没有 CLI 删除入口**：`cockpit-cli-bundled.exe account` 只有 list/quota/switch/codex-status/tags/groups；同一账号同时落在 `*\accounts\*.json` 信封、`*_accounts.json` 索引、`*_accounts.sqlite` 与 `account_store.sqlite`，只删信封可能被索引回填——删除走 UI。
- **`codex-temp-login\<uuid>\auth.json` 会残留已移除账号的 OAuth 令牌**，同目录的 `.pending-cleanup.json` 只是登记；该目录含超长路径、只读 git pack 与目录联接，整树跨盘搬运会半途失败，只搬凭据文件并逐个核对哈希。
- **`backups\behavior\` 是 Codex 增强的回滚点库，不是陈旧备份**（按 `backup-YYYYMMDD-*` 持续新增）；陈旧手工备份按各目录内最新文件 mtime 判龄，别按目录总大小。
- **公网入站放行规则不止一组**：安装器给 `cockpit-tools.exe`、`cockpit-tools-local.exe`（`Cockpit Tools Local` 目录）与 `cockpit-cliproxy.exe` 各建 TCP/UDP 入站放行；只处理前者会漏后两者，须按 DisplayName 逐个核对并补 19529 的 Block 规则。
- **w32tm 状态"未同步 / Local CMOS Clock"不等于时钟偏差大**：`0x9` 特殊轮询 + `SpecialPollInterval=32768`（9.1 h）时，开机后首个样本只记事件 37，约 9 小时后第二次轮询才记事件 35 并校正（实测间隔 9h05m、校正量 1.47 s）；时钟准确性另用 HTTP Date 头复核。缩短 `SpecialPollInterval` 后开机进入同步态的耗时仍待下次开机验证。
- **WorkBuddy CN 日志的四类假阳性**：`"ageMs":11128`、`elapsed=6004ms`、`[WecomA&A] token-exchange ← HTTP 403 … not a wecom-sourced tenant`（客户端自身的企微令牌交换）、`[Jev] … catalog.signature.json 失败: HTTP 403`；`logs\` 下目录名混用多种格式，须逐行取时间戳再筛日期。
- **取证脚本的凭据卫生**：toml/json 解析出的对象必须整体过打码函数再输出，禁止用 `%s`/f-string 直接格式化解析结果（12-24 实战把 `~/.grok/config.toml` 的 model dict 原样打印，一把中转 key 明文进了会话）。

### 2026-12-26 追加（同题第六轮：增量复核与漏网面）

- **凭据清理清单须含 `~/.codex/auth-profiles/`**：Cockpit 早期的登录档案会把 ChatGPT OAuth（`cockpit-<邮箱>.json`，内含 `tokens`）与 apikey 档案留在这里，历轮清理只扫 `.codex-*` 隔离目录与 `codex-temp-login` 会漏。判活只看字段（`tokens.*` 的 JWT `exp`、`last_refresh`），不读值；Codex 0.174 的二进制不含该路径字样，归档后 `codex login status` 退出码 0，零功能影响。
- **公网入站放行有第四组程序**：除 `cockpit-tools`、`cockpit-tools-local`、`cockpit-cliproxy` 外，Windows 安全弹窗还会为 Cockpit 内嵌的 `electron_runtime\<ver>\win32-x64\electron.exe` 生成 `TCP/UDP Query User{GUID}…` 规则——按 DisplayName 匹配 `cockpit` 会漏，须按 ApplicationFilter 的 Program 路径含 `.antigravity_cockpit` 过滤。同类 `Query User` 规则本机共 120 条（用户目录程序 70 条、35 个程序），属系统级卫生面，批量处置须单独授权。
- **Cockpit 账号信封按平台分位置**：AG 信封在根 `accounts\*.json`，其余平台在 `<platform>_accounts\*.json`；信封是加密块（`kind/algorithm/key_id/nonce/ciphertext`），判型看文件名前缀与 sqlite `summaries.plan_type`，别解密。孤儿信封的判据 = sqlite `summaries` 与顶层索引 JSON 的 `accounts` 同时为 0 且日志零引用；这类文件未被占用，运行中直接归档即可，无需停机手术。
- **`[AG Switch] run=N` 的 run 号在每个 Cockpit 进程重启后从 1 重排**：跨日志统计切号次数按 `stage=start` 的时间戳计数，不能按 run 号去重。
- **Antigravity `language_server.log` 行首带 `ERROR: logging before google.Init: ` 前缀**：按 `^[IWE]\d{4}` 统计级别会得 0 条假阴性，正则须前缀感知。官方客户端自身约每 5–6 分钟调一次 `loadCodeAssist`/`fetchAvailableModels`，属正常节奏；30 秒节流只出现在 Cockpit 主窗口打开时。
- **W32time 事件在 `Microsoft-Windows-Time-Service/Operational` 通道**：提供程序名带连字符（`-match 'TimeService'` 假阴性）。真实开机验收实测：服务 +137s 启动并收到样本（System 日志 id 37），+62m17s 记 id 35（Operational 同刻 id 265）进入同步态，满足 `SpecialPollInterval=3600` 下预登记的 70 分钟判据。
- **WorkBuddy CN 403 的两类噪音签名**：`[Jev] … 拉取 catalog(.signature).json 失败: HTTP 403` 与 `[WecomA2A] token-exchange ← HTTP 403 … not a wecom-sourced tenant`（5.13.x 客户端把旧字面量 `WecomA&A` 写成 `WecomA2A`，按旧字面量过滤会漏）。
- **ZCode 重试现值**：用户级 `ZCODE_MODEL_RETRY_MAX_RETRIES=2` 加 `ZCODE_MODEL_RETRY_BASE_DELAY_MS=3000`，日志里体现为 `maxAttempts=3`；GLM 个别档位在"主会话 + 2 路子代理"三路并发时即触发 `[1302]`，并行度建议不超过 2。
- **Git Bash 里调用 `wevtutil /c:N`**：`/c:` 会被 MSYS 路径转换，须 `MSYS_NO_PATHCONV=1`，且其输出是 UTF-16（`grep` 当二进制处理）——改用 `Get-WinEvent -FilterHashtable @{LogName=…; ProviderName='Microsoft-Windows-Time-Service'}` 更稳。

## 完整方法论与裁决史

见 ZCode 项目记忆 `risk-control-audit-20261217`（含外部条款底座、各渠道执法态势、历轮裁决与回滚链）。
