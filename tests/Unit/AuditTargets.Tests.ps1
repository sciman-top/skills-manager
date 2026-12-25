BeforeAll {
. (Join-Path $PSScriptRoot '..\Shared\TestHelpers.ps1')
    # Git 夹具的提交身份走进程级环境变量（Initialize-TestGitIdentity），
    # 省去每仓 2 次 `git config user.*` 进程启动；见 TestHelpers.ps1 注释。
    Initialize-TestGitIdentity
    # Dot-source the main script to load functions
    . $PSScriptRoot\..\..\skills.ps1
    # Snapshot tests must not depend on a host Codex CLI: pin its plugin listing to an empty,
    # warning-free result. Tests that need plugins mock Invoke-CodexCliJson themselves.
    Mock Invoke-CodexCliJson { [pscustomobject]@{ installed = @() } }
    $script:Root = $Root
    $script:CfgPath = $CfgPath
    $script:LogPath = $LogPath
    $script:VendorDir = $VendorDir
    $script:AgentDir = $AgentDir
    $script:OverridesDir = $OverridesDir
    $script:ManualDir = $ManualDir
    $script:ImportDir = $ImportDir
    $script:DryRun = $DryRun

    function New-TestAuditSnapshot {
        param(
            [string]$Path,
            [string]$RunId = "r-test",
            $InstalledState = $null,
            [object[]]$Scans = @(),
            $SourceStrategy = $null,
            $DecisionInsights = $null,
            [string]$PromptVersion = (Get-AuditPromptContractVersion)
        )
        if ($null -eq $InstalledState) {
            $live = Get-AuditLiveInstalledState
            $InstalledState = [pscustomobject]@{
                snapshot_kind = "audit_input"; captured_at = (Get-Date).ToString("o")
                live_fingerprint = [string]$live.fingerprint; live_external_skill_fingerprint = [string]$live.external_skill_fingerprint; live_mcp_fingerprint = [string]$live.mcp_fingerprint
                live_configured_supply_fingerprint = [string]$live.configured_supply_fingerprint
                profile_selection_status = if ($live.PSObject.Properties.Match('profile_selection_status').Count -gt 0) { [string]$live.profile_selection_status } else { 'available' }
                skills = @(); external_skills = @(); mcp_servers = @(); host_projection = $null
            }
        }
        if ($null -eq $SourceStrategy) { $SourceStrategy = [pscustomobject]@{ mode="target-repo"; sources=@(); evidence_policy=$null; decision_quality_policy=$null } }
        if ($null -eq $DecisionInsights) { $DecisionInsights = [pscustomobject]@{ derivation="target_scans_only"; keywords=[pscustomobject]@{ target_profile=@("audit"); target_repo=@("repo"); installed_state=@("skills") } } }
        $profile = [pscustomobject]@{
            raw_text="audit workflow"; summary="audit workflow"; last_structured_at=(Get-Date).ToString("o"); structured_by="test"
            structured=[pscustomobject]@{ primary_work_types=@("audit"); preferred_agents=@(); tech_stack=@("powershell"); common_tasks=@("review"); constraints=@("safe"); avoidances=@(); decision_preferences=@("evidence-first") }
        }
        if (@($Scans).Count -eq 0) { $Scans = @([pscustomobject]@{ target=[pscustomobject]@{ name="demo" }; detected=[pscustomobject]@{ languages=@("powershell"); package_managers=@(); frameworks=@(); build_commands=@(); test_commands=@(); capabilities=@(); agent_rule_files=@(); notable_files=@() }; risks=@() }) }
        $targetProfile = [pscustomobject]@{ schema_version=1; derivation="target_scans_only"; summary="test scan profile"; target_names=@("demo"); languages=@("powershell"); package_managers=@(); frameworks=@(); build_commands=@(); test_commands=@(); capabilities=@(); agent_rule_files=@(); notable_files=@() }
        Write-AuditJsonFile $Path ([pscustomobject]@{ schema_version=2; run_id=$RunId; mode="target-repo"; prompt_contract_version=$PromptVersion; target_profile=$targetProfile; installed_state=$InstalledState; target_scans=@($Scans); source_strategy=$SourceStrategy; decision_insights=$DecisionInsights })
    }

}
Describe "Audit Targets" {
    It "Drops English function words from keyword traces so description boilerplate cannot satisfy membership" {
        $keywords = @(Get-AuditKeywordsFromText "Use when the task needs ocr for pdf and docx, with proportionate checks.")
        $keywords | Should -Contain "ocr"
        $keywords | Should -Contain "pdf"
        $keywords | Should -Contain "docx"
        $keywords | Should -Contain "proportionate"
        foreach ($word in @("use", "when", "the", "and", "for", "with", "task")) {
            $keywords | Should -Not -Contain $word
        }
    }

    It "Counts plugin skills that name document formats as coverage for the document processing need" {
        $needs = [pscustomobject]@{
            primary_needs = @([pscustomobject]@{ key = "workflow/document_processing"; domain = "workflow"; subject = "document_processing"; priority_band = "primary" })
            secondary_needs = @()
            supporting_artifacts = @()
        }
        $external = @([pscustomobject]@{ name = "documents"; description = "Create, edit, redline, and comment on .docx and Word document artifacts."; trigger_summary = "" })
        $statement = @(New-AuditCoverageStatement $needs @() @() $external @())
        $row = @($statement | Where-Object { $_.need -eq "workflow/document_processing" })[0]
        $row.external_covered_by | Should -Contain "documents"
    }

    It "Excludes format names in test files of this tool's own repository but keeps them for other repositories" {
        $selfRepo = Join-Path $TestDrive "self-scanner-repo"
        $otherRepo = Join-Path $TestDrive "other-target-repo"
        foreach ($repo in @($selfRepo, $otherRepo)) {
            $null = New-Item -ItemType Directory -Path (Join-Path $repo "tests\Unit") -Force
            Set-ContentUtf8 (Join-Path $repo "tests\Unit\Core.Tests.ps1") "Describe 'files' { It 'reads the sample.docx file' { } }"
        }
        foreach ($marker in @("skills.ps1", "build.ps1", "src\Commands\AuditTargets.ps1")) {
            $path = Join-Path $selfRepo $marker
            $null = New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force
            Set-ContentUtf8 $path "# fixture marker"
        }
        # The README and the CLI usage text describe this tool, so they are excluded for it too.
        Set-ContentUtf8 (Join-Path $selfRepo "README.md") "Filter examples: docx pdf for sample.docx files."
        Set-ContentUtf8 (Join-Path $selfRepo "src\Commands\Utils.ps1") "Usage: skills.ps1 find docx pdf"
        Set-ContentUtf8 (Join-Path $otherRepo "README.md") "Filter examples: docx pdf for sample.docx files."
        $selfScan = New-AuditRepoScan "self" $selfRepo "..\self-scanner-repo"
        $otherScan = New-AuditRepoScan "other" $otherRepo "..\other-target-repo"
        (@($otherScan.detected.artifact_capabilities | Where-Object { $_.artifact -eq "docx" })).Count | Should -BeGreaterThan 0
        (@($selfScan.detected.artifact_capabilities | Where-Object { $_.artifact -eq "docx" })).Count | Should -Be 0
        (@($otherScan.detected.requirement_signals | Where-Object { $_.domain -eq "workflow" -and $_.subject -eq "document_processing" })).Count | Should -BeGreaterThan 0
        (@($selfScan.detected.requirement_signals | Where-Object { $_.domain -eq "workflow" -and $_.subject -eq "document_processing" })).Count | Should -Be 0
    }

    It "Prefilters self-analysis fixtures without changing the regular-expression decision" {
        $falseNegativeProneCase = @'
set-contentutf8 $path "render_pdf(sample.pdf)"
new-auditreposcan "fixture" $repo "fixture"
$scan.detected.requirement_signals | Out-Null
'@
        $actualFixture = @'
New-AuditRepoScan "fixture" $repo "fixture"
Set-ContentUtf8 $path "render_pdf(sample.pdf)"
$scan.detected.artifact_capabilities | Out-Null
'@
        $keywordMentionsOnly = 'This document explains pdf and docx processing without scanner fixture code.'

        Test-AuditSelfReferentialAnalysisFile $falseNegativeProneCase | Should -BeTrue
        Test-AuditSelfReferentialAnalysisFile $actualFixture | Should -BeTrue
        Test-AuditSelfReferentialAnalysisFile $keywordMentionsOnly | Should -BeFalse

        $repo = Join-Path $TestDrive "self-analysis-prefilter-fixture"
        New-Item -ItemType Directory -Path (Join-Path $repo "tests"), (Join-Path $repo "src") -Force | Out-Null
        foreach ($marker in @("skills.ps1", "build.ps1", "src\Commands\AuditTargets.ps1")) {
            $path = Join-Path $repo $marker
            New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
            Set-ContentUtf8 $path "# fixture marker"
        }
        Set-ContentUtf8 (Join-Path $repo "tests\fixture.ps1") $falseNegativeProneCase
        Set-ContentUtf8 (Join-Path $repo "src\document-pipeline.py") 'def render_pdf(path): return save_pdf(path)'
        $scan = New-AuditRepoScan "self-prefilter" $repo "..\self-analysis-prefilter-fixture"
        $pdf = @($scan.detected.artifact_capabilities | Where-Object artifact -eq "pdf")
        $pdf.Count | Should -Be 1
        @($pdf[0].evidence).Count | Should -BeGreaterThan 0
        ($pdf[0].evidence | ForEach-Object { [string]$_.path }) | Should -Not -Contain "tests\fixture.ps1"
    }

    It "Does not probe changed-path state for a clean repository, so unrelated worktree content cannot drift it" {
        $repo = Join-Path $TestDrive "clean-fingerprint-repo"
        $null = New-Item -ItemType Directory -Path $repo -Force
        Push-Location $repo
        try {
            git init -q | Out-Null
            Set-Content -Path "README.md" -Value "clean"
            git add . | Out-Null
            git commit -qm init | Out-Null
        }
        finally {
            Pop-Location
        }
        Mock Get-AuditGitPathStatePairs { @() }
        $info = Get-AuditGitInfo $repo
        $info.dirty | Should -Be $false
        Should -Invoke Get-AuditGitPathStatePairs -Times 0 -Exactly
    }

    It "Fails closed instead of recording a partial external inventory when the plugin list is unavailable" {
        $cfg = [pscustomobject]@{ skill_projection = [pscustomobject]@{ user_skill_root = (Join-Path $TestDrive "no-user-skills") } }
        Mock Get-CodexExternalSkillInventory {
            [pscustomobject]@{ enabled = $true; skills = @(); warnings = @([pscustomobject]@{ code = "codex_plugin_inventory_unavailable"; subject = "codex plugin list --json"; message = "codex unavailable" }) }
        }
        { Get-AuditExternalSkillFacts $cfg } | Should -Throw "*外部插件清单不可用*"
    }

    It "Excludes dependency files while retaining nested source in pruned enumeration" {
        $repo = Join-Path $TestDrive 'pruned-enumeration'
        $null = New-Item -ItemType Directory -Path "$repo/src/nested", "$repo/node_modules/deep" -Force
        Set-ContentUtf8 "$repo/src/nested/main.py" 'print(1)'
        Set-ContentUtf8 "$repo/node_modules/deep/ignored.py" 'print(2)'
        $files = @(Get-AuditPrunedFiles $repo '*.py')
        $files.Count | Should -Be 1
        $files[0].Name | Should -Be 'main.py'
    }
    It "Prunes Git-ignored directories from a target nested below the worktree root" {
        $repo = Join-Path $TestDrive 'git-ignore-pruning'
        $target = Join-Path $repo 'projects'
        $ignoredFile = Join-Path $target 'chrome-data\profile\extension.js'
        $null = New-Item -ItemType Directory -Path (Join-Path $target 'src'), (Split-Path -Parent $ignoredFile) -Force
        Set-ContentUtf8 (Join-Path $repo '.gitignore') "projects/chrome-data/`n"
        Set-ContentUtf8 (Join-Path $target 'src\main.py') 'print(1)'
        Set-ContentUtf8 $ignoredFile 'third-party payload'
        & git -C $repo init --quiet
        if ($LASTEXITCODE -ne 0) { throw 'git init failed for ignored-path test fixture' }

        $previousDryRun = $script:DryRun
        $script:DryRun = $false
        try {
            $files = @(Get-AuditPrunedFiles $target)
        }
        finally {
            $script:DryRun = $previousDryRun
        }

        @($files | Where-Object FullName -eq (Join-Path $target 'src\main.py')).Count | Should -Be 1
        @($files | Where-Object FullName -eq $ignoredFile).Count | Should -Be 0
    }
    BeforeEach {
        Mock Get-AuditLiveInstalledState {
            [pscustomobject]([ordered]@{
                source_of_truth = 'test_fixture'
                captured_at = '2026-08-03T00:00:00Z'
                skill_count = 0
                fingerprint = 'unit-empty-skills'
                configured_supply_skill_count = 0
                configured_supply_fingerprint = 'unit-empty-configured-supply'
                configured_supply_skills = @()
                profile_selected_skills = @()
                profile_selection = $null
                profile_selection_status = 'not_observed'
                profile_selection_unresolved_names = @()
                external_skill_count = 0
                external_skill_fingerprint = 'unit-empty-external-skills'
                mcp_server_count = 0
                mcp_fingerprint = 'unit-empty-mcp'
                invocation_evidence = [pscustomobject]@{ state = 'not_observed'; scope = 'test'; evidence = 'fixture' }
            })
        }
    }

    Context "Target config" {
        It "Creates default audit target config without overwriting existing file" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-init"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                $path = Get-AuditTargetsConfigPath

                $created = Initialize-AuditTargetsConfig
                $created | Should -Be $true
                (Test-Path $path) | Should -Be $true

                $raw = Get-Content $path -Raw
                $raw | Should -Match '"version"'
                $raw | Should -Match '"targets"'

                $createdAgain = Initialize-AuditTargetsConfig
                $createdAgain | Should -Be $false
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Creates audit-targets config without user profile requirements" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-v2-init"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null

                Initialize-AuditTargetsConfig | Out-Null
                $cfg = Load-AuditTargetsConfig

                $cfg.version | Should -Be 3
                $cfg.PSObject.Properties.Match("user_profile").Count | Should -Be 0
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Migrates version 1 audit config to version 3 without user_profile" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-v1-migrate"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                Set-ContentUtf8 (Join-Path $script:Root "audit-targets.json") '{"version":1,"path_base":"skills_manager_root","targets":[]}'

                $cfg = Load-AuditTargetsConfig

                $cfg.version | Should -Be 3
                $cfg.PSObject.Properties.Match("user_profile").Count | Should -Be 0
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Applies machine-local enabled and path overrides without changing the shared config" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-local-overrides"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                Initialize-AuditTargetsConfig | Out-Null
                Add-AuditTargetConfigEntry "demo" "..\shared-demo" | Out-Null
                $localPath = Join-Path $script:Root "audit-targets.local.json"
                $localConfig = [pscustomobject]@{
                    version = 1
                    target_overrides = @(
                        [pscustomobject]@{ name = "demo"; enabled = $false; path = "local-demo-override" }
                    )
                }
                Set-ContentUtf8 $localPath ($localConfig | ConvertTo-Json -Depth 5)

                $effective = Load-AuditTargetsEffectiveConfig
                $shared = Load-AuditTargetsConfig

                $effective.targets[0].enabled | Should -Be $false
                $effective.targets[0].path | Should -Be "local-demo-override"
                $shared.targets[0].enabled | Should -Be $true
                $shared.targets[0].path | Should -Be "..\shared-demo"
                (Get-ContentUtf8 (Get-AuditTargetsConfigPath)) | Should -Not -Match "local-demo"
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Keeps local overrides out of shared target CRUD writes" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-local-crud"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                Initialize-AuditTargetsConfig | Out-Null
                Add-AuditTargetConfigEntry "demo" "..\shared-demo" | Out-Null
                $localPath = Join-Path $script:Root "audit-targets.local.json"
                $localConfig = [pscustomobject]@{
                    version = 1
                    target_overrides = @(
                        [pscustomobject]@{ name = "demo"; enabled = $false; path = "local-demo-override" }
                    )
                }
                Set-ContentUtf8 $localPath ($localConfig | ConvertTo-Json -Depth 5)

                Update-AuditTargetConfigEntry "demo" "..\shared-updated" | Out-Null

                $shared = Load-AuditTargetsConfig
                $effective = Load-AuditTargetsEffectiveConfig
                $shared.targets[0].path | Should -Be "..\shared-updated"
                $shared.targets[0].enabled | Should -Be $true
                $effective.targets[0].path | Should -Be "local-demo-override"
                $effective.targets[0].enabled | Should -Be $false
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Fails closed when a local override does not match a shared target" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-local-invalid"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                Initialize-AuditTargetsConfig | Out-Null
                Set-ContentUtf8 (Join-Path $script:Root "audit-targets.local.json") '{"version":1,"target_overrides":[{"name":"missing","enabled":false}]}'

                { Load-AuditTargetsEffectiveConfig } | Should -Throw "*必须唯一匹配共享 audit-targets.json*"
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Adds target with normalized name and preserved input path" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-add"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                Initialize-AuditTargetsConfig | Out-Null

                $cfg = Add-AuditTargetConfigEntry " My Repo " "..\my-repo" @("typescript", "frontend") "demo notes"

                @($cfg.targets).Count | Should -Be 1
                $cfg.targets[0].name | Should -Be "my-repo"
                $cfg.targets[0].path | Should -Be "..\my-repo"
                $cfg.targets[0].enabled | Should -Be $true
                $cfg.targets[0].tags[0] | Should -Be "typescript"
                $cfg.targets[0].notes | Should -Be "demo notes"
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Keeps a trailing newline so CLI edits match the committed file shape" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-newline"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                Initialize-AuditTargetsConfig | Out-Null
                Add-AuditTargetConfigEntry "demo" "..\demo" | Out-Null

                $raw = Get-Content -LiteralPath (Get-AuditTargetsConfigPath) -Raw
                $raw.EndsWith("`n") | Should -BeTrue
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Updates an existing target without changing its normalized name" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-update"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                Initialize-AuditTargetsConfig | Out-Null
                Add-AuditTargetConfigEntry "demo" "..\demo" @("old") "old notes" | Out-Null

                $cfg = Update-AuditTargetConfigEntry "demo" "..\demo-v2" @("new") "new notes"

                @($cfg.targets).Count | Should -Be 1
                $cfg.targets[0].name | Should -Be "demo"
                $cfg.targets[0].path | Should -Be "..\demo-v2"
                $cfg.targets[0].tags[0] | Should -Be "new"
                $cfg.targets[0].notes | Should -Be "new notes"
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Removes an existing target by name" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-remove"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                Initialize-AuditTargetsConfig | Out-Null
                Add-AuditTargetConfigEntry "demo" "..\demo" | Out-Null
                Add-AuditTargetConfigEntry "demo-2" "..\demo-2" | Out-Null

                $cfg = Remove-AuditTargetConfigEntry "demo"

                @($cfg.targets).Count | Should -Be 1
                $cfg.targets[0].name | Should -Be "demo-2"
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Resolves relative, absolute, home, and environment paths" {
            $oldRoot = $script:Root
            $oldEnv = $env:SKILLS_AUDIT_TEST_ROOT
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-paths"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                $env:SKILLS_AUDIT_TEST_ROOT = Join-Path $TestDrive "env-root"

                (Resolve-AuditTargetPath "..\target").StartsWith((Resolve-Path (Join-Path $script:Root "..")).Path) | Should -Be $true
                Resolve-AuditTargetPath $script:Root | Should -Be ([System.IO.Path]::GetFullPath($script:Root))
                (Resolve-AuditTargetPath "~").Length -gt 0 | Should -Be $true
                Resolve-AuditTargetPath "%SKILLS_AUDIT_TEST_ROOT%\repo" | Should -Be ([System.IO.Path]::GetFullPath((Join-Path $env:SKILLS_AUDIT_TEST_ROOT "repo")))
            }
            finally {
                $script:Root = $oldRoot
                $env:SKILLS_AUDIT_TEST_ROOT = $oldEnv
            }
        }
    }

    Context "Command parsing" {
        It "Parses init/add/update/remove/list/scan/apply subcommands" {
            (Parse-AuditTargetsArgs @("init")).action | Should -Be "init"

            $add = Parse-AuditTargetsArgs @("add", "demo", "..\demo")
            $add.action | Should -Be "add"
            $add.name | Should -Be "demo"
            $add.path | Should -Be "..\demo"

            $update = Parse-AuditTargetsArgs @("update", "demo", "..\demo-v2")
            $update.action | Should -Be "update"
            $update.name | Should -Be "demo"
            $update.path | Should -Be "..\demo-v2"

            $remove = Parse-AuditTargetsArgs @("remove", "demo")
            $remove.action | Should -Be "remove"
            $remove.name | Should -Be "demo"

            (Parse-AuditTargetsArgs @("list")).action | Should -Be "list"
            (Parse-AuditTargetsArgs @("scan", "--target", "demo")).target | Should -Be "demo"
            $skipDirty = Parse-AuditTargetsArgs @("scan", "--skip-dirty")
            $skipDirty.skip_dirty | Should -Be $true
            $noReuse = Parse-AuditTargetsArgs @("scan", "--no-reuse")
            $noReuse.no_reuse | Should -Be $true
            $noReuse.skip_dirty | Should -Be $false
            $scanWithQuery = Parse-AuditTargetsArgs @("scan", "--target", "demo", "--query", "import scanned exams")
            $scanWithQuery.query | Should -Be "import scanned exams"

            $apply = Parse-AuditTargetsArgs @("apply", "--recommendations", "r.json", "--apply", "--yes")
            $apply.action | Should -Be "apply"
            $apply.recommendations | Should -Be "r.json"
            $apply.apply | Should -Be $true
            $apply.yes | Should -Be $true
            { Parse-AuditTargetsArgs @("apply", "--recommendations", "r.json", "--allow-stale-snapshot") } | Should -Throw "未知参数*"
            { Parse-AuditTargetsArgs @("apply", "--recommendations", "r.json", "--stale-ack", "legacy") } | Should -Throw "未知参数*"

            $status = Parse-AuditTargetsArgs @("status")
            $status.action | Should -Be "status"

            $preflight = Parse-AuditTargetsArgs @("preflight", "--run-id", "20260422-010101-001")
            $preflight.action | Should -Be "preflight"
            $preflight.run_id | Should -Be "20260422-010101-001"

            $validateDryRun = Parse-AuditTargetsArgs @("validate-dry-run", "--recommendations", "r.json", "--dry-run-ack", "我知道未落盘")
            $validateDryRun.action | Should -Be "validate_dry_run"
            $validateDryRun.recommendations | Should -Be "r.json"
            $validateDryRun.dry_run_ack | Should -Be "我知道未落盘"
        }

        It "Parses apply selection indexes for add and remove lists" {
            $apply = Parse-AuditTargetsArgs @("apply", "--recommendations", "r.json", "--apply", "--yes", "--add-indexes", "1,3", "--remove-indexes", "2", "--mcp-add-indexes", "1", "--mcp-remove-indexes", "2", "--dry-run-ack", "我知道未落盘")
            $apply.add_selection | Should -Be "1,3"
            $apply.remove_selection | Should -Be "2"
            $apply.mcp_add_selection | Should -Be "1"
            $apply.mcp_remove_selection | Should -Be "2"
            $apply.dry_run_ack | Should -Be "我知道未落盘"
        }

        It "Parses apply-flow subcommand aliases" {
            $flow = Parse-AuditTargetsArgs @("apply-flow", "--recommendations", "r.json")
            $flow.action | Should -Be "apply_flow"
            $flow.recommendations | Should -Be "r.json"

            $flowCn = Parse-AuditTargetsArgs @("应用确认", "--recommendations", "r.json")
            $flowCn.action | Should -Be "apply_flow"
            $flowCn.recommendations | Should -Be "r.json"
        }

        It "Accepts Chinese subcommands" {
            (Parse-AuditTargetsArgs @("初始化")).action | Should -Be "init"
            (Parse-AuditTargetsArgs @("添加", "demo", "..\demo")).action | Should -Be "add"
            (Parse-AuditTargetsArgs @("修改", "demo", "..\demo-v2")).action | Should -Be "update"
            (Parse-AuditTargetsArgs @("删除", "demo")).action | Should -Be "remove"
            (Parse-AuditTargetsArgs @("列表")).action | Should -Be "list"
            (Parse-AuditTargetsArgs @("列出")).action | Should -Be "list"
            (Parse-AuditTargetsArgs @("目标列表")).action | Should -Be "list"
            (Parse-AuditTargetsArgs @("扫描")).action | Should -Be "scan"
            (Parse-AuditTargetsArgs @("状态")).action | Should -Be "status"
            (Parse-AuditTargetsArgs @("预检", "--run-id", "demo-run")).action | Should -Be "preflight"
            (Parse-AuditTargetsArgs @("校验预演", "--recommendations", "r.json")).action | Should -Be "validate_dry_run"
            (Parse-AuditTargetsArgs @("预演", "--recommendations", "r.json")).action | Should -Be "validate_dry_run"
            (Parse-AuditTargetsArgs @("应用确认", "--recommendations", "r.json")).action | Should -Be "apply_flow"
            (Parse-AuditTargetsArgs @("应用", "--recommendations", "r.json")).action | Should -Be "apply"
        }

        It "Auto-resolves the run-id placeholder for --run-id and --recommendations" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-placeholder-parse"
                $auditRoot = Join-Path $script:Root "reports\skill-audit"
                $runOld = Join-Path $auditRoot "r-old"
                $runNew = Join-Path $auditRoot "r-new"
                New-Item -ItemType Directory -Path $runOld -Force | Out-Null
                New-Item -ItemType Directory -Path $runNew -Force | Out-Null
                $live = Get-AuditLiveInstalledState
                $promptVersion = Get-AuditPromptContractVersion
                Set-ContentUtf8 (Join-Path $runOld "recommendations.json") '{}'
                Set-ContentUtf8 (Join-Path $runNew "recommendations.json") '{}'
                New-TestAuditSnapshot (Join-Path $runOld "snapshot.json") "r-old"
                New-TestAuditSnapshot (Join-Path $runNew "snapshot.json") "r-new"
                foreach($dir in @($runOld,$runNew)){Set-ContentUtf8 (Join-Path $dir "receipt.json") '{"schema_version":1,"persisted":false,"truth_boundary":"test"}'}
                (Get-Item $runOld).LastWriteTimeUtc = [datetime]"2026-01-01T00:00:00Z"
                (Get-Item $runNew).LastWriteTimeUtc = [datetime]"2026-01-02T00:00:00Z"

                $preflight = Parse-AuditTargetsArgs @("preflight", "--run-id", "<run-id>")
                $preflight.run_id | Should -Be "r-new"

                $apply = Parse-AuditTargetsArgs @("apply", "--recommendations", "reports/skill-audit/<run-id>/recommendations.json")
                $apply.recommendations | Should -Be "reports/skill-audit/r-new/recommendations.json"
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Prefers latest fresh run over newer stale run when resolving the run-id placeholder" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-placeholder-fresh-first"
                $auditRoot = Join-Path $script:Root "reports\skill-audit"
                $runFresh = Join-Path $auditRoot "r-fresh"
                $runStale = Join-Path $auditRoot "r-stale"
                New-Item -ItemType Directory -Path $runFresh -Force | Out-Null
                New-Item -ItemType Directory -Path $runStale -Force | Out-Null

                $live = Get-AuditLiveInstalledState
                $promptVersion = Get-AuditPromptContractVersion

                Set-ContentUtf8 (Join-Path $runFresh "recommendations.json") '{}'
                New-TestAuditSnapshot (Join-Path $runFresh "snapshot.json") "r-fresh"

                Set-ContentUtf8 (Join-Path $runStale "recommendations.json") '{}'
                $staleState=[pscustomobject]@{snapshot_kind="audit_input";captured_at=(Get-Date).ToString("o");live_fingerprint="deadbeef";live_external_skill_fingerprint="unit-empty-external-skills";live_mcp_fingerprint="deadbeef";skills=@();external_skills=@();mcp_servers=@();host_projection=$null}
                New-TestAuditSnapshot (Join-Path $runStale "snapshot.json") "r-stale" $staleState

                (Get-Item $runFresh).LastWriteTimeUtc = [datetime]"2026-01-01T00:00:00Z"
                (Get-Item $runStale).LastWriteTimeUtc = [datetime]"2026-01-02T00:00:00Z"

                $resolved = Resolve-AuditPathRunIdPlaceholder "reports/skill-audit/<run-id>/recommendations.json" "--recommendations" @("recommendations.json")
                $resolved | Should -Be "reports/skill-audit/r-fresh/recommendations.json"
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Fails placeholder resolution when only stale runs are found" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-placeholder-only-stale"
                $auditRoot = Join-Path $script:Root "reports\skill-audit"
                $runStale = Join-Path $auditRoot "r-stale"
                New-Item -ItemType Directory -Path $runStale -Force | Out-Null

                $promptVersion = Get-AuditPromptContractVersion
                Set-ContentUtf8 (Join-Path $runStale "recommendations.json") '{}'
                $staleState=[pscustomobject]@{snapshot_kind="audit_input";captured_at=(Get-Date).ToString("o");live_fingerprint="deadbeef";live_external_skill_fingerprint="unit-empty-external-skills";live_mcp_fingerprint="deadbeef";skills=@();external_skills=@();mcp_servers=@();host_projection=$null}
                New-TestAuditSnapshot (Join-Path $runStale "snapshot.json") "r-stale" $staleState

                $thrown = $false
                try {
                    Resolve-AuditPathRunIdPlaceholder "reports/skill-audit/<run-id>/recommendations.json" "--recommendations" @("recommendations.json") | Out-Null
                }
                catch {
                    $thrown = $true
                    $_.Exception.Message | Should -Match "未找到可用 run"
                    $_.Exception.Message | Should -Match "stale run-id"
                    $_.Exception.Message | Should -Match "先执行 .*审查目标 扫描"
                }
                $thrown | Should -Be $true
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Shows scan hint when placeholder cannot find required run files" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-audit-placeholder-missing-required"
                $auditRoot = Join-Path $script:Root "reports\skill-audit"
                $run = Join-Path $auditRoot "r-missing-meta"
                New-Item -ItemType Directory -Path $run -Force | Out-Null
                Set-ContentUtf8 (Join-Path $run "recommendations.json") '{}'
                New-TestAuditSnapshot (Join-Path $run "snapshot.json") "r-missing-receipt"

                $thrown = $false
                try {
                    Resolve-AuditPathRunIdPlaceholder "reports/skill-audit/<run-id>/recommendations.json" "--recommendations" @("snapshot.json", "recommendations.json", "receipt.json") | Out-Null
                }
                catch {
                    $thrown = $true
                    $_.Exception.Message | Should -Match "先执行 .*审查目标 扫描"
                    $_.Exception.Message | Should -Match "r-missing-meta"
                }
                $thrown | Should -Be $true
            }
            finally {
                $script:Root = $oldRoot
            }
        }
    }

    Context "Repository scan" {










        It "Includes target repo facts in decision insight keywords" {
            $cfg = [pscustomobject]@{
                user_profile = [pscustomobject]@{
                    raw_text = "PPT and classroom tools"
                    summary = "classroom tools"
                    structured = [pscustomobject]@{
                        primary_work_types = @("teaching")
                        preferred_agents = @("powerpoint-automation")
                        tech_stack = @("dotnet")
                        common_tasks = @("slides")
                        constraints = @("windows")
                        avoidances = @()
                        decision_preferences = @()
                    }
                }
            }
            $scan = [pscustomobject]@{
                target = [pscustomobject]@{ name = "classroomtoolkit" }
                detected = [pscustomobject]@{
                    languages = @("dotnet")
                    package_managers = @("nuget")
                    frameworks = @()
                    build_commands = @("dotnet build")
                    test_commands = @("dotnet test")
                    agent_rule_files = @("AGENTS.md")
                    notable_files = @("ClassroomToolkit.sln", ".github\workflows\ci.yml")
                }
                risks = @("git_dirty")
            }

            $insights = New-AuditDecisionInsights (New-AuditTargetProfile @($scan)) @($scan) @() @()

            $insights.keywords.target_repo | Should -Contain "classroomtoolkit"
            $insights.keywords.target_repo | Should -Contain "dotnet"
            $insights.keywords.target_repo | Should -Contain "nuget"
            $insights.keywords.target_repo | Should -Contain "dotnet build"
            $insights.keywords.target_repo | Should -Contain "ClassroomToolkit.sln"
            $insights.keywords.target_repo | Should -Contain "git_dirty"
            $insights.PSObject.Properties.Name | Should -Not -Contain 'fit'
            $insights.PSObject.Properties.Name | Should -Contain 'decision_checklist'
        }

        It "Includes target repo facts in decision insight keywords when detected uses ordered dictionaries" {
            $cfg = [pscustomobject]@{
                user_profile = [pscustomobject]@{
                    raw_text = "question graph"
                    summary = "question graph"
                    structured = [pscustomobject]@{
                        primary_work_types = @("teaching")
                        preferred_agents = @()
                        tech_stack = @("dotnet", "python")
                        common_tasks = @("document import")
                        constraints = @("windows")
                        avoidances = @()
                        decision_preferences = @()
                    }
                }
            }
            $scan = [pscustomobject]@{
                target = [ordered]@{ name = "k12-question-graph" }
                detected = [ordered]@{
                    languages = @("dotnet", "python")
                    package_managers = @("nuget", "pip")
                    frameworks = @("aspnetcore", "efcore")
                    build_commands = @("dotnet build")
                    test_commands = @("ui smoke")
                    capabilities = @("document_import", "ocr_pipeline", "backup_recovery")
                    agent_rule_files = @("AGENTS.md")
                    notable_files = @("docs\07_Document_AI_ImportPipeline.md")
                }
                risks = @("design_package_only")
            }

            $insights = New-AuditDecisionInsights (New-AuditTargetProfile @($scan)) @($scan) @() @()

            $insights.keywords.target_repo | Should -Contain "k12-question-graph"
            $insights.keywords.target_repo | Should -Contain "dotnet"
            $insights.keywords.target_repo | Should -Contain "document_import"
            $insights.keywords.target_repo | Should -Contain "backup_recovery"
            $insights.keywords.target_repo | Should -Contain "docs\07_Document_AI_ImportPipeline.md"
            $insights.keywords.target_repo | Should -Contain "design_package_only"
        }

        It "Updates receipt sections without overwriting earlier phase results" {
            $runDir = Join-Path $TestDrive "receipt-sections"
            New-Item -ItemType Directory -Path $runDir -Force | Out-Null
            $recommendationsPath = Join-Path $runDir "recommendations.json"
            Write-AuditJsonFile $recommendationsPath (New-AuditRecommendationsTemplate "r-receipt-sections" "demo")
            Write-AuditJsonFile (Join-Path $runDir "receipt.json") ([pscustomobject]@{
                schema_version = 1
                run_id = "r-receipt-sections"
                success = $true
                persisted = $false
                scan = [pscustomobject]@{ success = $true; snapshot_sha256 = "abc" }
                preflight = $null
                dry_run = $null
                workflow = $null
                apply = $null
            })

            Write-AuditReceiptSection $recommendationsPath "preflight" ([ordered]@{ run_id="r-receipt-sections"; mode="preflight"; success=$true; persisted=$false }) | Out-Null
            Write-AuditReceiptSection $recommendationsPath "dry_run" ([pscustomobject]@{ run_id="r-receipt-sections"; mode="dry_run"; success=$false; persisted=$false; error_code="blocked" }) | Out-Null

            $receipt = Get-ContentUtf8 (Join-Path $runDir "receipt.json") | ConvertFrom-Json
            $receipt.scan.snapshot_sha256 | Should -Be "abc"
            $receipt.preflight.success | Should -Be $true
            $receipt.dry_run.error_code | Should -Be "blocked"
            $receipt.workflow | Should -BeNullOrEmpty
            $receipt.apply | Should -BeNullOrEmpty
            $receipt.persisted | Should -Be $false
            $receipt.truth_boundary | Should -Be "repo_verified_not_applied"
        }

        It "Fails when a required audit bundle file is missing" {
            $presentPath = Join-Path $TestDrive "recommendations.json"
            Write-AuditJsonFile $presentPath (New-AuditRecommendationsTemplate "r" "demo")
            $missingPath = Join-Path $TestDrive "snapshot.json"

            $thrown = $false
            try {
                Assert-AuditBundleRequiredFiles @(
                    [pscustomobject]@{ label = "recommendations.json"; path = $presentPath }
                    [pscustomobject]@{ label = "snapshot.json"; path = $missingPath }
                )
            }
            catch {
                $thrown = $true
                $_.Exception.Message | Should -Match "snapshot.json"
            }
            $thrown | Should -Be $true
        }

        It "Fails when required audit JSON exists but misses required fields" {
            $invalidProfile = Join-Path $TestDrive "snapshot.json"
            Set-ContentUtf8 $invalidProfile '{"schema_version":2,"run_id":"r"}'

            $thrown = $false
            try {
                Assert-AuditBundleRequiredFiles @(
                    [pscustomobject]@{ label = "snapshot.json"; path = $invalidProfile }
                )
            }
            catch {
                $thrown = $true
                $_.Exception.Message | Should -Match "snapshot 缺少"
            }
            $thrown | Should -Be $true
        }

        It "Generates run id with millisecond precision" {
            $runId = Get-AuditRunId
            $runId | Should -Match "^\d{8}-\d{6}-\d{3}$"
        }

        It "Detects target repo facts from deterministic files" {
            $repo = Join-Path $TestDrive "target-repo"
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Push-Location $repo
            try {
                git init | Out-Null
                Set-Content -Path "package.json" -Value '{"scripts":{"build":"vite build","test":"vitest"},"dependencies":{"vite":"latest","react":"latest"}}'
                Set-Content -Path "vite.config.ts" -Value "export default {}"
                Set-Content -Path "AGENTS.md" -Value "rules"
                git add . | Out-Null
                git commit -m init | Out-Null
            }
            finally {
                Pop-Location
            }

            $scan = New-AuditRepoScan "demo" $repo "..\target-repo"

            $scan.target.name | Should -Be "demo"
            $scan.target.exists | Should -Be $true
            $scan.git.is_repo | Should -Be $true
            (@($scan.detected.package_managers) -contains "npm") | Should -Be $true
            (@($scan.detected.frameworks) -contains "vite") | Should -Be $true
            (@($scan.detected.frameworks) -contains "react") | Should -Be $true
            (@($scan.detected.build_commands) -contains "npm run build") | Should -Be $true
            (@($scan.detected.test_commands) -contains "npm test") | Should -Be $true
            (@($scan.detected.agent_rule_files) -contains "AGENTS.md") | Should -Be $true
        }

        It "Skips dirty targets without blocking scans of clean targets when requested" {
            $oldRoot = $script:Root
            try {
                $fixtureId = [Guid]::NewGuid().ToString("N")
                $script:Root = Join-Path $TestDrive ("skip-dirty-scan-root-{0}" -f $fixtureId)
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                $dirtyRepo = Join-Path $TestDrive ("skip-dirty-target-{0}" -f $fixtureId)
                $cleanRepo = Join-Path $TestDrive ("clean-target-{0}" -f $fixtureId)
                foreach ($repo in @($dirtyRepo, $cleanRepo)) {
                    New-Item -ItemType Directory -Path $repo -Force | Out-Null
                    Push-Location $repo
                    try {
                        git init | Out-Null
                        Set-ContentUtf8 (Join-Path $repo "package.json") '{"name":"audit-skip-dirty-fixture","scripts":{"test":"vitest"}}'
                        git add . | Out-Null
                        git commit -m init | Out-Null
                    }
                    finally {
                        Pop-Location
                    }
                }
                Set-ContentUtf8 (Join-Path $dirtyRepo "uncommitted.ps1") "Write-Output 'dirty'"
                $scanConfig = [pscustomobject]@{
                    version = 3
                    path_base = "skills_manager_root"
                    targets = @(
                        [pscustomobject]@{ name = "dirty"; path = $dirtyRepo; enabled = $true; tags = @(); notes = "" }
                        [pscustomobject]@{ name = "clean"; path = $cleanRepo; enabled = $true; tags = @(); notes = "" }
                    )
                }
                Mock Load-AuditTargetsEffectiveConfig { $scanConfig }
                Mock Write-AuditThreeFileBundle {
                    param($ReportRoot, $RunId, $Mode, $Query, $Config, [object[]]$Scans)
                    [pscustomobject]@{ scans = @($Scans) }
                }

                $result = Invoke-AuditTargetsScan -OutDir (Join-Path $TestDrive ("skip-dirty-bundle-{0}" -f $fixtureId)) -SkipDirty
                $dirtyScan = @($result.scans | Where-Object { $_.target.name -eq "dirty" })[0]
                $cleanScan = @($result.scans | Where-Object { $_.target.name -eq "clean" })[0]

                $dirtyScan.git.dirty | Should -Be $true
                $dirtyScan.scan_coverage.status | Should -Be "skipped"
                $dirtyScan.scan_coverage.confidence_ceiling | Should -Be "skipped_dirty"
                @($dirtyScan.risks) | Should -Contain "scan_skipped_dirty"
                @($dirtyScan.detected.package_managers).Count | Should -Be 0
                $cleanScan.git.dirty | Should -Be $false
                @($cleanScan.detected.package_managers) | Should -Contain "npm"
                $cleanScan.scan_coverage.confidence_ceiling | Should -Not -Be "skipped_dirty"
                $profile = New-AuditTargetProfile @($dirtyScan, $cleanScan)
                $profile.scanned_target_count | Should -Be 1
                $profile.skipped_target_count | Should -Be 1
                @($profile.target_names).Count | Should -Be 2
                @($profile.risks) | Should -Contain "scan_skipped_dirty"
                $allSkipped = New-AuditTargetProfile @($dirtyScan)
                $allSkipped.scanned_target_count | Should -Be 0
                $allSkipped.skipped_target_count | Should -Be 1
                @($allSkipped.prioritized_needs.primary_needs).Count | Should -Be 0

                # 2026-12-26 起脏仓跳过升为默认：无 -SkipDirty 时同一夹具同样落跳过画像。
                $resultDefault = Invoke-AuditTargetsScan -OutDir (Join-Path $TestDrive ("skip-dirty-default-{0}" -f $fixtureId))
                $dirtyDefault = @($resultDefault.scans | Where-Object { $_.target.name -eq "dirty" })[0]
                $dirtyDefault.scan_coverage.status | Should -Be "skipped"
                $dirtyDefault.scan_coverage.confidence_ceiling | Should -Be "skipped_dirty"
                $dirtyDefault.PSObject.Properties.Match("dirty_skip").Count | Should -Be 1
                $cleanDefault = @($resultDefault.scans | Where-Object { $_.target.name -eq "clean" })[0]
                @($cleanDefault.detected.package_managers) | Should -Contain "npm"

                # -Force 是播种位：脏仓也全量实扫，指纹齐全，不落 dirty_skip。
                $resultForce = Invoke-AuditTargetsScan -OutDir (Join-Path $TestDrive ("skip-dirty-force-{0}" -f $fixtureId)) -Force
                $dirtyForce = @($resultForce.scans | Where-Object { $_.target.name -eq "dirty" })[0]
                $dirtyForce.scan_coverage.confidence_ceiling | Should -Not -Be "skipped_dirty"
                $dirtyForce.PSObject.Properties.Match("dirty_skip").Count | Should -Be 0
                $dirtyForce.git.status_fingerprint | Should -Not -BeNullOrEmpty
                @($dirtyForce.detected.package_managers) | Should -Contain "npm"
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Carries forward the most recent prior snapshot for skipped dirty targets with provenance" {
            $oldRoot = $script:Root
            try {
                $fixtureId = [Guid]::NewGuid().ToString("N")
                $script:Root = Join-Path $TestDrive ("carry-scan-root-{0}" -f $fixtureId)
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                $outBase = Join-Path $TestDrive ("carry-bundle-base-{0}" -f $fixtureId)
                $outDir = Get-AuditReportRoot "20261104-000000-000"
                New-Item -ItemType Directory -Path $outDir -Force | Out-Null
                $dirtyRepo = Join-Path $TestDrive ("carry-dirty-target-{0}" -f $fixtureId)
                New-Item -ItemType Directory -Path $dirtyRepo -Force | Out-Null
                Push-Location $dirtyRepo
                try {
                    git init | Out-Null
                    Set-ContentUtf8 (Join-Path $dirtyRepo "package.json") '{"name":"audit-carry-fixture","scripts":{"test":"vitest"}}'
                    git add . | Out-Null
                    git commit -m init | Out-Null
                }
                finally {
                    Pop-Location
                }
                Set-ContentUtf8 (Join-Path $dirtyRepo "uncommitted.ps1") "Write-Output 'dirty'"
                $resolvedRepo = [IO.Path]::GetFullPath((Resolve-AuditTargetPath $dirtyRepo))
                $priorRunId = "20261104-000000-000"
                $priorSnapshot = [ordered]@{
                    schema_version = 2
                    snapshot_kind = "audit_input"
                    run_id = $priorRunId
                    target_scans = @(
                        [pscustomobject]@{
                            schema_version = 1
                            scanned_at = "2026-11-04T00:00:00.0000000+08:00"
                            target = [pscustomobject]@{ name = "dirty"; path = $dirtyRepo; resolved_path = $resolvedRepo; exists = $true }
                            git = [pscustomobject]@{ is_repo = $true; dirty = $false }
                            detected = [ordered]@{
                                languages = @("javascript")
                                package_managers = @("npm")
                                frameworks = @("vite")
                                build_commands = @()
                                test_commands = @("npm test")
                                capabilities = @()
                                artifact_capabilities = @()
                                requirement_signals = @()
                                agent_rule_files = @()
                                notable_files = @("package.json")
                            }
                            scan_coverage = [pscustomobject]@{
                                status = "complete"
                                population_count = 10
                                sampled_count = 10
                                sample_limit = 600
                                truncated = $false
                                large_file_count = 0
                                text_truncated_count = 0
                                self_referential_count = 0
                                read_failure_count = 0
                                sampled_by_kind = [pscustomobject]@{ source_code = 8; supporting_code = 0; test = 2; non_product_code = 0 }
                                confidence_ceiling = "complete_source_population"
                            }
                            risks = @()
                        }
                    )
                }
                Set-ContentUtf8 (Join-Path $outDir "snapshot.json") ($priorSnapshot | ConvertTo-Json -Depth 12)
                $scanConfig = [pscustomobject]@{
                    version = 3
                    path_base = "skills_manager_root"
                    targets = @(
                        [pscustomobject]@{ name = "dirty"; path = $dirtyRepo; enabled = $true; tags = @(); notes = "" }
                    )
                }
                Mock Load-AuditTargetsEffectiveConfig { $scanConfig }
                Mock Write-AuditThreeFileBundle {
                    param($ReportRoot, $RunId, $Mode, $Query, $Config, [object[]]$Scans)
                    [pscustomobject]@{ scans = @($Scans) }
                }

                $result = Invoke-AuditTargetsScan -OutDir (Join-Path $outBase "20261105-120000-000") -SkipDirty
                $dirtyScan = @($result.scans)[0]

                $dirtyScan.git.dirty | Should -Be $true
                $dirtyScan.git.status_fingerprint | Should -BeNullOrEmpty
                $dirtyScan.scan_coverage.status | Should -Be "carried_forward"
                # 新鲜度契约：结转画像仍按 skipped_dirty 处理，组合汇总不视为新鲜扫描。
                $dirtyScan.scan_coverage.confidence_ceiling | Should -Be "skipped_dirty"
                $dirtyScan.dirty_skip.carried_from_run_id | Should -Be $priorRunId
                # ToString('o') 输出 runner 本地时区的等价时刻（CI 为 UTC），按时刻而非字面形态断言。
                [datetimeoffset]::Parse([string]$dirtyScan.dirty_skip.carried_from_scanned_at).UtcDateTime |
                    Should -Be ([datetimeoffset]::Parse('2026-11-04T00:00:00.0000000+08:00').UtcDateTime)
                @($dirtyScan.detected.package_managers) | Should -Contain "npm"
                @($dirtyScan.detected.frameworks) | Should -Contain "vite"
                @($dirtyScan.risks) | Should -Contain "scan_skipped_dirty"
                $profile = New-AuditTargetProfile @($dirtyScan)
                $profile.scanned_target_count | Should -Be 0
                $profile.skipped_target_count | Should -Be 1
                @($profile.target_names) | Should -Contain "dirty"

                # 2026-12-26 起结转同为默认行为：无 -SkipDirty 时同一夹具同样结转。
                $resultDefault = Invoke-AuditTargetsScan -OutDir (Join-Path $outBase "20261105-120001-000")
                $defaultScan = @($resultDefault.scans)[0]
                $defaultScan.scan_coverage.status | Should -Be "carried_forward"
                $defaultScan.dirty_skip.carried_from_run_id | Should -Be $priorRunId
                @($defaultScan.detected.package_managers) | Should -Contain "npm"

                # -Force 不结转：脏仓全量实扫，无 carried_from 来源。
                $resultForce = Invoke-AuditTargetsScan -OutDir (Join-Path $outBase "20261105-120002-000") -Force
                $forceScan = @($resultForce.scans)[0]
                $forceScan.scan_coverage.status | Should -Not -Be "carried_forward"
                $forceScan.PSObject.Properties.Match("dirty_skip").Count | Should -Be 0
                @($forceScan.detected.package_managers) | Should -Contain "npm"
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Reuses the prior clean snapshot when HEAD is unchanged and counts it as fresh evidence" {
            $oldRoot = $script:Root
            try {
                $fixtureId = [Guid]::NewGuid().ToString("N")
                $script:Root = Join-Path $TestDrive ("reuse-scan-root-{0}" -f $fixtureId)
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                $repo = Join-Path $TestDrive ("reuse-target-{0}" -f $fixtureId)
                New-Item -ItemType Directory -Path $repo -Force | Out-Null
                Push-Location $repo
                try {
                    git init | Out-Null
                    Set-ContentUtf8 (Join-Path $repo "package.json") '{"name":"audit-reuse-fixture","scripts":{"test":"vitest"}}'
                    git add . | Out-Null
                    git commit -m init | Out-Null
                }
                finally {
                    Pop-Location
                }
                $resolvedRepo = [IO.Path]::GetFullPath((Resolve-AuditTargetPath $repo))
                $headCommit = ([string](@(git -C $repo rev-parse HEAD))[0]).Trim()
                $priorRunId = "20261224-000000-000"
                $outDir = Get-AuditReportRoot $priorRunId
                New-Item -ItemType Directory -Path $outDir -Force | Out-Null
                $priorSnapshot = [ordered]@{
                    schema_version = 2
                    snapshot_kind = "audit_input"
                    run_id = $priorRunId
                    target_scans = @(
                        [pscustomobject]@{
                            schema_version = 1
                            scanned_at = "2026-12-24T00:00:00.0000000+08:00"
                            target = [pscustomobject]@{ name = "reuse"; path = $repo; resolved_path = $resolvedRepo; exists = $true }
                            git = [pscustomobject]@{ is_repo = $true; branch = "main"; commit = $headCommit; dirty = $false; status_count = 0; status_fingerprint = "" }
                            detected = [ordered]@{
                                languages = @("javascript")
                                package_managers = @("npm")
                                frameworks = @("vite")
                                build_commands = @()
                                test_commands = @("npm test")
                                capabilities = @()
                                artifact_capabilities = @()
                                requirement_signals = @()
                                agent_rule_files = @()
                                notable_files = @("package.json")
                            }
                            scan_coverage = [pscustomobject]@{
                                population_count = 10
                                sampled_count = 10
                                sample_limit = 600
                                truncated = $false
                                large_file_count = 0
                                text_truncated_count = 0
                                self_referential_count = 0
                                read_failure_count = 0
                                sampled_by_kind = [pscustomobject]@{ source_code = 8; supporting_code = 0; test = 2; non_product_code = 0 }
                                confidence_ceiling = "complete_source_population"
                            }
                            risks = @()
                        }
                    )
                }
                Set-ContentUtf8 (Join-Path $outDir "snapshot.json") ($priorSnapshot | ConvertTo-Json -Depth 12)
                $scanConfig = [pscustomobject]@{
                    version = 3
                    path_base = "skills_manager_root"
                    targets = @(
                        [pscustomobject]@{ name = "reuse"; path = $repo; enabled = $true; tags = @(); notes = "" }
                    )
                }
                Mock Load-AuditTargetsEffectiveConfig { $scanConfig }
                Mock Write-AuditThreeFileBundle {
                    param($ReportRoot, $RunId, $Mode, $Query, $Config, [object[]]$Scans)
                    [pscustomobject]@{ scans = @($Scans) }
                }

                $outBase = Join-Path $TestDrive ("reuse-bundle-base-{0}" -f $fixtureId)
                $result = Invoke-AuditTargetsScan -OutDir (Join-Path $outBase "20261225-120000-000")
                $scan = @($result.scans)[0]

                $scan.git.dirty | Should -Be $false
                $scan.head_reuse.reason | Should -Be "unchanged_head"
                $scan.head_reuse.carried_from_run_id | Should -Be $priorRunId
                [datetimeoffset]::Parse([string]$scan.head_reuse.carried_from_scanned_at).UtcDateTime |
                    Should -Be ([datetimeoffset]::Parse('2026-12-24T00:00:00.0000000+08:00').UtcDateTime)
                # 复用件保留真实 ceiling：组合汇总按新鲜扫描计入（与 skipped_dirty 相反）。
                $scan.scan_coverage.confidence_ceiling | Should -Be "complete_source_population"
                @($scan.detected.package_managers) | Should -Contain "npm"
                @($scan.detected.frameworks) | Should -Contain "vite"
                @($scan.risks) | Should -Not -Contain "scan_skipped_dirty"
                $profile = New-AuditTargetProfile @($scan)
                $profile.scanned_target_count | Should -Be 1
                $profile.skipped_target_count | Should -Be 0
                @($profile.target_names) | Should -Contain "reuse"
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Rescans instead of reusing when the target HEAD moved or --no-reuse is set" {
            $oldRoot = $script:Root
            try {
                $fixtureId = [Guid]::NewGuid().ToString("N")
                $script:Root = Join-Path $TestDrive ("rescan-scan-root-{0}" -f $fixtureId)
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                $repo = Join-Path $TestDrive ("rescan-target-{0}" -f $fixtureId)
                New-Item -ItemType Directory -Path $repo -Force | Out-Null
                Push-Location $repo
                try {
                    git init | Out-Null
                    Set-ContentUtf8 (Join-Path $repo "package.json") '{"name":"audit-rescan-fixture","scripts":{"test":"vitest"}}'
                    git add . | Out-Null
                    git commit -m init | Out-Null
                }
                finally {
                    Pop-Location
                }
                $resolvedRepo = [IO.Path]::GetFullPath((Resolve-AuditTargetPath $repo))
                $oldCommit = ([string](@(git -C $repo rev-parse HEAD))[0]).Trim()
                $priorRunId = "20261224-000000-001"
                $outDir = Get-AuditReportRoot $priorRunId
                New-Item -ItemType Directory -Path $outDir -Force | Out-Null
                $priorSnapshot = [ordered]@{
                    schema_version = 2
                    snapshot_kind = "audit_input"
                    run_id = $priorRunId
                    target_scans = @(
                        [pscustomobject]@{
                            schema_version = 1
                            scanned_at = "2026-12-24T00:00:00.0000000+08:00"
                            target = [pscustomobject]@{ name = "rescan"; path = $repo; resolved_path = $resolvedRepo; exists = $true }
                            git = [pscustomobject]@{ is_repo = $true; branch = "main"; commit = $oldCommit; dirty = $false; status_count = 0; status_fingerprint = "" }
                            detected = [ordered]@{
                                languages = @("javascript")
                                package_managers = @("npm")
                                frameworks = @()
                                build_commands = @()
                                test_commands = @("npm test")
                                capabilities = @()
                                artifact_capabilities = @()
                                requirement_signals = @()
                                agent_rule_files = @()
                                notable_files = @("package.json")
                            }
                            scan_coverage = [pscustomobject]@{
                                population_count = 10
                                sampled_count = 10
                                sample_limit = 600
                                truncated = $false
                                large_file_count = 0
                                text_truncated_count = 0
                                self_referential_count = 0
                                read_failure_count = 0
                                sampled_by_kind = [pscustomobject]@{ source_code = 8; supporting_code = 0; test = 2; non_product_code = 0 }
                                confidence_ceiling = "complete_source_population"
                            }
                            risks = @()
                        }
                    )
                }
                Set-ContentUtf8 (Join-Path $outDir "snapshot.json") ($priorSnapshot | ConvertTo-Json -Depth 12)
                $scanConfig = [pscustomobject]@{
                    version = 3
                    path_base = "skills_manager_root"
                    targets = @(
                        [pscustomobject]@{ name = "rescan"; path = $repo; enabled = $true; tags = @(); notes = "" }
                    )
                }
                Mock Load-AuditTargetsEffectiveConfig { $scanConfig }
                Mock Write-AuditThreeFileBundle {
                    param($ReportRoot, $RunId, $Mode, $Query, $Config, [object[]]$Scans)
                    [pscustomobject]@{ scans = @($Scans) }
                }

                $outBase = Join-Path $TestDrive ("rescan-bundle-base-{0}" -f $fixtureId)
                # HEAD 前移后必须实扫，不得复用旧 HEAD 画像。
                Set-ContentUtf8 (Join-Path $repo "vite.config.js") "export default {}"
                git -C $repo add . | Out-Null
                git -C $repo commit -m second | Out-Null
                $result = Invoke-AuditTargetsScan -OutDir (Join-Path $outBase "20261225-120001-000")
                $scan = @($result.scans)[0]
                $scan.PSObject.Properties.Match("head_reuse").Count | Should -Be 0
                @($scan.detected.frameworks) | Should -Contain "vite"

                # HEAD 未变但显式 --no-reuse 时同样全量重采。
                $resultNoReuse = Invoke-AuditTargetsScan -OutDir (Join-Path $outBase "20261225-120002-000") -NoReuse
                $scanNoReuse = @($resultNoReuse.scans)[0]
                $scanNoReuse.PSObject.Properties.Match("head_reuse").Count | Should -Be 0
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Does not reuse snapshots outside the 90-day carry window" {
            $oldRoot = $script:Root
            try {
                $fixtureId = [Guid]::NewGuid().ToString("N")
                $script:Root = Join-Path $TestDrive ("stale-reuse-scan-root-{0}" -f $fixtureId)
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                $repo = Join-Path $TestDrive ("stale-reuse-target-{0}" -f $fixtureId)
                New-Item -ItemType Directory -Path $repo -Force | Out-Null
                Push-Location $repo
                try {
                    git init | Out-Null
                    Set-ContentUtf8 (Join-Path $repo "package.json") '{"name":"audit-stale-reuse-fixture","scripts":{"test":"vitest"}}'
                    git add . | Out-Null
                    git commit -m init | Out-Null
                }
                finally {
                    Pop-Location
                }
                $resolvedRepo = [IO.Path]::GetFullPath((Resolve-AuditTargetPath $repo))
                $headCommit = ([string](@(git -C $repo rev-parse HEAD))[0]).Trim()
                $priorRunId = "20260901-000000-000"
                $outDir = Get-AuditReportRoot $priorRunId
                New-Item -ItemType Directory -Path $outDir -Force | Out-Null
                $priorSnapshot = [ordered]@{
                    schema_version = 2
                    snapshot_kind = "audit_input"
                    run_id = $priorRunId
                    target_scans = @(
                        [pscustomobject]@{
                            schema_version = 1
                            scanned_at = "2026-09-01T00:00:00.0000000+08:00"
                            target = [pscustomobject]@{ name = "stale-reuse"; path = $repo; resolved_path = $resolvedRepo; exists = $true }
                            git = [pscustomobject]@{ is_repo = $true; branch = "main"; commit = $headCommit; dirty = $false; status_count = 0; status_fingerprint = "" }
                            detected = [ordered]@{
                                languages = @("javascript")
                                package_managers = @("npm")
                                frameworks = @("vite")
                                build_commands = @()
                                test_commands = @("npm test")
                                capabilities = @()
                                artifact_capabilities = @()
                                requirement_signals = @()
                                agent_rule_files = @()
                                notable_files = @("package.json")
                            }
                            scan_coverage = [pscustomobject]@{
                                population_count = 10
                                sampled_count = 10
                                sample_limit = 600
                                truncated = $false
                                large_file_count = 0
                                text_truncated_count = 0
                                self_referential_count = 0
                                read_failure_count = 0
                                sampled_by_kind = [pscustomobject]@{ source_code = 8; supporting_code = 0; test = 2; non_product_code = 0 }
                                confidence_ceiling = "complete_source_population"
                            }
                            risks = @()
                        }
                    )
                }
                $snapshotPath = Join-Path $outDir "snapshot.json"
                Set-ContentUtf8 $snapshotPath ($priorSnapshot | ConvertTo-Json -Depth 12)
                # 把快照 mtime 回拨到 90 天窗外：结转/复用地图按 mtime 限界。
                (Get-Item $snapshotPath).LastWriteTimeUtc = [DateTime]::UtcNow.AddDays(-100)
                $scanConfig = [pscustomobject]@{
                    version = 3
                    path_base = "skills_manager_root"
                    targets = @(
                        [pscustomobject]@{ name = "stale-reuse"; path = $repo; enabled = $true; tags = @(); notes = "" }
                    )
                }
                Mock Load-AuditTargetsEffectiveConfig { $scanConfig }
                Mock Write-AuditThreeFileBundle {
                    param($ReportRoot, $RunId, $Mode, $Query, $Config, [object[]]$Scans)
                    [pscustomobject]@{ scans = @($Scans) }
                }

                $outBase = Join-Path $TestDrive ("stale-reuse-bundle-base-{0}" -f $fixtureId)
                $result = Invoke-AuditTargetsScan -OutDir (Join-Path $outBase "20261225-120003-000")
                $scan = @($result.scans)[0]

                $scan.PSObject.Properties.Match("head_reuse").Count | Should -Be 0
                @($scan.detected.package_managers) | Should -Contain "npm"
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Extracts dotnet/python/ci command hints from repo scan inputs" {
            $repo = Join-Path $TestDrive "target-repo-granular"
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "pyproject.toml") @"
[tool.poetry]
name = "demo"
version = "0.1.0"

[tool.pytest.ini_options]
addopts = "-q"
"@
            Set-ContentUtf8 (Join-Path $repo "Demo.sln") "Microsoft Visual Studio Solution File, Format Version 12.00"
            Set-ContentUtf8 (Join-Path $repo "Demo.csproj") @"
<Project Sdk="Microsoft.NET.Sdk.Web">
  <ItemGroup>
    <PackageReference Include="Microsoft.EntityFrameworkCore" Version="8.0.0" />
    <PackageReference Include="xunit" Version="2.6.0" />
  </ItemGroup>
</Project>
"@
            $workflowDir = Join-Path $repo ".github\workflows"
            New-Item -ItemType Directory -Path $workflowDir -Force | Out-Null
            Set-ContentUtf8 (Join-Path $workflowDir "ci.yml") @"
name: ci
jobs:
  build:
    steps:
      - run: dotnet build
      - run: dotnet test
"@

            $scan = New-AuditRepoScan "demo" $repo "..\target-repo-granular"

            (@($scan.detected.languages) -contains "dotnet") | Should -Be $true
            (@($scan.detected.languages) -contains "python") | Should -Be $true
            (@($scan.detected.package_managers) -contains "nuget") | Should -Be $true
            (@($scan.detected.package_managers) -contains "poetry") | Should -Be $true
            (@($scan.detected.frameworks) -contains "aspnetcore") | Should -Be $true
            (@($scan.detected.frameworks) -contains "efcore") | Should -Be $true
            (@($scan.detected.build_commands) -contains "dotnet build") | Should -Be $true
            (@($scan.detected.test_commands) -contains "dotnet test") | Should -Be $true
            (@($scan.detected.test_commands) -contains "pytest") | Should -Be $true
            (@($scan.detected.notable_files) | Where-Object { [string]$_ -match "ci\.yml$" }).Count -gt 0 | Should -Be $true
        }

        It "Excludes generated runtime and worktree projects from dotnet repo facts" {
            $repo = Join-Path $TestDrive "target-repo-dotnet-exclusions"
            New-Item -ItemType Directory -Path (Join-Path $repo "src\App") -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $repo ".runtime\tmp\Sample.Tests") -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $repo ".worktrees\feature\tests\Sample.Tests") -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "src\App\App.csproj") '<Project Sdk="Microsoft.NET.Sdk" />'
            Set-ContentUtf8 (Join-Path $repo ".runtime\tmp\Sample.Tests\Sample.Tests.csproj") '<Project Sdk="Microsoft.NET.Sdk" />'
            Set-ContentUtf8 (Join-Path $repo ".worktrees\feature\tests\Sample.Tests\Sample.Tests.csproj") '<Project Sdk="Microsoft.NET.Sdk" />'

            $scan = New-AuditRepoScan "demo" $repo "..\target-repo-dotnet-exclusions"

            (@($scan.detected.notable_files) -contains "src\App\App.csproj") | Should -Be $true
            (@($scan.detected.notable_files) | Where-Object { [string]$_ -match '(^|\\)\.(runtime|worktrees)(\\|$)' }).Count | Should -Be 0
        }

        It "Excludes generated backups, build outputs, temporary runs, and configured managed skill output from requirement evidence" {
            $repo = Join-Path $TestDrive "target-repo-generated-evidence-exclusions"
            foreach ($relativePath in @(
                    "src",
                    ".txn\\backup",
                    ".agent-build\\obj",
                    ".tmp\\case",
                    "artifacts\\verify",
                    "vendor\\dependency",
                    "agent\\managed"
                )) {
                New-Item -ItemType Directory -Path (Join-Path $repo $relativePath) -Force | Out-Null
            }
            Set-ContentUtf8 (Join-Path $repo "skills.json") '{"skill_projection":{"managed_source_path":"agent"}}'
            Set-ContentUtf8 (Join-Path $repo "src\\real.py") 'def parse_pdf(path): return read_image(path)'
            foreach ($relativePath in @(
                    ".txn\\backup\\stale.py",
                    ".agent-build\\obj\\generated.py",
                    ".tmp\\case\\fixture.py",
                    "artifacts\\verify\\output.py",
                    "vendor\\dependency\\library.py",
                    "agent\\managed\\skill.py"
                )) {
                Set-ContentUtf8 (Join-Path $repo $relativePath) 'def generate_presentation(): return "stale.pptx"'
            }

            $scan = New-AuditRepoScan "demo" $repo "..\\target-repo-generated-evidence-exclusions"

            $pdf = @($scan.detected.artifact_capabilities | Where-Object { $_.artifact -eq "pdf" })
            $pptx = @($scan.detected.artifact_capabilities | Where-Object { $_.artifact -eq "pptx" })
            $pdf.Count | Should -Be 1
            $pdf[0].evidence.path | Should -Contain "src\real.py"
            $pptx.Count | Should -Be 0
            $allEvidencePaths = @($scan.detected.artifact_capabilities | ForEach-Object { @($_.evidence | ForEach-Object { [string]$_.path }) })
            (@($allEvidencePaths | Where-Object { $_ -match '(?i)(^|\\)(\.txn|\.agent-build|\.tmp|artifacts|vendor|agent)(\\|$)' })).Count | Should -Be 0
        }

        It "Extracts documented stack facts from design-package repos before code exists" {
            $repo = Join-Path $TestDrive "target-repo-design-docs"
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $repo "docs") -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "README.md") @"
# Demo

本仓当前是编码前设计包，尚未创建实际 ASP.NET Core、React、PostgreSQL migration 或 Python Worker 代码。
"@
            Set-ContentUtf8 (Join-Path $repo "docs\04_TechnologyStack.md") @"
Frontend: React + TypeScript + Vite + Ant Design + TanStack Query + React Router
Backend: ASP.NET Core / .NET 10 LTS
ORM: EF Core 10 + Npgsql.EntityFrameworkCore.PostgreSQL 10.x
Worker: Python Adapter process for Docling/PaddleOCR/OCR/AI tasks
Frontend checks: npm run build, UI smoke
Backend checks: dotnet test
"@
            Set-ContentUtf8 (Join-Path $repo "docs\03_Architecture.md") @"
ASP.NET Core API
BackgroundService
PostgreSQL
Document Worker: Docling / PaddleOCR
"@
            Set-ContentUtf8 (Join-Path $repo "docs\07_Document_AI_ImportPipeline.md") @"
Import pipeline: Word/PDF/Image -> OpenXML / Docling / PaddleOCR / OCR -> question extraction -> review queue
"@
            Set-ContentUtf8 (Join-Path $repo "docs\12_PaperGeneration_ExportLayout.md") @"
Paper generation uses a layout engine with Word export and PDF export.
"@
            Set-ContentUtf8 (Join-Path $repo "docs\13_AssessmentAnalytics.md") @"
Assessment analytics supports Excel import, CTT and question stats analytics.
"@
            Set-ContentUtf8 (Join-Path $repo "docs\14_BackupRecoveryMigration.md") @"
Backup / restore / migration / disaster recovery relies on manifest hash validation and WinPE recovery drills.
"@

            $scan = New-AuditRepoScan "demo" $repo "..\target-repo-design-docs"

            (@($scan.detected.languages) -contains "javascript") | Should -Be $true
            (@($scan.detected.languages) -contains "dotnet") | Should -Be $true
            (@($scan.detected.languages) -contains "python") | Should -Be $true
            (@($scan.detected.frameworks) -contains "react") | Should -Be $true
            (@($scan.detected.frameworks) -contains "vite") | Should -Be $true
            (@($scan.detected.frameworks) -contains "aspnetcore") | Should -Be $true
            (@($scan.detected.frameworks) -contains "efcore") | Should -Be $true
            (@($scan.detected.package_managers) -contains "npm") | Should -Be $true
            (@($scan.detected.package_managers) -contains "nuget") | Should -Be $true
            (@($scan.detected.package_managers) -contains "pip") | Should -Be $true
            (@($scan.detected.build_commands) -contains "npm run build") | Should -Be $true
            (@($scan.detected.build_commands) -contains "dotnet build") | Should -Be $true
            (@($scan.detected.test_commands) -contains "dotnet test") | Should -Be $true
            (@($scan.detected.test_commands) -contains "ui smoke") | Should -Be $true
            (@($scan.detected.capabilities) -contains "document_import") | Should -Be $true
            (@($scan.detected.capabilities) -contains "ocr_pipeline") | Should -Be $true
            (@($scan.detected.capabilities) -contains "question_extraction") | Should -Be $true
            (@($scan.detected.capabilities) -contains "review_queue") | Should -Be $true
            (@($scan.detected.capabilities) -contains "paper_generation") | Should -Be $true
            (@($scan.detected.capabilities) -contains "document_export") | Should -Be $true
            (@($scan.detected.capabilities) -contains "assessment_analytics") | Should -Be $true
            (@($scan.detected.capabilities) -contains "spreadsheet_import") | Should -Be $true
            (@($scan.detected.capabilities) -contains "backup_recovery") | Should -Be $true
            (@($scan.detected.capabilities) -contains "migration_recovery") | Should -Be $true
            (@($scan.detected.notable_files) -contains "README.md") | Should -Be $true
            (@($scan.detected.notable_files) -contains "docs\04_TechnologyStack.md") | Should -Be $true
            (@($scan.risks) -contains "design_package_only") | Should -Be $true
        }

        It "Builds evidence-backed multi-domain requirement signals instead of a format-only profile" {
            $repo = Join-Path $TestDrive "target-repo-requirement-signals"
            New-Item -ItemType Directory -Path (Join-Path $repo "src") -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $repo "tests") -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "package.json") '{"dependencies":{"react":"1.0.0","pdf-lib":"1.0.0","pptxgenjs":"1.0.0","playwright":"1.0.0"}}'
            Set-ContentUtf8 (Join-Path $repo "requirements.txt") 'rapidocr_onnxruntime==1.2.3'
            Set-ContentUtf8 (Join-Path $repo "src\pipeline.py") @"
