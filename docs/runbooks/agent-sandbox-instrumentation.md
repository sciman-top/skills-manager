# Agent 沙箱仪表化：指纹、实测结论与操作规则

**定位**：runbook。记录 agent 会话中进程被注入的沙箱仪表化（shim / 代理 / 守卫）的可检测指纹、单价结论与操作规则，防止把沙箱开销误读成代码成本。
**核实日期**：2026-10-05/06（本机 Windows / WorkBuddy 桌面版对照 ZCode 无指纹会话）。

---

## 1. 现象与可检测指纹

同一份测试在命中沙箱仪表化的 agent 会话与普通终端/CI 之间耗时可差 **10× 以上**（本机实测：WorkBuddy 命中指纹时单分片 1319.6s vs 干净会话 124.9s；ZCode 无指纹全量分片 211s）。

### 环境变量指纹（存在性不等于启用状态，需核对实际值）

| 变量 | 含义 |
| --- | --- |
| `CODEBUDDY_SAFE_DELETE_ENABLED=1` / `SANDBOX=1` | 安全删除 shim 与沙箱删除通道 |
| `CODEBUDDY_SAFE_DELETE_BULK_THRESHOLD=50` | 单轮（per turn）删除超 50 文件触发宿主弹窗确认（不限 Git Bash，PowerShell `Remove-Item` 同样受限） |
| `CODEBUDDY_SAFE_DELETE_BROKER_DELETE` / `BIN_DIR` / `REPORT_PATH` | 删除 broker IPC、safe-bin 包装与审计日志 |
| `NODE_OPTIONS` / `PYTHONPATH` 注入 shim | Node/Python 进程仪表化 |
| `SANDBOX_CENTER_IPC_ADDRESS` / `SANDBOX_CENTER_UID` | 沙箱控制面 IPC |

PowerShell 侧可查 `(Get-Command Remove-Item).CommandType`（`Function` 表示存在包装）。`run-local-quality-gates.ps1` 已按上述指纹阻断非 CI 的 `-Profile full`（`-AllowShimmedFull` 显式豁免）；`tests/run.ps1` 会在运行日志中记录 `environment.json` 与 `instrumented_sandbox=yes`。

> 同一环境含长期凭据（网关口令、GitHub token 等），**严禁把完整 `env` 输出粘进聊天、日志或提交**。

---

## 2. 实测单价结论（指纹面内）

被计费的是**变更类与进程启动**操作；读取/枚举/哈希基本 1× 正常。

| 操作 | 沙箱内实测 | 结论 |
| --- | --- | --- |
| 删除嵌套**目录** | **≈150–630 ms/目录**（深目录+多文件可超线性放大） | **首要成本因子**；`[IO.Directory]::Delete` 与 `Remove-Item` 同价（拦截在 .NET API 之下） |
| 删除扁平**文件** | ≈28 ms/文件（线性） | 比目录便宜 5–22×；调用次数本身不是成本因子 |
| 创建文件/目录 | ≈3–4 ms/项 | 便宜 |
| 子进程创建 / `git init` | `git init` 0.36–0.40s；子进程热态 ~1s，冷/争用间歇可达 60s+ | 次要成本因子；pwsh 首行冷启偶发长时间 0 字节日志 |
| 读取/枚举/哈希 | ≈1× 正常 | 纯读取不计费（但并发海量逐文件 open 会触发沙箱 `decide_file` 同步日志写入） |

---

## 3. 操作规则（防重现）

1. **耗时结论必须带执行环境条件**：报告耗时写明是否命中 shim 指纹，不在命中指纹时把耗时归因于代码或砍测试。
2. **按风险选验证，换位置不绕守卫**：agent 内默认沿 auto/focused 完成最低充分证明；确需 full 且被守卫阻断时，走已授权终端或 CI，**不得**关闭/绕过 shim、代理或拆小批删除规避 50 文件阈值。
3. **夹具最小化“产出目录数”，其次才是进程启动次数**：
   - `.git` 仅做存在性或 `gitdir:` 解析时改用**单行 `.git` 文件标记**（每仓少 9 个目录，见 `src/Git.ps1`）。
   - 确需真实 git 仓时预建一次再 `Copy-Item -Recurse` 复用，不每个夹具重跑 `git init/add/commit`。
4. **避免静默重定向干等**：进程冷启期间日志可能长时间 0 字节；判定挂死前先检查进程存活与 `reports/test-shards/**/targeted.receipt.json`。

---

## 4. 边界

- 以上单价为本机 2026-10-04/06 实测，随宿主版本可能变化；跨宿主复用前须重新探测。
- 本文不构成对任何宿主配置、shim 或代理的修改授权。
