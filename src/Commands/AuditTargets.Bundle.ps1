function New-AuditInstalledStateSnapshot([string]$context) {
    try {
        $liveCfg = LoadCfg
        $liveState = Get-AuditLiveInstalledState $liveCfg
        $configuredSupplySkills = if ($liveState.PSObject.Properties.Match('configured_supply_skills').Count -gt 0) { @($liveState.configured_supply_skills) } else { @(Get-InstalledSkillFacts $liveCfg) }
        $installedSkills = if ($liveState.PSObject.Properties.Match('profile_selected_skills').Count -gt 0) { @($liveState.profile_selected_skills) } else { @() }
        $externalSkills = @(Get-AuditExternalSkillFacts $liveCfg)
        $installedMcpServers = @(Get-AuditMcpServerFacts $liveCfg)
        return [pscustomobject]([ordered]@{
            snapshot_kind = "audit_input"
            source_of_truth = "live_configuration_and_profile_selection"
            captured_at = (Get-Date).ToString("o")
            live_skill_count = [int]$liveState.skill_count
            live_fingerprint = [string]$liveState.fingerprint
            live_configured_supply_skill_count = if ($liveState.PSObject.Properties.Match('configured_supply_skill_count').Count -gt 0) { [int]$liveState.configured_supply_skill_count } else { @($configuredSupplySkills).Count }
            live_configured_supply_fingerprint = if ($liveState.PSObject.Properties.Match('configured_supply_fingerprint').Count -gt 0) { [string]$liveState.configured_supply_fingerprint } else { Get-AuditFingerprintFromSkillFacts $configuredSupplySkills }
            inventory_semantics = [pscustomobject]([ordered]@{
                    skills = 'current_profile_selected_skills'
                    configured_supply_skills = 'all configured mapping and override sources; not an assertion of current host visibility or invocation'
                })
            profile_selection = if ($liveState.PSObject.Properties.Match('profile_selection').Count -gt 0) { $liveState.profile_selection } else { $null }
            profile_selection_status = if ($liveState.PSObject.Properties.Match('profile_selection_status').Count -gt 0) { [string]$liveState.profile_selection_status } else { 'not_observed' }
            profile_selection_unresolved_names = if ($liveState.PSObject.Properties.Match('profile_selection_unresolved_names').Count -gt 0) { @($liveState.profile_selection_unresolved_names) } else { @() }
            invocation_evidence = if ($liveState.PSObject.Properties.Match('invocation_evidence').Count -gt 0) { $liveState.invocation_evidence } else { [pscustomobject]@{ state = 'not_observed'; scope = 'audit_scanner'; evidence = 'No invocation ledger was supplied.' } }
            live_external_skill_count = if ($liveState.PSObject.Properties.Match('external_skill_count').Count -gt 0) { [int]$liveState.external_skill_count } else { 0 }
            live_external_skill_fingerprint = if ($liveState.PSObject.Properties.Match('external_skill_fingerprint').Count -gt 0) { [string]$liveState.external_skill_fingerprint } else { '' }
            live_mcp_server_count = if ($liveState.PSObject.Properties.Match("mcp_server_count").Count -gt 0) { [int]$liveState.mcp_server_count } else { 0 }
            live_mcp_fingerprint = if ($liveState.PSObject.Properties.Match("mcp_fingerprint").Count -gt 0) { [string]$liveState.mcp_fingerprint } else { "" }
            host_projection = if ($liveState.PSObject.Properties.Match('host_projection').Count -gt 0) { $liveState.host_projection } else { $null }
            skills = @($installedSkills)
            configured_supply_skills = @($configuredSupplySkills)
            external_skills = @($externalSkills)
            mcp_servers = @($installedMcpServers)
        })
    }
    catch { throw ("生成安装状态快照失败：{0}" -f $_.Exception.Message) }
}

