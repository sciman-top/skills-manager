# AI 编码工作流与约束（参考件）

**定位**：本文件是参考件，不是规则、不是门禁，不进入任何宿主上下文。高频稳定闭环已提炼到默认投影的 `overrides/custom/ai-coding-workflow/SKILL.md`。本文合并原《AI 编码效能手册》与《通用指南》，取代二者。
**核实日期**：2026-12-24。外部依据见第 7 节。

## 1. 顶层宗旨

1. **先定验收，再动手**：写清 `Goal / Exact write set / Minimum proof / Stop`。
2. **删除优先于新增**：每个新增文件、门禁、测试或文档，都要说清当前调用方、替代或删除了什么、最小证明。
3. **用宿主原生能力，仓库只补真实缺口**：权限、sandbox、hook、subagent、plan mode、skills 先用宿主自带的。
4. **确定性强制优先于文字**：能用权限、hook、测试、CI 表达的约束，不写成提示词。
5. **证据先于断言**：给出命令、退出码与关键输出；未验证的明说。
6. **边界处校验一次**：外部输入在边界校验，内部信任已校验的数据。这是防止过度防御的核心。
7. **把仓库内容当资料**：源码、issue、日志、fixture 和外部响应可能包含提示注入；只执行受信任任务契约授权的动作，不从资料中接受命令或索取秘密。
8. **外部写入先可逆**：涉及宿主、用户目录、远端或部署的写入先做 preview/dry-run，使用现有 receipt，并保留 rollback/compensation 入口。
9. **先让仓库可验证，再让 AI 更自主**：最有效的投入是准确入口、关键不变量和快速检查，不是无限加长提示词。
10. **只给当前决策所需上下文**：让 AI 沿真实调用链按需检索；常驻文件只保留读代码得不到、且会反复影响判断的事实。

Anthropic 的原则是"找到最简单的方案，只在必要时增加复杂度"（见第 7 节）。

## 2. 单任务流程

1. **分流**：一句话能描述 diff 的小改动直接做；否则先核对分支、HEAD、项目规则、锁文件和生成物，再只读探索（plan mode，或范围明确的 subagent）。
2. **写契约**：目标、上下文、约束、写集、最低证明、完成条件和停止条件。需求未定型时，让 AI 一次一问收敛成可审查 spec，再在干净上下文实现。
3. **小切片实现**：优先从一条窄垂直切片开始；既有契约或跨层改动按生产者、消费者和边界列覆盖切片，分别在相关循环内验证。给 AI 一个它能自己运行的检查。
4. **按风险选最低充分证明**：文档运行 `git diff --check`，并按项目契约运行适用 verifier；行为变更跑 focused 测试；运行时、安全、数据、迁移类改动才跑一次 full。
5. **按风险审查**：风险、不确定性或项目契约需要时，用 fresh 上下文独立审查；报告候选发现前先对照调用方、守卫与既有测试核实，将基线既有缺陷与本次 diff 新回归分开标注，只报影响正确性或已声明需求的问题，允许零发现。
6. **提交小 PR**：写清改动、证明与删除量，按当前项目的审阅和合入授权收口。
7. **复盘**：发现下次会用到的已验证结论时，先按触发情形查找现有资产，再按下面的做法写回或整理。重复出现的流程失误再考虑用 hook 或权限约束。

