## B. WorkBuddy 平台差异
<!-- verified: 2026-10-05 | 本机 CODEBUDDY_CONFIG_DIR 实测 -->
### B.1 加载链
- 用户规则根按 `WORKBUDDY_CONFIG_DIR` > `CODEBUDDY_CONFIG_DIR` > 已有 `~/.workbuddy-ai`/`~/.workbuddy`/`~/.codebuddy` 解析（国内/国际版须显式区分 root），依次取 `CODEBUDDY.md`/`CODEBUDDY.mdc` 及 `rules/`。
- 项目自 cwd 向上逐层在目录与 `.codebuddy/` 依次取 `CODEBUDDY.{md,mdc}`/`AGENTS.{md,mdc}`；根 `AGENTS.md` 保持唯一项目真源。
### B.2 诊断与强制
- 用当前 help、规则面板与脱敏 `InstructionsLoaded`/session-start 日志核对真实 root；默认仅对已有或显式指定 root 计划投影，不自动写主目录。
### B.3 回退
- 解析失败、条件规则或配置根不确定时按 `platform_na` 留痕，不将静态候选升级为 `host_loaded`。
