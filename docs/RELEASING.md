# 发布指南

每个版本的本机 staging 根目录是 `artifacts/deliveries/<version>/`，固定交付树如下：

```text
artifacts/deliveries/<version>/
├─ standard-install/           # skills-manager-<version>-bootstrap.zip：公共、无 skills/MCP
├─ portable/                   # skills-manager-<version>-portable.zip：公共、无 skills/MCP
├─ source/                     # skills-manager-<version>-source.zip：公共源码开发快照、无 skills/MCP
├─ private-snapshot/<run-id>/  # skills-manager-<version>-private-all-<run-id>.zip：仅私用、完整 skills/MCP 状态
├─ rescan/<run-id>/            # skills-manager-<version>-rescan-<run-id>.zip：辅助清单，非交付物
└─ skills-manager-<version>-SHA256SUMS.txt  # 三项公共 ZIP 的校验清单
```

前三项由以下命令生成，均包含公共工具源码；`source.zip` 额外包含开发测试、工作流和 `rules/global/` 源。三个公共包都不含 `agent/`、MCP 声明、目标仓画像、`vendor/`、`imports/` 或宿主目录状态。

```powershell
pwsh -NoProfile -File .\build.ps1
pwsh -NoProfile -File .\scripts\release\build-release.ps1 -Version <version>
```

随后只在本机生成第四项：

```powershell
.\skills.ps1 迁移 --mode private-all --version <version>
```

私用快照是明文、无口令的整机恢复快照：内容构成、宿主规则红线与恢复流程以[安装、绿色运行与迁移](INSTALLATION_AND_MIGRATION.md#私用全量快照)为唯一事实源。发布侧红线只有一条——不得进入公共 Release；可上传白名单见下段。

公共 Release 资产只上传 `standard-install/`、`portable/`、`source/` 中的 ZIP 和版本根目录的 `skills-manager-<version>-SHA256SUMS.txt`。公共源码的持续开发真值仍是 Git clone/fork/tag；`source.zip` 不含 `.git` 历史。构建、checksum、attestation 成功只证明 `repo_verified` 和制品来源，不证明宿主已经 `host_loaded` 或得到 `live_accepted`。

如制品有误，使用新的递增版本；不要覆盖已公开的 Release 资产或移动既有 tag。