def render_pdf(target):
    return parse_pdf(target)

def parse_pdf(target):
    return read_image("page.png")

def read_image(path):
    return RapidOCR()(path)
"@
            Set-ContentUtf8 (Join-Path $repo "src\server.cs") @"
app.MapGet("/health", () => "ok");
public sealed class AppStore : DbContext { }
public string CreatePresentation() => "courseware.pptx";
"@
            Set-ContentUtf8 (Join-Path $repo "tests\pipeline_test.py") 'def test_render_pdf(): assert render_pdf("sample.pdf")'

            $scan = New-AuditRepoScan "demo" $repo "..\target-repo-requirement-signals"
            $profile = New-AuditTargetProfile @($scan)

            $pdf = @($scan.detected.artifact_capabilities | Where-Object { $_.artifact -eq "pdf" })
            $pptx = @($scan.detected.artifact_capabilities | Where-Object { $_.artifact -eq "pptx" })
            $image = @($scan.detected.artifact_capabilities | Where-Object { $_.artifact -eq "image" })
            $pdf.Count | Should -Be 1
            $pdf[0].actions | Should -Contain "read"
            $pdf[0].actions | Should -Contain "render"
            $pdf[0].confidence | Should -Be "high"
            $pptx.Count | Should -Be 1
            $pptx[0].actions | Should -Contain "generate"
            $image[0].actions | Should -Contain "ocr"
            $image[0].evidence_status | Should -Be "implemented"
            (@($scan.detected.requirement_signals | Where-Object { $_.domain -eq "interface" -and $_.subject -eq "web_ui" })).Count | Should -Be 1
            (@($scan.detected.requirement_signals | Where-Object { $_.domain -eq "integration" -and $_.subject -eq "http_api" })).Count | Should -Be 1
            (@($scan.detected.requirement_signals | Where-Object { $_.domain -eq "data" -and $_.subject -eq "persistence" })).Count | Should -Be 1
            (@($scan.detected.requirement_signals | Where-Object { $_.domain -eq "automation" -and $_.subject -eq "browser_automation" })).Count | Should -Be 1
            (@($profile.requirement_signals | Where-Object { $_.subject -eq "document_processing" })).Count | Should -Be 1
            $profile.requirement_signals[0].targets | Should -Contain "demo"
            (Get-AuditRepoScanKeywords $scan) | Should -Contain "pdf_render"
            (Get-AuditRepoScanKeywords $scan) | Should -Contain "interface_web_ui"
        }

        It "Does not derive backup_recovery from the generic word migration alone" {
            $repo = Join-Path $TestDrive "target-repo-migration-noise"
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "schema.py") @"
def run_migration(plan):
    '''Apply a database migration plan step by step.'''
    return plan