function Write-AuditThreeFileBundle {
    param(
        [string]$ReportRoot,
        [string]$RunId,
        [string]$Mode,
        [string]$Query,
        $Config,
        [object[]]$Scans
    )
    Need ($Mode -eq "target-repo") "审查包只支持基于目标仓扫描的 target-repo 模式。"
    Need (@($Scans).Count -gt 0) "审查包至少需要一个目标仓扫描结果。"
    $installedState = New-AuditInstalledStateSnapshot "审查包生成时"
    $sourceStrategy = New-AuditSourceStrategy $Mode $Query
    $targetProfile = New-AuditTargetProfile $Scans $installedState.skills $installedState.configured_supply_skills $installedState.external_skills $installedState.mcp_servers
    $decisionInsights = New-AuditDecisionInsights $targetProfile $Scans $installedState.skills $installedState.mcp_servers $installedState $installedState.external_skills
    $target = "*"
    $snapshotPath = Join-Path $ReportRoot "snapshot.json"
    $recommendationsPath = Join-Path $ReportRoot "recommendations.json"
    $receiptPath = Join-Path $ReportRoot "receipt.json"
    $snapshot = [pscustomobject]([ordered]@{
        schema_version = 2
        snapshot_kind = "audit_input"
        run_id = $RunId
        mode = $Mode
        query = [string]$Query
        scan_contract = [pscustomobject]([ordered]@{
                schema_version = 1
                purpose = if ([string]::IsNullOrWhiteSpace($Query)) { "repository_capability_inventory" } else { "task_oriented_capability_fit" }
                query = [string]$Query
                target_count = @($Scans).Count
                aggregation = "all_enabled_targets"
                target_selector_policy = "--target is accepted only for compatibility and does not narrow the scan"
                evidence_scope = @("target repository files under the configured path, excluding generated/dependency/cache paths", "configured entrypoints and public contracts", "tests and formal product documents")
                prohibited_scope = @("user personal directories", "host auth/provider/session state", "unscanned repositories", "generated outputs and dependency caches")
                scan_budget = [pscustomobject]@{ max_source_files = 600; max_file_bytes = 1048576; max_text_bytes_per_file = 262144 }
                interpretation = if ([string]::IsNullOrWhiteSpace($Query)) { "No user goal was supplied; output is repository capability evidence only." } else { "The query is decision context, not proof that the repository lacks a capability." }
                stop_conditions = @("insufficient evidence", "target drift", "representative sampling ceiling", "contradictory evidence")
            })
        generated_at = (Get-Date).ToString("o")
        prompt_contract_version = Get-AuditPromptContractVersion
        installed_state = $installedState
        target_scans = @($Scans)
        target_profile = $targetProfile
        source_strategy = $sourceStrategy
        decision_insights = $decisionInsights
        native_ai_review = [pscustomobject]([ordered]@{
                schema_version = 2
                decision_owner = "host_ai"
                purpose = "Read-only semantic synthesis that highlights supported user needs and judges skill/MCP lifecycle candidates from explicit evidence; deterministic scanners remain the source of traceable facts and never infer retirement from profile absence."
                allowed_inputs = @("snapshot.json", "target_scans[].detected.*.evidence", "target_scans[].target.resolved_path referenced by evidence")
                prohibited_inputs = @("user-profile.json", "unscanned personal directories", "host auth/provider/session state", "unverified marketplace claims")
                required_output_properties = @("reason_target_profile", "sources", "confidence", "keyword_trace", "uncertainty_or_do_not_install", "semantic_review_for_each_retirement")
                evidence_rules = @(
                    "Reconcile contradictory source, dependency, test, and documentation evidence; do not silently choose the most optimistic interpretation.",
                    "First read scan_contract.query to identify the current task focus and priorities, then use target_profile.user_need_summary and target_profile.prioritized_needs to validate repository capabilities. The query does not rewrite scan facts or prove a capability gap. Raw hit counts and large-repository file volume do not prove user priority.",
                    "The portfolio image is the only user-need decision surface; target_scans are evidence partitions, not separate user-need profiles.",
                    "Promote a secondary or technical-context signal only after inspecting source evidence that establishes a core user journey; record the reason and uncertainty in recommendations.json.",
                    "Treat interface, persistence, testing, and operations signals as delivery context by default, not as direct product intent.",
                    "Treat low-confidence or documented-only signals as observations, not automatic install or removal justification.",
                    "installed_state.skills means current_profile_selected_skills, not all configured supply. Read configured_supply_skills only for source identity, rollback, and overlap analysis; it is not current host visibility or invocation evidence.",
                    "A profile absence, same-name implementation, override, or dependency closure is only an overlap fact. Host AI may propose retirement only after reviewing installed behavior, replacement coverage or obsolescence, usage evidence, migration, rollback, uncertainty, and the need for current-user confirmation.",
                    "installed_state.invocation_evidence=not_observed describes scanner telemetry only. Record explicit task evidence in recommendations.usage_observations with name, kind (skill/mcp), task, source, observed_at, stage (discovery/load/execution/acceptance), result (succeeded/failed/unknown), and provenance (host_observed/user_reported/controlled_replay). A discovery or load success is not execution or acceptance; user reports and controlled replay are not natural acceptance. Missing records cannot prove non-use or veto an otherwise supported addition or retirement.",
                    "Classify general and specialized skills by the reviewed task trigger and unique behavior, not by whether this scan calls them a primary need.",
                    "Each recommendation must remain reproducible from snapshot facts and current inspected sources."
                    "When scan_coverage.confidence_ceiling is representative_sample, sample-only signals cannot be treated as complete repository coverage."
                    "target_scans entries carrying head_reuse.provenance are unchanged-HEAD reuse of a prior clean scan: the content evidence is identical to a fresh scan and counts as fresh; entries with confidence_ceiling=skipped_dirty (dirty_skip) remain deferred and never count as fresh."
                    "A blank query permits repository capability inventory only; task-specific recommendations require an explicit query and target-local evidence."
                )
                mutation_policy = "recommendations.json only; host, skill, MCP, target-repository, and provider mutation are outside semantic review."
            })
        write_contract = [pscustomobject]@{
            editable_file = "recommendations.json"
            immutable_files = @("snapshot.json", "receipt.json")
            next_command = (".\skills.ps1 审查目标 校验预演 --recommendations `"{0}`" --dry-run-ack `"{1}`"" -f $recommendationsPath, (Get-AuditDryRunAckToken))
        }
        truth_boundary = "repo_snapshot_not_host_loaded"
    })
    $recommendations = New-AuditRecommendationsTemplate $RunId $target $Mode $Query
    Write-AuditJsonFile $snapshotPath $snapshot
    Write-AuditJsonFile $recommendationsPath $recommendations
    $receipt = [pscustomobject]([ordered]@{
        schema_version = 1
        run_id = $RunId
        mode = $Mode
        created_at = (Get-Date).ToString("o")
        updated_at = (Get-Date).ToString("o")
        success = $true
        persisted = $false
        truth_boundary = "repo_snapshot_created_not_reviewed_not_applied"
        scan = [pscustomobject]@{
            success = $true
            snapshot_sha256 = Get-FileContentHash $snapshotPath
            recommendations_template_sha256 = Get-FileContentHash $recommendationsPath
            target_count = @($Scans).Count
        }
        preflight = $null
        dry_run = $null
        workflow = $null
        apply = $null
    })
    Write-AuditJsonFile $receiptPath $receipt

    $required = @(
        [pscustomobject]@{ label = "snapshot.json"; path = $snapshotPath },
        [pscustomobject]@{ label = "recommendations.json"; path = $recommendationsPath },
        [pscustomobject]@{ label = "receipt.json"; path = $receiptPath }
    )
    Assert-AuditBundleRequiredFiles $required
    Write-Host ("审查包已生成：{0}" -f $ReportRoot) -ForegroundColor Green
    Write-Host "运行包固定为三个文件：" -ForegroundColor Cyan
    foreach ($item in $required) { Write-Host ("- {0}: {1}" -f $item.label, $item.path) }
    Write-Host "下一步：只读 snapshot.json，完成 recommendations.json，再执行校验预演；receipt.json 由命令维护。" -ForegroundColor Yellow
    return [pscustomobject]@{
        run_id = $RunId
        path = $ReportRoot
        mode = $Mode
        query = [string]$Query
        scans = @($Scans)
        files = @($required | ForEach-Object { [string]$_.path })
    }
}

function Resolve-AuditBundleOutputDirectory([string]$OutDir, [string]$RunId, [switch]$Force) {
    $reportRoot = if ([string]::IsNullOrWhiteSpace($OutDir)) { Get-AuditReportRoot $RunId } else { Resolve-AuditTargetPath $OutDir }
    if (-not [string]::IsNullOrWhiteSpace($OutDir) -and (Test-Path -LiteralPath $reportRoot -PathType Container) -and -not $Force) {
        if (@(Get-ChildItem -LiteralPath $reportRoot -Force -ErrorAction SilentlyContinue).Count -gt 0) {
            throw ("--out 目录已存在且非空，请使用新的 run-id 目录，或显式追加 --force：{0}" -f $reportRoot)
        }
    }
    EnsureDir $reportRoot
    return $reportRoot
}

function Get-AuditCarriedTargetScanMap([string]$ReportRoot, [string]$CurrentRunId, [object[]]$Targets) {
    # --skip-dirty 结转：在途修改仓以最近一次真实扫描画像参与评估（用户裁决
    # 2026-11-05）。证据必须带显式来源（dirty_skip.carried_from_*），且
    # confidence_ceiling 保持 skipped_dirty——New-AuditTargetProfile 据此把
    # 结转仓排除在组合汇总之外，旧信号不会在需求排序里冒充新鲜扫描。
    $map = @{}
    $outputPath = [IO.Path]::GetFullPath($ReportRoot).TrimEnd('\', '/')
    $bases = @((Split-Path -Parent $outputPath), (Split-Path -Parent (Get-AuditReportRoot $CurrentRunId))) | Select-Object -Unique
    $pending = @(
        @($Targets) | ForEach-Object {
            [pscustomobject]@{
                name = [string]$_.name
                resolved = ([IO.Path]::GetFullPath((Resolve-AuditTargetPath ([string]$_.path)))).TrimEnd('\', '/').ToLowerInvariant()
            }
        }
    )
    if ($pending.Count -eq 0) { return $map }
    $runDirs = @(
        foreach ($base in $bases) {
            if ([IO.Directory]::Exists($base)) {
                Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.FullName -ne $outputPath }
            }
        }
    )
    $snapshotFiles = @(foreach ($dir in $runDirs) {
        Get-Item -LiteralPath (Join-Path $dir.FullName 'snapshot.json') -ErrorAction SilentlyContinue
    })
    # “最近真实扫描”按定义只需要近期 run：报告目录会随历史无限增长（本机
    # 2026-12 实测 220 个 run 目录/150MB），倒序全量解析会让首个触发结转的
    # 目标仓单独承担约 8s 的 JSON 解析税。按 90 天新鲜度窗 + 最多 40 个 run
    # 截断；窗外的旧画像不再参与结转/复用，语义上仍与“最近快照”一致。
    $carryCutoffUtc = [DateTime]::UtcNow.AddDays(-90)
    $maxExaminedSnapshots = 40
    $examinedSnapshots = 0
    foreach ($file in @($snapshotFiles | Sort-Object LastWriteTimeUtc, FullName -Descending)) {
        if (@($pending).Count -eq 0) { break }
        if ($examinedSnapshots -ge $maxExaminedSnapshots) { break }
        if ($file.LastWriteTimeUtc -lt $carryCutoffUtc) { break }
        # 快照平均 ~1MB，40 份全量 ConvertFrom-Json 实测 ~2.4s（2026-12-26），
        # 其中绝大多数不含剩余 pending 目标。先读整段原文做 pending 名称
        # OrdinalIgnoreCase 预筛：任何名字都不出现 ⇒ 该快照不可能命中任何
        # pending 条目（name/resolved_path 都来自同一配置字面量），跳过解析
        # 不改变结果。名字被无关正文误提及只会多解析一次，不会漏配——预筛
        # 只省解析，不收紧语义。预算改按“检查过的窗口内快照”计数，与旧
        # “解析数”同窗同界，候选集与旧实现逐字节等价（含预算饱和截断位）。
        $examinedSnapshots++
        $raw = Get-ContentUtf8 $file.FullName
        $hasCandidate = $false
        foreach ($item in @($pending)) {
            if ($raw.IndexOf($item.name, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $hasCandidate = $true; break }
        }
        if (-not $hasCandidate) { continue }
        try { $prior = $raw | ConvertFrom-Json } catch { continue }
        $priorRunId = [string](Get-CfgObjectProperty $prior 'run_id')
        if ([string]::IsNullOrWhiteSpace($priorRunId)) { $priorRunId = $file.Directory.Name }
        # 两跳惯用法：Get-CfgObjectProperty 对数组属性走 Write-Output -NoEnumerate，
        # 直接 @(<调用>) 会把未枚举数组包成嵌套 [[entry]]；先赋变量再 @() 才是平铺。
        $priorScans = Get-CfgObjectProperty $prior "target_scans"
        if ($null -eq $priorScans) { $priorScans = @() }
        $priorScans = @($priorScans)
        $stillPending = @()
        foreach ($item in @($pending)) {
            $match = @($priorScans | Where-Object {
                $scanTarget = Get-CfgObjectProperty $_ "target"
                $coverage = Get-CfgObjectProperty $_ "scan_coverage"
                $scanPath = [string](Get-CfgObjectProperty $scanTarget "resolved_path")
                (([string](Get-CfgObjectProperty $scanTarget "name")) -eq $item.name) -and
                ([bool](Get-CfgObjectProperty $scanTarget "exists")) -and
                (-not [string]::IsNullOrWhiteSpace($scanPath)) -and
                ((([IO.Path]::GetFullPath($scanPath))).TrimEnd('\', '/').ToLowerInvariant() -eq $item.resolved) -and
                (([string](Get-CfgObjectProperty $coverage "confidence_ceiling")) -ne "skipped_dirty")
            } | Select-Object -First 1)
            if (@($match).Count -gt 0) { $map[$item.name] = [pscustomobject]@{ scan = $match[0]; run_id = $priorRunId } }
            else { $stillPending += $item }
        }
        $pending = @($stillPending)
    }
    return $map
}

function Copy-AuditCarriedDetectedFields($scan) {
    # 两跳取值：避免 @(<调用>) 把未枚举数组属性包成嵌套数组；脏仓结转与
    # HEAD 复用两条路径共用同一字段清单，防止漂移。
    $detected = Get-CfgObjectProperty $scan "detected"
    $copy = [ordered]@{}
    foreach ($detectedField in @("languages", "package_managers", "frameworks", "build_commands", "test_commands", "capabilities", "artifact_capabilities", "requirement_signals", "agent_rule_files", "notable_files")) {
        $detectedValue = Get-CfgObjectProperty $detected $detectedField
        $copy[$detectedField] = if ($null -eq $detectedValue) { @() } else { @($detectedValue) }
    }
    return $copy
}

function Get-AuditReusablePriorScan($candidateScan, $currentGitInfo) {
    # HEAD 未变复用门槛（2026-12-25 提速项）：上次画像必须是干净仓的真实扫描，
    # 且 HEAD 与本次完全一致——clean + 同 HEAD ⇒ git 受跟踪与未跟踪文件集相
    # 同、ignored 路径本就剪枝，内容证据与重扫等价。任何结构存疑（旧 schema、
    # 字段缺失、上次扫描时已脏）一律 fail-open 到全量重扫，不猜。
    if ($null -eq $candidateScan -or $null -eq $currentGitInfo) { return $null }
    if ([int](Get-CfgObjectProperty $candidateScan "schema_version") -ne 1) { return $null }
    $priorGit = Get-CfgObjectProperty $candidateScan "git"
    $priorCoverage = Get-CfgObjectProperty $candidateScan "scan_coverage"
    if ($null -eq $priorGit -or $null -eq $priorCoverage) { return $null }
    if (-not [bool](Get-CfgObjectProperty $priorGit "is_repo")) { return $null }
    if ([bool](Get-CfgObjectProperty $priorGit "dirty")) { return $null }
    $priorCommit = [string](Get-CfgObjectProperty $priorGit "commit")
    if ([string]::IsNullOrWhiteSpace($priorCommit)) { return $null }
    if ($priorCommit -ne [string]$currentGitInfo.commit) { return $null }
    if ([string](Get-CfgObjectProperty $priorCoverage "confidence_ceiling") -eq "skipped_dirty") { return $null }
    return $candidateScan
}

function Invoke-AuditTargetsScan {
    param([string]$Target, [string]$Query = "", [string]$OutDir, [switch]$Force, [switch]$SkipDirty, [switch]$NoReuse)
    $cfg = Load-AuditTargetsEffectiveConfig
    $targets = @($cfg.targets)
    if (-not [string]::IsNullOrWhiteSpace($Target)) {
        Write-Warning "审查目标 扫描始终汇总全部 enabled 目标仓；--target 仅为兼容保留，不再缩小扫描范围。"
    }
    $targets = @($targets | Where-Object { $_.PSObject.Properties.Match("enabled").Count -eq 0 -or [bool]$_.enabled })
    Need ($targets.Count -gt 0) "没有可扫描的目标仓。"
    $runId = Get-AuditRunId
    $reportRoot = Resolve-AuditBundleOutputDirectory $OutDir $runId -Force:$Force
    $carriedScans = $null
    # 2026-10-09 实测（8 逻辑核）：ForEach-Object -Parallel runspaces 下每仓
    # 耗时为串行的 2-4 倍（12-22s vs 2.5-6.5s），总墙钟不降反升——解释型 PS
    # 循环 + 正则在共享进程内争抢 GC/引擎锁，扫描是 CPU 串行型负载，保持
    # 逐仓串行；单仓耗时由 RepoFacts 的缓存/预筛优化承担。
    $scans = @($targets | ForEach-Object {
        $resolved = Resolve-AuditTargetPath ([string]$_.path)
        Write-Host ("Scanning {0} ..." -f $_.name)
        $timer = [Diagnostics.Stopwatch]::StartNew()
        # 在途修改仓（2026-12-26 起默认，--skip-dirty 保留为显式别名）：不重新
        # 采集画像，预检到 dirty 落同 schema 的跳过画像；有最近真实扫描时结转
        # 该画像并带 carried_from_* 来源标记（confidence_ceiling 保持
        # skipped_dirty，组合汇总不把它当新鲜扫描）。dirty_skip 是人工声明的
        # “whole repository deferred”范围；preflight 只忽略该仓的整个快照/工作树
        # 差异，仍要求 exists/is_repo 与当前目标匹配。-Force 显式要求全量实扫
        # （兼作无快照仓的播种位）。干净仓的指纹是空集哈希（无额外 git 子进程）；
        # 取证统一前置并传入实扫路径，避免二次取证。
        $gitInfo = if ($Force) { Get-AuditGitInfo $resolved } else { Get-AuditGitInfo $resolved -SkipDirtyFingerprint }
        if (-not $Force -and $gitInfo.dirty) {
            if ($null -eq $carriedScans) {
                $carriedScans = Get-AuditCarriedTargetScanMap $reportRoot $runId $targets
            }
            $carried = if ($carriedScans.ContainsKey([string]$_.name)) { $carriedScans[[string]$_.name] } else { $null }
            if ($null -ne $carried) {
                Write-Host ("Skipped {0}: dirty worktree (在途修改，结转最近快照 {1})" -f $_.name, [string]$carried.run_id)
                $carriedScan = $carried.scan
                $detectedCopy = Copy-AuditCarriedDetectedFields $carriedScan
                $carriedCoverage = Get-CfgObjectProperty $carriedScan "scan_coverage"
                $carriedScannedAt = Get-CfgObjectProperty $carriedScan "scanned_at"
                $coverageCopy = [ordered]@{
                    status = "carried_forward"
                    population_count = [int](Get-CfgObjectProperty $carriedCoverage "population_count")
                    sampled_count = [int](Get-CfgObjectProperty $carriedCoverage "sampled_count")
                    sample_limit = [int](Get-CfgObjectProperty $carriedCoverage "sample_limit")
                    truncated = [bool](Get-CfgObjectProperty $carriedCoverage "truncated")
                    large_file_count = [int](Get-CfgObjectProperty $carriedCoverage "large_file_count")
                    text_truncated_count = [int](Get-CfgObjectProperty $carriedCoverage "text_truncated_count")
                    self_referential_count = [int](Get-CfgObjectProperty $carriedCoverage "self_referential_count")
                    read_failure_count = [int](Get-CfgObjectProperty $carriedCoverage "read_failure_count")
                    sampled_by_kind = Get-CfgObjectProperty $carriedCoverage "sampled_by_kind"
                    confidence_ceiling = "skipped_dirty"
                }
                [pscustomobject]([ordered]@{
                    schema_version = 1
                    scanned_at = (Get-Date).ToString("o")
                    target = [ordered]@{
                        name = [string]$_.name
                        path = [string]$_.path
                        resolved_path = $resolved
                        exists = $true
                    }
                    git = $gitInfo
                    dirty_skip = [pscustomobject]([ordered]@{
                        declared_at = (Get-Date).ToString("o")
                        scope = "whole_repository"
                        reason = "worktree_dirty"
                        carried_from_run_id = [string]$carried.run_id
                        # ConvertFrom-Json 会把 ISO 日期串自动解析为 DateTime；
                        # 回写必须 ToString('o') 保住可比较的 ISO 形态。
                        carried_from_scanned_at = $(if ($carriedScannedAt -is [datetime]) { $carriedScannedAt.ToString('o') } else { [string]$carriedScannedAt })
                    })
                    detected = $detectedCopy
                    scan_coverage = $coverageCopy
                    risks = @("scan_skipped_dirty")
                })
                Write-Host ("Skipped {0}: {1:N2}s" -f $_.name, $timer.Elapsed.TotalSeconds)
                return
            }
            Write-Host ("Skipped {0}: dirty worktree (在途修改，未采集画像)" -f $_.name)
            [pscustomobject]([ordered]@{
                schema_version = 1
                scanned_at = (Get-Date).ToString("o")
                target = [ordered]@{
                    name = [string]$_.name
                    path = [string]$_.path
                    resolved_path = $resolved
                    exists = $true
                }
                git = $gitInfo
                dirty_skip = [pscustomobject]([ordered]@{
                    declared_at = (Get-Date).ToString("o")
                    scope = "whole_repository"
                    reason = "worktree_dirty"
                })
                detected = [ordered]@{
                    languages = @()
                    package_managers = @()
                    frameworks = @()
                    build_commands = @()
                    test_commands = @()
                    capabilities = @()
                    artifact_capabilities = @()
                    requirement_signals = @()
                    agent_rule_files = @()
                    notable_files = @()
                }
                scan_coverage = [pscustomobject]([ordered]@{
                    status = "skipped"
                    population_count = 0
                    sampled_count = 0
                    sample_limit = 600
                    truncated = $false
                    large_file_count = 0
                    text_truncated_count = 0
                    self_referential_count = 0
                    read_failure_count = 0
                    sampled_by_kind = [pscustomobject]@{ source_code = 0; supporting_code = 0; test = 0; non_product_code = 0 }
                    confidence_ceiling = "skipped_dirty"
                })
                # 不能把 git_dirty 写进 risks：审查推荐模板由上次扫描结果承载，
                # 这些风险会遮蔽 current_profile_selected_skills 等真实观察。
                risks = @("scan_skipped_dirty")
            })
            Write-Host ("Skipped {0}: {1:N2}s" -f $_.name, $timer.Elapsed.TotalSeconds)
            return
        }
        # HEAD 未变复用（默认启用，-NoReuse/-Force 关闭）：干净仓且 HEAD 与最近
        # 真实扫描一致时不再重采证据，复用该画像。复用件保留原 confidence_ceiling
        # （它是同内容的真实扫描，只是免了重复采集），组合汇总按新鲜扫描计入；
        # 来源经 head_reuse.carried_from_* 可追溯，不加风险标记。
        if (-not $NoReuse -and -not $Force -and $gitInfo.is_repo -and -not $gitInfo.dirty) {
            if ($null -eq $carriedScans) {
                $carriedScans = Get-AuditCarriedTargetScanMap $reportRoot $runId $targets
            }
            $prior = if ($carriedScans.ContainsKey([string]$_.name)) { $carriedScans[[string]$_.name] } else { $null }
            $priorScan = if ($null -ne $prior) { Get-AuditReusablePriorScan $prior.scan $gitInfo } else { $null }
            if ($null -ne $priorScan) {
                Write-Host ("Reused {0}: HEAD 未变，复用最近快照 {1}" -f $_.name, [string]$prior.run_id)
                $priorCoverage = Get-CfgObjectProperty $priorScan "scan_coverage"
                $priorScannedAt = Get-CfgObjectProperty $priorScan "scanned_at"
                $coverageCopy = [ordered]@{
                    population_count = [int](Get-CfgObjectProperty $priorCoverage "population_count")
                    sampled_count = [int](Get-CfgObjectProperty $priorCoverage "sampled_count")
                    sample_limit = [int](Get-CfgObjectProperty $priorCoverage "sample_limit")
                    truncated = [bool](Get-CfgObjectProperty $priorCoverage "truncated")
                    large_file_count = [int](Get-CfgObjectProperty $priorCoverage "large_file_count")
                    text_truncated_count = [int](Get-CfgObjectProperty $priorCoverage "text_truncated_count")
                    self_referential_count = [int](Get-CfgObjectProperty $priorCoverage "self_referential_count")
                    read_failure_count = [int](Get-CfgObjectProperty $priorCoverage "read_failure_count")
                    sampled_by_kind = Get-CfgObjectProperty $priorCoverage "sampled_by_kind"
                    confidence_ceiling = [string](Get-CfgObjectProperty $priorCoverage "confidence_ceiling")
                }
                [pscustomobject]([ordered]@{
                    schema_version = 1
                    scanned_at = (Get-Date).ToString("o")
                    target = [ordered]@{
                        name = [string]$_.name
                        path = [string]$_.path
                        resolved_path = $resolved
                        exists = $true
                    }
                    git = $gitInfo
                    # ConvertFrom-Json 会把 ISO 日期串自动解析为 DateTime；回写必须
                    # ToString('o') 保住可比较的 ISO 形态（与 dirty 结转同口径）。
                    head_reuse = [pscustomobject]([ordered]@{
                        declared_at = (Get-Date).ToString("o")
                        scope = "whole_repository"
                        reason = "unchanged_head"
                        carried_from_run_id = [string]$prior.run_id
                        carried_from_scanned_at = $(if ($priorScannedAt -is [datetime]) { $priorScannedAt.ToString('o') } else { [string]$priorScannedAt })
                    })
                    detected = Copy-AuditCarriedDetectedFields $priorScan
                    scan_coverage = [pscustomobject]$coverageCopy
                    risks = @()
                })
                Write-Host ("Reused {0}: {1:N2}s" -f $_.name, $timer.Elapsed.TotalSeconds)
                return
            }
        }
        New-AuditRepoScan ([string]$_.name) $resolved ([string]$_.path) $gitInfo
        Write-Host ("Scanned {0}: {1:N2}s" -f $_.name, $timer.Elapsed.TotalSeconds)
    })
    return Write-AuditThreeFileBundle $reportRoot $runId "target-repo" ([string]$Query) $cfg $scans
}
