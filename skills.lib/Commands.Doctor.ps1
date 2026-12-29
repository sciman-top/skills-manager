function Get-DoctorGitVersion {
    # doctor 是只读诊断：统一走直连 git 探针，不经 Invoke-GitCapture 的 Log 落盘宿主日志。
    $gitOut = & git version 2>$null
    if ($LASTEXITCODE -ne 0 -or $null -eq $gitOut) { throw "git version failed" }
    return (($gitOut | Select-Object -First 1).ToString().Trim())
}

function Get-DoctorOsDescription {
    try {
        $os = Get-CimInstance Win32_OperatingSystem
        if ($os -and -not [string]::IsNullOrWhiteSpace([string]$os.Caption)) {
            return ("{0} {1}" -f [string]$os.Caption, [string]$os.OSArchitecture).Trim()
        }
    }
    catch {}

    try {
        $description = [System.Runtime.InteropServices.RuntimeInformation]::OSDescription
        $architecture = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture
        if (-not [string]::IsNullOrWhiteSpace([string]$description)) {
            return ("{0} {1}" -f [string]$description, [string]$architecture).Trim()
        }
    }
    catch {}

    return $null
}

function Parse-DoctorArgs([string[]]$tokens) {
    $opts = [ordered]@{
        json = $false
        fix = $false
        dry_run_fix = $false
        strict = $false
        offline_contract = $false
    }
    if ($null -eq $tokens) { return [pscustomobject]$opts }

    for ($i = 0; $i -lt $tokens.Count; $i++) {
        $t = [string]$tokens[$i]
        if ([string]::IsNullOrWhiteSpace($t)) { continue }
        $k = $t.Trim().ToLowerInvariant()
        switch ($k) {
            "--json" { $opts.json = $true; continue }
            "-j" { $opts.json = $true; continue }
            "--fix" { $opts.fix = $true; continue }
            "--dry-run-fix" { $opts.dry_run_fix = $true; continue }
            "--strict" { $opts.strict = $true; continue }
            "--offline-contract" { $opts.offline_contract = $true; continue }
            default { throw ("未知 doctor 参数：{0}" -f $t) }
        }
    }
    if ($opts.offline_contract) {
        Need $opts.json "--offline-contract 仅用于 doctor --json 结构契约"
        Need (-not $opts.strict) "--offline-contract 不能与 --strict 组合"
        Need (-not $opts.fix -and -not $opts.dry_run_fix) "--offline-contract 不能与配置修复参数组合"
    }
    return [pscustomobject]$opts
}

function Apply-DoctorFixes($cfg, [switch]$Preview) {
    $result = [ordered]@{
        changed = $false
        applied = @()
    }
    if ($null -eq $cfg) { return [pscustomobject]$result }

    # low-risk fix #1: dedupe duplicate targets.path (keep first)
    if ($cfg.PSObject.Properties.Match("targets").Count -gt 0 -and $cfg.targets -ne $null) {
        $seenTarget = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
        $newTargets = @()
        foreach ($t in @($cfg.targets)) {
            if ($null -eq $t) { continue }
            $path = if ($t.PSObject.Properties.Match("path").Count -gt 0) { [string]$t.path } else { "" }
            if ([string]::IsNullOrWhiteSpace($path)) {
                $newTargets += $t
                continue
            }
            $norm = $path.Trim()
            if ($seenTarget.Add($norm)) {
                $newTargets += $t
            }
            else {
                $result.applied += ("删除重复 targets.path：{0}" -f $norm)
                $result.changed = $true
            }
        }
        if ($result.changed -and -not $Preview) { $cfg.targets = @($newTargets) }
    }

    # low-risk fix #2: remove mappings referencing missing vendor
    if ($cfg.PSObject.Properties.Match("mappings").Count -gt 0 -and $cfg.mappings -ne $null) {
        $vendors = if ($cfg.PSObject.Properties.Match("vendors").Count -gt 0 -and $cfg.vendors -ne $null) { @($cfg.vendors) } else { @() }
        $vendorSet = New-CfgVendorNameSet $vendors

        $newMappings = @()
        foreach ($m in @($cfg.mappings)) {
            if ($null -eq $m) { continue }
            $vendor = if ($m.PSObject.Properties.Match("vendor").Count -gt 0) { [string]$m.vendor } else { "" }
            if ([string]::IsNullOrWhiteSpace($vendor) -or $vendorSet.Contains($vendor)) {
                $newMappings += $m
                continue
            }
            $from = if ($m.PSObject.Properties.Match("from").Count -gt 0) { [string]$m.from } else { "" }
            $to = if ($m.PSObject.Properties.Match("to").Count -gt 0) { [string]$m.to } else { "" }
            $result.applied += ("删除无效 mapping：vendor={0}, from={1}, to={2}" -f $vendor, $from, $to)
            $result.changed = $true
        }
        if ($result.changed -and -not $Preview) { $cfg.mappings = @($newMappings) }
    }

    $result.applied = @($result.applied)
    return [pscustomobject]$result
}

function Test-DoctorTcpConnect([string]$HostName, [int]$Port) {
    # TcpClient 直连替代 Test-NetConnection：后者先 ICMP+DNS 再 TCP，典型 1-8s；
    # 2s 超时的 TCP 连接即为本探测的真实信号。独立成函数供测试 mock。
    try {
        $client = [Net.Sockets.TcpClient]::new()
        try {
            $connect = $client.ConnectAsync($HostName, $Port)
            return ($connect.Wait(2000) -and $client.Connected)
        }
        finally { $client.Dispose() }
    }
    catch { return $false }
}
function Test-DoctorGitHubConnection {
    if (Test-DoctorTcpConnect "github.com" 443) {
        return [pscustomobject]@{ ok = $true; method = "tcp"; detail = "" }
    }

    if (Get-Command gh -ErrorAction SilentlyContinue) {
        try {
            $ghOutput = @(& gh api user --jq .login 2>$null)
            if ($LASTEXITCODE -eq 0 -and $ghOutput.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace([string]$ghOutput[0])) {
                return [pscustomobject]@{ ok = $true; method = "gh_api"; detail = [string]$ghOutput[0] }
            }
        }
        catch {}
    }

    try {
        $probe = Invoke-GitCapture @("ls-remote", "--exit-code", "https://github.com/github/gitignore.git", "HEAD")
        if (-not [string]::IsNullOrWhiteSpace([string]$probe)) {
            return [pscustomobject]@{ ok = $true; method = "git_ls_remote"; detail = "" }
        }
    }
    catch {}

    return [pscustomobject]@{ ok = $false; method = "none"; detail = "github.com tcp, gh api, and git ls-remote probes failed" }
}