"@

            $scan = New-AuditRepoScan "demo" $repo "..\target-repo-migration-noise"

            @($scan.detected.requirement_signals | Where-Object { $_.domain -eq "operations" -and $_.subject -eq "backup_recovery" }).Count | Should -Be 0
        }

        It "Excludes the scanner's own sources and fixtures from target evidence" {
            $repo = Join-Path $TestDrive "target-repo-is-scanner"
            New-Item -ItemType Directory -Path (Join-Path $repo "src\Commands") -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $repo "tests\Unit") -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "src\Commands\AuditTargets.Copy.ps1") @"
# A scanner look-alike inside the scanned target.  Its vocabulary describes the
# scanner, not a capability of this repository.
$signals = @([pscustomobject]@{ domain = "workflow"; subject = "document_processing" })
"@
            Set-ContentUtf8 (Join-Path $repo "tests\Unit\AuditTargetsHardening.Tests.ps1") @"
# Hardening fixtures recommend/remove/MCP vocabulary; it must not become user need.
[pscustomobject]@{ domain = "workflow"; subject = "document_processing"; action = "process" }
[pscustomobject]@{ artifact = "pptx"; actions = @("read", "generate") }
"@

            $scan = New-AuditRepoScan "skills-manager" $repo "..\target-repo-is-scanner"

            @($scan.detected.requirement_signals | Where-Object { $_.subject -eq "document_processing" }).Count | Should -Be 0
            @($scan.detected.artifact_capabilities | Where-Object { $_.artifact -eq "docx" }).Count | Should -Be 0
            @($scan.detected.artifact_capabilities | Where-Object { $_.artifact -eq "pptx" }).Count | Should -Be 0
            $scan.scan_coverage.self_referential_count | Should -Be 2
        }

        It "Highlights source-backed product workflows without letting raw file volume promote technical context" {
            $webEvidence = @(
                1..40 | ForEach-Object { [pscustomobject]@{ kind = "source_code"; path = "src\\web-$_.ts"; signal = "interface:web_ui@L$_" } }
            )
            $workflowEvidence = @([pscustomobject]@{ kind = "source_code"; path = "src\\document-flow.cs"; signal = "workflow:document_processing@L12" })
            $documentedOcr = @([pscustomobject]@{ kind = "documentation"; path = "README.md"; signal = "workflow:ocr@L4" })
            $scanOne = [pscustomobject]@{
                target = [pscustomobject]@{ name = "one" }
                detected = [pscustomobject]@{
                    languages = @(); package_managers = @(); frameworks = @(); build_commands = @(); test_commands = @(); capabilities = @(); agent_rule_files = @(); notable_files = @()
                    artifact_capabilities = @()
                    requirement_signals = @(
                        [pscustomobject]@{ domain = "interface"; subject = "web_ui"; actions = @("deliver"); confidence = "high"; evidence_status = "implemented"; targets = @(); evidence = $webEvidence },
                        [pscustomobject]@{ domain = "workflow"; subject = "document_processing"; actions = @("process"); confidence = "high"; evidence_status = "implemented"; targets = @(); evidence = $workflowEvidence },
                        [pscustomobject]@{ domain = "workflow"; subject = "ocr"; actions = @("recognize"); confidence = "low"; evidence_status = "documented"; targets = @(); evidence = $documentedOcr }
                    )
                }
                risks = @()
            }
            $scanTwo = [pscustomobject]@{
                target = [pscustomobject]@{ name = "two" }
                detected = [pscustomobject]@{
                    languages = @(); package_managers = @(); frameworks = @(); build_commands = @(); test_commands = @(); capabilities = @(); agent_rule_files = @(); notable_files = @()
                    artifact_capabilities = @()
                    requirement_signals = @(
                        [pscustomobject]@{ domain = "workflow"; subject = "document_processing"; actions = @("process"); confidence = "high"; evidence_status = "implemented"; targets = @(); evidence = $workflowEvidence },
                        [pscustomobject]@{ domain = "workflow"; subject = "ocr"; actions = @("recognize"); confidence = "low"; evidence_status = "documented"; targets = @(); evidence = $documentedOcr }
                    )
                }
                risks = @()
            }

            $profile = New-AuditTargetProfile @($scanOne, $scanTwo)
            $priority = $profile.prioritized_needs
            $primary = @($priority.primary_needs | Where-Object key -eq "workflow/document_processing")
            $primary.Count | Should -Be 1
            $primary[0].evidence_coverage.source_code_target_count | Should -Be 2
            $priority.ranking_method | Should -Be "role_then_saturated_evidence_v4"
            @($priority.primary_needs | Where-Object key -eq "interface/web_ui").Count | Should -Be 0
            @($priority.secondary_needs | Where-Object key -eq "interface/web_ui").Count | Should -Be 1
            @($priority.observations | Where-Object key -eq "workflow/ocr").Count | Should -Be 1
            $profile.user_need_summary.scope | Should -Be "portfolio"
            $profile.user_need_summary.primary_needs[0].target_scope | Should -Contain "one"
            $profile.user_need_summary.primary_needs[0].target_scope | Should -Contain "two"
            $oneProfile = @($profile.target_evidence_partitions | Where-Object target -eq "one")
            $twoProfile = @($profile.target_evidence_partitions | Where-Object target -eq "two")
            $oneProfile.Count | Should -Be 1
            $twoProfile.Count | Should -Be 1
            @($oneProfile[0].prioritized_needs.primary_needs | Where-Object key -eq "workflow/document_processing").Count | Should -Be 1
            @($twoProfile[0].prioritized_needs.primary_needs | Where-Object key -eq "workflow/document_processing").Count | Should -Be 1

            $insights = New-AuditDecisionInsights $profile @($scanOne, $scanTwo) @() @()
            $insights.keywords.primary_target_profile | Should -Contain "document_processing"
            $insights.keywords.primary_target_profile | Should -Not -Contain "web_ui"
            ($insights.decision_checklist -join " ") | Should -Match "target_scans"
            $insights.target_repo_by_target[0].target | Should -Be "one"
            $insights.target_repo_by_target[0].keywords | Should -Contain "document_processing"

            $singleSourceScanTwo = $scanTwo | ConvertTo-Json -Depth 20 | ConvertFrom-Json
            $singleSourceScanTwo.detected.requirement_signals = @(
                [pscustomobject]@{ domain = "workflow"; subject = "ocr"; actions = @("recognize"); confidence = "low"; evidence_status = "documented"; targets = @(); evidence = $documentedOcr }
            )
            $singleSourceProfile = New-AuditTargetProfile @($scanOne, $singleSourceScanTwo)
            @($singleSourceProfile.prioritized_needs.primary_needs | Where-Object key -eq "workflow/document_processing").Count | Should -Be 0
            $singleSourceWorkflow = @($singleSourceProfile.prioritized_needs.secondary_needs | Where-Object key -eq "workflow/document_processing")
            $singleSourceWorkflow.Count | Should -Be 1
            $singleSourceWorkflow[0].evidence_coverage.source_code_target_count | Should -Be 1

            $narrowEvidence = @(
                [pscustomobject]@{ kind = "source_code"; path = "src\\app.py"; signal = "workflow:document_processing@L1" },
                [pscustomobject]@{ kind = "source_code"; path = "src\\app.py"; signal = "workflow:document_processing@L2" },
                [pscustomobject]@{ kind = "source_code"; path = "src\\helpers.py"; signal = "workflow:document_processing@L3" }
            )
            $broadEvidence = @(
                [pscustomobject]@{ kind = "source_code"; path = "src\\load.py"; signal = "workflow:document_processing@L1" },
                [pscustomobject]@{ kind = "source_code"; path = "src\\parse.py"; signal = "workflow:document_processing@L2" },
                [pscustomobject]@{ kind = "source_code"; path = "src\\render.py"; signal = "workflow:document_processing@L3" },
                [pscustomobject]@{ kind = "source_code"; path = "src\\store.py"; signal = "workflow:document_processing@L4" }
            )
            $narrowNeed = New-AuditPrioritizedNeed ([pscustomobject]@{
                    domain = "workflow"; subject = "document_processing"; actions = @("process")
                    confidence = "high"; evidence_status = "implemented"; targets = @(); evidence = $narrowEvidence
                }) "requirement" 1
            $broadNeed = New-AuditPrioritizedNeed ([pscustomobject]@{
                    domain = "workflow"; subject = "document_processing"; actions = @("process")
                    confidence = "high"; evidence_status = "implemented"; targets = @(); evidence = $broadEvidence
                }) "requirement" 1

            $narrowNeed.priority_score | Should -Be 30
            $narrowNeed.priority_band | Should -Be "observation"
            $narrowNeed.limitations | Should -Contain "narrow_implementation_spread"
            $broadNeed.priority_score | Should -Be 35
            $broadNeed.priority_band | Should -Be "observation"
            ($narrowNeed.score_components.PSObject.Properties.Value | Measure-Object -Sum).Sum | Should -Be $narrowNeed.priority_score
            # The no-source-evidence cap makes priority_score (35) diverge from the raw
            # component sum (50); per policy the sum must not be re-derived downstream.
            ($broadNeed.score_components.PSObject.Properties.Value | Measure-Object -Sum).Sum | Should -Be 50

            $targeted = New-AuditPrioritizedNeed ([pscustomobject]@{
                    domain = "workflow"; subject = "document_processing"; actions = @("process", "generate")
                    confidence = "high"; evidence_status = "implemented"; targets = @("one", "two")
                    evidence = @(
                        [pscustomobject]@{ kind = "source_code"; path = "src\\process.py"; signal = "workflow:document_processing@L1"; target = "one"; action = "process" },
                        [pscustomobject]@{ kind = "source_code"; path = "src\\generate.py"; signal = "workflow:document_processing@L1"; target = "two"; action = "generate" }
                    )
                }) "requirement" 1
            ($targeted.matched_actions | ForEach-Object { "{0}->{1}" -f $_.action, $_.target }) | Should -Be @("generate->two", "process->one")
            $targeted.priority_score | Should -Be 67
            $targeted.priority_band | Should -Be "primary_candidate"
        }

        It "Never derives a matched action from the signal prefix" {
            # 需求侧 signal 前缀是 domain、工件侧是工件名；从前缀回退会把
            # "workflow"/"pdf" 伪装成动作。没有 action 字段的证据就是没有配对。
            $noActionField = New-AuditPrioritizedNeed ([pscustomobject]@{
                    domain = "workflow"; subject = "document_processing"; actions = @("process")
                    confidence = "high"; evidence_status = "implemented"; targets = @("one")
                    evidence = @([pscustomobject]@{ kind = "source_code"; path = "src\\process.py"; signal = "workflow:document_processing@L1"; target = "one" })
                }) "requirement" 1
            @($noActionField.matched_actions).Count | Should -Be 0

            $scanned = New-AuditRepoScan "prefix-probe" (Join-Path $TestDrive "prefix-probe") "..\prefix-probe"
            foreach ($signal in @($scanned.detected.requirement_signals)) {
                foreach ($evidence in @($signal.evidence)) {
                    [string]$evidence.action | Should -Not -BeNullOrEmpty
                    [string]$evidence.action | Should -Not -Be ([string]$signal.domain)
                }
            }
            foreach ($artifact in @($scanned.detected.artifact_capabilities)) {
                foreach ($evidence in @($artifact.evidence)) {
                    [string]$evidence.action | Should -Not -BeNullOrEmpty
                    [string]$evidence.action | Should -Not -Be ([string]$artifact.artifact)
                }
            }
        }

        It "Carries auditable scores and paired actions for every portfolio need" {
            $synthetic = [pscustomobject]@{ domain = "workflow"; subject = "document_processing" }
            $scan = [pscustomobject]@{
                target = [pscustomobject]@{ name = "harbor-studio" }
                detected = [pscustomobject]@{
                    languages = @(); package_managers = @(); frameworks = @(); build_commands = @(); test_commands = @(); capabilities = @(); agent_rule_files = @(); notable_files = @()
                    artifact_capabilities = @([pscustomobject]@{ artifact = "pdf"; actions = @("read"); confidence = "high"; evidence_status = "implemented"; targets = @("harbor-studio"); evidence = @([pscustomobject]@{ kind = "source_code"; path = "src\\pdf.py"; signal = "pdf:read@L1"; target = "harbor-studio" }) })
                    requirement_signals = @([pscustomobject]@{ domain = "workflow"; subject = "document_processing"; actions = @("process"); confidence = "high"; evidence_status = "implemented"; targets = @("harbor-studio"); evidence = @([pscustomobject]@{ kind = "source_code"; path = "src\\process.py"; signal = "workflow:document_processing@L1"; target = "harbor-studio" }) }, $synthetic)
                }
                risks = @()
            }
            $scan.detected.requirement_signals = @($scan.detected.requirement_signals[0])
            $profile = New-AuditTargetProfile @($scan)
            $summary = $profile.user_need_summary
            $all = @($summary.prioritized_needs)
            $all.Count | Should -Be (@($profile.prioritized_needs.primary_needs).Count + @($profile.prioritized_needs.secondary_needs).Count + @($profile.prioritized_needs.supporting_artifacts).Count)
            $all.Count | Should -Be (@($all | Select-Object -ExpandProperty key -Unique).Count)
            $pdf = @($all | Where-Object key -eq "pdf")
            $pdf.Count | Should -Be 1
            # matched_actions 必须给出真实动作。此前断言写的是 "pdf"——那是工件名，
            # 由 signal 前缀 "pdf:read@L1" 反推出来的伪动作：需求侧前缀是 domain，
            # 工件侧前缀是工件名，两者都不是动作。这里钉住声明动作本身。
            $pdf[0].matched_actions | ForEach-Object { $_.target | Should -Be "harbor-studio" }
            ($pdf[0].matched_actions | ForEach-Object { $_.action }) | Should -Be @("read")
            $pdf[0].matched_actions[0].action | Should -Not -Be "pdf"
            $pdf[0].priority_score | Should -Be 29
            $pdf[0].score_components.psobject.Properties.Name | Should -Contain "implementation_spread"
            $summary.primary_needs[0].evidence_coverage | Should -Not -BeNullOrEmpty
        }

        It "Emits a positive coverage statement mapping needs to current-profile skills" {
            $repo = Join-Path $TestDrive "target-repo-coverage-statement"
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "main.py") "import fitz  # pdf render via pymupdf"
            $scan = New-AuditRepoScan "demo" $repo "..\target-repo-coverage-statement"
            $profile = New-AuditTargetProfile @($scan) @(
                [pscustomobject]@{ name = "pdf"; description = "PDF toolkit for reading and generating Portable Document Format files."; trigger_summary = "Use when the user asks to create, parse, merge, or render pdf documents."; content_hash = "x" },
                [pscustomobject]@{ name = "unrelated-skill"; description = "Garden planning assistant."; trigger_summary = "Use for garden planning."; content_hash = "y" }
            )

            $statement = @($profile.coverage_statement)
            $statement.Count | Should -Be (@($profile.prioritized_needs.primary_needs).Count + @($profile.prioritized_needs.secondary_needs).Count + @($profile.prioritized_needs.supporting_artifacts).Count)
            $pdfNeed = @($statement | Where-Object need -eq "pdf" | Where-Object { $_.covered_by -contains "pdf" })
            $pdfNeed.Count | Should -Be 1
            $pdfNeed[0].coverage | Should -Be "keyword_plausibly_covered_by_profile"
            $gardenMatch = @($statement | Where-Object { $_.covered_by -contains "unrelated-skill" })
            $gardenMatch.Count | Should -Be 0
            # Without a current-profile skill list the statement stays empty rather than guessing.
            (New-AuditTargetProfile @($scan)).coverage_statement.Count | Should -Be 0
        }

        It "Ignores bare-domain keyword noise when matching profile coverage" {
            $repo = Join-Path $TestDrive "target-repo-coverage-noise"
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "main.py") "from docx import Document  # docx read"
            $scan = New-AuditRepoScan "demo" $repo "..\target-repo-coverage-noise"
            $profile = New-AuditTargetProfile @($scan) @(
                [pscustomobject]@{ name = "my-workflow-helper"; description = "Workflow orchestration helper for daily tasks."; trigger_summary = "Use when a workflow needs orchestration."; content_hash = "x" }
            )

            $docNeed = @($profile.coverage_statement | Where-Object need -eq "workflow/document_processing")
            $docNeed.Count | Should -Be 1
            @($docNeed[0].covered_by).Count | Should -Be 0
            $docNeed[0].coverage | Should -Be "keyword_unmatched_by_profile"
        }

        It "Reports cold-catalog coverage alongside resident profile coverage" {
            $repo = Join-Path $TestDrive "target-repo-coverage-catalog"
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "main.py") "from docx import Document  # docx read"
            $scan = New-AuditRepoScan "demo" $repo "..\target-repo-coverage-catalog"
            $profile = New-AuditTargetProfile @($scan) @(
                [pscustomobject]@{ name = "unrelated-skill"; description = "Garden planning assistant."; trigger_summary = "Use for garden planning."; content_hash = "y" }
            ) @(
                [pscustomobject]@{ name = "docx"; description = "Docx document processing: read, edit, and generate Word files."; trigger_summary = "Use when creating or editing docx files."; content_hash = "z" }
            )

            $docNeed = @($profile.coverage_statement | Where-Object need -eq "workflow/document_processing")
            $docNeed.Count | Should -Be 1
            $docNeed[0].coverage | Should -Be "keyword_unmatched_by_profile"
            @($docNeed[0].cold_catalog_covered_by) | Should -Be @('docx')
        }

        It "Does not assert coverage from action-verb homographs" {
            $repo = Join-Path $TestDrive "target-repo-coverage-homograph"
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "main.py") "import fitz  # pdf render via pymupdf"
            $scan = New-AuditRepoScan "demo" $repo "..\target-repo-coverage-homograph"
            $profile = New-AuditTargetProfile @($scan) @(
                [pscustomobject]@{ name = "cautious-researcher"; description = "Performs read-only research and delivers a deliverable report."; trigger_summary = "Use for research."; content_hash = "x" }
            )

            foreach ($need in @($profile.coverage_statement)) {
                @($need.covered_by) | Should -Be @()
                $need.coverage | Should -Be "keyword_unmatched_by_profile"
            }
        }

        It "Reports host-native external and MCP coverage dimensions" {
            $repo = Join-Path $TestDrive "target-repo-coverage-external"
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "main.py") "import fitz  # pdf render via pymupdf`nfrom pptx import Presentation  # pptx generation"
            $scan = New-AuditRepoScan "demo" $repo "..\target-repo-coverage-external"
            $profile = New-AuditTargetProfile @($scan) @() @() @(
                [pscustomobject]@{ name = "Presentations"; description = "Use when a presentation file (.pptx) is the primary input or output."; trigger_summary = ""; content_hash = "x" }
            ) @(
                [pscustomobject]@{ name = "docs-server"; transport = "stdio"; enabled_tools = @("pdf", "render") }
            )

            $pptxNeed = @($profile.coverage_statement | Where-Object need -eq "pptx")
            $pptxNeed.Count | Should -Be 1
            @($pptxNeed[0].external_covered_by) | Should -Be @('Presentations')
            $pdfNeed = @($profile.coverage_statement | Where-Object need -eq "pdf")
            $pdfNeed.Count | Should -Be 1
            @($pdfNeed[0].mcp_covered_by) | Should -Be @('docs-server')
        }

        It "Emits repository scope and source scan coverage for a single target" {
            $repo = Join-Path $TestDrive "target-repo-coverage"
            New-Item -ItemType Directory -Path (Join-Path $repo "src") -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $repo "examples") -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "src\main.py") 'def process_document(path): return path'
            Set-ContentUtf8 (Join-Path $repo "examples\sample.py") 'def process_document(path): return path'

            $scan = New-AuditRepoScan "coverage-demo" $repo "..\target-repo-coverage"
            $profile = New-AuditTargetProfile @($scan)

            $profile.scope | Should -Be "portfolio"
            $profile.profile_kind | Should -Be "portfolio_capability_profile"
            $profile.user_need_summary.scope | Should -Be "portfolio"
            $profile.user_need_summary.profile_kind | Should -Be "portfolio_capability_profile"
            $scan.scan_coverage.population_count | Should -Be 2
            $scan.scan_coverage.sampled_count | Should -Be 2
            $scan.scan_coverage.sampled_by_kind.non_product_code | Should -Be 1
            $scan.scan_coverage.confidence_ceiling | Should -Be "complete_source_population"
        }

        It "Keeps nested support code out of product-source attribution" {
            $repo = Join-Path $TestDrive "target-repo-nested-support"
            New-Item -ItemType Directory -Path (Join-Path $repo "packages\tools") -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "packages\tools\diagnostic.py") 'provider = "diagnostic"'

            $scan = New-AuditRepoScan "nested-support" $repo "..\target-repo-nested-support"

            $scan.scan_coverage.sampled_by_kind.supporting_code | Should -Be 1
            $scan.scan_coverage.sampled_by_kind.source_code | Should -Be 0
        }

        It "Caps confidence when a source file is too large or text is truncated" {
            $repo = Join-Path $TestDrive "target-repo-coverage-ceiling"
            New-Item -ItemType Directory -Path (Join-Path $repo "src") -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "src\large.py") ("x" * 1048577)

            $scan = New-AuditRepoScan "coverage-ceiling-large" $repo "..\target-repo-coverage-ceiling"

            $scan.scan_coverage.large_file_count | Should -Be 1
            $scan.scan_coverage.confidence_ceiling | Should -Be "representative_sample"

            Remove-Item -LiteralPath (Join-Path $repo "src\large.py") -Force
            Set-ContentUtf8 (Join-Path $repo "src\truncated.py") (("# signal`n" * 40000) + "def process_document(path): return path")
            $scan = New-AuditRepoScan "coverage-ceiling-text" $repo "..\target-repo-coverage-ceiling"

            $scan.scan_coverage.text_truncated_count | Should -Be 1
            $scan.scan_coverage.confidence_ceiling | Should -Be "representative_sample"
        }

        It "Preserves later source and target evidence when documentation fills the sample" {
            $requirements = @{}
            $artifacts = @{}
            foreach ($number in 1..60) {
                Add-AuditRequirementEvidence $requirements workflow ocr recognize documentation README.md "line$number" docs
                Add-AuditArtifactEvidence $artifacts pdf process documentation README.md "line$number" docs
            }
            foreach ($target in @('product-a', 'product-b')) {
                foreach ($number in 1..60) {
                    Add-AuditRequirementEvidence $requirements workflow ocr recognize source_code src/ocr.py "line$number" $target
                    Add-AuditArtifactEvidence $artifacts pdf process source_code src/pdf.py "line$number" $target
                }
            }
            foreach ($entry in @((ConvertTo-AuditRequirementSignalArray $requirements)[0], (ConvertTo-AuditArtifactCapabilityArray $artifacts)[0])) {
                $entry.evidence.Count | Should -Be 48
                $entry.evidence_status | Should -Be 'implemented'
                (Get-AuditNeedEvidenceCoverage $entry).source_code_target_count | Should -Be 2
                @($entry.evidence | Where-Object kind -eq documentation).Count | Should -BeGreaterThan 0
            }
        }

        It "Separates direct AI content generation from model integration and supporting diagnostic code" {
            $repo = Join-Path $TestDrive "target-repo-ai-intent-roles"
            New-Item -ItemType Directory -Path (Join-Path $repo "src") -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $repo "tools") -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $repo ".artifacts\release") -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "src\poster.py") 'def generate_image_poster(topic): return create_image(topic)'
            Set-ContentUtf8 (Join-Path $repo "src\http.cs") 'var content = JsonContent.Create(payload);'
            Set-ContentUtf8 (Join-Path $repo "tools\provider_diagnostic.py") 'provider = "OpenAI" # model provider diagnostic'
            Set-ContentUtf8 (Join-Path $repo ".artifacts\release\generated.py") 'def generate_image_poster(topic): return create_image(topic)'
            New-Item -ItemType Directory -Path (Join-Path $repo 'skills.lib') -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo 'skills.lib/Commands.Demo.ps1') 'function Generate-ImagePoster { create_image $topic }'

            $scan = New-AuditRepoScan "ai-intent" $repo "..\target-repo-ai-intent-roles"
            $profile = New-AuditTargetProfile @($scan)
            $generation = @($profile.prioritized_needs.primary_needs | Where-Object key -eq "ai/content_generation")
            $modelIntegration = @($profile.prioritized_needs.observations + $profile.prioritized_needs.secondary_needs | Where-Object key -eq "ai/model_integration")

            $generation.Count | Should -Be 1
            $generation[0].evidence_coverage.source_code_target_count | Should -Be 1
            @($scan.detected.requirement_signals | Where-Object { $_.domain -eq "ai" -and $_.subject -eq "content_generation" } | ForEach-Object { $_.evidence } | Where-Object { $_.path -eq "src\http.cs" }).Count | Should -Be 0
            $modelIntegration.Count | Should -Be 1
            $modelIntegration[0].evidence_coverage.source_code_target_count | Should -Be 0
            $modelIntegration[0].evidence_coverage.supporting_code_target_count | Should -Be 1
            $modelIntegration[0].limitations | Should -Contain "supporting_code_not_direct_product_journey"
            @($scan.detected.requirement_signals | ForEach-Object { @($_.evidence | Where-Object { $_.path -match '\.artifacts\\' }) }).Count | Should -Be 0
            @(Get-AuditSourceFileIndex $repo | Where-Object { $_.FullName -match '[\\/]skills\.lib[\\/]' }).Count | Should -Be 0
            @($scan.detected.requirement_signals | ForEach-Object { @($_.evidence | Where-Object { $_.path -match '^skills\.lib[\\/]' }) }).Count | Should -Be 0
        }

        It "Anchors artifact evidence locally, excludes scanner metadata, and does not promote test-only coverage" {
            $separatedRepo = Join-Path $TestDrive "target-repo-separated-artifact-signals"
            New-Item -ItemType Directory -Path (Join-Path $separatedRepo "src") -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $separatedRepo "tests") -Force | Out-Null
            Set-ContentUtf8 (Join-Path $separatedRepo "src\separated.py") @"
