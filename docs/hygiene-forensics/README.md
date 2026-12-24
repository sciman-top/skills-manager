# hygiene-forensics 工具包

记忆索引越限处置与跨仓 CI 归因的可复用脚本。2026-12-23/24 跨项目沉淀治理轮实战验证后沉淀，路径一律按参数传入。**`consolidate-memories` / `merge-duplicate` / `set-descriptions` 会改写记忆文件，默认预演，`-Apply` 才写盘；动手前先跑 `backup-memory.ps1`。**

## 脚本一览

| 脚本 | 读/写 | 用途 | 用法 |
|---|---|---|---|
| `measure-index.ps1` | 只读 | 对照 `MEMORY.md` 的实际行数/字符与按文件重算的投影（未生成标题的新条目用文件名代替，字符数略有出入） | `measure-index.ps1 -MemoryDir <项目记忆目录>`；doctor 报 `memory_index_near_cap` 后先跑它 |
| `backup-memory.ps1` | 读源目录，写备份目录 | 整份复制记忆目录并生成逐文件 SHA256 清单（`copy_ok` 逐文件核对） | `backup-memory.ps1 -Dest <新目录> [-Root <projects 根>] [-Projects a,b]`；目标已有 `manifest.csv` 即拒绝 |
| `set-descriptions.ps1` | 写，默认预演 | 按 JSON 映射把 `description` 改成单行短描述 | `set-descriptions.ps1 -MemoryDir <dir> -MapFile map.json [-Apply]`；超过 200 字、多行、含 `: ` 或 YAML 不安全首字符一律拒绝 |
| `convert-layout.ps1` | 写，自带逐字节自检 | 旧布局转 `[Current Memory]` / `[Memory History]`，正文不动 | `convert-layout.ps1 -MemoryDir <dir> -Names a,b`；已是标准布局则跳过 |
| `merge-duplicate.ps1` | 写，默认预演 | 同题重复条目的正文逐字并入保留条目，然后删除 | `merge-duplicate.ps1 -MemoryDir <dir> -Keep <保留> -Merge <被并入> [-Apply]`；被并入条目的描述随之消失，缺关键词先更新保留条目 |
| `consolidate-memories.ps1` | 写，默认预演 | 把索引中指定的历史条目移到归档目录，生成按主题的指针条目与 `_archive-manifest.csv` | `consolidate-memories.ps1 -MemoryDir <dir> -ArchiveDir <归档目录> -GroupsFile groups.json [-Apply]`；分组文件格式见 `groups.example.json`，`lines` 是当前 `MEMORY.md` 的行号 |
| `Get-CiStatus.ps1` | 只读 | 列出远端分支最近若干提交的 CI 结论，用父提交对照区分「既有红」与「本次引入」 | `Get-CiStatus.ps1 -RepoPath <repo> [-Branch main] [-Commits 10] [-Json]`；依赖已登录的 `gh`，查不了时退出码 1 |

与实战使用版本的关系：`measure-index` / `set-descriptions` / `convert-layout` 逐字节一致。其余四处修正——`backup-memory` 的项目清单与目标目录由写死改为参数；`merge-duplicate` 原版头注释写「默认预演」而实际直接写盘，改成真正的默认预演；`consolidate-memories` 原名 `vps-consolidate`，代码未动，只改了名与头注释；`Get-CiStatus` 由当夜的临时命令改写，12-24 在 `D:\CODE` 的 11 个仓上与人工结论核对一致。

## 记忆索引越限处置流程（模板，勿盲跑）

