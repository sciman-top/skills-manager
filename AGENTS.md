# AGENTS.md - skills-manager
**项目契约**: 2.0
**全局规则复核**: 9.95
**最后更新**: 2026-11-28

## 1. 产品边界与入口
- source of truth：`skills.json` 是 vendor、import、mapping、target、MCP 与 skill projection 的运行真源；`rules/global/common.md` 与 `rules/global/platforms/*.md` 是全局规则真源。
- entrypoint：`skills.ps1` 是唯一 CLI 入口；`build.ps1` 负责从 `src/` 与 `rules/global/` 生成受管产物。
- 本仓只同步技能、MCP 与规则，不接管模型、provider、auth、会话、权限或插件缓存。
- 项目根 `AGENTS.md` 是各宿主共同的项目规则源；`CLAUDE.md` 与 `GEMINI.md` 只做引用，不保留会触发双加载的 `.agents/rules/00-project.md`。
- 冻结面（仅真实故障修复，解冻须用户明确授权）见 [PRD §3.1](docs/product/skills-manager-vnext-prd.md)。新增能力前先读该节。
- 真值层级 `repo_verified -> filesystem_projected -> host_loaded -> live_accepted`，低层证据不得外推。

## 2. 构建与生成物
- `build.ps1` 从 `src/` 生成根 `skills.ps1` 与 `skills.lib/`，并从 `rules/global/` 生成六份全局宿主规则。`-Check` 只读核对漂移。禁止手改生成物。
- `vendor/`、`imports/`、`agent/` 与 ignored `reports/` 是物化或运行目录：先改 source、config 或 override，再构建。
- `skills.ps1 构建生效` 会写宿主目录，属于外部投影动作；仓库内开发验证只运行 `build.ps1` 与测试。
- runtime 为 PowerShell 7-only，Windows 优先。

## 3. 执行边界
- domain_invariants：禁止手改生成物，子代理并行不写同一文件，外置参考仓只读不改。
- 先用 `git diff` 分界用户或并发改动；不回退、不重排、不混入本次提交，不批量改写第三方 import。
- 新增文件、模块、门禁或文档前，须说明当前调用方、替代或删除了什么、最小证明。任一答不上即不做。
- 宿主配置、用户目录、MCP、远端等外部写入须有当前授权、预演和回滚入口。
- 请求指代不清时，先向用户确认目标，不以"最新文件"等启发式自选。
- 外置参考仓（`D:\CODE\external\`）属于其他项目的资产，本仓不再管理其刷新或基线；AI 会话不得修改其内容、ACL 或基线。
- 元治理测试（ResolveGateProfile、QualityGateAuto、CiWorkflow、TestRunner、BuildScript）冻结：仅真实故障时维护。

## 4. 最低门禁
- 本地默认 `scripts/quality/run-local-quality-gates.ps1 -Profile auto`，选档以 `scripts/quality/resolve-gate-profile.ps1` 为准；集成范围加 `-DiffBase <revision>`。
- 文档或规则：`git diff --check` 加受影响 verifier。`.github/` 改动按源码门禁执行；`workflow_dispatch` 只补同一 PR head 的完整运行，PR 的 `test` 仍需由 PR 事件关联并显示成功。
- 源码或配置：`build.ps1` 后跑受影响测试，并核对生成物无漂移。
- 只有 runtime、安全、数据、迁移、公开契约、依赖或打包风险，才在输入冻结后运行一次 `-Profile full`（约 3–5 分钟）。
- 证明覆盖当前独立失败后即停止；不为"更全面"重复同层门禁。
- 收口内门禁与验收的先后由会话自定（默认"输入冻结→门禁→验收"），不逐次请示；解除操作者明示的暂缓或审阅冻结仍须先问。
- CI 以 `-CheckGenerated` 只读核对已提交的生成物。
- 生成物 hook（[guard-generated.ps1](scripts/guard-generated.ps1)、[pre-commit](.githooks/pre-commit)）只是辅助，两个宿主共用同一副本，见 [宿主 Hook 强制面](docs/runbooks/agent-hook-enforcement.md)；Bash 写入不受 hook 覆盖，最终裁决是 CI。
- 全局规则文件相等只证明 `filesystem_projected`；`host_loaded` 需要 fresh host probe。

## 5. 收口
- 基线分支 `main`，upstream `origin/main`。远端 ruleset 要求 PR 与 `test` 检查（strict），不要求额外批准人数。合入走：推分支 → PR → CI 绿 → merge。禁止 force push。PR 的 required check 通过且 mergeStateStatus=CLEAN 时会话可自主合并并同步本地 main，无需逐次请示；操作者在任务中明示暂缓（如"暂不推送"）的，以其指令为准。
- 新增 `src/`、`scripts/`、`tests/`（fixtures 除外）或 `.github/` 文件的 PR 须由人加 `new-surface` 标签；CI 的 `verify-new-surface.ps1` 据此判定。文档新增不计入。
- 收口前按[工作流指南的复盘步骤](docs/product/ai-coding-workflow-guide.md#2-单任务流程)将有复用价值的已验证经验写回现有归宿。收口报告列验证命令与结果、未验证项、经验落点（无则省略），以及 `Removed:` 行（常规修复写 `N/A`）。
- 两台电脑同步见 [双机开发与规则同步 Runbook](docs/runbooks/dual-machine-rule-sync.md)。`fetch` 不会把远端提交整合进工作树。
- 失败沿原路径 focused 重验；回滚只撤本次切片，不覆盖无关 import、audit/MCP 或用户资产。
- 外置参考仓、宿主投影与 live acceptance 均为显式工作流，不属于普通编码完成条件；全局规则投影（`global-rules-*`，含隔离临时目录模拟与模拟验收）已获常驻授权（2026-10-18 裁决），按自带 plan/token/receipt 机制执行，无需逐次请示。