PDF_FORMAT = "pdf"
status = "ready"
def render_report():
    return status
"@
            Set-ContentUtf8 (Join-Path $separatedRepo "src\scanner-rules.ps1") '$rule = [pscustomobject]@{ artifact = "pdf"; domain = "workflow"; subject = "document_processing"; pattern = "pdf"; actions = @("render") }'
            Set-ContentUtf8 (Join-Path $separatedRepo "src\scanner-implementation.ps1") @'
function Add-AuditArtifactFactsFromText { }
function Add-AuditRequirementFactsFromText { }
if ($text -match "ocr") { }
'@
            Set-ContentUtf8 (Join-Path $separatedRepo "tests\scanner-fixture.ps1") @'
New-AuditRepoScan "fixture" $repo "fixture"
Set-ContentUtf8 $path "render_pdf(sample.pdf)"
$scan.detected.artifact_capabilities | Out-Null
'@

            $separatedScan = New-AuditRepoScan "separated" $separatedRepo "..\target-repo-separated-artifact-signals"
            (@($separatedScan.detected.artifact_capabilities | Where-Object { $_.artifact -eq "pdf" })).Count | Should -Be 0
            $separatedEvidencePaths = @($separatedScan.detected.requirement_signals | ForEach-Object { @($_.evidence | ForEach-Object { [string]$_.path }) })
            $separatedEvidencePaths | Should -Not -Contain "src\scanner-rules.ps1"
            $separatedEvidencePaths | Should -Not -Contain "src\scanner-implementation.ps1"
            $separatedEvidencePaths | Should -Not -Contain "tests\scanner-fixture.ps1"

            $implementedRepo = Join-Path $TestDrive "target-repo-local-artifact-evidence"
            New-Item -ItemType Directory -Path (Join-Path $implementedRepo "src") -Force | Out-Null
            Set-ContentUtf8 (Join-Path $implementedRepo "src\pdf_pipeline.py") 'def render_pdf(path): return save_pdf(path)'

            $implementedScan = New-AuditRepoScan "implemented" $implementedRepo "..\target-repo-local-artifact-evidence"
            $implementedPdf = @($implementedScan.detected.artifact_capabilities | Where-Object { $_.artifact -eq "pdf" })
            $implementedPdf.Count | Should -Be 1
            $implementedPdf[0].confidence | Should -Be "high"
            $implementedPdf[0].evidence_status | Should -Be "implemented"
            # evidence 为空时管道不向 Should 传任何输入，断言会静默通过：
            # 先钉住非空再逐项断言。
            @($implementedPdf[0].evidence).Count | Should -BeGreaterThan 0
            ($implementedPdf[0].evidence | ForEach-Object { [string]$_.signal }) | Should -Match "@L1$"

            $testOnlyRepo = Join-Path $TestDrive "target-repo-test-only-artifact-evidence"
            New-Item -ItemType Directory -Path (Join-Path $testOnlyRepo "tests") -Force | Out-Null
            Set-ContentUtf8 (Join-Path $testOnlyRepo "tests\pdf_pipeline_test.py") 'def test_render_pdf(): return render_pdf("sample.pdf")'

            $testOnlyScan = New-AuditRepoScan "test-only" $testOnlyRepo "..\target-repo-test-only-artifact-evidence"
            $testOnlyPdf = @($testOnlyScan.detected.artifact_capabilities | Where-Object { $_.artifact -eq "pdf" })
            $testOnlyPdf.Count | Should -Be 1
            $testOnlyPdf[0].confidence | Should -Be "medium"
            $testOnlyPdf[0].evidence_status | Should -Be "test_covered"
            @($testOnlyPdf[0].evidence).Count | Should -BeGreaterThan 0
            ($testOnlyPdf[0].evidence | ForEach-Object { [string]$_.kind } | Select-Object -Unique) | Should -Be @("test")
        }

        It "Samples oversized source scans across source areas instead of a lexical prefix" {
            $repo = Join-Path $TestDrive "target-repo-balanced-source-scan"
            New-Item -ItemType Directory -Path (Join-Path $repo "apps\alpha") -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $repo "apps\omega") -Force | Out-Null
            $files = New-Object System.Collections.Generic.List[object]
            foreach ($i in 1..4) {
                $alpha = Join-Path $repo ("apps\alpha\{0:D2}.cs" -f $i)
                $omega = Join-Path $repo ("apps\omega\{0:D2}.cs" -f $i)
                Set-ContentUtf8 $alpha "class Alpha$i {}"
                Set-ContentUtf8 $omega "class Omega$i {}"
                $files.Add((Get-Item -LiteralPath $alpha)) | Out-Null
                $files.Add((Get-Item -LiteralPath $omega)) | Out-Null
            }

            $sample = @(Select-AuditBalancedSourceFiles $repo @($files.ToArray()) 4)

            $sample.Count | Should -Be 4
            @($sample | Where-Object { $_.FullName -match 'apps\\alpha\\' }).Count | Should -Be 2
            @($sample | Where-Object { $_.FullName -match 'apps\\omega\\' }).Count | Should -Be 2
        }

        It "Extracts java/ruby/php/container/monorepo signals from repo scan inputs" {
            $repo = Join-Path $TestDrive "target-repo-polyglot"
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Set-ContentUtf8 (Join-Path $repo "pom.xml") "<project><artifactId>demo</artifactId><dependencies><dependency><groupId>org.springframework.boot</groupId><artifactId>spring-boot-starter-web</artifactId></dependency></dependencies></project>"
            Set-ContentUtf8 (Join-Path $repo "Gemfile") "source 'https://rubygems.org'`ngem 'rails'"
            Set-ContentUtf8 (Join-Path $repo "composer.json") '{"require":{"laravel/framework":"^11.0"}}'
            Set-ContentUtf8 (Join-Path $repo "Dockerfile") "FROM alpine:3.20"
            Set-ContentUtf8 (Join-Path $repo "pnpm-workspace.yaml") "packages:`n  - apps/*"
            Set-ContentUtf8 (Join-Path $repo "Makefile") "build:`n`t@echo build`n`ntest:`n`t@echo test"

            $scan = New-AuditRepoScan "demo" $repo "..\target-repo-polyglot"

            (@($scan.detected.languages) -contains "java") | Should -Be $true
            (@($scan.detected.languages) -contains "ruby") | Should -Be $true
            (@($scan.detected.languages) -contains "php") | Should -Be $true
            (@($scan.detected.package_managers) -contains "maven") | Should -Be $true
            (@($scan.detected.package_managers) -contains "bundler") | Should -Be $true
            (@($scan.detected.package_managers) -contains "composer") | Should -Be $true
            (@($scan.detected.frameworks) -contains "spring-boot") | Should -Be $true
            (@($scan.detected.frameworks) -contains "rails") | Should -Be $true
            (@($scan.detected.frameworks) -contains "laravel") | Should -Be $true
            (@($scan.detected.frameworks) -contains "docker") | Should -Be $true
            (@($scan.detected.frameworks) -contains "monorepo") | Should -Be $true
            (@($scan.detected.build_commands) -contains "mvn -B -DskipTests package") | Should -Be $true
            (@($scan.detected.test_commands) -contains "bundle exec rspec") | Should -Be $true
            (@($scan.detected.test_commands) -contains "composer test") | Should -Be $true
            (@($scan.detected.build_commands) -contains "make build") | Should -Be $true
            (@($scan.detected.test_commands) -contains "make test") | Should -Be $true
        }
    }

    Context "Installed skill facts" {
        It "Expands YAML block scalar descriptions without regressing inline metadata" {
            $literalPath = Join-Path $TestDrive "literal-skill.md"
            $foldedPath = Join-Path $TestDrive "folded-skill.md"
            $inlinePath = Join-Path $TestDrive "inline-skill.md"
            Set-ContentUtf8 $literalPath "---`nname: literal-skill`ndescription: |`n  Trigger when a literal block is needed.`n`n  Preserve the paragraph boundary.`n---`nBody."
            Set-ContentUtf8 $foldedPath "---`nname: folded-skill`ndescription: >-`n  Use when a folded`n  description spans lines.`n---`nBody."
            Set-ContentUtf8 $inlinePath "---`nname: inline-skill`ndescription: Inline description.`n---`nBody."

            $literal = Read-SkillMetadata $literalPath -Observation
            $folded = Read-SkillMetadata $foldedPath -Observation
            $inline = Read-SkillMetadata $inlinePath -Observation

            $literal.description | Should -Be "Trigger when a literal block is needed.`n`nPreserve the paragraph boundary."
            $folded.description | Should -Be "Use when a folded description spans lines."
            $inline.description | Should -Be "Inline description."
        }

        It "Extracts declared name and description from installed manual skills" {
            $oldImportDir = $script:ImportDir
            $oldOverridesDir = $script:OverridesDir
            try {
                $script:ImportDir = Join-Path $TestDrive "imports"
                $script:OverridesDir = Join-Path $TestDrive "empty-overrides"
                $ImportDir = $script:ImportDir
                $OverridesDir = $script:OverridesDir
                New-Item -ItemType Directory -Path (Join-Path $script:ImportDir "demo-skill") -Force | Out-Null
                New-Item -ItemType Directory -Path $script:OverridesDir -Force | Out-Null
                Set-Content -Path (Join-Path $script:ImportDir "demo-skill\SKILL.md") -Value "---`nname: demo-skill`ndescription: Demo description.`n---`nBody trigger text."
                $cfg = [pscustomobject]@{
                    vendors = @()
                    imports = @([pscustomobject]@{ name = "demo-skill"; repo = "https://example.com/demo.git"; ref = "main"; skill = "."; mode = "manual" })
                    mappings = @([pscustomobject]@{ vendor = "manual"; from = "demo-skill"; to = "demo-skill" })
                }

                $facts = Get-InstalledSkillFacts $cfg

                @($facts).Count | Should -Be 1
                $facts[0].declared_name | Should -Be "demo-skill"
                $facts[0].description | Should -Be "Demo description."
                $facts[0].source_kind | Should -Be "manual"
                $facts[0].content_hash | Should -Be (Get-FileContentHash (Join-Path $script:ImportDir "demo-skill\SKILL.md"))
            }
            finally {
                $script:ImportDir = $oldImportDir
                $script:OverridesDir = $oldOverridesDir
            }
        }

        It "Includes unmapped overrides because they are built into agent output" {
            $oldOverridesDir = $script:OverridesDir
            try {
                $script:OverridesDir = Join-Path $TestDrive "overrides"
                $OverridesDir = $script:OverridesDir
                New-Item -ItemType Directory -Path (Join-Path $script:OverridesDir "custom-windows-wpf-teacher-app") -Force | Out-Null
                Set-Content -Path (Join-Path $script:OverridesDir "custom-windows-wpf-teacher-app\SKILL.md") -Value "---`nname: custom-windows-wpf-teacher-app`ndescription: Windows desktop UI skill.`n---`nUse when testing desktop UI."
                $cfg = [pscustomobject]@{
                    vendors = @()
                    imports = @()
                    mappings = @()
                }

                $facts = Get-InstalledSkillFacts $cfg

                @($facts).Count | Should -Be 1
                $facts[0].vendor | Should -Be "overrides"
                $facts[0].from | Should -Be "custom-windows-wpf-teacher-app"
                $facts[0].declared_name | Should -Be "custom-windows-wpf-teacher-app"
                $facts[0].description | Should -Be "Windows desktop UI skill."
                $facts[0].content_hash | Should -Be (Get-FileContentHash (Join-Path $script:OverridesDir "custom-windows-wpf-teacher-app\SKILL.md"))
            }
            finally {
                $script:OverridesDir = $oldOverridesDir
            }
        }

        It "Resolves categorized override mappings by stable output name" {
            $oldOverridesDir = $script:OverridesDir
            try {
                $script:OverridesDir = Join-Path $TestDrive "categorized-override-mapping"
                $OverridesDir = $script:OverridesDir
                $overrideDir = Join-Path $script:OverridesDir "custom\custom-demo"
                New-Item -ItemType Directory -Path $overrideDir -Force | Out-Null
                Set-Content -Path (Join-Path $overrideDir "SKILL.md") -Value "---`nname: custom-demo`ndescription: Categorized override.`n---`nUse for categorized tests."
                $cfg = [pscustomobject]@{
                    vendors = @()
                    imports = @()
                    mappings = @([pscustomobject]@{ vendor = "overrides"; from = "custom-demo"; to = "custom-demo" })
                }

                $facts = Get-InstalledSkillFacts $cfg

                @($facts).Count | Should -Be 1
                $facts[0].declared_name | Should -Be "custom-demo"
                $facts[0].description | Should -Be "Categorized override."
                $facts[0].local_path | Should -Be $overrideDir
                $facts[0].content_hash | Should -Be (Get-FileContentHash (Join-Path $overrideDir "SKILL.md"))
            }
            finally {
                $script:OverridesDir = $oldOverridesDir
            }
        }

        It "Excludes resource-only override directories from installed skill facts" {
            $oldOverridesDir = $script:OverridesDir
            try {
                $script:OverridesDir = Join-Path $TestDrive "overrides-resource-only"
                $OverridesDir = $script:OverridesDir
                $resourceDir = Join-Path $script:OverridesDir "requesting-code-review"
                New-Item -ItemType Directory -Path $resourceDir -Force | Out-Null
                Set-Content -Path (Join-Path $resourceDir "code-reviewer.md") -Value "resource bridge"
                $cfg = [pscustomobject]@{
                    vendors = @()
                    imports = @()
                    mappings = @()
                }

                $facts = Get-InstalledSkillFacts $cfg

                @($facts).Count | Should -Be 0
            }
            finally {
                $script:OverridesDir = $oldOverridesDir
            }
        }

        It "Changes the installed fingerprint when projected skill semantics change" {
            $base = [pscustomobject]@{
                vendor          = "manual"
                from            = "legacy-cache"
                to              = "to-spec"
                repo            = "https://example.com/skills.git"
                ref             = "main"
                skill_path      = "skills/engineering/to-spec"
                declared_name   = "to-spec"
                description     = "Create a spec."
                trigger_summary = "Use when creating a spec."
                content_hash    = "aaa"
            }
            $renamed = $base.PSObject.Copy()
            $renamed.to = "to-tickets"
            $contentChanged = $base.PSObject.Copy()
            $contentChanged.content_hash = "bbb"

            $baseFingerprint = Get-AuditFingerprintFromSkillFacts @($base)

            (Get-AuditFingerprintFromSkillFacts @($renamed)) | Should -Not -Be $baseFingerprint
            (Get-AuditFingerprintFromSkillFacts @($contentChanged)) | Should -Not -Be $baseFingerprint
        }

        It "Separates configured supply from the current Codex profile selection" {
            $oldOverridesDir = $script:OverridesDir
            try {
                $script:OverridesDir = Join-Path $TestDrive 'profile-selected-inventory'
                $OverridesDir = $script:OverridesDir
                foreach ($name in @('alpha', 'beta')) {
                    $skillDir = Join-Path $script:OverridesDir $name
                    New-Item -ItemType Directory -Path $skillDir -Force | Out-Null
                    Set-Content -Path (Join-Path $skillDir 'SKILL.md') -Value ("---`nname: {0}`ndescription: {0} fixture.`n---`nUse when testing {0}." -f $name)
                }
                $managedRoot = Join-Path $TestDrive 'agent'
                foreach ($name in @('alpha', 'beta')) {
                    $skillDir = Join-Path $managedRoot $name
                    New-Item -ItemType Directory -Path $skillDir -Force | Out-Null
                    Set-Content -Path (Join-Path $skillDir 'SKILL.md') -Value ("---`nname: {0}`ndescription: {0} fixture.`n---`nUse when testing {0}." -f $name)
                }
                $cfg = [pscustomobject]@{
                    vendors = @()
                    imports = @()
                    mappings = @(
                        [pscustomobject]@{ vendor = 'overrides'; from = 'alpha'; to = 'alpha' },
                        [pscustomobject]@{ vendor = 'overrides'; from = 'beta'; to = 'beta' }
                    )
                    mcp_servers = @()
                    skill_projection = [pscustomobject]@{
                        managed_source_path = $managedRoot
                        user_skill_root = (Join-Path $TestDrive 'user-skills')
                        projection_profiles = [pscustomobject]@{
                            schema_version = 1
                            default_profile = 'core'
                            profiles = [pscustomobject]@{
                                core = [pscustomobject]@{ include = @('alpha'); exclude = @() }
                            }
                            hosts = [pscustomobject]@{
                                codex = [pscustomobject]@{ default_profile = 'core'; exclude = @() }
                            }
                        }
                    }
                }

                $configuredSupply = @(Get-InstalledSkillFacts $cfg)
                $upstreamDuplicate = $configuredSupply[0].PSObject.Copy()
                $upstreamDuplicate.vendor = 'manual'
                $upstreamDuplicate.from = 'upstream-alpha'
                $upstreamDuplicate.content_hash = 'unmatched-upstream-content'
                $coreState = Get-AuditCurrentProfileSkillState $cfg @($configuredSupply + $upstreamDuplicate)

                $configuredSupply.Count | Should -Be 2
                $coreState.selected_skill_count | Should -Be 1
                @($coreState.selected_skills | ForEach-Object to) | Should -Be @('alpha')
                $coreState.selected_skills[0].vendor | Should -Be 'overrides'
                $coreState.selection.profile | Should -Be 'core'

                $alternateCfg = $cfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
                $alternateCfg.skill_projection.projection_profiles.profiles.core.include = @('beta')
                $alternateSupply = @(Get-InstalledSkillFacts $alternateCfg)
                $alternate = Get-AuditCurrentProfileSkillState $alternateCfg $alternateSupply
                $snapshotState = [pscustomobject]@{
                    fingerprint = [string]$coreState.fingerprint
                    configured_supply_fingerprint = (Get-AuditFingerprintFromSkillFacts $configuredSupply)
                    mcp_fingerprint = ''
                    external_skill_fingerprint = ''
                    host_projection = $null
                }
                $alternateLiveState = [pscustomobject]@{
                    fingerprint = [string]$alternate.fingerprint
                    configured_supply_fingerprint = (Get-AuditFingerprintFromSkillFacts $alternateSupply)
                    mcp_fingerprint = ''
                    external_skill_fingerprint = ''
                    host_projection = $null
                }
                $staleness = Get-AuditInstalledSnapshotStaleness $snapshotState $alternateLiveState

                @($alternate.selected_skills | ForEach-Object to) | Should -Be @('beta')
                $staleness.skill_stale | Should -BeTrue
                $staleness.profile_selection_stale | Should -BeTrue
            }
            finally {
                $script:OverridesDir = $oldOverridesDir
            }
        }

        It "Keeps the profile-selection failure reason instead of a bare unavailable" {
            # 静默吞异常会让「已安装能力面取证失败」与「当前没有选中项」在画像上
            # 无法区分，两者都会退化成 status=unavailable 且无原因。
            $brokenCfg = [pscustomobject]@{
                skill_projection = [pscustomobject]@{
                    managed_source_path = Join-Path $TestDrive "managed-root-that-does-not-exist"
                    projection_profiles = [pscustomobject]@{
                        schema_version  = 1
                        default_profile = 'core'
                        profiles        = [pscustomobject]@{ core = [pscustomobject]@{ include = @('alpha'); exclude = @() } }
                        hosts           = [pscustomobject]@{ codex = [pscustomobject]@{ default_profile = 'core'; exclude = @() } }
                    }
                }
            }

            $state = Get-AuditCurrentProfileSkillState $brokenCfg @()
            $state.status | Should -Be 'unavailable'
            [string]$state.status_reason | Should -Not -BeNullOrEmpty
            [string]$state.status_reason | Should -Match 'managed-root-that-does-not-exist'
        }

        It "Surfaces an invalid projection profile as a reasoned unavailable" {
            $invalidCfg = [pscustomobject]@{
                skill_projection = [pscustomobject]@{
                    managed_source_path = Join-Path $TestDrive "any-root"
                    projection_profiles = [pscustomobject]@{
                        schema_version  = 99
                        default_profile = 'core'
                        profiles        = [pscustomobject]@{ core = [pscustomobject]@{ include = @('alpha'); exclude = @() } }
                        hosts           = [pscustomobject]@{ codex = [pscustomobject]@{ default_profile = 'core'; exclude = @() } }
                    }
                }
            }

            $state = Get-AuditCurrentProfileSkillState $invalidCfg @()
            $state.status | Should -Be 'unavailable'
            [string]$state.status_reason | Should -Match 'schema_version'
        }

        It "Captures MCP activation fields in the installed audit snapshot" {
            $cfg = [pscustomobject]@{
                mcp_servers = @([pscustomobject]@{
                        name          = "context7"
                        transport     = "stdio"
                        command       = "npx"
                        args          = @("-y", "@upstash/context7-mcp")
                        enabled       = $false
                        enabled_tools = @("query-docs", "resolve-library-id")
                    })
            }

            $facts = @(Get-AuditMcpServerFacts $cfg)

            $facts.Count | Should -Be 1
            $facts[0].enabled | Should -Be $false
            @($facts[0].enabled_tools) | Should -Be @("query-docs", "resolve-library-id")
        }

        It "Detects MCP env value-only changes through sanitized facts fingerprints" {
            $serverA = [pscustomobject]@{
                name      = "api"
                transport = "stdio"
                command   = "npx"
                args      = @("-y", "api-mcp")
                env       = [pscustomobject]@{ API_TOKEN = "alpha-secret" }
            }
            $serverB = [pscustomobject]@{
                name      = "api"
                transport = "stdio"
                command   = "npx"
                args      = @("-y", "api-mcp")
                env       = [pscustomobject]@{ API_TOKEN = "beta-secret" }
            }

            $factsA = @(Get-AuditMcpServerFacts ([pscustomobject]@{ mcp_servers = @($serverA) }))
            $factsB = @(Get-AuditMcpServerFacts ([pscustomobject]@{ mcp_servers = @($serverB) }))

            $factsA[0].PSObject.Properties.Match("env_signature").Count | Should -Be 1
            [string]($factsA[0].env_signature) | Should -Not -Be [string]($factsB[0].env_signature)
            ([string]($factsA[0].env_signature)).Length | Should -Be 16
            (Get-AuditFingerprintFromMcpServers $factsA) | Should -Not -Be (Get-AuditFingerprintFromMcpServers $factsB)
            # Sanitized facts must not leak the secret value itself.
            ($factsA | ConvertTo-Json -Depth 10) | Should -Not -Match "alpha-secret"
        }

        It "Detects MCP header value-only changes for http facts" {
            $serverA = [pscustomobject]@{
                name      = "docs"
                transport = "http"
                url       = "https://example.com/mcp"
                headers   = [pscustomobject]@{ Authorization = "Bearer one" }
            }
            $serverB = [pscustomobject]@{
                name      = "docs"
                transport = "http"
                url       = "https://example.com/mcp"
                headers   = [pscustomobject]@{ Authorization = "Bearer two" }
            }

            $factsA = @(Get-AuditMcpServerFacts ([pscustomobject]@{ mcp_servers = @($serverA) }))
            $factsB = @(Get-AuditMcpServerFacts ([pscustomobject]@{ mcp_servers = @($serverB) }))

            $factsA[0].PSObject.Properties.Match("header_signature").Count | Should -Be 1
            [string]($factsA[0].header_signature) | Should -Not -Be [string]($factsB[0].header_signature)
            (Get-AuditFingerprintFromMcpServers $factsA) | Should -Not -Be (Get-AuditFingerprintFromMcpServers $factsB)
        }

        It "Detects MCP enabled flips through fingerprints" {
            $serverOn = [pscustomobject]@{
                name      = "docs"
                transport = "http"
                url       = "https://example.com/mcp"
                enabled   = $true
            }
            $serverOff = [pscustomobject]@{
                name      = "docs"
                transport = "http"
                url       = "https://example.com/mcp"
                enabled   = $false
            }

            $factsOn = @(Get-AuditMcpServerFacts ([pscustomobject]@{ mcp_servers = @($serverOn) }))
            $factsOff = @(Get-AuditMcpServerFacts ([pscustomobject]@{ mcp_servers = @($serverOff) }))

            $factsOn[0].enabled | Should -Be $true
            $factsOff[0].enabled | Should -Be $false
            (Get-AuditFingerprintFromMcpServers $factsOn) | Should -Not -Be (Get-AuditFingerprintFromMcpServers $factsOff)
        }

        It "Distinguishes an absent MCP tool allowlist from an explicit empty allowlist" {
            $withoutAllowlist = @(Get-AuditMcpServerFacts ([pscustomobject]@{
                        mcp_servers = @([pscustomobject]@{
                                name      = "context7"
                                transport = "stdio"
                                command   = "npx"
                                args      = @("-y", "@upstash/context7-mcp")
                            })
                    }))
            $withEmptyAllowlist = @(Get-AuditMcpServerFacts ([pscustomobject]@{
                        mcp_servers = @([pscustomobject]@{
                                name          = "context7"
                                transport     = "stdio"
                                command       = "npx"
                                args          = @("-y", "@upstash/context7-mcp")
                                enabled_tools = @()
                            })
                    }))

            $withoutAllowlist[0].PSObject.Properties.Match("enabled_tools").Count | Should -Be 0
            $withEmptyAllowlist[0].PSObject.Properties.Match("enabled_tools").Count | Should -Be 1
            @($withEmptyAllowlist[0].enabled_tools).Count | Should -Be 0
        }

        It "Captures system and enabled plugin skills as read-only external facts" {
            $userRoot = Join-Path $TestDrive "external-user-skills"
            $systemDir = Join-Path $userRoot ".system\system-demo"
            $pluginRoot = Join-Path $TestDrive "external-plugin"
            $pluginDir = Join-Path $pluginRoot "skills\plugin-demo"
            New-Item -ItemType Directory -Path $systemDir, $pluginDir -Force | Out-Null
            Set-ContentUtf8 (Join-Path $systemDir "SKILL.md") "---`nname: system-demo`ndescription: System demo.`n---`n"
            Set-ContentUtf8 (Join-Path $pluginDir "SKILL.md") "---`nname: plugin-demo`ndescription: Plugin demo.`n---`n"
            Mock Invoke-CodexCliJson { [pscustomobject]@{ installed = @([pscustomobject]@{ pluginId='demo@market'; name='demo'; marketplaceName='market'; version='1.0.0'; installed=$true; enabled=$true; source=[pscustomobject]@{ path=$pluginRoot } }) } }
            $cfg = [pscustomobject]@{
                vendors = @()
                imports = @()
                mappings = @()
                mcp_servers = @()
                skill_projection = [pscustomobject]@{
                    user_skill_root = $userRoot
                    external_skill_inventory = [pscustomobject]@{ enabled = $true }
                }
            }

            $facts = @(Get-AuditExternalSkillFacts $cfg)

            $facts.Count | Should -Be 2
            @($facts | ForEach-Object source_kind | Sort-Object) -join "," | Should -Be "plugin,system"
            ($facts | Where-Object source_kind -eq "plugin").qualified_name | Should -Be "demo@market::plugin-demo"
        }

        It "Fails closed when the snapshot lacks a component fingerprint" {
            $live = [pscustomobject]@{ fingerprint = "skills"; mcp_fingerprint = "mcp"; external_skill_fingerprint = "external-current"; configured_supply_fingerprint = "supply" }
            $current = [pscustomobject]@{ fingerprint = "skills"; mcp_fingerprint = "mcp"; external_skill_fingerprint = "external-current"; configured_supply_fingerprint = "supply"; profile_selection_status = "available" }
            $stale = [pscustomobject]@{ fingerprint = "skills"; mcp_fingerprint = "mcp"; external_skill_fingerprint = "external-old"; configured_supply_fingerprint = "supply"; profile_selection_status = "available" }
            $legacy = [pscustomobject]@{ fingerprint = "skills"; mcp_fingerprint = "mcp" }
            $unavailableProfile = [pscustomobject]@{ fingerprint = "skills"; mcp_fingerprint = "mcp"; external_skill_fingerprint = "external-current"; configured_supply_fingerprint = "supply"; profile_selection_status = "unavailable" }

            (Get-AuditInstalledSnapshotStaleness $current $live).is_stale | Should -Be $false
            (Get-AuditInstalledSnapshotStaleness $stale $live).external_skill_stale | Should -Be $true
            (Get-AuditInstalledSnapshotStaleness $legacy $live).external_skill_stale | Should -Be $true
            (Get-AuditInstalledSnapshotStaleness $legacy $live).is_stale | Should -Be $true
            # profile selection 取证异常（unavailable）或旧快照缺失状态时指纹不可信，必须 fail closed。
            (Get-AuditInstalledSnapshotStaleness $unavailableProfile $live).profile_selection_stale | Should -Be $true
            (Get-AuditInstalledSnapshotStaleness $unavailableProfile $live).is_stale | Should -Be $true
            (Get-AuditInstalledSnapshotStaleness $legacy $live).profile_selection_stale | Should -Be $true
        }

        It "Treats pre-existing host projection health as state, not snapshot drift" {
            $hostAtSnapshot = [pscustomobject]@{ status = "available"; managed_count = 9; stale_count = 1; broken_count = 0; fingerprint = "host-current" }
            $live = [pscustomobject]@{
                fingerprint = "skills"
                mcp_fingerprint = "mcp"
                external_skill_fingerprint = "external"
                configured_supply_fingerprint = "supply"; profile_selection_status = "available"
                host_projection = $hostAtSnapshot
            }
            $current = [pscustomobject]@{
                fingerprint = "skills"
                mcp_fingerprint = "mcp"
                external_skill_fingerprint = "external"
                configured_supply_fingerprint = "supply"; profile_selection_status = "available"
                host_projection = $hostAtSnapshot
            }
            $hostChanged = [pscustomobject]@{
                fingerprint = "skills"
                mcp_fingerprint = "mcp"
                external_skill_fingerprint = "external"
                configured_supply_fingerprint = "supply"; profile_selection_status = "available"
                host_projection = [pscustomobject]@{ status = "available"; managed_count = 9; stale_count = 1; broken_count = 0; fingerprint = "host-changed" }
            }

            (Get-AuditInstalledSnapshotStaleness $current $live).host_projection_stale | Should -Be $false
            (Get-AuditInstalledSnapshotStaleness $current $live).is_stale | Should -Be $false
            (Get-AuditInstalledSnapshotStaleness $current $hostChanged).host_projection_stale | Should -Be $true
        }

        It "Rejects a missing snapshot instead of substituting live state" {
            $path = Join-Path $TestDrive "missing-snapshot.json"

            { Get-AuditInstalledSnapshotState $path | Out-Null } | Should -Throw "*缺少 snapshot.json*"
        }
    }

    Context "Recommendations" {
        It "Documents audit entry in help source" {
            $raw = Get-Content -LiteralPath (Join-Path $script:Root "src/Commands/Utils.ps1") -Raw
            $menuBody = Get-FunctionBody $raw "菜单"
            $menuBody | Should -Match "7\) 目标仓审查"
            $helpBody = Get-FunctionBody $raw "帮助"
            $helpBody | Should -Match '审查目标 扫描 \[--query <user-goal>\].*\[--skip-dirty\].*\[--no-reuse\]'
        }

        It "Returns a built-in prompt with the guarded recommendation workflow" {
            $prompt = Get-AuditOuterAiPromptContent
            $prompt | Should -Not -BeNullOrEmpty
            $prompt | Should -Match 'reports[\\/]skill-audit[\\/]<run-id>[\\/]recommendations\.json'
            $prompt | Should -Match "snapshot.json"
            $prompt | Should -Match "recommendations.json"
            $prompt | Should -Match ([regex]::Escape("--dry-run-ack"))
            $prompt | Should -Match ([regex]::Escape("--apply --yes"))
        }

        It "Builds a loadable zero-change recommendations baseline" {
            $template = New-AuditRecommendationsTemplate "r1" "demo"
            $path = Join-Path $TestDrive "recommendations-zero-change.json"
            Write-AuditJsonFile $path $template
            $rec = Load-AuditRecommendations $path

            $rec.schema_version | Should -Be 3
            $rec.recommendation_mode | Should -Be "target-repo"
            $rec.decision_basis.target_scan_used | Should -Be $true
            $rec.decision_basis.summary | Should -Match "Initial semantic review baseline"
            $rec.decision_basis.summary | Should -Not -Match "no host invocation ledger exists"
            @($rec.source_observations).Count | Should -Be 0
            @($rec.new_skills).Count | Should -Be 0
            @($rec.removal_candidates).Count | Should -Be 0
            @($rec.mcp_new_servers).Count | Should -Be 0
            @($rec.mcp_removal_candidates).Count | Should -Be 0
            @($rec.empty_recommendation_reasons) | Should -Be @("semantic_review_required_before_lifecycle_decision")
            (Test-AuditPlaceholderToken ($template | ConvertTo-Json -Depth 20)) | Should -BeFalse
        }


        It "Builds source strategy with default discovery sources" {
            $strategy = New-AuditSourceStrategy "target-repo" ""

            $strategy.mode | Should -Be "target-repo"
            $strategy.query | Should -Be ""
            @($strategy.sources | Where-Object { $_.id -eq "official-docs" }).Count | Should -Be 1
            @($strategy.sources | Where-Object { $_.id -eq "mcp-provider-docs" }).Count | Should -Be 1
            @($strategy.sources | Where-Object { $_.id -eq "skills-sh" }).Count | Should -Be 1
            @($strategy.sources | Where-Object { $_.id -eq "security-and-permission-notes" }).Count | Should -Be 1
            @($strategy.sources | Where-Object { $_.id -eq "find-skills" }).Count | Should -Be 1
            $strategy.evidence_policy.min_unique_sources_for_changes | Should -Be 1
            $strategy.evidence_policy.require_http_source_for_changes | Should -Be $false
            $strategy.evidence_policy.require_source_observations_for_changes | Should -Be $true
            $strategy.decision_quality_policy.require_keyword_trace_for_changes | Should -Be $true
            $strategy.decision_quality_policy.require_keyword_trace_membership | Should -Be $true
            $strategy.decision_quality_policy.min_target_profile_keywords_per_change | Should -Be 0
            $strategy.decision_quality_policy.min_target_repo_keywords_per_change | Should -Be 0
            $strategy.decision_quality_policy.min_installed_state_keywords_per_change | Should -Be 0
        }

        It "Applies source-strategy override from overrides directory" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-source-strategy-override"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                New-Item -ItemType Directory -Path (Join-Path $script:Root "overrides") -Force | Out-Null
                Set-ContentUtf8 (Join-Path $script:Root "overrides\audit-source-strategy.json") @'
{
  "all": {
    "evidence_policy": {
      "min_unique_sources_for_changes": 3
    }
  },
  "target-repo": {
    "decision_quality_policy": {
      "min_target_repo_keywords_per_change": 0
    }
  }
}
'@
                $strategy = New-AuditSourceStrategy "target-repo" ""
                $strategy.evidence_policy.min_unique_sources_for_changes | Should -Be 3
                $strategy.decision_quality_policy.min_target_repo_keywords_per_change | Should -Be 0
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Adds default empty recommendation reason code when all categories are empty" {
            $path = Join-Path $TestDrive "recommendations-empty-reasons.json"
            Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r-empty","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[],"mcp_removal_candidates":[]}'

            $rec = Load-AuditRecommendations $path

            @($rec.empty_recommendation_reasons).Count | Should -Be 1
            $rec.empty_recommendation_reasons[0] | Should -Be "insufficient_reliable_evidence"
        }

        It "Validates and normalizes structured overlap routing" {
            $path = Join-Path $TestDrive "recommendations-overlap-routing.json"
            Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r-overlap","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[{"name":"ppt stack","reason_target_profile":"courseware","sources":["https://example.com/ppt"],"note":"router plus executor","source_preference":{"plugin_installed":true,"standalone_duplicate":true,"native_source_preferred":true,"action":"report_only_do_not_import_duplicate"},"routing":{"router":"teacher-ppt","selection_policy":"router first","members":[{"name":"teacher-ppt","role":"ROUTER"},{"name":"presentations","role":"executor"}]}}],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[],"mcp_removal_candidates":[]}'

            $rec = Load-AuditRecommendations $path

            $rec.overlap_findings[0].routing.members[0].role | Should -Be "router"
            @($rec.overlap_findings[0].sources).Count | Should -Be 1
            $rec.overlap_findings[0].source_preference.native_source_preferred | Should -BeTrue
        }

        It "Rejects structured overlap routing when the declared router is not a router member" {
            $path = Join-Path $TestDrive "recommendations-overlap-invalid-router.json"
            Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r-overlap-invalid-router","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[{"name":"ppt stack","reason_target_profile":"courseware","sources":["https://example.com/ppt"],"note":"router plus executor","routing":{"router":"presentations","selection_policy":"router first","members":[{"name":"teacher-ppt","role":"router"},{"name":"presentations","role":"executor"}]}}],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[],"mcp_removal_candidates":[]}'

            { Load-AuditRecommendations $path } | Should -Throw
        }

        It "Rejects overlap findings without a report note" {
            $path = Join-Path $TestDrive "recommendations-overlap-no-note.json"
            Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r-overlap-invalid","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[{"name":"ppt stack","reason_target_profile":"courseware","sources":["https://example.com/ppt"]}],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[],"mcp_removal_candidates":[]}'

            { Load-AuditRecommendations $path } | Should -Throw
        }

        It "Rejects missing recommendations file" {
            $thrown = $false
            try {
                Load-AuditRecommendations (Join-Path $TestDrive "missing.json") | Out-Null
            }
            catch {
                $thrown = $true
            }
            $thrown | Should -Be $true
        }

        It "Rejects duplicate repo skill mode entries" {
            $path = Join-Path $TestDrive "recommendations.json"
            Set-Content -Path $path -Value '{"schema_version":3,"run_id":"r1","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[{"name":"a","reason_target_profile":"u1","install":{"repo":"owner/repo","skill":"skills/a","mode":"manual"},"confidence":"high","sources":["local"]},{"name":"a2","reason_target_profile":"u2","install":{"repo":"owner/repo","skill":"skills/a","mode":"manual"},"confidence":"high","sources":["local"]}],"overlap_findings":[],"removal_candidates":[],"do_not_install":[]}'

            $thrown = $false
            try {
                Load-AuditRecommendations $path | Out-Null
            }
            catch {
                $thrown = $true
            }
            $thrown | Should -Be $true
        }

        It "Rejects recommendation without explicit skill path" {
            $path = Join-Path $TestDrive "recommendations-missing-skill.json"
            Set-Content -Path $path -Value '{"schema_version":3,"run_id":"r1","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[{"name":"a","reason_target_profile":"u","install":{"repo":"owner/repo","mode":"manual"},"confidence":"high","sources":["local"]}],"overlap_findings":[],"removal_candidates":[],"do_not_install":[]}'

            $thrown = $false
            try {
                Load-AuditRecommendations $path | Out-Null
            }
            catch {
                $thrown = $true
            }
            $thrown | Should -Be $true
        }

        It "Rejects recommendations without decision_basis for user profile and target scan" {
            $path = Join-Path $TestDrive "recommendations-no-basis.json"
            Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r1","target":"demo","new_skills":[],"overlap_findings":[],"removal_candidates":[],"do_not_install":[]}'

            $thrown = $false
            try {
                Load-AuditRecommendations $path | Out-Null
            }
            catch {
                $thrown = $true
            }
            $thrown | Should -Be $true
        }

        It "Rejects non-boolean decision_basis flags" {
            $path = Join-Path $TestDrive "recommendations-invalid-basis-types.json"
            Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r1","target":"demo","decision_basis":{"target_profile_used":"true","target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[],"removal_candidates":[],"do_not_install":[]}'

            $thrown = $false
            try {
                Load-AuditRecommendations $path | Out-Null
            }
            catch {
                $thrown = $true
                $_.Exception.Message | Should -Match "decision_basis.target_profile_used"
            }
            $thrown | Should -Be $true
        }



        It "Normalizes recommendation sources by trimming and de-duplicating" {
            $path = Join-Path $TestDrive "recommendations-source-normalize.json"
            Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r1","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[{"name":"a","reason_target_profile":"u","install":{"repo":"owner/repo","skill":"skills/a","mode":"manual"},"confidence":"high","sources":["  https://example.com/a  ","https://example.com/a",""]}],"overlap_findings":[],"removal_candidates":[],"do_not_install":[]}'

            $rec = Load-AuditRecommendations $path
            @($rec.new_skills[0].sources).Count | Should -Be 1
            $rec.new_skills[0].sources[0] | Should -Be "https://example.com/a"
        }

        It "Rejects recommendations when sources are blank-only" {
            $path = Join-Path $TestDrive "recommendations-source-empty.json"
            Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r1","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[{"name":"a","reason_target_profile":"u","install":{"repo":"owner/repo","skill":"skills/a","mode":"manual"},"confidence":"high","sources":["   ",""]}],"overlap_findings":[],"removal_candidates":[],"do_not_install":[]}'

            $thrown = $false
            try {
                Load-AuditRecommendations $path | Out-Null
            }
            catch {
                $thrown = $true
                $_.Exception.Message | Should -Match "source"
            }
            $thrown | Should -Be $true
        }

        It "Rejects a removal candidate that only infers non-use from the target profile" {
            $path = Join-Path $TestDrive "recommendations-removal.json"
            Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r1","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[],"removal_candidates":[{"name":"old-skill","reason_target_profile":"user no longer needs it","sources":["https://example.com"],"installed":{"vendor":"manual","from":"old-skill"}}],"do_not_install":[]}'

            { Load-AuditRecommendations $path } | Should -Throw '*缺少 semantic_review*'
        }

        It "Calculates per-change source-observation and HTTP coverage" {
            $rec = [pscustomobject]@{
                new_skills = @([pscustomobject]@{ name = "skill-a"; sources = @("https://example.com/skill-a") })
                removal_candidates = @()
                mcp_new_servers = @()
                mcp_removal_candidates = @()
                source_observations = @([pscustomobject]@{ source = "https://example.com/skill-a"; summary = "Documents the supported skill trigger." })
            }

            $coverage = Get-AuditRecommendationSourceCoverage $rec

            $coverage.unique_source_count | Should -Be 1
            $coverage.http_source_count | Should -Be 1
            $coverage.source_observation_count | Should -Be 1
            $coverage.items_with_source_observation | Should -Be 1
            @($coverage.change_items_missing_source_observation).Count | Should -Be 0

            $rec.source_observations = @()
            $policy = [pscustomobject]@{ enabled = $true; min_unique_sources_for_changes = 1; require_http_source_for_changes = $false; require_source_observations_for_changes = $true }
            $check = Test-AuditRecommendationSourceCoveragePolicy $rec $policy
            $check.pass | Should -Be $false
            @($check.issues) | Should -Match "source_observations"
        }

        It "Preserves keyword trace from recommendations in supported change plan categories" {
            $path = Join-Path $TestDrive "recommendations-keyword-trace.json"
            Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r1","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[{"name":"add-skill","reason_target_profile":"u","install":{"repo":"owner/repo","skill":"skills/a","mode":"manual"},"confidence":"high","sources":["local"],"keyword_trace":{"target_profile":["ai/content_generation"],"target_repo":["demo"],"installed_state":["add-skill"]}}],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[{"name":"new-mcp","reason_target_profile":"u","confidence":"medium","sources":["local"],"server":{"name":"new-mcp","transport":"stdio","command":"node","args":[]},"keyword_trace":{"target_profile":["ai/content_generation"],"target_repo":["demo"],"installed_state":["new-mcp"]}}],"mcp_removal_candidates":[]}'
            $cfg = [pscustomobject]@{ vendors=@(); targets=@(); mappings=@(); imports=@(); mcp_servers=@(); mcp_targets=@(); update_force=$false; sync_mode="sync" }

            $plan = New-AuditInstallPlan (Load-AuditRecommendations $path) $cfg

            $plan.items[0].keyword_trace.target_profile[0] | Should -Be "ai/content_generation"
            $plan.mcp_items[0].keyword_trace.target_repo[0] | Should -Be "demo"
        }

        It "Supports MCP add recommendations in plan output" {
            $path = Join-Path $TestDrive "recommendations-mcp.json"
            Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r1","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[{"name":"context7","reason_target_profile":"u","confidence":"high","sources":["https://example.com/context7"],"server":{"name":"context7","transport":"stdio","command":"npx","args":["-y","@upstash/context7-mcp"]}}],"mcp_removal_candidates":[]}'

            $cfg = [pscustomobject]@{
                vendors = @()
                targets = @()
                mappings = @()
                imports = @()
                mcp_servers = @(
                    [pscustomobject]@{
                        name = "legacy-fetch"
                        transport = "stdio"
                        command = "node"
                        args = @("server.js")
                    }
                )
                mcp_targets = @()
                update_force = $false
                sync_mode = "sync"
            }

            $rec = Load-AuditRecommendations $path
            $plan = New-AuditInstallPlan $rec $cfg

            @($plan.mcp_items).Count | Should -Be 1
            $plan.mcp_items[0].status | Should -Be "planned"
            @($plan.mcp_removal_candidates).Count | Should -Be 0
        }

        It "Builds install plan without modifying config" {
            $path = Join-Path $TestDrive "recommendations-ok.json"
            Set-Content -Path $path -Value '{"schema_version":3,"run_id":"r1","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[{"name":"a","reason_target_profile":"user likes deterministic docs","install":{"repo":"owner/repo","skill":"skills/a","ref":"main","mode":"manual"},"confidence":"high","sources":["local"]}],"overlap_findings":[],"removal_candidates":[],"do_not_install":[]}'

            $rec = Load-AuditRecommendations $path
            $plan = New-AuditInstallPlan $rec

            @($plan.items).Count | Should -Be 1
            $plan.items[0].reason_target_profile | Should -Be "user likes deterministic docs"
            $plan.items[0].tokens[0] | Should -Be "owner/repo"
            (@($plan.items[0].tokens) -contains "--skill") | Should -Be $true
            (@($plan.items[0].tokens) -contains "skills\a") | Should -Be $true
        }

        It "Records dry-run persisted state and requires acknowledgment token" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-dryrun-ack"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                $path = Join-Path $script:Root "recommendations-dryrun-ack.json"
                Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r-dry","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[{"name":"a","reason_target_profile":"u","install":{"repo":"owner/repo","skill":"skills/a","ref":"main","mode":"manual"},"confidence":"high","sources":["local"]}],"overlap_findings":[],"removal_candidates":[],"do_not_install":[]}'
                New-TestAuditSnapshot (Join-Path $script:Root "snapshot.json") "r-dry"

                $report = Invoke-AuditRecommendationsApply -RecommendationsPath $path -DryRunAck "我知道未落盘"

                $report.success | Should -Be $true
                $report.mode | Should -Be "dry_run"
                $report.persisted | Should -Be $false
                $report.changed_counts.add_planned | Should -Be 1
                $report.changed_counts.add_installed | Should -Be 0
                $report.dry_run_acknowledged | Should -Be $true
                Test-Path -LiteralPath (Get-AuditReceiptPath $path) | Should -Be $true
                $summaryRaw = Get-ContentUtf8 (Get-AuditReceiptPath $path)
                $summaryRaw | Should -Match '"source_observations":\s*\[\]'
                @(Get-ChildItem -LiteralPath $script:Root -File).Name | Should -Not -Match '^runtime-evidence-'
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Preserves explicit original indexes in the machine-readable dry-run summary" {
            $plan = [pscustomobject]([ordered]@{
                run_id = "r-original-index"
                target = "demo"
                decision_basis = [pscustomobject]@{ summary = "index contract" }
                empty_recommendation_reasons = @()
                source_observations = @()
                items = @([pscustomobject]@{
                    original_index = 4
                    name = "skill-four"
                    reason_target_profile = "u"
                    sources = @("local")
                    keyword_trace = $null
                    status = "planned"
                })
                removal_candidates = @([pscustomobject]@{
                    original_index = 3
                    name = "remove-three"
                    vendor = "manual"
                    from = "remove-three"
                    reason_target_profile = "u"
                    sources = @("local")
                    keyword_trace = $null
                    status = "planned"
                })
                mcp_items = @([pscustomobject]@{
                    original_index = 2
                    name = "mcp-two"
                    reason_target_profile = "u"
                    sources = @("local")
                    keyword_trace = $null
                    status = "planned"
                })
                mcp_removal_candidates = @([pscustomobject]@{
                    original_index = 5
                    name = "mcp-remove-five"
                    installed_name = "mcp-remove-five"
                    reason_target_profile = "u"
                    sources = @("local")
                    keyword_trace = $null
                    status = "planned"
                })
            })

            $summary = New-AuditDryRunSummary $plan "recommendations.json"

            $summary.add[0].index | Should -Be 4
            $summary.add[0].original_index | Should -Be 4
            $summary.remove[0].index | Should -Be 3
            $summary.mcp_add[0].index | Should -Be 2
            $summary.mcp_remove[0].index | Should -Be 5
        }

        It "Treats --apply --yes as all selections when indexes are omitted" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-apply-yes-all"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                Initialize-AuditTargetsConfig | Out-Null

                $path = Join-Path $script:Root "recommendations-apply-yes.json"
                Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r-apply","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[{"name":"a","reason_target_profile":"u","install":{"repo":"owner/repo","skill":"skills/a","ref":"main","mode":"manual"},"confidence":"high","sources":["local"]}],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[{"name":"playwright","reason_target_profile":"u","confidence":"medium","sources":["local"],"server":{"name":"playwright","transport":"stdio","command":"npx","args":["@playwright/mcp@latest"]}}],"mcp_removal_candidates":[]}'
                New-TestAuditSnapshot (Join-Path $script:Root "snapshot.json") "r-apply"

                Mock Add-ImportFromArgs { return $true }
                Mock Ensure-AuditNewManualImportsMapped { return $true }
                Mock Apply-AuditMcpSelections {
                    foreach ($item in @($selectedAddItems)) { $item.status = "added" }
                    return [pscustomobject]@{ changed = $true }
                }
                Mock 构建生效 { }
                Mock Invoke-Doctor { return [pscustomobject]@{ pass = $true } }
                New-AuditValidatedWorkflowReceiptFixture $path -RunId "r-apply"

                $report = Invoke-AuditRecommendationsApply -RecommendationsPath $path -Apply -Yes

                $report.success | Should -Be $true
                $report.persisted | Should -Be $true
                $report.changed_counts.add_installed | Should -Be 1
                $report.changed_counts.mcp_add_added | Should -Be 1
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Blocks dry-run on a stale snapshot without an override path" {
            $oldRoot = $script:Root
            try {
                $root = Join-Path $TestDrive "ws-stale-apply-block"
                New-Item -ItemType Directory -Path $root -Force | Out-Null
                $script:Root = $root
                $path = Join-Path $root "recommendations.json"
                Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r-stale-apply","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[],"mcp_removal_candidates":[]}'
                $installedState = [pscustomobject]@{
                    snapshot_kind = "audit_input"; captured_at = (Get-Date).ToString("o")
                    live_fingerprint = "deadbeef"; live_external_skill_fingerprint = "unit-empty-external-skills"; live_mcp_fingerprint = "deadbeef"
                    skills = @(); external_skills = @(); mcp_servers = @(); host_projection = $null
                }
                New-TestAuditSnapshot (Join-Path $root "snapshot.json") "r-stale-apply" $installedState

                { Invoke-AuditRecommendationsApply -RecommendationsPath $path -DryRunAck "我知道未落盘" } | Should -Throw "*stale_snapshot*"

                $report = (Get-ContentUtf8 (Get-AuditReceiptPath $path) | ConvertFrom-Json).dry_run
                $report.error_code | Should -Be "stale_snapshot"
                $report.persisted | Should -BeFalse
                $report.allow_stale_snapshot | Should -BeNullOrEmpty
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Preflight passes when snapshot and prompt contract are aligned" {
            $runId = "r-preflight-ok"
            $runDir = Join-Path $TestDrive $runId
            New-Item -ItemType Directory -Path $runDir -Force | Out-Null

            $recPath = Join-Path $runDir "recommendations.json"
            Set-ContentUtf8 $recPath '{"schema_version":3,"run_id":"r-preflight-ok","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[],"mcp_removal_candidates":[]}'

            New-TestAuditSnapshot (Join-Path $runDir "snapshot.json") $runId

            $report = Invoke-AuditRecommendationsPreflight -RecommendationsPath $recPath
            $receipt = Get-ContentUtf8 (Join-Path $runDir "receipt.json") | ConvertFrom-Json
            $report.success | Should -Be $true
            $report.prompt_contract.matched | Should -Be $true
            $receipt.preflight.success | Should -Be $true
        }

        It "Preflight blocks stale snapshot before dry-run" {
            $runId = "r-preflight-stale"
            $runDir = Join-Path $TestDrive $runId
            New-Item -ItemType Directory -Path $runDir -Force | Out-Null

            $recPath = Join-Path $runDir "recommendations.json"
            Set-ContentUtf8 $recPath '{"schema_version":3,"run_id":"r-preflight-stale","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[],"mcp_removal_candidates":[]}'
            $installedState = [pscustomobject]@{
                snapshot_kind = "audit_input"; captured_at = (Get-Date).ToString("o")
                live_fingerprint = "deadbeef"; live_external_skill_fingerprint = "unit-empty-external-skills"; live_mcp_fingerprint = "deadbeef"
                skills = @(); external_skills = @(); mcp_servers = @(); host_projection = $null
            }
            New-TestAuditSnapshot (Join-Path $runDir "snapshot.json") $runId $installedState

            $thrown = $false
            try {
                Invoke-AuditRecommendationsPreflight -RecommendationsPath $recPath | Out-Null
            }
            catch {
                $thrown = $true
                $_.Exception.Message | Should -Match "stale_snapshot"
            }
            $thrown | Should -Be $true
            $receipt = Get-ContentUtf8 (Join-Path $runDir "receipt.json") | ConvertFrom-Json
            $receipt.preflight.error_code | Should -Be "stale_snapshot"
        }

        It "Preflight by run-id reads the complete three-file bundle" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-preflight-bundle"
                $runId = "r-preflight-bundle"
                $runDir = Join-Path $script:Root (Join-Path "reports\skill-audit" $runId)
                New-Item -ItemType Directory -Path $runDir -Force | Out-Null

                New-TestAuditSnapshot (Join-Path $runDir "snapshot.json") $runId
                Set-ContentUtf8 (Join-Path $runDir "recommendations.json") '{"schema_version":3,"run_id":"r-preflight-bundle","target":"*","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"no changes"},"source_observations":[],"new_skills":[],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[],"mcp_removal_candidates":[],"empty_recommendation_reasons":["new_skills: no gap","removal_candidates: no removal","mcp_new_servers: no gap","mcp_removal_candidates: no removal"]}'
                Write-AuditJsonFile (Join-Path $runDir "receipt.json") ([pscustomobject]@{ schema_version=1; run_id=$runId; success=$true; persisted=$false })

                $report = Invoke-AuditRecommendationsPreflight -RunId $runId

                $report.success | Should -Be $true
                $report.preflight_mode | Should -Be "recommendations"
                $report.recommendations_exists | Should -Be $true
                $report.run_id | Should -Be $runId
                (Get-ContentUtf8 (Join-Path $runDir "receipt.json") | ConvertFrom-Json).preflight.success | Should -Be $true
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Preflight resolves run-id placeholders to the latest run directory" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-preflight-placeholder"
                $auditRoot = Join-Path $script:Root "reports\skill-audit"
                $runOld = Join-Path $auditRoot "r-old"
                $runNew = Join-Path $auditRoot "r-new"
                New-Item -ItemType Directory -Path $runOld -Force | Out-Null
                New-Item -ItemType Directory -Path $runNew -Force | Out-Null
                New-TestAuditSnapshot (Join-Path $runOld "snapshot.json") "r-old"
                New-TestAuditSnapshot (Join-Path $runNew "snapshot.json") "r-new"
                Write-AuditJsonFile (Join-Path $runOld "recommendations.json") (New-AuditRecommendationsTemplate "r-old" "*")
                Write-AuditJsonFile (Join-Path $runNew "recommendations.json") (New-AuditRecommendationsTemplate "r-new" "*")
                Write-AuditJsonFile (Join-Path $runOld "receipt.json") ([pscustomobject]@{ schema_version=1; run_id="r-old" })
                Write-AuditJsonFile (Join-Path $runNew "receipt.json") ([pscustomobject]@{ schema_version=1; run_id="r-new" })
                (Get-Item $runOld).LastWriteTimeUtc = [datetime]"2026-01-01T00:00:00Z"
                (Get-Item $runNew).LastWriteTimeUtc = [datetime]"2026-01-02T00:00:00Z"

                $resolvedByRunId = Resolve-AuditRecommendationsPathForPreflight "" "<run-id>"
                $resolvedByPath = Resolve-AuditRecommendationsPathForPreflight "reports/skill-audit/<run-id>/recommendations.json" ""

                $resolvedByRunId | Should -Be (Join-Path $runNew "recommendations.json")
                $resolvedByPath | Should -Be (Join-Path $runNew "recommendations.json")
            }
            finally {
                $script:Root = $oldRoot
            }
        }

        It "Blocks direct apply when no validated dry-run workflow receipt exists" {
            $oldRoot = $script:Root
            try {
                $script:Root = Join-Path $TestDrive "ws-apply-receipt-required"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                Initialize-AuditTargetsConfig | Out-Null
                $path = Join-Path $script:Root "recommendations.json"
                Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r-receipt","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[],"mcp_removal_candidates":[]}'
                New-TestAuditSnapshot (Join-Path $script:Root "snapshot.json") "r-receipt"

                $thrown = $false
                try { Invoke-AuditRecommendationsApply -RecommendationsPath $path -Apply -Yes | Out-Null }
                catch { $thrown = $true; $_.Exception.Message | Should -Match 'validated_dry_run_required' }
                $thrown | Should -Be $true
            }
            finally { $script:Root = $oldRoot }
        }

        It "Restores managed config and projections when MCP fails after a skill write" {
            $oldRoot = $script:Root
            $oldCfgPath = $script:CfgPath
            try {
                $script:Root = Join-Path $TestDrive "ws-apply-transaction"
                New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
                $script:CfgPath = Join-Path $script:Root 'skills.json'
                $CfgPath = $script:CfgPath
                $fixtureCfgPath = $CfgPath
                $initial = '{"schema_version":1,"imports":[],"mappings":[],"mcp_servers":[]}'
                Set-ContentUtf8 $script:CfgPath $initial
                $path = Join-Path $script:Root "recommendations.json"
                Set-ContentUtf8 $path '{"schema_version":3,"run_id":"r-transaction","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[{"name":"a","reason_target_profile":"u","install":{"repo":"owner/repo","skill":"skills/a","ref":"main","mode":"manual"},"confidence":"high","sources":["local"]}],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[{"name":"playwright","reason_target_profile":"u","confidence":"medium","sources":["local"],"server":{"name":"playwright","transport":"stdio","command":"npx","args":["@playwright/mcp@latest"]}}],"mcp_removal_candidates":[]}'
                New-TestAuditSnapshot (Join-Path $script:Root "snapshot.json") "r-transaction"
                New-AuditValidatedWorkflowReceiptFixture $path -RunId "r-transaction"

                Mock LoadCfg { return [pscustomobject]@{ imports=@(); mappings=@(); vendors=@(); mcp_servers=@() } }
                Mock Add-ImportFromArgs { Set-ContentUtf8 $fixtureCfgPath '{"mutated":"skill"}'; return $true }
                Mock Ensure-AuditNewManualImportsMapped { return $true }
                Mock Apply-AuditMcpSelections { Set-ContentUtf8 $fixtureCfgPath '{"mutated":"mcp"}'; throw 'mcp projection failed' }
                Mock 构建生效 { }
                Mock 同步MCP { }

                $thrown = $false
                try { Invoke-AuditRecommendationsApply -RecommendationsPath $path -Apply -Yes | Out-Null }
                catch { $thrown = $true; $_.Exception.Message | Should -Match 'mcp projection failed' }
                $thrown | Should -Be $true

                (Get-ContentUtf8 $script:CfgPath) | Should -Be $initial
                Should -Invoke 构建生效 -Times 1 -Exactly -Scope It
                Should -Invoke 同步MCP -Times 1 -Exactly -Scope It
                $saved = (Get-ContentUtf8 (Get-AuditReceiptPath $path) | ConvertFrom-Json).apply
                $saved.persisted | Should -Be $false
                $saved.compensation.status | Should -Be 'restored'
                $saved.items[0].status | Should -Be 'rolled_back'
            }
            finally {
                $script:Root = $oldRoot
                $script:CfgPath = $oldCfgPath
            }
        }

        It "Attempts MCP compensation even when skill projection compensation fails" {
            $oldCfgPath = $script:CfgPath
            try {
                $script:CfgPath = Join-Path $TestDrive 'transaction-independent-compensation.json'
                $CfgPath = $script:CfgPath
                Set-ContentUtf8 $script:CfgPath '{"before":true}'
                $snapshot = New-AuditApplyTransactionSnapshot
                $AuditApplyConfigSnapshot = $snapshot
                Set-ContentUtf8 $script:CfgPath '{"after":true}'
                Mock 构建生效 { throw 'build restore failed' }
                Mock 同步MCP { }

                $result = Restore-AuditApplyTransaction -Snapshot $snapshot -SkillProjectionAttempted $true -McpProjectionAttempted $true

                (Get-ContentUtf8 $script:CfgPath) | Should -Be '{"before":true}'
                $result.status | Should -Be 'failed'
                $result.config_restored | Should -Be $true
                @($result.errors) -join '|' | Should -Match 'skill_projection_restore_failed'
                Should -Invoke 同步MCP -Times 1 -Exactly -Scope It
            }
            finally { $script:CfgPath = $oldCfgPath }
        }

        It "Runs validated dry-run in order and writes one fail-closed workflow report" {
            $runDir = Join-Path $TestDrive "r-validate-dry-run"
            New-Item -ItemType Directory -Path $runDir -Force | Out-Null
            $recPath = Join-Path $runDir "recommendations.json"
            Set-ContentUtf8 $recPath '{"schema_version":3,"run_id":"r-validate-dry-run","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[],"mcp_removal_candidates":[]}'
            New-TestAuditSnapshot (Join-Path $runDir "snapshot.json") "r-validate-dry-run"

            Mock Get-AuditLiveInstalledState {
                [pscustomobject]@{ fingerprint = "skills"; mcp_fingerprint = "mcp"; external_skill_fingerprint = "external"; configured_supply_fingerprint = "supply"; profile_selection_status = "available" }
            }
            Mock Invoke-AuditRecommendationsPreflight {
                $stableLive = [pscustomobject]@{ fingerprint = "skills"; mcp_fingerprint = "mcp"; external_skill_fingerprint = "external"; configured_supply_fingerprint = "supply"; profile_selection_status = "available" }
                return [pscustomobject]@{
                    success = $true
                    run_id = "r-validate-dry-run"
                    live_state = $stableLive
                    snapshot_state = $stableLive
                }
            }
            Mock Invoke-AuditRecommendationsApply {
                return [pscustomobject]@{
                    success = $true
                    persisted = $false
                    run_id = "r-validate-dry-run"
                    target = "demo"
                    changed_counts = New-AuditChangedCounts @() @()
                    snapshot_state = [pscustomobject]@{ fingerprint = "skills"; mcp_fingerprint = "mcp"; external_skill_fingerprint = "external"; configured_supply_fingerprint = "supply"; profile_selection_status = "available" }
                    live_state = [pscustomobject]@{ fingerprint = "skills"; mcp_fingerprint = "mcp"; external_skill_fingerprint = "external"; configured_supply_fingerprint = "supply"; profile_selection_status = "available" }
                    items = @()
                    removal_candidates = @()
                    mcp_items = @()
                    mcp_removal_candidates = @()
                    dry_run_summary_path = (Join-Path $runDir "receipt.json")
                }
            }

            $result = Invoke-AuditRecommendationsValidateDryRun -RecommendationsPath $recPath -DryRunAck "我知道未落盘"
            $saved = (Get-ContentUtf8 (Get-AuditReceiptPath $recPath) | ConvertFrom-Json).workflow

            $result.success | Should -Be $true
            $result.persisted | Should -Be $false
            $saved.input_stability.matched | Should -Be $true
            $saved.stages.recommendations_validation.status | Should -Be "passed"
            $saved.stages.preflight.status | Should -Be "passed"
            $saved.stages.dry_run.status | Should -Be "passed"
            @($saved.categories).Count | Should -Be 4
            $saved.categories[0].key | Should -Be "add"
            $saved.categories[1].key | Should -Be "remove"
            $saved.categories[2].key | Should -Be "mcp_add"
            $saved.categories[3].key | Should -Be "mcp_remove"
            $saved.categories[0].empty_reason | Should -Not -BeNullOrEmpty
            $saved.categories[1].empty_reason | Should -Not -BeNullOrEmpty
            $saved.categories[2].empty_reason | Should -Not -BeNullOrEmpty
            $saved.categories[3].empty_reason | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-AuditRecommendationsPreflight -Times 1 -Exactly -Scope It
            Should -Invoke Invoke-AuditRecommendationsApply -Times 1 -Exactly -Scope It
        }

        It "Stops validated dry-run when preflight fails and records the failing stage" {
            $runDir = Join-Path $TestDrive "r-validate-preflight-failed"
            New-Item -ItemType Directory -Path $runDir -Force | Out-Null
            $recPath = Join-Path $runDir "recommendations.json"
            Set-ContentUtf8 $recPath '{"schema_version":3,"run_id":"r-validate-preflight-failed","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[],"mcp_removal_candidates":[]}'
            New-TestAuditSnapshot (Join-Path $runDir "snapshot.json") "r-validate-preflight-failed"

            Mock Invoke-AuditRecommendationsPreflight { throw "预检失败：prompt_contract_mismatch" }
            Mock Invoke-AuditRecommendationsApply { throw "dry-run must not execute" }

            $thrown = $false
            try {
                Invoke-AuditRecommendationsValidateDryRun -RecommendationsPath $recPath -DryRunAck "我知道未落盘" | Out-Null
            }
            catch {
                $thrown = $true
                $_.Exception.Message | Should -Match "prompt_contract_mismatch"
            }

            $saved = (Get-ContentUtf8 (Get-AuditReceiptPath $recPath) | ConvertFrom-Json).workflow
            $thrown | Should -Be $true
            $saved.success | Should -Be $false
            $saved.persisted | Should -Be $false
            $saved.error_code | Should -Be "prompt_contract_mismatch"
            $saved.failed_stage | Should -Be "preflight"
            $saved.stages.dry_run.status | Should -Be "not_run"
            Should -Invoke Invoke-AuditRecommendationsApply -Times 0 -Exactly -Scope It
        }

        It "Reports recommendations missing without pretending the command can generate AI decisions" {
            $runDir = Join-Path $TestDrive "r-recommendations-missing"
            New-Item -ItemType Directory -Path $runDir -Force | Out-Null
            $recPath = Join-Path $runDir "recommendations.json"

            $thrown = $false
            try {
                Invoke-AuditRecommendationsValidateDryRun -RecommendationsPath $recPath -DryRunAck "我知道未落盘" | Out-Null
            }
            catch {
                $thrown = $true
                $_.Exception.Message | Should -Match "recommendations_missing"
            }

            $saved = (Get-ContentUtf8 (Get-AuditReceiptPath $recPath) | ConvertFrom-Json).workflow
            $thrown | Should -Be $true
            $saved.error_code | Should -Be "recommendations_missing"
            $saved.failed_stage | Should -Be "recommendations_validation"
            $saved.next_command | Should -Match "snapshot.json"
            $saved.stages.preflight.status | Should -Be "not_run"
            $saved.stages.dry_run.status | Should -Be "not_run"
        }

        It "Stops before dry-run when a preflight input changes" {
            $runDir = Join-Path $TestDrive "r-workflow-input-changed"
            New-Item -ItemType Directory -Path $runDir -Force | Out-Null
            $recPath = Join-Path $runDir "recommendations.json"
            Set-ContentUtf8 $recPath '{"schema_version":3,"run_id":"r-workflow-input-changed","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[],"mcp_removal_candidates":[]}'
            New-TestAuditSnapshot (Join-Path $runDir "snapshot.json") "r-workflow-input-changed"

            Mock Get-AuditLiveInstalledState {
                [pscustomobject]@{ fingerprint = "skills"; mcp_fingerprint = "mcp"; external_skill_fingerprint = "external"; configured_supply_fingerprint = "supply" }
            }
            Mock Invoke-AuditRecommendationsPreflight {
                $snapshot = Get-ContentUtf8 (Join-Path $runDir "snapshot.json") | ConvertFrom-Json
                $snapshot | Add-Member -NotePropertyName test_mutation -NotePropertyValue $true -Force
                Write-AuditJsonFile (Join-Path $runDir "snapshot.json") $snapshot
                $stableLive = [pscustomobject]@{ fingerprint = "skills"; mcp_fingerprint = "mcp"; external_skill_fingerprint = "external"; configured_supply_fingerprint = "supply" }
                return [pscustomobject]@{
                    success = $true
                    run_id = "r-workflow-input-changed"
                    live_state = $stableLive
                    snapshot_state = $stableLive
                }
            }
            Mock Invoke-AuditRecommendationsApply { throw "dry-run must not execute" }

            $thrown = $false
            try {
                Invoke-AuditRecommendationsValidateDryRun -RecommendationsPath $recPath -DryRunAck "我知道未落盘" | Out-Null
            }
            catch {
                $thrown = $true
                $_.Exception.Message | Should -Match "workflow_input_changed"
            }

            $saved = (Get-ContentUtf8 (Get-AuditReceiptPath $recPath) | ConvertFrom-Json).workflow
            $thrown | Should -Be $true
            $saved.error_code | Should -Be "workflow_input_changed"
            $saved.failed_stage | Should -Be "input_stability"
            $saved.input_stability.preflight_matched | Should -Be $false
            $saved.stages.dry_run.status | Should -Be "not_run"
            Should -Invoke Invoke-AuditRecommendationsApply -Times 0 -Exactly -Scope It
        }
    }
}