1. **量**：`measure-index.ps1`。宿主只加载 `MEMORY.md` 的前 200 行或约 25,000 字符，越线后追加在尾部的条目对新会话不可见。索引行＝标题＋文件名＋描述，长文件名占 40–100 字符。`doctor` 在 85% 处告警。
2. **备份**：`backup-memory.ps1 -Dest ~/.zcode/backup/bak-<日期>-memory`。
3. **分类**（逐条读，判断无法脚本化）：已结束的历史 → 归档；同题重复 → 合并；描述过长 → 压短；旧布局 → 转换。只出现一次的事件经过不进长期记忆。
4. **归档**：归档目录放在记忆目录之外，另写 README 说明恢复方法。指针条目保留各条原描述与结论速览，全文逐字节留档。项目被更替留下的孤儿记忆整份归档，只迁仍通用的条目并注明出处——**旧项目的授权类条目不迁，授权不随项目外推**。
5. **验收**：`measure-index.ps1` 复量；再到目标项目里新建一个只读会话，让它只凭已加载的内容回答是否看到指针条目与规则行。文件改对只算 `filesystem_projected`，这一步才是 `host_loaded`。
6. **不手改 `MEMORY.md`**：索引由宿主自动对账，触发条件是该项目自己的会话发生记忆写入或文件改动。别的项目的会话代为触发不了——子会话里写文件要操作者批准。

## CI 红的归因流程

1. 推送后与巡检时跑 `Get-CiStatus.ps1 -RepoPath <repo> -Commits 10`。`-Commits` 要够大才找得到真正的起红点。
2. **既有红不等于可以略过**：它与本次改动无关，但意味着门禁已失效，之后每个提交都静默继承红。报告里必须列出并单独立案。
3. 分类：本地单跑失败的测试。本地也失败是真实缺陷；本地通过是 CI 环境问题，例如 runner 缺工具。
4. 目标仓若有人在做（未提交文件的最新修改时间距当前很近），让位不推：往它的 main 推提交会逼对方先整合。

## 实战确认的关键事实（2026-12-23/24）

- **ZCode 记忆按项目隔离，索引有加载上限**（官方 `/cn/docs/memory`）：超过 200 行或约 25,000 字符只加载前面的部分。vps-ssh-launcher 实测 25,306 字符时已越线。
- **索引对账不能跨项目代触发**：子会话的权限比主会话严，shell 写命令与文件编辑通道都要操作者批准。会话控制工具的 `retryOf` 只用于结果不确定的请求，误带旧请求 id 会被当重放丢弃；对已建会话 `SendToSession` 报 `sessionNotFound`，只能新建会话。
- **`gh run list --commit <短 sha>` 列不出运行**：用 `repos/<slug>/commits/<sha>/check-runs`。只由 PR 事件触发的仓在分支提交上没有检查记录——skills-manager 的 `ci.yml` 触发器只有 `pull_request`、tag push 与 `workflow_dispatch`，它的 CI 证据在已合并的 PR 上。
- **PowerShell 变量名不区分大小写**：`$commits` 就是 `[int]$Commits`，往里赋数组会抛 `PSInvalidCastException`。局部变量不要与参数同名。
- **zh-CN 控制台按 GBK 解码原生命令的输出**：`gh` 输出 UTF-8，中文提交信息会把 JSON 弄坏。调用期间临时把 `[Console]::OutputEncoding` 切成 UTF-8，在 `finally` 里还原。
- **屏幕上的错误可能不是真因**：错误视图自己出错时打印的是格式化器的异常。取真因用 `try/catch` 打印 `$_.Exception.InnerException`，或 `Set-PSDebug -Trace 1` 看最后执行的语句。
- **红了两周没人管的两个实例**：PhysicsVizLab 的 Static 门自 12-17 起每个提交都红（12-16 把 `fonts:check` 改用 `uv`，`ci.yml` 没装），12-24 00:25 由该仓自己的会话修复（`a93dc5e2`）。classroom-answer-toolkit 的 `repository-contracts` 自 12-08 起仍红：`ArchiveDeliveryRunScriptTests` 的 3 个测试本地与 CI 同样失败，归档脚本自 11-04 未改，具体失败步骤未定位（测试断言不打印 stderr）。
- **直推 main 的仓没有根治手段**：「红 main 被静默继承」只能靠巡检发现。skills-manager 用远端 ruleset（必需检查 strict）根治，其它仓是否启用是操作者决策。

## 完整方法论

见 ZCode 项目记忆 `cross-project-knowledge-lifecycle-evidence-20261223`。
