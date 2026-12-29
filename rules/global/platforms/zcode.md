## B. ZCode 平台差异
<!-- verified: 2026-12-29 | zcode.z.ai/cn/docs/agents -->
### B.1 加载链
- 启动时拼接 `~/.zcode/AGENTS.md` 与 Workspace 根 `AGENTS.md`；不扫描嵌套规则，不展开 import/include，不持续读取 `CLAUDE.md`。
- 用户级 Skill 复用共享槽 `~/.agents/skills/<skill-name>/SKILL.md`；用户级 MCP 为 `~/.zcode/cli/config.json`，工作区为 `<workspace>/.zcode/config.json`（`.agents/mcp.json` 仅空时后备）。打开未知仓库前先审查工作区自动连接 MCP。
- Explore 子智能体默认不注入规则，委派时显式传递必要约束；子智能体不可再派子智能体。
### B.2 诊断与强制
- 最小诊断用当前 ZCode help 与规则面板，以新建 Workspace 任务核对 `host_loaded`。
- 冷技能路由承载面（A.3）：父任务或 ZCode 原生 Agent 执行，本仓不写代理配置或指定代理名。
### B.3 回退
- 接口不可用或权限拦截按 `platform_na` 留痕；静态文件一致不升级为 `host_loaded`。