Describe "Legacy manual import uninstall idempotency" {
    It "Removes mode-less legacy imports so audit apply cannot resurrect them" {
        Mock LoadCfg {
            [pscustomobject]@{
                mappings = @(
                    [pscustomobject]@{ vendor = "manual"; from = "legacy-skill"; to = "legacy-skill" }
                )
                imports = @(
                    [pscustomobject]@{ name = "legacy-skill"; repo = "https://example.invalid/legacy.git"; ref = "main"; skill = "."; sparse = $false }
                    [pscustomobject]@{ name = "vendor-import"; mode = "vendor"; repo = "https://example.invalid/v.git"; ref = "main"; skill = "skills/a"; sparse = $false }
                )
            }
        }
        $script:savedCfg = $null
        Mock SaveCfg { param($cfg) $script:savedCfg = $cfg }
        Mock Clear-SkillsCache { }
        Mock Get-UnmappedSkillOutputNames { @() }
        Mock Remove-RetiredSkillProjectionReferences { [pscustomobject]@{ discovery_memberships = 0; profile_entries = 0 } }

        $result = Remove-AuditSelectedInstalledSkills @([pscustomobject]@{ vendor = "manual"; from = "legacy-skill"; status = $null })

        [int]$result.deleted_manual_imports | Should -Be 1
        @($script:savedCfg.imports | Where-Object { $null -ne $_ -and [string]$_.name -eq "legacy-skill" }).Count | Should -Be 0
        @($script:savedCfg.imports | Where-Object { $null -ne $_ -and [string]$_.name -eq "vendor-import" }).Count | Should -Be 1
    }
}

