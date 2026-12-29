BeforeAll {
    . $PSScriptRoot\..\..\skills.ps1

}
Describe "Doctor Enhancements" {
    It "reports host compatibility freshness as repository evidence" {
        $report = Invoke-Doctor @("--json", "--offline-contract")
        $report.checks.host_compatibility.read_only | Should -BeTrue
        $report.checks.host_compatibility.evidence_level | Should -Be 'repo_verified'
        @($report.checks.host_compatibility.hosts).Count | Should -Be 6
        @($report.checks.host_compatibility.hosts | Where-Object host_loaded).Count | Should -Be 0
    }

    Context "Get-DoctorLegacyAutoUpdateTaskStatus" {
        It "recognizes the current runner as externally scheduled" {
            $runner = Join-Path $Root 'scripts\weekly-skills-update.ps1'
            $task = [pscustomobject]@{ Actions = @([pscustomobject]@{ Arguments = ('-File "{0}"' -f $runner) }) }

            $status = Get-DoctorAutoUpdateTaskClassification -Task $task -ExpectedRunner $runner

            $status.state | Should -Be 'external_current'
            $status.action | Should -Be 'none'
            $status.runner_exists | Should -BeTrue
        }

        It "marks the removed legacy runner as stale" {
            $runner = Join-Path $Root 'scripts\weekly-skills-update.ps1'
            $task = [pscustomobject]@{ Actions = @([pscustomobject]@{ Arguments = ('-File "{0}"' -f (Join-Path $Root 'scripts\weekly-auto-update.ps1')) }) }

            $status = Get-DoctorAutoUpdateTaskClassification -Task $task -ExpectedRunner $runner

            $status.state | Should -Be 'stale_legacy'
            $status.action | Should -Be 'manual_repair_or_cleanup'
        }
    }

    Context "Parse-DoctorArgs" {
        It "Parses json/fix options" {
            $opts = Parse-DoctorArgs @("--json", "--fix")
            $opts.json | Should -Be $true
            $opts.fix | Should -Be $true
        }

        It "Parses strict and dry-run-fix options" {
            $opts = Parse-DoctorArgs @("--strict", "--dry-run-fix")
            $opts.strict | Should -Be $true
            $opts.dry_run_fix | Should -Be $true
        }

        It "Allows offline contract only for non-mutating JSON checks" {
            $opts = Parse-DoctorArgs @("--json", "--offline-contract")
            $opts.offline_contract | Should -Be $true

            { Parse-DoctorArgs @("--offline-contract") | Out-Null } | Should -Throw
            { Parse-DoctorArgs @("--json", "--offline-contract", "--strict") | Out-Null } | Should -Throw
            { Parse-DoctorArgs @("--json", "--offline-contract", "--fix") | Out-Null } | Should -Throw
        }

        It "Rejects unknown option" {
            $thrown = $false
            try {
                Parse-DoctorArgs @("--bad-option") | Out-Null
            }
            catch {
                $thrown = $true
            }
            $thrown | Should -Be $true
        }
    }

    Context "Apply-DoctorFixes" {
        It "Deduplicates targets and removes mappings with missing vendors" {
            $cfg = [pscustomobject]@{
                vendors = @(
                    [pscustomobject]@{ name = "vendor-a"; repo = "https://example.com/a.git"; ref = "main" }
                )
                targets = @(
                    [pscustomobject]@{ path = "~/.codex/skills" },
                    [pscustomobject]@{ path = "~/.codex/skills" },
                    [pscustomobject]@{ path = "~/.claude/skills" }
                )
                mappings = @(
                    [pscustomobject]@{ vendor = "vendor-a"; from = "a"; to = "skill-a" },
                    [pscustomobject]@{ vendor = "vendor-missing"; from = "x"; to = "skill-x" }
                )
            }

            $result = Apply-DoctorFixes $cfg
            $result.changed | Should -Be $true
            $result.applied.Count | Should -Be 2
            @($cfg.targets).Count | Should -Be 2
            @($cfg.mappings).Count | Should -Be 1
            $cfg.mappings[0].vendor | Should -Be "vendor-a"
        }

        It "Returns preview without mutating config when preview mode is enabled" {
            $cfg = [pscustomobject]@{
                vendors = @(
                    [pscustomobject]@{ name = "vendor-a"; repo = "https://example.com/a.git"; ref = "main" }
                )
                targets = @(
                    [pscustomobject]@{ path = "~/.codex/skills" },
                    [pscustomobject]@{ path = "~/.codex/skills" }
                )
                mappings = @(
                    [pscustomobject]@{ vendor = "vendor-missing"; from = "x"; to = "skill-x" }
                )
            }

            $result = Apply-DoctorFixes $cfg -Preview
            $result.changed | Should -Be $true
            @($cfg.targets).Count | Should -Be 2
            @($cfg.mappings).Count | Should -Be 1
        }
    }

    Context "Get-DoctorConfigRisks" {
        It "Detects duplicate target paths and mapping.to collisions" {
            $cfg = [pscustomobject]@{
                vendors = @(
                    [pscustomobject]@{ name = "vendor-a"; repo = "https://example.com/a.git"; ref = "main" }
                )
                targets = @(
                    [pscustomobject]@{ path = "~/.codex/skills" },
                    [pscustomobject]@{ path = "~/.codex/skills" }
                )
                mappings = @(
                    [pscustomobject]@{ vendor = "vendor-a"; from = "a"; to = "skill-x" },
                    [pscustomobject]@{ vendor = "vendor-a"; from = "b"; to = "skill-x" }
                )
            }

            $risks = Get-DoctorConfigRisks $cfg
            ($risks | Where-Object { $_ -like "*targets.path*" }).Count | Should -Be 1
            ($risks | Where-Object { $_ -like "*mappings.to*" }).Count | Should -Be 1
        }

        It "Detects mapping referencing missing vendor" {
            $cfg = [pscustomobject]@{
                vendors = @(
                    [pscustomobject]@{ name = "vendor-a"; repo = "https://example.com/a.git"; ref = "main" }
                )
                targets = @()
                mappings = @(
                    [pscustomobject]@{ vendor = "vendor-missing"; from = "a"; to = "skill-a" }
                )
            }

            $risks = Get-DoctorConfigRisks $cfg
            ($risks | Where-Object { $_ -like "*不存在的 vendor*" }).Count | Should -Be 1
        }

        It 'classifies HTTP MCP endpoints as Streamable HTTP and warns only for remote plaintext' {
            $cfg = [pscustomobject]@{
                vendors = @()
                targets = @()
                mappings = @()
                mcp_servers = @(
                    [pscustomobject]@{ name = 'secure'; transport = 'http'; url = 'https://example.invalid/mcp'; bearer_token_env_var = 'MCP_TOKEN' },
                    [pscustomobject]@{ name = 'local'; transport = 'http'; url = 'http://127.0.0.1:8080/mcp' },
                    [pscustomobject]@{ name = 'remote-plain'; transport = 'http'; url = 'http://192.0.2.10/mcp' }
                )
            }

            $diagnostics = @(Get-McpTransportDiagnostics $cfg)
            $risks = @(Get-DoctorConfigRisks $cfg)

            @($diagnostics | Where-Object protocol -eq 'streamable_http').Count | Should -Be 3
            @($diagnostics | Where-Object security -eq 'encrypted').Count | Should -Be 1
            @($diagnostics | Where-Object security -eq 'loopback_plaintext').Count | Should -Be 1
            @($diagnostics | Where-Object warning_code -eq 'remote_plaintext_http').Count | Should -Be 1
            @($risks | Where-Object { $_ -like '*remote-plain*明文 HTTP*' }).Count | Should -Be 1
        }

        It 'reports the active MCP profile and flags a non-empty default profile' {
            $cfg = [pscustomobject]@{
                vendors = @()
                targets = @()
                mappings = @()
                mcp_servers = @(
                    [pscustomobject]@{ name = 'context7'; transport = 'stdio'; command = 'npx'; args = @('-y', 'context7') }
                )
                mcp_profiles = [pscustomobject]@{
                    active = 'default'
                    profiles = [pscustomobject]@{
                        default = [pscustomobject]@{ enabled = @('context7') }
                        off = [pscustomobject]@{ enabled = @() }
                    }
                }
            }

            $controls = Get-DoctorMcpRiskControls $cfg
            $controls.read_only | Should -BeTrue
            $controls.active_profile | Should -Be 'default'
            $controls.active_server_count | Should -Be 1
            $controls.default_profile_empty | Should -BeFalse
            $controls.default_profile_has_active_servers | Should -BeTrue

            $risks = @(Get-DoctorConfigRisks $cfg)
            @($risks | Where-Object { $_ -like '*默认 profile*常驻工具注入*' }).Count | Should -Be 1
        }

        It 'recognizes an empty off profile as the safest read-only state' {
            $cfg = [pscustomobject]@{
                vendors = @()
                targets = @()
                mappings = @()
                mcp_servers = @(
                    [pscustomobject]@{ name = 'context7'; transport = 'stdio'; command = 'npx'; args = @('-y', 'context7') }
                )
                mcp_profiles = [pscustomobject]@{
                    active = 'off'
                    profiles = [pscustomobject]@{
                        off = [pscustomobject]@{ enabled = @() }
                    }
                }
            }

            $controls = Get-DoctorMcpRiskControls $cfg
            $controls.off_profile_empty | Should -BeTrue
            $controls.active_server_count | Should -Be 0
            @(Get-DoctorConfigRisks $cfg) | Should -BeNullOrEmpty
        }
    }

    Context "Test-DoctorColdSkillForm" {
        It "accepts junction-form skills with reachable targets" {
            $hostRoot = Join-Path $TestDrive 'host-ok\skills'
            New-Item -ItemType Directory -Force -Path $hostRoot | Out-Null
            New-Item -ItemType Junction -Path (Join-Path $hostRoot 'ai-coding-workflow') -Value (Join-Path $Root 'agent\ai-coding-workflow') | Out-Null

            $result = Test-DoctorColdSkillForm -HostRoot $hostRoot -ExpectedSkillNames @('ai-coding-workflow')

            $result.ok | Should -BeTrue
            $result.warnings | Should -BeNullOrEmpty
        }

        It "flags copy-form projected skills that break cold-discovery sibling adjacency" {
            $hostRoot = Join-Path $TestDrive 'host-copy\skills'
            $routerCopy = Join-Path $hostRoot 'capability-router'
            New-Item -ItemType Directory -Force -Path $routerCopy | Out-Null
            Set-Content -LiteralPath (Join-Path $routerCopy 'SKILL.md') -Value '# copied router'

            $result = Test-DoctorColdSkillForm -HostRoot $hostRoot -ExpectedSkillNames @('capability-router')

            $result.ok | Should -BeFalse
            ($result.warnings -join "`n") | Should -Match '拷贝形态'
        }

        It "flags dangling junctions whose link target no longer exists" {
            $base = Join-Path $TestDrive 'host-dangling'
            $target = Join-Path $base 'target-skill'
            $hostRoot = Join-Path $base 'skills'
            New-Item -ItemType Directory -Force -Path $target | Out-Null
            New-Item -ItemType Directory -Force -Path $hostRoot | Out-Null
            New-Item -ItemType Junction -Path (Join-Path $hostRoot 'research') -Value $target | Out-Null
            Rename-Item -LiteralPath $target 'target-skill-moved'

            $result = Test-DoctorColdSkillForm -HostRoot $hostRoot -ExpectedSkillNames @('research')

            $result.ok | Should -BeFalse
            ($result.warnings -join "`n") | Should -Match '不可达'
        }

        It "ignores absent skills because the projection diff already reports them" {
            $hostRoot = Join-Path $TestDrive 'host-absent\skills'
            New-Item -ItemType Directory -Force -Path $hostRoot | Out-Null

            $result = Test-DoctorColdSkillForm -HostRoot $hostRoot -ExpectedSkillNames @('missing-skill')

            $result.ok | Should -BeTrue
        }
    }

    Context "Test-DoctorHostRootLinkTargets" {
        It "accepts junction targets inside the managed source" {
            $base = Join-Path $TestDrive 'link-ok'
            $managedRoot = Join-Path $base 'agent'
            $target = Join-Path $managedRoot 'capability-router'
            $hostRoot = Join-Path $base 'skills'
            New-Item -ItemType Directory -Force -Path $target | Out-Null
            Set-Content -LiteralPath (Join-Path $target 'SKILL.md') -Value '# managed router'
            New-Item -ItemType Directory -Force -Path $hostRoot | Out-Null
            New-Item -ItemType Junction -Path (Join-Path $hostRoot 'capability-router') -Value $target | Out-Null

            $result = Test-DoctorHostRootLinkTargets -HostRoot $hostRoot -ExpectedSkillNames @('capability-router') -ManagedSourceRoot $managedRoot

            $result.ok | Should -BeTrue
            @($result.escaped).Count | Should -Be 0
        }

        It "flags resolvable junction targets that escape the managed tree" {
            $base = Join-Path $TestDrive 'link-escaped'
            $foreign = Join-Path $base 'skills-manager-old\agent\capability-router'
            $managedRoot = Join-Path $base 'agent'
            $hostRoot = Join-Path $base 'skills'
            New-Item -ItemType Directory -Force -Path $foreign | Out-Null
            Set-Content -LiteralPath (Join-Path $foreign 'SKILL.md') -Value '# stale router copy'
            New-Item -ItemType Directory -Force -Path $managedRoot | Out-Null
            New-Item -ItemType Directory -Force -Path $hostRoot | Out-Null
            New-Item -ItemType Junction -Path (Join-Path $hostRoot 'capability-router') -Value $foreign | Out-Null

            $result = Test-DoctorHostRootLinkTargets -HostRoot $hostRoot -ExpectedSkillNames @('capability-router') -ManagedSourceRoot $managedRoot

            $result.ok | Should -BeFalse
            @($result.escaped) | Should -Be @('capability-router')
            ($result.warnings -join "`n") | Should -Match '越界'
        }

        It "ignores non-declared entries so user assets are not flagged" {
            $base = Join-Path $TestDrive 'link-userasset'
            $foreign = Join-Path $base 'elsewhere\synced'
            $managedRoot = Join-Path $base 'agent'
            $hostRoot = Join-Path $base 'skills'
            New-Item -ItemType Directory -Force -Path $foreign | Out-Null
            Set-Content -LiteralPath (Join-Path $foreign 'SKILL.md') -Value '# user asset'
            New-Item -ItemType Directory -Force -Path $managedRoot | Out-Null
            New-Item -ItemType Directory -Force -Path $hostRoot | Out-Null
            New-Item -ItemType Junction -Path (Join-Path $hostRoot 'synced') -Value $foreign | Out-Null

            $result = Test-DoctorHostRootLinkTargets -HostRoot $hostRoot -ExpectedSkillNames @('capability-router') -ManagedSourceRoot $managedRoot

            $result.ok | Should -BeTrue
        }

        It "ignores unreachable targets because Test-DoctorColdSkillForm already reports them" {
            $base = Join-Path $TestDrive 'link-dangling'
            $target = Join-Path $base 'target-skill'
            $managedRoot = Join-Path $base 'agent'
            $hostRoot = Join-Path $base 'skills'
            New-Item -ItemType Directory -Force -Path $target | Out-Null
            New-Item -ItemType Directory -Force -Path $managedRoot | Out-Null
            New-Item -ItemType Directory -Force -Path $hostRoot | Out-Null
            New-Item -ItemType Junction -Path (Join-Path $hostRoot 'research') -Value $target | Out-Null
            Rename-Item -LiteralPath $target 'target-skill-moved'

            $result = Test-DoctorHostRootLinkTargets -HostRoot $hostRoot -ExpectedSkillNames @('research') -ManagedSourceRoot $managedRoot

            $result.ok | Should -BeTrue
        }
    }

    Context "Get-DoctorProjectionHostRoots" {
        It "collects multiple distinct roots per host without a conflict signal" {
            $codexRoot = Join-Path $TestDrive 'roots\codex-skills'
            $workbuddyIntl = Join-Path $TestDrive 'roots\workbuddy-intl'
            $workbuddyCn = Join-Path $TestDrive 'roots\workbuddy-cn'
            $projection = [pscustomobject]@{ user_skill_root = $codexRoot }
            $cfg = [pscustomobject]@{
                skill_projection = [pscustomobject]@{}
                targets = @(
                    [pscustomobject]@{ path = $workbuddyIntl; managed_link_only = $true; host = 'workbuddy' },
                    [pscustomobject]@{ path = $workbuddyCn; managed_link_only = $true; host = 'workbuddy' }
                )
            }

            $map = Get-DoctorProjectionHostRoots -Projection $projection -Config $cfg -RepoRoot $TestDrive

            @($map.roots['workbuddy']).Count | Should -Be 2
            @($map.roots['workbuddy'])[0] | Should -Be $workbuddyIntl
            @($map.roots['workbuddy'])[1] | Should -Be $workbuddyCn
            @($map.roots['codex']).Count | Should -Be 1
            @($map.declared_hosts) | Should -Be @('codex', 'workbuddy')
        }

        It "collapses duplicate identical root declarations for the same host" {
            $codexRoot = Join-Path $TestDrive 'roots\codex-skills'
            $sharedRoot = Join-Path $TestDrive 'roots\workbuddy-shared'
            $projection = [pscustomobject]@{ user_skill_root = $codexRoot }
            $cfg = [pscustomobject]@{
                skill_projection = [pscustomobject]@{}
                targets = @(
                    [pscustomobject]@{ path = $sharedRoot; managed_link_only = $true; host = 'workbuddy' },
                    [pscustomobject]@{ path = $sharedRoot; managed_link_only = $true; host = 'workbuddy' }
                )
            }

            $map = Get-DoctorProjectionHostRoots -Projection $projection -Config $cfg -RepoRoot $TestDrive

            @($map.roots['workbuddy']).Count | Should -Be 1
            @($map.roots['workbuddy'])[0] | Should -Be $sharedRoot
        }
    }

    Context "Test-DoctorColdCatalogHealth" {
        BeforeAll {
            # Minimal managed source in fixture form: one skill with real hashes
            # so the healthy case passes; drift cases mutate copies of it.
            $script:fakeManaged = Join-Path $TestDrive 'managed'
            New-Item -ItemType Directory -Force -Path (Join-Path $script:fakeManaged '.skills-manager') | Out-Null
            New-Item -ItemType Directory -Force -Path (Join-Path $script:fakeManaged 'capability-router') | Out-Null
            New-Item -ItemType Directory -Force -Path (Join-Path $script:fakeManaged 'skill-a') | Out-Null
            Set-Content -LiteralPath (Join-Path $script:fakeManaged 'skill-a\SKILL.md') -Value '# fixture skill-a' -NoNewline
            $entryHash = (Get-FileHash -LiteralPath (Join-Path $script:fakeManaged 'skill-a\SKILL.md') -Algorithm SHA256).Hash.ToLowerInvariant()
            $sha = [Security.Cryptography.SHA256]::Create()
            try {
                $packageHash = (($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(('SKILL.md|' + $entryHash)))) | ForEach-Object { $_.ToString('x2') }) -join ''
            }
            finally { $sha.Dispose() }
            $catalog = [ordered]@{
                schema_version = 1
                decision_owner = 'host_ai'
                semantic_routing_performed = $false
                domains = @(@{ name = 'demo'; purpose = 'fixture'; skill_names = @('skill-a') })
                skills = @(
                    [ordered]@{
                        name = 'skill-a'
                        description = 'fixture skill'
                        relative_path = '..\skill-a\SKILL.md'
                        entrypoint_sha256 = $entryHash
                        package_sha256 = $packageHash
                        load_side_effect = 'read_only'
                        side_effect = 'read_only'
                        domains = @('demo')
                    }
                )
                catalog_fingerprint = ('0' * 64)
            }
            $catalogJson = $catalog | ConvertTo-Json -Depth 10
            Set-Content -LiteralPath (Join-Path $script:fakeManaged '.skills-manager\catalog.json') -Value $catalogJson -NoNewline
            Set-Content -LiteralPath (Join-Path $script:fakeManaged 'capability-router\catalog.json') -Value $catalogJson -NoNewline
        }

        It "passes on a consistent managed source with matching mirrors" {
            $result = Test-DoctorColdCatalogHealth -ManagedSourceRoot $script:fakeManaged

            $result.ok | Should -BeTrue
            $result.warnings | Should -BeNullOrEmpty
        }

        It "passes on the current repository managed source" {
            $agentRoot = Join-Path $Root 'agent'
            if (-not (Test-Path -LiteralPath (Join-Path $agentRoot '.skills-manager\catalog.json') -PathType Leaf)) {
                Set-ItResult -Skipped -Because 'agent/ catalog not built in this checkout'
                return
            }

            $result = Test-DoctorColdCatalogHealth -ManagedSourceRoot $agentRoot

            $result.ok | Should -BeTrue
            $result.warnings | Should -BeNullOrEmpty
        }

        It "flags byte-drift between the two catalog mirrors" {
            $driftedMirror = Join-Path $TestDrive 'mirror-drift\catalog.json'
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $driftedMirror) | Out-Null
            $original = Get-Content -LiteralPath (Join-Path $script:fakeManaged 'capability-router\catalog.json') -Raw
            Set-Content -LiteralPath $driftedMirror -Value ($original + ' ') -NoNewline

            $result = Test-DoctorColdCatalogHealth -ManagedSourceRoot $script:fakeManaged -RouterCatalogMirrorPath $driftedMirror

            $result.ok | Should -BeFalse
            ($result.warnings -join "`n") | Should -Match '镜像字节不一致'
        }

        It "flags entrypoint hash drift" {
            $drifted = Join-Path $TestDrive 'entry-drift'
            Copy-Item -LiteralPath $script:fakeManaged -Destination $drifted -Recurse -Force
            Set-Content -LiteralPath (Join-Path $drifted 'skill-a\SKILL.md') -Value '# tampered content' -NoNewline

            $result = Test-DoctorColdCatalogHealth -ManagedSourceRoot $drifted

            $result.ok | Should -BeFalse
            ($result.warnings -join "`n") | Should -Match '入口哈希漂移'
        }

        It "flags package hash drift for sampled skills" {
            $drifted = Join-Path $TestDrive 'package-drift'
            Copy-Item -LiteralPath $script:fakeManaged -Destination $drifted -Recurse -Force
            $catalogPath = Join-Path $drifted '.skills-manager\catalog.json'
            $catalogDoc = Get-Content -LiteralPath $catalogPath -Raw | ConvertFrom-Json
            $catalogDoc.skills[0].package_sha256 = ('f' * 64)
            Set-Content -LiteralPath $catalogPath -Value ($catalogDoc | ConvertTo-Json -Depth 10) -NoNewline
            Copy-Item -LiteralPath $catalogPath -Destination (Join-Path $drifted 'capability-router\catalog.json') -Force

            $result = Test-DoctorColdCatalogHealth -ManagedSourceRoot $drifted

            $result.ok | Should -BeFalse
            ($result.warnings -join "`n") | Should -Match '包哈希漂移'
        }
    }

    Context "Doctor cold source parity" {
        It "treats byte-identical source and materialized trees as in sync" {
            $source = Join-Path $TestDrive 'parity-src\demo-skill'
            $agentRoot = Join-Path $TestDrive 'parity-agent'
            $agent = Join-Path $agentRoot 'demo-skill'
            New-Item -ItemType Directory -Force -Path $source, $agent | Out-Null
            Set-Content -LiteralPath (Join-Path $source 'SKILL.md') -Value 'demo body' -NoNewline
            Set-Content -LiteralPath (Join-Path $agent 'SKILL.md') -Value 'demo body' -NoNewline

            $result = Test-DoctorColdSourceParity -ResolvedSources @{ 'demo-skill' = $source } -ManagedSourceRoot $agentRoot

            $result.ok | Should -BeTrue
            $result.compared | Should -Be 1
        }

        It "flags a source edit that was never materialized" {
            $source = Join-Path $TestDrive 'parity-drift\demo-skill'
            $agentRoot = Join-Path $TestDrive 'parity-drift-agent'
            $agent = Join-Path $agentRoot 'demo-skill'
            New-Item -ItemType Directory -Force -Path $source, $agent | Out-Null
            Set-Content -LiteralPath (Join-Path $source 'SKILL.md') -Value 'v2 body' -NoNewline
            Set-Content -LiteralPath (Join-Path $agent 'SKILL.md') -Value 'v1 body' -NoNewline

            $result = Test-DoctorColdSourceParity -ResolvedSources @{ 'demo-skill' = $source } -ManagedSourceRoot $agentRoot

            $result.ok | Should -BeFalse
            ($result.warnings -join "`n") | Should -Match 'demo-skill'
            ($result.warnings -join "`n") | Should -Match '源与物化漂移'
        }

        It "flags source-only and agent-only files" {
            $source = Join-Path $TestDrive 'parity-files\demo-skill'
            $agentRoot = Join-Path $TestDrive 'parity-files-agent'
            $agent = Join-Path $agentRoot 'demo-skill'
            New-Item -ItemType Directory -Force -Path (Join-Path $source 'docs'), $agent | Out-Null
            Set-Content -LiteralPath (Join-Path $source 'SKILL.md') -Value 'demo' -NoNewline
            Set-Content -LiteralPath (Join-Path $agent 'SKILL.md') -Value 'demo' -NoNewline
            Set-Content -LiteralPath (Join-Path $source 'docs\note.md') -Value 'new doc' -NoNewline
            Set-Content -LiteralPath (Join-Path $agent 'stale.md') -Value 'removed upstream' -NoNewline

            $drift = Test-DoctorSkillTreeParity -SourceRoot $source -MaterializedRoot $agent

            ($drift -join "`n") | Should -Match '源新增未物化 docs/note\.md'
            ($drift -join "`n") | Should -Match '物化多出文件 stale\.md'
        }

        It "does not exempt a retired router admission helper from source parity" {
            $source = Join-Path $TestDrive 'parity-router-src\capability-router'
            $agentRoot = Join-Path $TestDrive 'parity-router-agent'
            $agent = Join-Path $agentRoot 'capability-router'
            New-Item -ItemType Directory -Force -Path (Join-Path $source 'scripts'), (Join-Path $agent 'scripts') | Out-Null
            Set-Content -LiteralPath (Join-Path $source 'SKILL.md') -Value 'router' -NoNewline
            Set-Content -LiteralPath (Join-Path $agent 'SKILL.md') -Value 'router' -NoNewline
            Set-Content -LiteralPath (Join-Path $agent 'catalog.json') -Value '{}'
            Set-Content -LiteralPath (Join-Path $agent 'scripts\execution-admission.ps1') -Value 'generated'
            Set-Content -LiteralPath (Join-Path $agent 'scripts\unexpected-extra.ps1') -Value 'oops'

            $drift = Test-DoctorSkillTreeParity -SourceRoot $source -MaterializedRoot $agent -AgentGeneratedRelativePaths @('catalog.json')

            ($drift -join "`n") | Should -Match '物化多出文件 scripts/unexpected-extra\.ps1'
            ($drift -join "`n") | Should -Match '物化多出文件 scripts/execution-admission\.ps1'
            ($drift -join "`n") | Should -Not -Match 'catalog\.json'
        }

        It "accepts BOM-only and placeholder SKILL.md rewrites as in sync" {
            $source = Join-Path $TestDrive 'parity-transform\demo-skill'
            $agentRoot = Join-Path $TestDrive 'parity-transform-agent'
            $agent = Join-Path $agentRoot 'demo-skill'
            New-Item -ItemType Directory -Force -Path (Join-Path $source 'docs'), (Join-Path $agent 'docs') | Out-Null
            [IO.File]::WriteAllText((Join-Path $source 'SKILL.md'), "docs\body.md`n", [Text.UTF8Encoding]::new($true))
            $expanded = "---`nname: demo-skill`ndescription: demo`n---`nexpanded body"
            Set-Content -LiteralPath (Join-Path $source 'docs\body.md') -Value $expanded -NoNewline
            Set-Content -LiteralPath (Join-Path $agent 'docs\body.md') -Value $expanded -NoNewline
            Set-Content -LiteralPath (Join-Path $agent 'SKILL.md') -Value $expanded -NoNewline

            $result = Test-DoctorColdSourceParity -ResolvedSources @{ 'demo-skill' = $source } -ManagedSourceRoot $agentRoot

            $result.ok | Should -BeTrue
            $result.compared | Should -Be 1
        }

        It "reports a missing source directory instead of passing silently" {
            $agentRoot = Join-Path $TestDrive 'parity-missing-agent'
            $agent = Join-Path $agentRoot 'demo-skill'
            New-Item -ItemType Directory -Force -Path $agent | Out-Null

            $result = Test-DoctorColdSourceParity -ResolvedSources @{ 'demo-skill' = (Join-Path $TestDrive 'parity-missing-src\demo-skill') } -ManagedSourceRoot $agentRoot

            $result.ok | Should -BeFalse
            ($result.warnings -join "`n") | Should -Match '源目录缺失'
        }

        It "resolves effective sources through the build resolver" {
            $fixtureRoot = Join-Path $TestDrive 'source-resolver'
            $vendorRoot = Join-Path $fixtureRoot 'vendor'
            $canonicalRoot = Join-Path $fixtureRoot 'canonical'
            $configPath = Join-Path $fixtureRoot 'skills.json'
            $cfg = [pscustomobject]@{
                schema_version = 3
                vendors = @([pscustomobject]@{ name = 'fixture-vendor' })
                imports = @()
                mappings = @(
                    [pscustomobject]@{ vendor = 'fixture-vendor'; from = 'skills\alpha'; to = 'alpha' }
                    [pscustomobject]@{ vendor = 'manual'; from = 'beta'; to = 'beta' }
                )
            }
            foreach ($path in @($vendorRoot, $canonicalRoot, (Join-Path $vendorRoot 'fixture-vendor\skills\alpha'), (Join-Path $canonicalRoot 'beta'), (Join-Path $canonicalRoot 'capability-router'))) {
                New-Item -ItemType Directory -Path $path -Force | Out-Null
            }
            Set-Content -LiteralPath (Join-Path $vendorRoot 'fixture-vendor\skills\alpha\SKILL.md') -Value "---`nname: alpha`ndescription: Alpha.`n---"
            Set-Content -LiteralPath (Join-Path $canonicalRoot 'beta\SKILL.md') -Value "---`nname: beta`ndescription: Beta.`n---"
            $cfg | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $configPath -Encoding utf8
            $prior = Get-Variable CfgPath, VendorDir, ManualDir, OverridesDir -ValueOnly -ErrorAction SilentlyContinue
            try {
                $CfgPath = $configPath
                $VendorDir = $vendorRoot
                $ManualDir = $canonicalRoot
                $OverridesDir = Join-Path $fixtureRoot 'overrides'
                $sources = Get-DoctorColdMaterializationSources -Cfg $cfg
            }
            finally {
                $CfgPath = $prior[0]
                $VendorDir = $prior[1]
                $ManualDir = $prior[2]
                $OverridesDir = $prior[3]
            }

            @($sources.Keys | Sort-Object) | Should -Be @('alpha', 'beta')
            $sources['alpha'] | Should -Be (Join-Path $vendorRoot 'fixture-vendor\skills\alpha')
            $sources['beta'] | Should -Be (Join-Path $canonicalRoot 'beta')
        }
    }

}