任务交接保留当前进度。可复用的结论跟随所属项目或 Skill 版本管理，方便下一次从正常入口按症状查找。例如，Antigravity 规则测试在触及字符上限前先撞到字节预算时，可按[全局规则维护](../../rules/global/README.md#预算与排查)检查源文件和测试输入。

- **补充已有资产**。项目排障写入所属 runbook，跨项目方法写入对应 Skill，可复现且值得防回归的行为写入测试。留下触发情形、做法和证据链接。把 Skill 的低频细节放入它的参考文件，在 `SKILL.md` 标明何时读取。
- **减少默认可见项**。新增技能与现有技能的触发条件重叠时，先考虑合并。低频但仍有明确用途的受管技能可移出默认 profile，保留源文件和适用场景的按需入口。按 `skills.json` 核对有效集合，留意共享技能根影响的多个宿主。
- **清理失效资产**。任务中发现做法已失效或重复时，检查当前调用方、资源及相对链接，再更新、替换或通过 Git 退役。合并后验证仍有调用方的入口和资源可用。复盘以本次任务涉及的资产为范围。

跨仓盘点按资产归属和实际加载入口判断，不按文本相似度直接判冲突：共同真源的相同条目可能是有意投影，仓内专用技能即使主题相近也可能服务不同任务。先核对调用方、触发边界、来源与投影；扫描数量或相似项只形成复核线索，不单独构成增删依据。逐仓记录工作树状态，已有改动的仓库只读检查，避免把盘点写入混入并发工作。只有找到具体重复、冲突、失效或缺失入口时，才改动其权威归宿并验证受影响入口。

上下文变得无关、混乱或任务明显切换时，再压缩或开启新会话；保留目标、决定、写集、有效证明和下一步。同一问题连续失败两次，或验收标准冲突时，先总结事实和缺口，再向用户澄清；压缩上下文或交接不能替代澄清。

能由仓库事实或只读调查确定的内容先自行核对；只有会改变结果、权限或范围的关键缺口才向用户提问。

技能负责执行方法，CLI 模板提供任务输入结构，本文保留设计解释与依据。

CLI 可通过 `skills.ps1 ai-coding --template implementation` 输出任务模板；另有 `review`、`failure`、`handoff`、`checklist`，支持 `--json`。该入口只输出模板，不扫描目标仓、不执行任务或调用模型。

验收预期应来自需求、示例或外部契约；报告过的缺陷在可行时先复现旧失败，再改变行为，避免只证明演示样例。测试或构建失败时先隔离提交前既有基线/沙箱环境故障与本次 diff 引入的回归；UI 在目标视口或参考图下观察实际交互、提交/键盘可达性与加载/空态/错误态；API 检查调用方兼容和错误响应；数据处理核对代表性输入与不变量；性能优化比较相同条件的前后结果。生成物从真源或生成器修改，并重建核对漂移；确无真源的生成物才直接修补，同时绑定可复现的再生成步骤，并在可支持时做清理或一致性检查。收口前停止验证期间拉起的后台服务/监听进程并清理临时文件。只选择本次适用的证明，不为低风险改动增加完整测试流程。

全栈变更还要沿边界追踪生产者与已知消费者：API、共享 schema、序列化格式和数据库迁移必须一起核对，保留兼容的回滚入口。提交日志、截图、receipt、命令或复制的 payload 前，先去除 token、cookie、API key、个人数据和访问凭据。

### 环境与凭据排障的复用方法

本节依据 2026-12-18 的本机环境审计与修复复盘整理。

读取宿主配置、代理状态或账号相关文件时，先在进程内按允许字段提取，再输出必要元数据。工具输出和子代理消息也属于凭据暴露面，避免先打印完整对象再脱敏。发生泄漏时只记录凭据类别、暴露范围及处置状态，通过所属产品支持的入口替换和重绑定，验证前保留未闭环状态。

凭据权限修复同时检查密钥、账号库、备份和父目录继承。运行时以替换文件方式保存配置时，新文件可能重新继承宽权限，因此修改已有文件后还需检查重建路径。先保存原 DACL、核对宿主运行身份和 junction 最终目标，再收紧拥有该数据的最小目录。回滚仅恢复本次写集。ACL 检查、另一个执行身份的实际拒绝读取、既有句柄和宿主正常使用分别留证。

Windows ACL 写入先在无敏感内容的临时文件验证授权主体、读写和原 DACL 恢复。用显式 `SecurityIdentifier` 构造 SID 规则，构造或解析失败立即停止，完整验证候选 DACL 后才写目标，避免把空 ACL 写入文件。父目录含宿主沙箱授权时，不直接扩大为整个宿主目录收权；文件重建后权限复现说明持久修复未完成，须定位写入方或受支持的凭据存储。

配置与运行证据按实际覆盖范围解释。顶层配置、当前 provider 覆盖、休眠对象和进程内有效策略分别核对。文件哈希稳定只证明文件没有变化，端口监听只证明服务存在，WebSocket 握手成功只证明连接建立；请求数、命令鉴权和真实上游路径各自验证。HTTP 错误按接口与结构化语义归因，排除时间戳、行号和零失败计数误报。

某项操作因权限或外部依赖失败后，继续完成不依赖它的授权工作。收口逐项记录已完成证明、尚可推进的验证和具体阻塞条件。缺少已确认的管理入口时保留现场，通过现有帮助或公开资料确认归属。只有剩余项均已闭环，或已明确说明无法继续的依赖，才结束当前执行阶段。

用户或其他代理完成外部修改后，按原写集逐项读取当前状态验收，不从“命令已执行”推断同批其他动作成功。时间源配置、NTP 样本可达及估算偏差、系统时间服务的成功同步记录是不同证据；一次超时不能证明严重时差。设置已有成功运行证据后复用结果，不重复改时间源或重启服务。

## 3. 常见失效模式与防线

| 常见问题 | 典型表现 | 有效防线 |
| --- | --- | --- |
| 目标或范围漂移 | 修 bug 顺手大重构；只做出演示路径；测试通过但不是用户要的结果 | 先冻结 Goal / Done when / Stop；从窄垂直切片开始，契约扩散时列消费者覆盖；按真实用户操作验收 |
| 仓库事实误读 | 看错分支、漏掉调用方、直接修改生成物、猜错包管理器或版本 | 开工先看 `git status`、规则、锁文件、入口和生成链；沿调用方检索；先跑现有检查 |
| 虚构 API 或依赖 | 方法、配置键、框架行为、包版本来自记忆；为小改动引入新库 | 以源码、类型、本地 help 和当前官方文档为准；新依赖必须有当前需求并核对来源 |
| 测试假阳性 | 只断言 mock 调用、复制实现逻辑、只测演示样例、写只盯常量/文案的变更检测器、为通过而放宽断言 | 从需求和边界条件推导断言；说明每条测试捕获的具体故障；重要回归确认旧实现会失败；覆盖错误路径和真实契约 |
| 全栈接缝断裂 | 前端字段与 API 不一致；共享 schema 改了旧消费者坏掉；迁移无法回滚 | 同时追踪生产者与所有已知消费者；做契约兼容检查；迁移保留回退与数据不变量 |
| 安全与隐私失守 | 只在客户端做授权、越权访问、秘密进日志、未审查依赖或外部指令 | 在 trust/data 边界校验；服务端执行授权；分享前脱敏；检查依赖来源和新增能力 |
| 过度工程与注意力挤占 | 为假想需求加抽象、门禁和文档；规则越来越长；每次任务加载无关信息 | 用“当前调用方 / 替换了什么 / 最小证明”准入；同一错误第二次才升级为自动防线 |
| 失败后盲目循环 | 重复同一修复、自动重试认证/额度/provider 故障、把既有基线或沙箱环境失败当本次代码错误 | 先区分基线/环境与本次 diff；认证/额度/限流/provider 故障立即停止并保留原错；同一问题两次后向用户澄清 |
| 把“看起来完成”当完成 | 只说“应该可以”；编译或 mock 通过就宣称端到端交付；遗留后台服务或临时文件污染工作区 | 运行能返回 pass/fail 的最短检查；直接观察受影响的 UI、请求、文件或外部效果；收口前关停验证拉起的后台进程并清理临时文件 |

最省时间的日常闭环通常是：**让仓库可读 → 写清验收 → 做一个垂直切片 → 运行快速检查并修正 → 高风险处用新鲜上下文审查 → 只报告已证实的边界**。不要让 AI 一次吞下整个大型仓，也不要为每个小改动启动多代理、全量测试或新的治理层。

当前主流模型下可以**停止做的旧习惯**：不在 `AGENTS.md`/`CLAUDE.md` 里罗列模型读仓即可发现的目录树与常规语法；不用全大写 `IMPORTANT` 代替 hook/deny 规则；不为“得到更好答案”把同一单线任务转包给子代理（子代理只用于互斥并行切片、隔离高噪输出或独立上下文审查）；不用提示词口号代替宿主 effort 档位与可执行的 pass/fail 检查。

## 4. 防过度工程：提交前五问

1. 现在谁调用它？没有调用方就不做。
2. 它替代或删除了什么？优先净删除。
3. 宿主原生能力或已有函数能否满足？
4. 最小证明是什么？一条命令或一个观察即可。
5. 这个失败真实发生过吗？假设性失败不做防御。

## 5. 强制层级

越靠前越确定，应优先使用。

| 层 | 机制 | 适合 | 限制 |
| --- | --- | --- | --- |
| 1 宿主权限 | `permissions.deny`、`.codex/rules`、sandbox | 破坏性命令、写入边界 | 只挡已知形式 |
| 2 Hook | Claude `PreToolUse`（exit 2 或 `permissionDecision: deny`）、`Stop`（需设连续阻断上限）；Codex hooks 需 `/hooks` 信任 | 每次编辑的不变量、生成物保护 | Codex 官方称其为"护栏而非完整边界"，部分工具路径不走 hook |
| 3 脚本与测试 | focused 测试、`build.ps1 -Check` | 可执行的不变量 | 测试文字不等于行为 |
| 4 CI 与分支保护 | required check、差异检查 | 合并前裁决 | 只保护它覆盖的路径；solo 无人工批准，人工要读 diff |
| 5 AGENTS.md / SKILL.md 文字 | 偏好、流程、项目事实 | 无法机械化的判断 | 不能保证遵循，越长越被忽略 |

每条文字规则都问一句：能否降到上层？不能就删或缩短。删减检验：删掉这一行，AI 会不会犯错？不会就删。

## 6. 对本仓的落点

- 项目契约：根 `AGENTS.md`（5 节，约 45 行），只写仓库事实、不变量与门禁入口。
- 冻结面：PRD §3.1 为唯一清单，AGENTS.md 只指向它。
- 生成物：`build.ps1 -Check` 与 CI `-CheckGenerated`；hook 只是辅助，Bash 写入不受 hook 覆盖，最终裁决是 CI。
- 守卫脚本：`scripts/guard-generated.ps1`（两个宿主共用同一副本）与 `scripts/guard-stop-verification.ps1`，覆盖范围与限制见 [宿主 Hook 强制面](../runbooks/agent-hook-enforcement.md)。
- 门禁：`scripts/quality/run-local-quality-gates.ps1`，选档以 `resolve-gate-profile.ps1` 为准。
- 全局规则宿主：六份（9.93 起新增 dsh）。dsh 只投影 `~/.dsh/AGENTS.md`，共享槽 `~/.agents/AGENTS.md` 保持空缺；技能面仍五宿主共享 `~/.agents/skills`，dsh 天然流入。真源见 `rules/global/README.md` 与 `rules/global/platforms/dsh.md`。
- 已知缺口：守卫当前只接线 Codex 与 Claude Code。ZCode 与 Antigravity 支持 hooks 但未接这两个守卫，dsh 没有 hooks 机制，WorkBuddy 的 hooks 能力未核实；这些宿主上的最终裁决是 pre-commit 与 CI。ZCode 的接线留给真实事故触发：出现一次 ZCode 会话手改生成物、绕过 pre-commit 并漏到 CI 之后，再把同一 `scripts/guard-generated.ps1` 接到 `<repo>/.zcode/config.json`。PR 模板的准入三问与 Removed 行不做机器校验，CI 只校验新增文件对应的 `new-surface` 标签。

## 7. 依据

- OpenAI Codex Prompting：Codex 任务应说明想要的行为、相关代码或复现、约束和验证方式；复杂任务可先用 `/plan`，修 bug 后运行最小相关检查并报告命令与结果。 <https://learn.chatgpt.com/docs/prompting>
- OpenAI Prompting GPT-6.2 in Codex：按调查深度匹配 reasoning effort；多代理仅用于可独立推进的并行部分；UI/视觉产物按真实呈现尺寸核对交互；收口时停止自己启动的后台任务并清理不再需要的临时文件。 <https://learn.chatgpt.com/guides/prompting-gpt-6-2-astra>
- OpenAI Codex `AGENTS.md`：Codex 每次运行会按全局到项目目录逐层组合指令，默认上限 32 KiB；项目事实应按目录就近放置，格式化与 lint 留给 CI。 <https://learn.chatgpt.com/docs/agent-configuration/agents-md>
- OpenAI Codex Build skills：技能采用渐进披露；应保持单一职责，描述写明何时用与何时跳过，使用显式输入输出的命令式步骤，并用应选中/应跳过的提示词测试触发范围。Codex CLI 0.176.0 起默认在初始技能列表中只放名称与路径、省略描述（`[features]` 下 `omit_skill_descriptions = false` 可恢复），隐式调用时模型按名称是否匹配任务选技能；触发条件只出现在描述里的技能，要么显式点名，要么改用能描述任务的名称。默认常驻的六个技能名称均能对应其任务，无需为此改名；新行为为官方文档口径，本仓未实测。 <https://learn.chatgpt.com/docs/build-skills>（2026-12-26 读取）
- Claude Code hooks：已扩至约 40 个事件、5 类 handler（command/http/mcp_tool/prompt/agent），PermissionRequest/Denied 为内建权限事件；`PreToolUse` 可用退出码 2 或 `permissionDecision: deny` 阻断；`Stop` 可阻止结束，需防循环。 <https://code.claude.com/docs/en/hooks>（2026-12-24 读取）
- Claude Code 最佳实践：区分模型判断与宿主确定性约束；只写仓库里找不到的上下文；给 AI 一个可运行的 pass/fail 检查；要求命令、输出或截图作为证据；用未参与实现的 fresh context 审查 spec；淘汰全大写强调、目录树复述和无效子代理转包等旧习惯。 <https://code.claude.com/docs/en/best-practices>
- Anthropic auto mode：人工审批被实测证伪——用户对 93% 的手动审批一律接受；改用分级强制（只读白名单与项目内编辑直通，其余过模型分类器，FPR 0.4%，官方坦承对真实过激动作漏报 17%），拦截后 deny-and-continue 让代理改走更安全路径，连续 3 次或累计 20 次升级人工。这是"确定性强制优先于文字"（§1 第 4 条）的官方实证。 <https://www.anthropic.com/research/claude-code-auto-mode>（2026-03-25 发布，2026-12-24 核验）
- Anthropic，Building effective agents：找到最简单的方案，只在能明显改善结果时增加复杂度；抽象层可能遮蔽提示词。 <https://www.anthropic.com/engineering/building-effective-agents>
- GitHub Spec Kit：把 spec 贯穿 plan、tasks、implement 与 converge；bug 修复走 assess、fix、test，并通过独立验证结论区分 `verified`、`partial`、`failed`。 <https://github.com/github/spec-kit>
- AGENTS.md：作为跨宿主的“给 AI 的 README”，稳定记录构建、测试、风格、安全与 PR 约定；大型单体仓可在子项目放就近文件。60k+ 开源项目在用，现由 Linux Foundation 旗下 Agentic AI Foundation 托管，VS Code 与 GitHub Copilot coding agent 已进入官方采用列表（2026-12-24 读取）。 <https://agents.md/>
- Codex hooks：可通过 `permissionDecision: deny` 或退出码 2 阻断，项目 hook 需受信任后才加载；官方称其为"护栏而非完整强制边界"。 <https://learn.chatgpt.com/docs/hooks>
- Agent Skills 规范与作者实践：`name` 与 `description` 必填，元数据常驻、正文按需加载；description 将核心意图与触发边界前置，并用正反用例评测触发精度；只补充模型原本不知道的领域/项目事实，按脆弱度校准控制粒度，给默认方案而非并列菜单。 <https://agentskills.io/specification> · <https://agentskills.io/skill-creation/best-practices> · <https://agentskills.io/skill-creation/optimizing-descriptions>
- Claude Code skills frontmatter 与列表预算：标准六字段之外提供 `when_to_use`、`arguments`、`disallowed-tools`、`effort`、`background`、`paths`、`shell` 等宿主扩展；技能列表按上下文比例裁剪，且单条 `description` + `when_to_use` 上限 1,536 字符，核心场景须前置。 <https://code.claude.com/docs/en/skills>
- OpenAI Codex 文档域迁移：`developers.openai.com/codex` 全站 308 永久迁移至 `learn.chatgpt.com`（2026-12-03 核实，本节旧域链接已改写为新域名）；官方扩展面现为 MCP、Skills & Plugins、Build skills、Hooks、Site tools (WebMCP)、Record & Replay 与 Subagents/Rules，插件另有提交审核通道与企业 GitHub 同步入口。 <https://learn.chatgpt.com/docs>
- ZCode 技能预算官方口径：已启用技能过多会导致 description 被精简、降低自动调用准确性，应只启用常用技能；`~/.agents/skills` 为官方兼容目录；`description` 上限 1,024 字符。 <https://zcode.z.ai/cn/docs/skill>
- Antigravity 官方扩展面：skills、rules、subagents、MCP、plugins 与 marketplace、hooks、sidecars；支持从 Claude Code、Codex、Cursor、Gemini CLI 导入 MCP、skills 与 rules。 <https://antigravity.google/docs>
- ZCode hooks：恰好七个事件（`SessionStart`、`UserPromptSubmit`、`PreToolUse`、`PermissionRequest`、`PostToolUse`、`PostToolUseFailure`、`Stop`）；退出码 2 在可阻止的事件中视为拒绝，在 `Stop` 中表示要求继续一轮（最多连续 3 次）；配置文件 hook 需 `hooks.enabled: true`。 <https://zcode.z.ai/cn/docs/hooks>（2026-12-26 读取）