Describe "Workflow receipt binding fail-closed" {
    It "Rejects a receipt without run_id or snapshot binding" {
        $root = Join-Path $TestDrive "ws-receipt-binding"
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $recPath = Join-Path $root "recommendations.json"
        Set-ContentUtf8 $recPath '{"schema_version":3,"run_id":"r-bind","target":"demo","decision_basis":{"target_profile_used":true,"target_scan_used":true,"source_strategy_used":true,"summary":"ok"},"new_skills":[],"overlap_findings":[],"removal_candidates":[],"do_not_install":[],"mcp_new_servers":[],"mcp_removal_candidates":[]}'
        New-TestAuditSnapshot (Join-Path $root "snapshot.json") "r-bind"
        $state = Get-AuditWorkflowInputState $recPath

        $noRunId = [pscustomobject][ordered]@{
            schema_version = 1; workflow = 'recommendations_validate_dry_run'
            generated_at = [datetimeoffset]::UtcNow.ToString('o'); success = $true; persisted = $false
            recommendations_path = [IO.Path]::GetFullPath($recPath)
            recommendations_sha256 = Get-FileContentHash $recPath
            stages = [pscustomobject]@{ recommendations_validation = [pscustomobject]@{ status = 'passed' }; preflight = [pscustomobject]@{ status = 'passed' }; dry_run = [pscustomobject]@{ status = 'passed' }; input_stability = [pscustomobject]@{ status = 'passed' } }
            scan = [pscustomobject]@{ snapshot_sha256 = Get-FileContentHash (Join-Path $root "snapshot.json") }
            input_stability = [pscustomobject]@{ matched = $true; after_dry_run = $state }
        }
        Write-AuditReceiptSection $recPath "workflow" $noRunId | Out-Null
        $result = Test-AuditApplyWorkflowReceipt $recPath
        $result.pass | Should -Be $false
        $result.code | Should -Be 'run_mismatch'

        $noSnapshotSha = [pscustomobject][ordered]@{
            schema_version = 1; workflow = 'recommendations_validate_dry_run'
            generated_at = [datetimeoffset]::UtcNow.ToString('o'); success = $true; persisted = $false
            run_id = "r-bind"
            recommendations_path = [IO.Path]::GetFullPath($recPath)
            recommendations_sha256 = Get-FileContentHash $recPath
            stages = [pscustomobject]@{ recommendations_validation = [pscustomobject]@{ status = 'passed' }; preflight = [pscustomobject]@{ status = 'passed' }; dry_run = [pscustomobject]@{ status = 'passed' }; input_stability = [pscustomobject]@{ status = 'passed' } }
            input_stability = [pscustomobject]@{ matched = $true; after_dry_run = $state }
        }
        Write-AuditReceiptSection $recPath "workflow" $noSnapshotSha | Out-Null
        $result = Test-AuditApplyWorkflowReceipt $recPath
        $result.pass | Should -Be $false
        $result.code | Should -Be 'validated_dry_run_stale'
    }
}

