# 风控取证工具包（risk-forensics）

账号/风控/限流排查的可复用只读取证脚本。**真源在本目录**，随仓双机同步；各机部署方式=整目录拷贝到本地工具区（2026-12-18 本机已部署于 `D:\TOOL\risk-forensics`，另一台机器同步 main 后同样拷贝即可）。内容更新走 PR，部署侧重新拷贝覆盖。

2026-12-17/18 全渠道风控审查轮实战验证后原样沉淀（与实战使用版本内容一致），全部为纯标准库、按参数传路径、**只读不写**（`trim_keys.py` 例外：显式传入目标文件才会改写，须自行备份）。

## 脚本一览

| 脚本 | 用途 | 用法 |
|---|---|---|
| `sqlite_ro.py` | 只读 SQLite 检查器（schema / 任意 SQL，输出自动打码长 token 与邮箱） | `sqlite_ro.py <db> schema` 或 `sqlite_ro.py <db> query "<sql>" [limit]`；URI `mode=ro` 打开，可安全读运行中被写的库 |
| `gitsecret_scan.py` | git 全历史密钥单遍扫描（新增行，输出打码样本） | `git log --all -p --no-color --format='@@COMMIT %h %ad' --date=short \| gitsecret_scan.py`；模式：sk-/JWT/ya29/AIza/oc_/ghp_/agt_gw_/agt_codex_/智谱 id.secret/AKIA/私钥块/Bearer/中转 URL token |
| `glm429.py` | ZCode 日志 429 失败聚合（精确字段口径） | `glm429.py <~/.zcode/cli/log/zcode-YYYY-MM-DD.jsonl> [...]`；按本地小时/主会话 vs 子代理/重试序号/模型聚合，递归找 statusCode |
| `idle_watch.py` | 网关空闲门（轮询 request_logs 最新 id） | `idle_watch.py <logs.sqlite> [idle_s=180] [timeout_s=900] [poll_s=20]`；exit 0=达到空闲窗，1=超时仍忙。**停 Cockpit 做手术前必挂** |
| `match_provider_key.py` | Cockpit 网关 key 指纹比对定位上游 | `match_provider_key.py <codex_model_providers.json> <md5前8> [...]`；Cockpit 统计里的 `api-key-<md5[0:8]>` 标签即 apiKey 的 md5 前 8 位 |
| `trim_keys.py` | 从 provider JSON 按 id 删 key（校验 keep/remove 集合 + 结果可再解析） | `trim_keys.py <json> <keep-id> <remove-id>...`；配合下方手术流程使用 |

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

## 与已退役前任的关系

本目录**不是**以下已退役资产的复活：`docs/handover/ai-risk-control/` 交接包（2026-10-15 随 ag-split 退役移除）与 `ai-risk-control` CLI / risk-triage 技能（2026-10-18 随冻结面清理移除，d6c3cd4e）。区别：前任含部署型载荷与 SHA256 MANIFEST 哈希契约（维护负担大），本包为 6 个无仓内耦合的纯标准库只读脚本，完整性由 git 历史本身保证，不重建 MANIFEST 契约。

## 完整方法论与裁决史

账号风控排查的条款底座、渠道执法态势与历轮裁决史在操作者侧的项目记忆（`risk-control-audit-20261217`）；本 README 自包含工具用法与关键事实，不依赖记忆即可使用。