function Test-McpLoopbackHost([string]$HostName) {
    if ([string]::IsNullOrWhiteSpace($HostName)) { return $false }
    if ([string]::Equals($HostName, 'localhost', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    $address = $null
    if (-not [Net.IPAddress]::TryParse($HostName, [ref]$address)) { return $false }
    return [Net.IPAddress]::IsLoopback($address)
}

function Get-McpTransportDiagnostics($cfg) {
    $diagnostics = [Collections.Generic.List[object]]::new()
    if ($null -eq $cfg -or $cfg.PSObject.Properties.Match('mcp_servers').Count -eq 0) { return @() }
    foreach ($server in @($cfg.mcp_servers)) {
        if ($null -eq $server -or -not [string]::Equals([string]$server.transport, 'http', [StringComparison]::OrdinalIgnoreCase)) { continue }
        $name = ([string]$server.name).Trim()
        $url = ([string]$server.url).Trim()
        $parsed = $null
        $valid = [Uri]::TryCreate($url, [UriKind]::Absolute, [ref]$parsed) -and $parsed.Scheme -in @([Uri]::UriSchemeHttp, [Uri]::UriSchemeHttps)
        $loopback = $valid -and (Test-McpLoopbackHost $parsed.Host)
        $security = if (-not $valid) { 'invalid_url' } elseif ($parsed.Scheme -eq [Uri]::UriSchemeHttps) { 'encrypted' } elseif ($loopback) { 'loopback_plaintext' } else { 'remote_plaintext' }
        $authConfigured = $server.PSObject.Properties.Match('bearer_token_env_var').Count -gt 0 -and -not [string]::IsNullOrWhiteSpace([string]$server.bearer_token_env_var)
        if (-not $authConfigured -and $server.PSObject.Properties.Match('headers').Count -gt 0 -and $null -ne $server.headers) {
            $authConfigured = @($server.headers.PSObject.Properties | Where-Object { $_.Name -match '^(?i:authorization|proxy-authorization)$' }).Count -gt 0
        }
        $diagnostics.Add([pscustomobject][ordered]@{
                name = $name
                configured_transport = 'http'
                protocol = 'streamable_http'
                url = $url
                security = $security
                loopback = $loopback
                auth_configured = $authConfigured
                warning_code = if ($security -eq 'remote_plaintext') { 'remote_plaintext_http' } else { '' }
            }) | Out-Null
    }
    return @($diagnostics.ToArray())
}

function Get-DoctorMcpRiskControls($cfg) {
    $profileConfigured = $false
    $activeProfile = ''
    $servers = @()
    $activeServers = @()
    if ($null -ne $cfg -and $cfg.PSObject.Properties.Match('mcp_servers').Count -gt 0) {
        $servers = @($cfg.mcp_servers)
    }

    if ($null -ne $cfg -and $cfg.PSObject.Properties.Match('mcp_profiles').Count -gt 0 -and $null -ne $cfg.mcp_profiles) {
        $profileConfigured = $true
        $activeProfile = ([string]$cfg.mcp_profiles.active).Trim()
        try {
            # Resolve-McpProfileServers is the same profile source used by
            # syncMCP. Keep doctor aligned with the write path while remaining
            # read-only; malformed profiles are reported by the config contract.
            $servers = @(Resolve-McpProfileServers $cfg)
        }
        catch {
            # Preserve a useful diagnostic even when contract validation has
            # already identified the malformed profile.
            $servers = @($cfg.mcp_servers)
        }
    }

    $activeServers = @($servers | Where-Object {
            $_.PSObject.Properties.Match('enabled').Count -eq 0 -or [bool]$_.enabled
        })
    $activeNames = @($activeServers | ForEach-Object { ([string]$_.name).Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $remoteHttpCount = @($activeServers | Where-Object {
            [string]$_.transport -eq 'http' -and
            (@(Get-McpTransportDiagnostics ([pscustomobject]@{ mcp_servers = @($_) })) | Where-Object { -not [bool]$_.loopback }).Count -gt 0
        }).Count
    $isDefaultProfile = [string]::Equals($activeProfile, 'default', [StringComparison]::OrdinalIgnoreCase)
    $isOffProfile = [string]::Equals($activeProfile, 'off', [StringComparison]::OrdinalIgnoreCase)

    return [ordered]@{
        profile_configured = $profileConfigured
        active_profile = $activeProfile
        active_server_count = $activeServers.Count
        active_server_names = @($activeNames)
        active_remote_http_count = $remoteHttpCount
        default_profile_empty = ($isDefaultProfile -and $activeServers.Count -eq 0)
        off_profile_empty = ($isOffProfile -and $activeServers.Count -eq 0)
        default_profile_has_active_servers = ($isDefaultProfile -and $activeServers.Count -gt 0)
        read_only = $true
    }
}

function Test-DoctorColdSkillForm {
    # Cold discovery requires sibling adjacency: the projected router must be a
    # junction into the managed tree, otherwise every catalog entry resolves to
    # a missing sibling and the whole catalog goes stale (live probe F4,
    # 2026-10-03: 79x entrypoint_unavailable -> candidates cleared).  A copy of
    # the router package has the right name and passes the declared-vs-projected
    # diff above, so the form must be checked explicitly.
    param(
        [Parameter(Mandatory = $true)][string]$HostRoot,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][string[]]$ExpectedSkillNames
    )
    $result = [ordered]@{ ok = $true; warnings = @() }
    if (-not (Test-Path -LiteralPath $HostRoot -PathType Container)) { return $result }
    foreach ($name in @($ExpectedSkillNames)) {
        $dir = Join-Path $HostRoot $name
        $item = $null
        try { $item = Get-Item -LiteralPath $dir -Force -ErrorAction Stop } catch { $item = $null }
        if ($null -eq $item) { continue } # absence is already reported by the projection diff
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) {
            $result.warnings += ("{0}: 拷贝形态投影（非 junction），冷发现 sibling 邻接失效" -f $name)
            $result.ok = $false
            continue
        }
        $targets = @($item.Target | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
        if ($targets.Count -eq 0) {
            $result.warnings += ("{0}: reparse 投影缺少 link target" -f $name)
            $result.ok = $false
            continue
        }
        $linkTarget = [string]$targets[0]
        if (-not [IO.Path]::IsPathRooted($linkTarget)) { $linkTarget = [IO.Path]::GetFullPath((Join-Path $dir $linkTarget)) }
        if (-not (Test-Path -LiteralPath $linkTarget)) {
            $result.warnings += ("{0}: junction 目标不可达: {1}" -f $name, $linkTarget)
            $result.ok = $false
        }
    }
    return $result
}

function Test-DoctorHostRootLinkTargets {
    # A declared skill projected as a junction whose target still resolves
    # passes the declared-vs-projected diff above even when the target escapes
    # the managed tree (old repo location, foreign copy).  The host then lists
    # the right name and cold-loads a stale catalog through it while doctor
    # stays green, so a declared skill must only pass when its junction target
    # stays inside the managed source.  Unreachable targets and copy-form
    # entries stay in Test-DoctorColdSkillForm; this check is only about
    # resolvable-but-out-of-tree targets of expected skills.  Entries outside
    # the expected set are user assets and are not flagged here.
    param(
        [Parameter(Mandatory = $true)][string]$HostRoot,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][string[]]$ExpectedSkillNames,
        [Parameter(Mandatory = $true)][string]$ManagedSourceRoot
    )
    $result = [ordered]@{ ok = $true; warnings = @(); escaped = @() }
    if (-not (Test-Path -LiteralPath $HostRoot -PathType Container)) { return $result }
    if (-not (Test-Path -LiteralPath $ManagedSourceRoot -PathType Container)) { return $result }
    $managedPrefix = $ManagedSourceRoot.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    foreach ($name in @($ExpectedSkillNames)) {
        $dir = Join-Path $HostRoot $name
        $item = $null
        try { $item = Get-Item -LiteralPath $dir -Force -ErrorAction Stop } catch { $item = $null }
        if ($null -eq $item) { continue } # absence is already reported by the projection diff
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) { continue } # copy form is reported by Test-DoctorColdSkillForm
        $targets = @($item.Target | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
        if ($targets.Count -eq 0) { continue } # missing target is reported by Test-DoctorColdSkillForm
        $linkTarget = [string]$targets[0]
        $resolvedLinkTarget = if ([IO.Path]::IsPathRooted($linkTarget)) { [IO.Path]::GetFullPath($linkTarget) } else { [IO.Path]::GetFullPath((Join-Path $HostRoot $linkTarget)) }
        if (-not (Test-Path -LiteralPath $resolvedLinkTarget)) { continue } # unreachable is reported by Test-DoctorColdSkillForm
        if (-not $resolvedLinkTarget.StartsWith($managedPrefix, [StringComparison]::OrdinalIgnoreCase)) {
            $result.escaped += $name
            $result.warnings += ("{0}: junction 目标越界: {1}（受管树外的可解析副本会让冷发现命中陈旧内容）" -f $name, $resolvedLinkTarget)
            $result.ok = $false
        }
    }
    return $result
}

function Test-DoctorColdCatalogHealth {
    # Repo-side cold catalog health, independent of any host: the neutral and
    # router-embedded mirrors must exist and stay byte-identical, and catalog
    # entries must still match the materialized agent/ files.  Drift here fails
    # every candidate at discovery time (entrypoint/package hash), so doctor
    # must surface it before a host AI hits the dead catalog.
    param(
        [Parameter(Mandatory = $true)][string]$ManagedSourceRoot,
        [string]$NeutralCatalogPath = '',
        [string]$RouterCatalogMirrorPath = ''
    )
    $result = [ordered]@{ ok = $true; warnings = @() }
    if (-not (Test-Path -LiteralPath $ManagedSourceRoot -PathType Container)) {
        $result.warnings += ("cold_discovery: 受管技能源缺失: {0}" -f $ManagedSourceRoot)
        $result.ok = $false
        return $result
    }
    $neutralCatalog = if ([string]::IsNullOrWhiteSpace($NeutralCatalogPath)) { Join-Path $ManagedSourceRoot '.skills-manager\catalog.json' } else { $NeutralCatalogPath }
    $routerDir = Join-Path $ManagedSourceRoot 'capability-router'
    $routerMirror = if ([string]::IsNullOrWhiteSpace($RouterCatalogMirrorPath)) { Join-Path $routerDir 'catalog.json' } else { $RouterCatalogMirrorPath }
    $checkMirror = (-not [string]::IsNullOrWhiteSpace($RouterCatalogMirrorPath)) -or (Test-Path -LiteralPath $routerDir -PathType Container)
    $neutralExists = Test-Path -LiteralPath $neutralCatalog -PathType Leaf
    $mirrorExists = $checkMirror -and (Test-Path -LiteralPath $routerMirror -PathType Leaf)
    if (-not $neutralExists) {
        $result.warnings += ("cold_discovery: 中性 catalog 缺失: {0}" -f $neutralCatalog)
        $result.ok = $false
    }
    if ($checkMirror -and -not $mirrorExists) {
        $result.warnings += ("cold_discovery: router 内 catalog 镜像缺失: {0}" -f $routerMirror)
        $result.ok = $false
    }
    if ($neutralExists -and $mirrorExists) {
        $neutralHash = (Get-FileHash -LiteralPath $neutralCatalog -Algorithm SHA256).Hash
        $mirrorHash = (Get-FileHash -LiteralPath $routerMirror -Algorithm SHA256).Hash
        if ($neutralHash -ne $mirrorHash) {
            $result.warnings += "cold_discovery: 两份 catalog 镜像字节不一致（.skills-manager 与 capability-router），需重新构建"
            $result.ok = $false
        }
    }
    if ($neutralExists) {
        try { $catalog = Get-Content -LiteralPath $neutralCatalog -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $catalog = $null }
        if ($null -eq $catalog -or $null -eq $catalog.skills) {
            $result.warnings += "cold_discovery: 中性 catalog 不是有效 JSON 或缺少 skills"
            $result.ok = $false
        }
        else {
            $catalogRoot = [IO.Path]::GetFullPath((Split-Path -Parent $neutralCatalog))
            $skillNames = @($catalog.skills | ForEach-Object { [string]$_.name } | Sort-Object)
            $packageSamples = @($skillNames | Where-Object { $_ -eq 'capability-router' })
            $packageSamples = @($packageSamples + @($skillNames | Select-Object -First 1) + @($skillNames | Select-Object -Last 1) | Sort-Object -Unique)
            foreach ($skill in @($catalog.skills)) {
                $entryPath = [IO.Path]::GetFullPath((Join-Path $catalogRoot ([string]$skill.relative_path)))
                if (-not (Test-Path -LiteralPath $entryPath -PathType Leaf)) {
                    $result.warnings += ("cold_discovery: {0}: catalog 入口缺失" -f $skill.name)
                    $result.ok = $false
                    continue
                }
                $actual = (Get-FileHash -LiteralPath $entryPath -Algorithm SHA256).Hash.ToLowerInvariant()
                if ($actual -cne ([string]$skill.entrypoint_sha256).ToLowerInvariant()) {
                    $result.warnings += ("cold_discovery: {0}: 入口哈希漂移，需重新构建 catalog" -f $skill.name)
                    $result.ok = $false
                }
                if ($packageSamples -notcontains [string]$skill.name) { continue }
                $packageDir = Split-Path -Parent $entryPath
                $items = @(Get-ChildItem -LiteralPath $packageDir -Recurse -Force -ErrorAction SilentlyContinue)
                $reparse = @($items | Where-Object { ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 })
                if ($reparse.Count -gt 0) { continue }
                $parts = [Collections.Generic.List[string]]::new()
                foreach ($file in @($items | Where-Object { -not $_.PSIsContainer } | Sort-Object FullName)) {
                    $relative = $file.FullName.Substring($packageDir.Length).TrimStart('\', '/').Replace('\', '/')
                    if ($relative -eq 'catalog.json') { continue }
                    $parts.Add(('{0}|{1}' -f $relative, ([string](Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash).ToLowerInvariant())) | Out-Null
                }
                $sha = [Security.Cryptography.SHA256]::Create()
                try {
                    $packageActual = (($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($parts.ToArray() -join "`n")))) | ForEach-Object { $_.ToString('x2') }) -join ''
                }
                finally { $sha.Dispose() }
                if ($packageActual -cne ([string]$skill.package_sha256).ToLowerInvariant()) {
                    $result.warnings += ("cold_discovery: {0}: 包哈希漂移，需重新构建 catalog" -f $skill.name)
                    $result.ok = $false
                }
            }
        }
    }
    return $result
}

function Get-DoctorColdMaterializationSources($Cfg) {
    # Effective-source map for the cold source-parity check.  Mirrors the
    # materialization order in 构建Agent: mappings first (config order, last
    # valid one wins), then overrides layers replace the mapped source
    # wholesale.  Resolution is delegated to the build's own resolver so this
    # map cannot disagree with what 构建生效 would materialize.
    $sources = @{}
    if ($null -eq $Cfg) { return $sources }
    $resolveContext = New-AgentMappingResolveContext
    foreach ($m in @($Cfg.mappings)) {
        try {
            $resolved = Resolve-AgentMappingForAgent $Cfg $m $resolveContext
            if ($null -eq $resolved -or -not [bool]$resolved.sync -or -not [bool]$resolved.source_valid) { continue }
            if (-not (Test-ResolvedAgentMappingSkillDir $resolved $resolveContext)) { continue }
            $sources[[string]$resolved.to] = [string]$resolved.src_full
        }
        catch { continue }
    }
    foreach ($d in (Get-OverridesDirs)) {
        try {
            $targetName = Get-CanonicalSkillTargetName $d.FullName $d.Name
            if ([string]::IsNullOrWhiteSpace($targetName)) { continue }
            $sources[$targetName] = [string]$d.FullName
        }
        catch { continue }
    }
    return $sources
}

function Get-DoctorTreeFileMap([string]$Root) {
    # Relative path -> raw-byte SHA-256.  Raw hashes keep the comparison exact
    # for binaries; SKILL.md gets a text-level re-check in the caller because
    # the build legitimately rewrites it (BOM strip, placeholder expansion).
    $map = @{}
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return $map }
    $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    foreach ($file in @(Get-ChildItem -LiteralPath $rootFull -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        $relative = $file.FullName.Substring($rootFull.Length).TrimStart('\', '/').Replace('\', '/')
        $map[$relative] = ([string](Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash).ToLowerInvariant()
    }
    return $map
}

function Test-DoctorSkillTreeParity {
    # Compares one source tree against its materialized copy.  Returns a list
    # of drift descriptions; empty means byte-parity modulo the documented
    # build transforms.  Pure function: all roots are caller-supplied.
    param(
        [Parameter(Mandatory = $true)][string]$SourceRoot,
        [Parameter(Mandatory = $true)][string]$MaterializedRoot,
        [string[]]$AgentGeneratedRelativePaths = @()
    )
    $drift = @()
    $sourceFiles = Get-DoctorTreeFileMap -Root $SourceRoot
    $materializedFiles = Get-DoctorTreeFileMap -Root $MaterializedRoot
    foreach ($generated in @($AgentGeneratedRelativePaths)) {
        if ($materializedFiles.ContainsKey($generated)) { $materializedFiles.Remove($generated) }
    }
    foreach ($relative in @($sourceFiles.Keys | Sort-Object)) {
        if (-not $materializedFiles.ContainsKey($relative)) {
            $drift += ("源新增未物化 {0}" -f $relative)
            continue
        }
        if ([string]$sourceFiles[$relative] -eq [string]$materializedFiles[$relative]) { continue }
        if ($relative -notmatch '(^|/)SKILL\.md$') {
            $drift += ("内容不一致 {0}" -f $relative)
            continue
        }
        # The build rewrites SKILL.md after mirroring: BOM is stripped and a
        # single-line relative-*.md placeholder is expanded to its target's
        # content.  Replicate both before declaring drift.
        $sourcePath = Join-Path $SourceRoot ($relative -replace '/', '\')
        $expected = Get-ContentUtf8 $sourcePath
        $placeholderTarget = Resolve-RelativeSkillPlaceholderTarget $sourcePath $SourceRoot
        if (-not [string]::IsNullOrWhiteSpace([string]$placeholderTarget)) {
            $expected = Get-ContentUtf8 ([string]$placeholderTarget)
        }
        $actual = Get-ContentUtf8 (Join-Path $MaterializedRoot ($relative -replace '/', '\'))
        if (-not [string]::Equals([string]$expected, [string]$actual, [System.StringComparison]::Ordinal)) {
            $drift += ("内容不一致 {0}" -f $relative)
        }
    }
    foreach ($relative in @($materializedFiles.Keys | Where-Object { -not $sourceFiles.ContainsKey($_) } | Sort-Object)) {
        $drift += ("物化多出文件 {0}" -f $relative)
    }
    return $drift
}

function Test-DoctorColdSourceParity {
    # Source-vs-materialized parity for the cold skill supply.  Catalog health
    # above only proves agent/ matches the catalog; a source edit without a
    # following 构建生效 leaves the deployed router/skill stale while every
    # catalog check stays green (2026-10-18: two cold-discovery fixes sat in
    # overrides/ unmaterialized with an all-green doctor).  Compares each
    # agent/<skill> tree against its effective source, excluding exactly the
    # files the build itself generates after mirroring: the router's catalog
    # mirror.
    param(
        [Parameter(Mandatory = $true)]$ResolvedSources,
        [Parameter(Mandatory = $true)][string]$ManagedSourceRoot
    )
    $result = [ordered]@{ ok = $true; warnings = @(); compared = 0 }
    if (-not (Test-Path -LiteralPath $ManagedSourceRoot -PathType Container)) { return $result }
    foreach ($name in @($ResolvedSources.Keys | Sort-Object)) {
        $sourceDir = [string]$ResolvedSources[$name]
        $agentDir = Join-Path $ManagedSourceRoot $name
        if (-not (Test-Path -LiteralPath $agentDir -PathType Container)) { continue }
        if (-not (Test-Path -LiteralPath $sourceDir -PathType Container)) {
            $result.warnings += ("cold_discovery: {0}: 源目录缺失，无法核对源↔物化一致性: {1}" -f $name, $sourceDir)
            $result.ok = $false
            continue
        }
        $generated = @('catalog.json')
        $drift = Test-DoctorSkillTreeParity -SourceRoot $sourceDir -MaterializedRoot $agentDir -AgentGeneratedRelativePaths $generated
        if (@($drift).Count -gt 0) {
            $result.warnings += ("cold_discovery: {0}: 源与物化漂移，需重新构建生效: {1}" -f $name, (@($drift) -join '; '))
            $result.ok = $false
            continue
        }
        $result.compared++
    }
    return $result
}

function Get-DoctorProjectionHostRoots {
    # Host routing: user_skill_root belongs to Codex.  Every other root
    # comes from the same managed-link target declarations used to project
    # skills; optional compatibility declarations are additive only.  A host
    # may legitimately declare several roots (dual-edition WorkBuddy):
    # identical duplicates collapse and distinct roots are all checked
    # independently, so there is intentionally no single-root conflict signal.
    param($Projection, $Config, [string]$RepoRoot)
    $rootByHost = [ordered]@{}
    $rootByHost['codex'] = @((Resolve-SkillProjectionPath ([string]$Projection.user_skill_root) $RepoRoot))
    $declaredHosts = @('codex')
    foreach ($declaration in @(Get-SkillProjectionHostRootDeclarations $Config)) {
        $hostName = ([string]$declaration.host).Trim().ToLowerInvariant()
        $hostRoot = Resolve-SkillProjectionPath ([string]$declaration.path) $RepoRoot
        if ($rootByHost.Contains($hostName)) {
            if (@($rootByHost[$hostName] | Where-Object { [string]::Equals([string]$_, [string]$hostRoot, [StringComparison]::OrdinalIgnoreCase) }).Count -eq 0) { $rootByHost[$hostName] += $hostRoot }
            continue
        }
        $rootByHost[$hostName] = @($hostRoot)
        if ($hostName -notin $declaredHosts) { $declaredHosts += $hostName }
    }
    return [pscustomobject]@{ roots = $rootByHost; declared_hosts = $declaredHosts }
}

function Get-DoctorSkillProjectionConsistency {
    # Configuration/profile declaration drift silently changes what each host
    # actually projects; check every declared host, not just the Codex surface.
    # Boundary: this compares declared config against projected directories
    # (filesystem_projected); it does not prove host_loaded or invocation.
    $result = [ordered]@{ ok = $true; warnings = @(); detail = "" }
    try {
        $cfg = LoadCfg -NoAutoFix
        $projection = if ($cfg.PSObject.Properties.Match('skill_projection').Count -gt 0) { $cfg.skill_projection } else { $null }
        if ($null -eq $projection) {
            $result.detail = "skill_projection not configured"
            return $result
        }

        $hostRootMap = Get-DoctorProjectionHostRoots -Projection $projection -Config $cfg -RepoRoot $Root
        $rootByHost = $hostRootMap.roots
        $declaredHosts = @($hostRootMap.declared_hosts)
        if (Test-OperationObjectProperty $projection 'projection_profiles') {
            $profilesConfig = Get-OperationObjectProperty $projection 'projection_profiles'
            $hostsConfig = Get-OperationObjectProperty $profilesConfig 'hosts'
            if ($null -ne $hostsConfig) {
                foreach ($configuredHost in @($hostsConfig.PSObject.Properties.Name)) {
                    if ($configuredHost -notin $declaredHosts) { $declaredHosts += $configuredHost }
                }
            }
        }

        $details = @()
        $managedSource = ''
        foreach ($hostName in $declaredHosts) {
            try {
                $selection = Resolve-SkillProjectionSelection -ProjectionConfig $projection -HostName $hostName
            }
            catch {
                $result.ok = $false
                $result.warnings += ("{0}: projection_selection_invalid: {1}" -f $hostName, $_.Exception.Message)
                continue
            }
            # projection_profiles is the source of truth.  Compare the legacy
            # mirror only when a user still carries it; a profile-only config
            # is canonical and must not be reported as drift.
            if ([bool]$selection.uses_profiles -and (Test-OperationObjectProperty $projection 'managed_link_includes')) {
                $legacyIncludes = @()
                if (Test-OperationObjectProperty $projection 'managed_link_includes') {
                    $legacyIncludes = @((Get-OperationObjectProperty $projection 'managed_link_includes') | ForEach-Object { [string]$_ })
                }
                $profileIncludes = @($selection.included_names | ForEach-Object { [string]$_ })
                $profileOnly = @($profileIncludes | Where-Object { $legacyIncludes -notcontains $_ } | Sort-Object)
                $legacyOnly = @($legacyIncludes | Where-Object { $profileIncludes -notcontains $_ } | Sort-Object)
                if ($profileOnly.Count -gt 0 -or $legacyOnly.Count -gt 0) {
                    $result.warnings += ("{0}: managed_link_includes 与 profiles.{1}.include 漂移：profiles 独有=[{2}] legacy 独有=[{3}]（profiles 优先生效，建议同步 legacy 字段）" -f $hostName, [string]$selection.profile, ($profileOnly -join ','), ($legacyOnly -join ','))
                }
            }
            $managedSource = Resolve-SkillProjectionPath ([string]$projection.managed_source_path) $Root
            $expectedNames = @()
            if ([bool]$selection.include_all) {
                $managedSource = Resolve-SkillProjectionPath ([string]$projection.managed_source_path) $Root
                if (Test-Path -LiteralPath $managedSource -PathType Container) {
                    $expectedNames = @(Get-ChildItem -LiteralPath $managedSource -Directory -Force | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') -PathType Leaf } | ForEach-Object { [string]$_.Name })
                }
            }
            else {
                $expectedNames = @($selection.included_names | Where-Object { @($selection.excluded_names) -notcontains $_ } | ForEach-Object { [string]$_ })
            }
            $expectedNames = @($expectedNames | Where-Object { @($selection.excluded_names) -notcontains $_ })
            if (-not $rootByHost.Contains($hostName)) {
                $result.warnings += ("{0}: host_root_not_declared: projection profile has no managed-link target or compatibility root declaration." -f $hostName)
                $details += ("{0} declared={1} projected=0" -f $hostName, @($expectedNames).Count)
                continue
            }
            foreach ($hostRoot in @($rootByHost[$hostName])) {
                $actualNames = @()
                $managedNames = @()
                if (Test-Path -LiteralPath $hostRoot -PathType Container) {
                    $actualEntries = @(Get-ChildItem -LiteralPath $hostRoot -Directory -Force | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') -PathType Leaf })
                    $actualNames = @($actualEntries | ForEach-Object { [string]$_.Name })
                    $managedNames = @($actualEntries | Where-Object {
                        $linkTargetProperty = $_.PSObject.Properties['Target']
                        if (($null -eq $linkTargetProperty) -or ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) { return $false }
                        $linkTarget = [string](@($linkTargetProperty.Value)[0])
                        if ([string]::IsNullOrWhiteSpace($linkTarget)) { return $false }
                        $resolvedLinkTarget = if ([IO.Path]::IsPathRooted($linkTarget)) { [IO.Path]::GetFullPath($linkTarget) } else { [IO.Path]::GetFullPath((Join-Path $hostRoot $linkTarget)) }
                        return $resolvedLinkTarget.StartsWith(($managedSource.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar), [StringComparison]::OrdinalIgnoreCase)
                    } | ForEach-Object { [string]$_.Name })
                }
                else {
                    $result.warnings += ("{0}: 宿主技能根缺失: {1}" -f $hostName, $hostRoot)
                }
                $missing = @($expectedNames | Where-Object { $actualNames -notcontains $_ } | Sort-Object)
                $extra = @($managedNames | Where-Object { $expectedNames -notcontains $_ } | Sort-Object)
                if ($missing.Count -gt 0) { $result.warnings += ("{0}: 声明未投影 [{1}] ({2})" -f $hostName, ($missing -join ','), $hostRoot) }
                if ($extra.Count -gt 0) { $result.warnings += ("{0}: 投影未声明 [{1}] ({2})" -f $hostName, ($extra -join ','), $hostRoot) }
                $details += ("{0} root={1} declared={2} projected={3} unmanaged={4}" -f $hostName, $hostRoot, @($expectedNames).Count, @($managedNames).Count, @($actualNames | Where-Object { $managedNames -notcontains $_ }).Count)
                $coldForm = Test-DoctorColdSkillForm -HostRoot $hostRoot -ExpectedSkillNames $expectedNames
                foreach ($coldWarning in $coldForm.warnings) { $result.warnings += ("{0}: {1}" -f $hostName, $coldWarning) }
                if (-not $coldForm.ok) { $result.ok = $false }
                $linkTargets = Test-DoctorHostRootLinkTargets -HostRoot $hostRoot -ExpectedSkillNames $expectedNames -ManagedSourceRoot ([string]$managedSource)
                foreach ($linkWarning in $linkTargets.warnings) { $result.warnings += ("{0}: {1}" -f $hostName, $linkWarning) }
                if (-not $linkTargets.ok) { $result.ok = $false }
            }
        }
        $coldCatalog = Test-DoctorColdCatalogHealth -ManagedSourceRoot ([string]$managedSource)
        foreach ($coldWarning in $coldCatalog.warnings) { $result.warnings += $coldWarning }
        if (-not $coldCatalog.ok) { $result.ok = $false }
        $coldParity = Test-DoctorColdSourceParity -ResolvedSources (Get-DoctorColdMaterializationSources -Cfg $cfg) -ManagedSourceRoot ([string]$managedSource)
        foreach ($parityWarning in $coldParity.warnings) { $result.warnings += $parityWarning }
        if (-not $coldParity.ok) { $result.ok = $false }
        $result.detail = ($details -join '; ')
        if ($result.warnings.Count -gt 0) { $result.ok = $false }
    }
    catch {
        $result.ok = $false
        $result.warnings += ("skill_projection_check_failed: {0}" -f $_.Exception.Message)
    }
    return $result
}

function Get-DoctorConfigRisks($cfg) {
    $risks = @()
    if ($null -eq $cfg) { return @() }

    $targetPaths = @()
    if ($cfg.PSObject.Properties.Match("targets").Count -gt 0 -and $cfg.targets -ne $null) {
        foreach ($t in $cfg.targets) {
            if ($null -eq $t) { continue }
            $path = if ($t.PSObject.Properties.Match("path").Count -gt 0) { [string]$t.path } else { "" }
            if ([string]::IsNullOrWhiteSpace($path)) { continue }
            $targetPaths += $path.Trim()
        }
    }
    $dupTargets = @($targetPaths | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
    if ($dupTargets.Count -gt 0) {
        $risks += ("检测到重复 targets.path：{0}" -f ($dupTargets -join ", "))
    }

    $mappingTo = @()
    if ($cfg.PSObject.Properties.Match("mappings").Count -gt 0 -and $cfg.mappings -ne $null) {
        foreach ($m in $cfg.mappings) {
            if ($null -eq $m) { continue }
            $to = if ($m.PSObject.Properties.Match("to").Count -gt 0) { [string]$m.to } else { "" }
            if ([string]::IsNullOrWhiteSpace($to)) { continue }
            $mappingTo += $to.Trim()
        }
    }
    $dupTo = @($mappingTo | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
    if ($dupTo.Count -gt 0) {
        $risks += ("检测到重复 mappings.to（可能互相覆盖）：{0}" -f ($dupTo -join ", "))
    }

    $vendors = if ($cfg.PSObject.Properties.Match("vendors").Count -gt 0 -and $cfg.vendors -ne $null) { @($cfg.vendors) } else { @() }
    $vendorSet = New-CfgVendorNameSet $vendors
    if ($cfg.PSObject.Properties.Match("mappings").Count -gt 0 -and $cfg.mappings -ne $null) {
        foreach ($m in $cfg.mappings) {
            if ($null -eq $m) { continue }
            $vendor = if ($m.PSObject.Properties.Match("vendor").Count -gt 0) { [string]$m.vendor } else { "" }
            if ([string]::IsNullOrWhiteSpace($vendor)) { continue }
            if (-not $vendorSet.Contains($vendor)) {
                $from = if ($m.PSObject.Properties.Match("from").Count -gt 0) { [string]$m.from } else { "" }
                $to = if ($m.PSObject.Properties.Match("to").Count -gt 0) { [string]$m.to } else { "" }
                $risks += ("mapping 引用了不存在的 vendor：{0} (from={1}, to={2})" -f $vendor, $from, $to)
            }
        }
    }

    foreach ($diagnostic in @(Get-McpTransportDiagnostics $cfg)) {
        if ([string]$diagnostic.warning_code -eq 'remote_plaintext_http') {
            $risks += ("MCP {0} 使用非 loopback 明文 HTTP；Streamable HTTP 远端端点应使用 HTTPS：{1}" -f [string]$diagnostic.name, [string]$diagnostic.url)
        }
    }

    $mcpRiskControls = Get-DoctorMcpRiskControls $cfg
    if ([bool]$mcpRiskControls.default_profile_has_active_servers) {
        $risks += ("MCP 默认 profile 当前启用了 {0} 个服务；建议按任务切换到最小 profile，避免常驻工具注入。" -f [int]$mcpRiskControls.active_server_count)
    }

    return @($risks)
}

function Get-DoctorAutoUpdateTaskClassification([object]$Task, [string]$ExpectedRunner) {
    $arguments = (@($Task.Actions) | ForEach-Object { [string]$_.Arguments }) -join "`n"
    $runnerExists = [IO.File]::Exists($ExpectedRunner)
    $knownExternal = $runnerExists -and $arguments.Contains($ExpectedRunner, [StringComparison]::OrdinalIgnoreCase)
    $legacy = $arguments -match '(?i)weekly-auto-update\.ps1'
    $state = if ($knownExternal) { 'external_current' } elseif ($legacy) { 'stale_legacy' } else { 'unknown_existing' }
    $action = if ($knownExternal) { 'none' } else { 'manual_repair_or_cleanup' }
    return [pscustomobject][ordered]@{ state = $state; runner_exists = $runnerExists; action = $action }
}

function Get-DoctorLegacyAutoUpdateTaskStatus {
    $taskName = "skills-manager-weekly-update-friday-2000"
    $expectedRunner = [IO.Path]::GetFullPath((Join-Path $Root 'scripts\weekly-skills-update.ps1'))
    if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) {
        return [pscustomobject][ordered]@{ observed = $false; platform_na = $true; exists = $null; task_name = $taskName; state = 'not_observed'; runner_exists = $null; action = "none" }
    }
    try {
        $task = Get-ScheduledTask -TaskName $taskName -ErrorAction Stop
        $classification = Get-DoctorAutoUpdateTaskClassification -Task $task -ExpectedRunner $expectedRunner
        return [pscustomobject][ordered]@{ observed = $true; platform_na = $false; exists = ($null -ne $task); task_name = $taskName; state = $classification.state; runner_exists = $classification.runner_exists; action = $classification.action }
    }
    catch {
        return [pscustomobject][ordered]@{ observed = $true; platform_na = $false; exists = $false; task_name = $taskName; state = 'absent'; runner_exists = (Test-Path -LiteralPath $expectedRunner -PathType Leaf); action = "none" }
    }
}

function Get-DoctorMemoryIndexStatus {
    param(
        [string[]]$Roots = @(),
        [int]$LineCap = 200,
        [int]$CharCap = 25000,
        [double]$WarnRatio = 0.85
    )
    # Read-only. Hosts load only the leading part of a memory index once it passes
    # its cap (200 lines or about 25,000 characters), so entries appended at the
    # tail stop reaching new sessions. Read MEMORY.md directly when it exists and
    # use the per-file estimate only for legacy directories without an index.
    if ($Roots.Count -eq 0) {
        $Roots = @(
            (Join-Path $HOME '.zcode\cli\memories\projects'),
            (Join-Path $HOME '.claude\projects')
        )
    }
    $alerts = @()
    $scanned = 0
    foreach ($root in $Roots) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        foreach ($project in @(Get-ChildItem -LiteralPath $root -Directory)) {
            $memoryDir = Join-Path $project.FullName 'memory'
            $files = @(Get-ChildItem -LiteralPath $memoryDir -Filter *.md -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'MEMORY.md')
            $indexPath = Join-Path $memoryDir 'MEMORY.md'
            if ($files.Count -eq 0 -and -not (Test-Path -LiteralPath $indexPath -PathType Leaf)) { continue }
            $scanned++
            $chars = 0
            foreach ($file in $files) {
                $description = [regex]::Match([IO.File]::ReadAllText($file.FullName), '(?m)^description\s*:\s*(.*)$').Groups[1].Value
                # The generated title and link wrapper add at least this much per line.
                $chars += $file.Name.Length + $description.Length + 60
            }
            $indexSource = 'estimated_from_memory_files'
            $indexLines = $files.Count
            $indexChars = $chars
            if (Test-Path -LiteralPath $indexPath -PathType Leaf) {
                $indexText = [IO.File]::ReadAllText($indexPath)
                $indexSource = 'MEMORY.md'
                $indexLines = @(Get-Content -LiteralPath $indexPath).Count
                $indexChars = $indexText.Length
            }
            if ($indexLines -ge $WarnRatio * $LineCap -or $indexChars -ge $WarnRatio * $CharCap) {
                $alerts += [ordered]@{
                    root = $root
                    project = $project.Name
                    memory_files = $files.Count
                    index_source = $indexSource
                    index_lines = $indexLines
                    index_chars = $indexChars
                    approx_index_chars = $indexChars
                }
            }
        }
    }
    return [ordered]@{
        read_only = $true
        line_cap = $LineCap
        char_cap = $CharCap
        scanned = $scanned
        alerts = @($alerts)
    }
}

function Invoke-Doctor([string[]]$tokens = @()) {
    $opts = Parse-DoctorArgs $tokens
    if (-not $opts.json) {
        Write-Host "=== Skills Manager Doctor ===" -ForegroundColor Cyan
    }
    $pass = $true
    $cfgObj = $null
    $report = [ordered]@{
        pass = $true
        strict = [bool]$opts.strict
        offline_contract = [bool]$opts.offline_contract
        checks = [ordered]@{}
        risks = @()
        summary = [ordered]@{
            errors = @()
            warnings = @()
            error_count = 0
            warn_count = 0
        }
        fix = [ordered]@{
            requested = [bool]$opts.fix
            changed = $false
            applied = @()
        }
    }
    $report.checks.legacy_auto_update_task = Get-DoctorLegacyAutoUpdateTaskStatus

    # 1. System Checks
    try {
        $osText = Get-DoctorOsDescription
        if ([string]::IsNullOrWhiteSpace([string]$osText)) { throw "OS detection returned empty" }
        $report.checks.os = $osText
        if (-not $opts.json) { Write-Host ("OS: {0}" -f $osText) }
    }
    catch {
        $report.checks.os = "unknown"
        if (-not $opts.json) { Write-Host "OS: unknown（读取失败）" -ForegroundColor Yellow }
    }

    # 2. Git Check
    try {
        $gitVer = Get-DoctorGitVersion
        if ([string]::IsNullOrWhiteSpace($gitVer)) { throw "git version is empty" }
        $report.checks.git = [ordered]@{ ok = $true; value = $gitVer }
        if (-not $opts.json) { Write-Host "✅ Git: $gitVer" -ForegroundColor Green }
    }
    catch {
        $report.checks.git = [ordered]@{ ok = $false; value = "" }
        if (-not $opts.json) { Write-Host "❌ Git: Not found or error" -ForegroundColor Red }
        $pass = $false
    }

    # 2.1 Host compatibility freshness. This is repository evidence only;
    # it must never be promoted to host_loaded or live_accepted.
    try {
        $compatibility = @(Get-AgentHostCompatibilityStatus)
        $report.checks.host_compatibility = [ordered]@{
            max_age_days = (Get-AgentHostCompatibilityMaxAgeDays)
            hosts = @($compatibility)
            stale_hosts = @($compatibility | Where-Object status -in @('stale', 'missing', 'future') | ForEach-Object host)
            read_only = $true
            evidence_level = 'repo_verified'
        }
        if (-not $opts.json) {
            foreach ($entry in $compatibility) {
                $icon = if ($entry.status -eq 'current') { '✅' } else { '⚠️' }
                Write-Host ("{0} Host contract {1}: {2} ({3})" -f $icon, $entry.host, $entry.status, $entry.verified_on)
            }
        }
    }
    catch {
        $report.checks.host_compatibility = [ordered]@{ read_only = $true; evidence_level = 'unknown'; error = [string]$_.Exception.Message }
        if (-not $opts.json) { Write-Host ("⚠️ Host compatibility: {0}" -f $_.Exception.Message) -ForegroundColor Yellow }
    }

    # Repository capability declaration. This describes projection surfaces;
    # it does not claim a fresh host load or a successful user task.
    try {
        $report.checks.host_support = [ordered]@{
            surfaces = @(Get-AgentHostSupportSurface)
            read_only = $true
            evidence_level = 'repo_verified'
            truth_boundary = 'projection_capability_only'
        }
        if (-not $opts.json) {
            foreach ($surface in @($report.checks.host_support.surfaces)) {
                Write-Host ("   {0}: rules={1}; skills={2}; mcp={3}; live={4}" -f $surface.host, $surface.rules_projection, $surface.skill_projection, $surface.mcp_projection, $surface.live_acceptance)
            }
        }
    }
    catch {
        $report.checks.host_support = [ordered]@{ read_only = $true; evidence_level = 'unknown'; error = [string]$_.Exception.Message }
        if (-not $opts.json) { Write-Host ("⚠️ Host support surface: {0}" -f $_.Exception.Message) -ForegroundColor Yellow }
    }

    # 2.5 Skill Projection Consistency
    try {
        $projectionCheck = Get-DoctorSkillProjectionConsistency
        $report.checks.skill_projection = $projectionCheck
        if (-not $projectionCheck.ok) {
            if (-not $opts.json) {
                Write-Host "❌ Skill projection: 投影与声明不一致" -ForegroundColor Red
                foreach ($warning in @($projectionCheck.warnings)) { Write-Host ("   - {0}" -f $warning) -ForegroundColor Yellow }
            }
            $pass = $false
            $report.summary.errors += "skill_projection_drift"
        }
        elseif (-not $opts.json) {
            Write-Host ("✅ Skill projection: {0}" -f $projectionCheck.detail) -ForegroundColor Green
        }
    }
    catch {
        $report.checks.skill_projection = [ordered]@{ ok = $false; warnings = @([string]$_.Exception.Message); detail = "" }
        if (-not $opts.json) { Write-Host "❌ Skill projection: 检查失败" -ForegroundColor Red }
        $pass = $false
        $report.summary.errors += "skill_projection_drift"
    }

    # 2.6 Working tree snapshot (report-vs-reality anchor for delegated runs)
    try {
        $dirtyLines = @(& git -C $Root status --porcelain 2>$null | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $report.checks.working_tree = [ordered]@{ dirty_count = @($dirtyLines).Count; files = @($dirtyLines | Select-Object -First 10) }
        if (-not $opts.json) {
            if (@($dirtyLines).Count -gt 0) { Write-Host ("⚠️ Working tree: {0} 个未提交改动" -f @($dirtyLines).Count) -ForegroundColor Yellow }
            else { Write-Host "✅ Working tree: clean" -ForegroundColor Green }
        }
    }
    catch {
        $report.checks.working_tree = [ordered]@{ dirty_count = -1 }
    }

    # 3. Robocopy Check
    if (Get-Command robocopy -ErrorAction SilentlyContinue) {
        $report.checks.robocopy = [ordered]@{ ok = $true }
        if (-not $opts.json) { Write-Host "✅ Robocopy: Available" -ForegroundColor Green }
    }
    else {
        $report.checks.robocopy = [ordered]@{ ok = $false }
        if (-not $opts.json) { Write-Host "❌ Robocopy: Not found" -ForegroundColor Red }
        $pass = $false
    }

    # 4. Long Paths
    try {
        $lp = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem" -Name "LongPathsEnabled" -ErrorAction SilentlyContinue
        if ($lp -and $lp.LongPathsEnabled -eq 1) {
            $report.checks.long_paths = [ordered]@{ ok = $true; value = 1 }
            if (-not $opts.json) { Write-Host "✅ LongPathsEnabled: 1 (On)" -ForegroundColor Green }
        }
        else {
            $report.checks.long_paths = [ordered]@{ ok = $false; value = 0 }
            if (-not $opts.json) { Write-Host "⚠️ LongPathsEnabled: 0 (Off) - Deep paths may fail." -ForegroundColor Yellow }
        }
    }
    catch {
        $report.checks.long_paths = [ordered]@{ ok = $false; value = "unknown" }
        if (-not $opts.json) { Write-Host "⚠️ LongPathsEnabled: Check failed" -ForegroundColor Yellow }
    }

    # 5. Config Check
    if (Test-Path $CfgPath) {
        try {
            # Keep parser behavior aligned with LoadCfg:
            # support whole-line comments in skills.json.
            $rawCfg = Get-Content $CfgPath -Raw
            $cleanCfg = $rawCfg -replace "(?m)^\s*//.*", ""
            $cfg = $cleanCfg | ConvertFrom-Json
            if ($cfg) {
                $contractErrors = @(Get-CfgContractErrors $cfg)
                if ($contractErrors.Count -gt 0) {
                    $report.checks.config = [ordered]@{
                        ok = $false
                        reason = ("contract_error: {0}" -f ($contractErrors -join " | "))
                        errors = @($contractErrors)
                    }
                    if (-not $opts.json) {
                        Write-Host "❌ skills.json: Contract Error" -ForegroundColor Red
                        foreach ($err in $contractErrors) {
                            Write-Host ("   - {0}" -f $err) -ForegroundColor Red
                        }
                    }
                    $pass = $false
                }
                else {
                    $cfgObj = $cfg
                    $report.checks.config = [ordered]@{ ok = $true; vendors = @($cfg.vendors).Count; mappings = @($cfg.mappings).Count }
                    if (-not $opts.json) {
                        Write-Host "✅ skills.json: Valid JSON + contract" -ForegroundColor Green
                        Write-Host ("   - Vendors: {0}" -f @($cfg.vendors).Count)
                        Write-Host ("   - Mappings: {0}" -f @($cfg.mappings).Count)
                    }
                }
            }
            else {
                $report.checks.config = [ordered]@{ ok = $false; reason = "invalid_or_empty" }
                if (-not $opts.json) { Write-Host "❌ skills.json: Invalid/Empty" -ForegroundColor Red }
                $pass = $false
            }
        }
        catch {
            $report.checks.config = [ordered]@{ ok = $false; reason = ("parse_error: {0}" -f $_.Exception.Message) }
            if (-not $opts.json) { Write-Host ("❌ skills.json: Parse Error - {0}" -f $_.Exception.Message) -ForegroundColor Red }
            $pass = $false
        }
    }
    else {
        $report.checks.config = [ordered]@{ ok = $false; reason = "not_found" }
        if (-not $opts.json) { Write-Host "⚠️ skills.json: Not found (Run init or add first)" -ForegroundColor Yellow }
    }

    # 6. Config Risk Scan
    try {
        if ($null -ne $cfgObj) {
            $report.checks.mcp_transport = @(Get-McpTransportDiagnostics $cfgObj)
            $report.checks.mcp_risk_controls = Get-DoctorMcpRiskControls $cfgObj
            $risks = Get-DoctorConfigRisks $cfgObj
            $report.risks = @($risks)
            if ($risks.Count -gt 0) {
                if (-not $opts.json) {
                    Write-Host ("⚠️ 配置风险（{0} 项）：" -f $risks.Count) -ForegroundColor Yellow
                    foreach ($risk in $risks) {
                        Write-Host ("   - {0}" -f $risk) -ForegroundColor Yellow
                    }
                }
            }
        }
    }
    catch {
        if (-not $opts.json) { Write-Host "⚠️ 配置风险扫描失败（已忽略）" -ForegroundColor Yellow }
    }

    # 6.5 Optional auto-fix for low-risk config issues
    if (($opts.fix -or $opts.dry_run_fix) -and $null -ne $cfgObj) {
        try {
            $fixResult = Apply-DoctorFixes $cfgObj -Preview:$opts.dry_run_fix
            $report.fix.changed = [bool]$fixResult.changed
            $report.fix.applied = @($fixResult.applied)
            $report.fix.preview = [bool]$opts.dry_run_fix
            if ($fixResult.changed) {
                if (-not $DryRun -and -not $opts.dry_run_fix) {
                    $json = $cfgObj | ConvertTo-Json -Depth 50
                    Write-Utf8FileAtomic -Path $CfgPath -Content $json
                }
                if (-not $opts.json) {
                    if ($opts.dry_run_fix) {
                        Write-Host ("doctor --dry-run-fix 预览 {0} 项可修复内容。" -f @($fixResult.applied).Count) -ForegroundColor Yellow
                    }
                    else {
                        Write-Host ("✅ doctor --fix 已应用 {0} 项修复。" -f @($fixResult.applied).Count) -ForegroundColor Green
                    }
                    foreach ($line in @($fixResult.applied)) {
                        if ($opts.dry_run_fix) {
                            Write-Host ("   - {0}" -f $line) -ForegroundColor Yellow
                        }
                        else {
                            Write-Host ("   - {0}" -f $line) -ForegroundColor Green
                        }
                    }
                }
            }
            elseif (-not $opts.json) {
                if ($opts.dry_run_fix) { Write-Host "doctor --dry-run-fix：未发现可自动修复项。" }
                else { Write-Host "doctor --fix：未发现可自动修复项。" }
            }
        }
        catch {
            if (-not $opts.json) { Write-Host ("⚠️ doctor --fix 执行失败：{0}" -f $_.Exception.Message) -ForegroundColor Yellow }
        }
    }

    # 7. Network Check. JSON structure contracts are deterministic and must not
    # pay for or depend on a live GitHub probe; strict health checks always probe.
    if ($opts.offline_contract) {
        $report.checks.network = [ordered]@{ ok = $true; skipped = $true; reason = "offline_contract" }
    }
    else {
        try {
            $githubConnection = Test-DoctorGitHubConnection
            if ($githubConnection.ok) {
                $report.checks.network = [ordered]@{ ok = $true; method = [string]$githubConnection.method }
                if (-not $opts.json) { Write-Host ("✅ GitHub Connection: OK ({0})" -f [string]$githubConnection.method) -ForegroundColor Green }
            }
            else {
                $report.checks.network = [ordered]@{ ok = $false; method = [string]$githubConnection.method; reason = [string]$githubConnection.detail }
                if (-not $opts.json) { Write-Host ("❌ GitHub Connection: Failed - {0}" -f [string]$githubConnection.detail) -ForegroundColor Red }
                $pass = $false
            }
        }
        catch {
            $report.checks.network = [ordered]@{ ok = $false; reason = $_.Exception.Message }
            if (-not $opts.json) { Write-Host ("❌ GitHub Connection: Failed - {0}" -f $_.Exception.Message) -ForegroundColor Red }
            $pass = $false
        }
    }

    # 7.1 Memory index caps. Read-only: an oversized host memory index silently
    # drops its newest entries, so surface the approach before they disappear.
    try {
        $memoryIndex = Get-DoctorMemoryIndexStatus
        $report.checks.memory_index = $memoryIndex
        foreach ($memoryAlert in @($memoryIndex.alerts)) {
            $report.summary.warnings += ('memory_index_near_cap:' + $memoryAlert.project)
            if (-not $opts.json) {
                Write-Host ("⚠️ Memory index near cap: {0} ({1} files, {2} lines / {3} chars from {4}; the host loads only the first 200 lines / ~25,000 chars)" -f $memoryAlert.project, $memoryAlert.memory_files, $memoryAlert.index_lines, $memoryAlert.index_chars, $memoryAlert.index_source) -ForegroundColor Yellow
            }
        }
        if (-not $opts.json -and @($memoryIndex.alerts).Count -eq 0) {
            Write-Host ("✅ Memory index: {0} project(s) under caps" -f $memoryIndex.scanned) -ForegroundColor Green
        }
    }
    catch {
        $report.checks.memory_index = [ordered]@{ read_only = $true; error = [string]$_.Exception.Message }
        if (-not $opts.json) { Write-Host ("⚠️ Memory index: {0}" -f $_.Exception.Message) -ForegroundColor Yellow }
    }

    $report.pass = $pass
    if (-not $report.checks.git.ok) { $report.summary.errors += "git_unavailable" }
    if (-not $report.checks.robocopy.ok) { $report.summary.errors += "robocopy_unavailable" }
    if (-not $report.checks.config.ok) {
        $reason = if ($report.checks.config.reason) { [string]$report.checks.config.reason } else { "config_invalid" }
        if ($reason -like "parse_error*") { $report.summary.errors += "config_parse_error" }
        elseif ($reason -like "contract_error*") { $report.summary.errors += "config_contract_error" }
        else { $report.summary.warnings += "config_not_ready" }
    }
    if ($report.checks.network -and -not $report.checks.network.ok) { $report.summary.errors += "network_unavailable" }
    if ($report.checks.long_paths.value -eq 0) { $report.summary.warnings += "long_paths_off" }
    if ($report.checks.legacy_auto_update_task.action -ne 'none') { $report.summary.warnings += "auto_update_task_manual_repair" }
    if (@($report.risks).Count -gt 0) { $report.summary.warnings += "config_risks_present" }
    if ($opts.strict -and @($report.risks).Count -gt 0) {
        $report.pass = $false
    }
    $report.summary.error_count = @($report.summary.errors).Count
    $report.summary.warn_count = @($report.summary.warnings).Count
    if ($opts.json) {
        return [pscustomobject]$report
    }
    Write-Host ""
    if ($report.pass) {
        Write-Host "Your system is ready for skills-manager." -ForegroundColor Green
    }
    else {
        Write-Host "Some checks failed. Please review issues above." -ForegroundColor Red
    }
    return [pscustomobject]$report
}