Describe "Audit git evidence fail-closed" {
    It "Fails when changed-path Git evidence cannot be collected" {
        Mock Invoke-GitCaptureCore {
            param($GitArgs, $Ok)
            $Ok.Value = $false
            return @()
        }

        { Get-AuditGitChangedPaths } | Should -Throw '*changed paths*'
    }

    It "Fails when repository identity or status evidence cannot be collected" {
        $repo = Join-Path $TestDrive "audit-git-probe-failure"
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        & git -C $repo init -q 2>$null
        Push-Location $repo
        try {
            Mock Invoke-GitCaptureCore {
                param($GitArgs, $Ok)
                $Ok.Value = $false
                return @()
            }

            { Get-AuditGitInfo $repo } | Should -Throw '*branch*'
        }
        finally { Pop-Location }
    }

    It "Throws when the scanned worktree cannot prove its index state" {
        Push-Location $TestDrive
        try {
            # 顶层探针成功（假仓根），仅 ls-files 取证失败：钉 index fail-closed。
            Mock Invoke-GitCaptureCore {
                param($GitArgs, $Ok)
                if (@($GitArgs) -contains "ls-files") { $Ok.Value = $false; return @() }
                $Ok.Value = $true
                return ,@("C:\fake-toplevel")
            }

            { Get-AuditGitPathStatePairs @("any.txt") } | Should -Throw '*ls-files*'
        }
        finally { Pop-Location }
    }

    It "Produces index and worktree pairs in a real repository" {
        $repo = Join-Path $TestDrive "audit-git-repo"
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        & git -C $repo init -q 2>$null
        Set-ContentUtf8 (Join-Path $repo "tracked.txt") "hello"
        & git -C $repo add tracked.txt
        & git -C $repo commit -q -m init
        Push-Location $repo
        try {
            $pairs = @(Get-AuditGitPathStatePairs @("tracked.txt"))
            $pairs.Count | Should -Be 1
            # index 指纹必须非空：空指纹意味着 staged blob 变化进不了取证。
            $pairs[0] | Should -Match '^path\|tracked\.txt\|index\|[^|]+'
            $pairs[0] | Should -Match '\|worktree\|file:[0-9a-f]{64}$'

            # staged 变化必须移动 index 指纹（ls-files --stage 真实进入取证）。
            $beforeIndex = [regex]::Match($pairs[0], 'index\|([^|]+)').Groups[1].Value
            Set-ContentUtf8 (Join-Path $repo "tracked.txt") "changed"
            & git -C $repo add tracked.txt
            $stagedPairs = @(Get-AuditGitPathStatePairs @("tracked.txt"))
            $afterIndex = [regex]::Match($stagedPairs[0], 'index\|([^|]+)').Groups[1].Value
            $afterIndex | Should -Not -Be $beforeIndex
        }
        finally { Pop-Location }
    }

    It "Reports a clean repository as not dirty and a changed repository as dirty with per-path evidence" {
        $repo = Join-Path $TestDrive "audit-git-info-repo"
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        & git -C $repo init -q 2>$null
        Set-ContentUtf8 (Join-Path $repo "a.txt") "alpha"
        Set-ContentUtf8 (Join-Path $repo "b.txt") "beta"
        & git -C $repo add a.txt b.txt
        & git -C $repo commit -q -m init
        Push-Location $repo
        try {
            $clean = Get-AuditGitInfo $repo
            $clean.is_repo | Should -Be $true
            $clean.dirty | Should -Be $false
            $clean.status_count | Should -Be 0
            [string]$clean.branch | Should -Not -BeNullOrEmpty
            [string]$clean.commit | Should -Not -BeNullOrEmpty

            Set-ContentUtf8 (Join-Path $repo "a.txt") "alpha-2"
            Set-ContentUtf8 (Join-Path $repo "b.txt") "beta-2"
            $dirty = Get-AuditGitInfo $repo
            $dirty.dirty | Should -Be $true
            $dirty.status_count | Should -Be 2

            # 两条改动必须各自成行：嵌套返回会让整组路径被空格拼成一条假路径。
            $changed = @(Get-AuditGitChangedPaths)
            $changed.Count | Should -Be 2
            @($changed) -contains "a.txt" | Should -Be $true
            @($changed) -contains "b.txt" | Should -Be $true
        }
        finally { Pop-Location }
    }

    It "Keeps a temporarily unreadable worktree file drift-sensitive without aborting the scan" {
        $repo = Join-Path $TestDrive "audit-git-unreadable-worktree-file"
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        & git -C $repo init -q 2>$null
        Set-ContentUtf8 (Join-Path $repo "locked.txt") "locked"
        & git -C $repo add locked.txt
        & git -C $repo commit -q -m init
        Push-Location $repo
        try {
            $script:auditFileHashAttempts = 0
            Mock Get-FileContentHash -MockWith {
                param($Path)
                $script:auditFileHashAttempts++
                if ($script:auditFileHashAttempts -eq 1) { throw [System.IO.IOException]::new("sharing violation") }
                Microsoft.PowerShell.Utility\Write-Output ("hash-{0}" -f $script:auditFileHashAttempts)
            }

            $unreadablePairs = @(Get-AuditGitPathStatePairs @("locked.txt"))
            $unreadablePairs.Count | Should -Be 1
            $unreadablePairs[0] | Should -Match '\|worktree\|unreadable:IOException:6:\d+$'

            $readablePairs = @(Get-AuditGitPathStatePairs @("locked.txt"))
            $readablePairs[0] | Should -Match '\|worktree\|file:hash-2$'
            $readablePairs[0] | Should -Not -Be $unreadablePairs[0]
        }
        finally { Pop-Location }
    }

    It "Skips redundant changed-path Git queries for a clean repository" {
        $repo = Join-Path $TestDrive "audit-git-clean-fast-path"
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        & git -C $repo init -q 2>$null
        Set-ContentUtf8 (Join-Path $repo "clean.txt") "clean"
        & git -C $repo add clean.txt
        & git -C $repo commit -q -m init
        Push-Location $repo
        try {
            Mock Get-AuditGitChangedPaths { throw "clean repository must not query changed paths" }

            $clean = Get-AuditGitInfo $repo

            $clean.dirty | Should -Be $false
            $clean.status_count | Should -Be 0
            Should -Invoke Get-AuditGitChangedPaths -Times 0 -Exactly -Scope It
        }
        finally { Pop-Location }
    }

    It "Fingerprints plain untracked directories by content and nested repos by head" {
        $repo = Join-Path $TestDrive "audit-git-dir-evidence"
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        & git -C $repo init -q 2>$null
        Set-ContentUtf8 (Join-Path $repo "root.txt") "root"
        Set-ContentUtf8 (Join-Path $repo ".gitignore") "plain-dir/ignored-cache/"
        & git -C $repo add root.txt .gitignore
        & git -C $repo commit -q -m init
        # 普通未跟踪目录（父仓内）与嵌套仓各一。
        $plainDir = Join-Path $repo "plain-dir"
        New-Item -ItemType Directory -Path $plainDir -Force | Out-Null
        Set-ContentUtf8 (Join-Path $plainDir "note.txt") "v1"
        $ignoredCache = Join-Path $plainDir "ignored-cache"
        New-Item -ItemType Directory -Path $ignoredCache -Force | Out-Null
        Set-ContentUtf8 (Join-Path $ignoredCache "cache.bin") "ignored-v1"
        $nestedPath = Join-Path $repo "nested"
        New-Item -ItemType Directory -Path $nestedPath -Force | Out-Null
        & git -C $nestedPath init -q 2>$null
        Set-ContentUtf8 (Join-Path $nestedPath "inner.txt") "inner"
        & git -C $nestedPath add inner.txt
        & git -C $nestedPath commit -q -m nested-init
        Push-Location $repo
        try {
            $pairs = @(Get-AuditGitPathStatePairs @("plain-dir", "nested", "root.txt"))
            $pairs.Count | Should -Be 3

            $plainPair = @($pairs | Where-Object { $_ -like 'path|plain-dir|*' })[0]
            $plainPair | Should -Match '\|worktree\|directory:[0-9a-f]{64}$'
            $plainBefore = [regex]::Match($plainPair, 'directory:([0-9a-f]{64})').Groups[1].Value

            # 普通目录内容变化必须移动 directory 指纹（旧实现会得到相同的父仓指纹）。
            Set-ContentUtf8 (Join-Path $plainDir "note.txt") "v2"
            $pairsAfter = @(Get-AuditGitPathStatePairs @("plain-dir"))
            $plainAfter = [regex]::Match($pairsAfter[0], 'directory:([0-9a-f]{64})').Groups[1].Value
            $plainAfter | Should -Not -Be $plainBefore

            # Git 忽略的缓存变化不属于工作树漂移，也不能令扫描触碰缓存子树。
            Set-ContentUtf8 (Join-Path $ignoredCache "cache.bin") "ignored-v2"
            $ignoredChangedPairs = @(Get-AuditGitPathStatePairs @("plain-dir"))
            $ignoredChangedFingerprint = [regex]::Match($ignoredChangedPairs[0], 'directory:([0-9a-f]{64})').Groups[1].Value
            $ignoredChangedFingerprint | Should -Be $plainAfter

            # 嵌套仓按 head|status 对取证（head 进入指纹）。
            $nestedPair = @($pairs | Where-Object { $_ -like 'path|nested|*' })[0]
            $nestedPair | Should -Match '\|worktree\|directory:[0-9a-f]{64}$'
        }
        finally { Pop-Location }
    }
}
