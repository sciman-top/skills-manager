BeforeAll {
    . $PSScriptRoot\..\..\skills.ps1

}
Describe "Doctor CLI behavior" {
    It "Returns failing report under strict mode when risks exist" {
        $oldCfgPath = $CfgPath
        try {
            $CfgPath = Join-Path $TestDrive "skills.json"
            $cfg = @{
                vendors = @(
                    @{ name = "vendor-a"; repo = "https://example.com/a.git"; ref = "main" }
                )
                targets = @(
                    @{ path = "~/.codex/skills" },
                    @{ path = "~/.codex/skills" }
                )
                mappings = @(
                    @{ vendor = "vendor-a"; from = "a"; to = "skill-x" },
                    @{ vendor = "vendor-a"; from = "b"; to = "skill-x" }
                )
                imports = @()
                mcp_servers = @()
                mcp_targets = @()
                sync_mode = "link"
                update_force = $true
            } | ConvertTo-Json -Depth 20
            Set-Content -Path $CfgPath -Value $cfg -Encoding UTF8

            Mock Get-CimInstance { [pscustomobject]@{ Caption = "Windows"; OSArchitecture = "64-bit" } }
            Mock Test-DoctorTcpConnect { $true }
            Mock Invoke-GitCapture { "git version 2.50.0" }
            Mock Get-ItemProperty { [pscustomobject]@{ LongPathsEnabled = 1 } }

            $report = Invoke-Doctor @("--json", "--strict")
            $report.pass | Should -Be $false
            # 钉内容而非数量：risks 属性缺失时 @($null).Count==1 恒真。
            ([string]@($report.risks)[0]) | Should -Not -BeNullOrEmpty
            $report.strict | Should -Be $true
            $report.summary.warn_count | Should -BeGreaterThan 0
        }
        finally {
            $CfgPath = $oldCfgPath
        }
    }

    It "Accepts line-commented skills.json consistent with LoadCfg rules" {
        $oldCfgPath = $CfgPath
        try {
            $CfgPath = Join-Path $TestDrive "skills.json"
            $cfg = @'
{
  // this line comment is supported by LoadCfg
  "vendors": [{"name":"vendor-a","repo":"https://example.com/a.git","ref":"main"}],
  "targets": [{"path":"~/.codex/skills"}],
  "mappings": [],
  "imports": [],
  "mcp_servers": [],
  "mcp_targets": [],
  "sync_mode": "link",
  "update_force": true
}
'@
            Set-Content -Path $CfgPath -Value $cfg -Encoding UTF8

            Mock Get-CimInstance { [pscustomobject]@{ Caption = "Windows"; OSArchitecture = "64-bit" } }
            Mock Test-DoctorTcpConnect { $true }
            Mock Invoke-GitCapture { "git version 2.50.0" }
            Mock Get-ItemProperty { [pscustomobject]@{ LongPathsEnabled = 1 } }

            $report = Invoke-Doctor @("--json")
            $report.checks.config.ok | Should -Be $true
            $report.pass | Should -Be $true
        }
        finally {
            $CfgPath = $oldCfgPath
        }
    }

    It "Falls back to runtime OS description when CIM is unavailable" {
        $oldCfgPath = $CfgPath
        try {
            $CfgPath = Join-Path $TestDrive "skills.json"
            $cfg = @{
                vendors = @(
                    @{ name = "vendor-a"; repo = "https://example.com/a.git"; ref = "main" }
                )
                targets = @(
                    @{ path = "~/.codex/skills" }
                )
                mappings = @()
                imports = @()
                mcp_servers = @()
                mcp_targets = @()
                sync_mode = "link"
                update_force = $true
            } | ConvertTo-Json -Depth 20
            Set-Content -Path $CfgPath -Value $cfg -Encoding UTF8

            Mock Get-CimInstance { throw "CIM unavailable" }
            Mock Test-DoctorTcpConnect { $true }
            Mock Invoke-GitCapture { "git version 2.50.0" }
            Mock Get-ItemProperty { [pscustomobject]@{ LongPathsEnabled = 1 } }

            $report = Invoke-Doctor @("--json")
            $report.checks.os | Should -Not -Be "unknown"
            [string]::IsNullOrWhiteSpace([string]$report.checks.os) | Should -Be $false
        }
        finally {
            $CfgPath = $oldCfgPath
        }
    }

    It "Fails config check for contract violations beyond JSON syntax" {
        $oldCfgPath = $CfgPath
        try {
            $CfgPath = Join-Path $TestDrive "skills-invalid-contract.json"
            $cfg = @{
                vendors = @(
                    @{ name = "vendor-a"; repo = "https://example.com/a.git"; ref = "main" }
                )
                targets = @(
                    @{ path = "~/.codex/skills" }
                )
                mappings = @(
                    @{ vendor = "vendor-a"; from = "..\\escape"; to = "skill-x" }
                )
                imports = @()
                mcp_servers = @()
                mcp_targets = @()
                sync_mode = "link"
                update_force = $true
            } | ConvertTo-Json -Depth 20
            Set-Content -Path $CfgPath -Value $cfg -Encoding UTF8

            Mock Get-CimInstance { [pscustomobject]@{ Caption = "Windows"; OSArchitecture = "64-bit" } }
            Mock Test-DoctorTcpConnect { $true }
            Mock Invoke-GitCapture { "git version 2.50.0" }
            Mock Get-ItemProperty { [pscustomobject]@{ LongPathsEnabled = 1 } }

            $report = Invoke-Doctor @("--json", "--strict")
            $report.pass | Should -Be $false
            $report.checks.config.ok | Should -Be $false
            $report.checks.config.reason | Should -Match "contract_error"
            (@($report.summary.errors) -contains "config_contract_error") | Should -Be $true
        }
        finally {
            $CfgPath = $oldCfgPath
        }
    }

    It "Treats GitHub as reachable when TCP probe fails but git ls-remote succeeds" {
        Mock Test-DoctorTcpConnect { $false }
        Mock Get-Command {
            param($Name)
            if ($Name -eq "gh") { return $null }
            Microsoft.PowerShell.Core\Get-Command @PSBoundParameters
        }
        Mock Invoke-GitCapture { "0123456789012345678901234567890123456789`tHEAD" } -ParameterFilter {
            @($GitArgs)[0] -eq "ls-remote"
        }

        $result = Test-DoctorGitHubConnection

        $result.ok | Should -Be $true
        $result.method | Should -Be "git_ls_remote"
    }

    It "Emits parseable JSON from the CLI entry without leading log lines" {
        $repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\.."))
        $output = @(& pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "skills.ps1") doctor --json --offline-contract 2>&1)
        $LASTEXITCODE | Should -Be 0

        $text = (($output | ForEach-Object { [string]$_ }) -join "`n").Trim()
        $parsed = $null
        $thrown = $false
        try {
            $parsed = $text | ConvertFrom-Json
        }
        catch {
            $thrown = $true
        }

        $thrown | Should -Be $false
        # The real consumer decodes this stdout with its own console code page, so the
        # document itself must stay pure ASCII (see ConvertTo-AsciiJson).
        ([regex]::IsMatch($text, '[^\x00-\x7F]')) | Should -Be $false
        $parsed.checks.git.ok | Should -Be $true
        $parsed.checks.config.ok | Should -Be $true
        $parsed.offline_contract | Should -Be $true
        $parsed.checks.network.skipped | Should -Be $true
        $parsed.checks.network.reason | Should -Be "offline_contract"
        $parsed.checks.memory_index.read_only | Should -Be $true
        @($parsed.checks.mcp_transport | Where-Object protocol -eq 'streamable_http').Count | Should -BeGreaterThan 0
    }

    It "Emits --json output on stdout from the Main dispatch, not from Invoke-Doctor" {
        $mainScript = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\..\src\Main.ps1') -Raw
        $mainScript | Should -Match 'Write-Output \(ConvertTo-AsciiJson \(\$doctorResult \| ConvertTo-Json -Depth 30\)\)'
        $doctorScript = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\..\src\Commands\Doctor.ps1') -Raw
        $doctorScript | Should -Not -Match 'Write-Host \(\$report \| ConvertTo-Json'
    }

    It "Emits ASCII-only JSON so a non-ASCII value survives the consumer code page" {
        # 2026-10-05: on a zh-CN host the CIM OS caption crossed the stdout code page as
        # mojibake with a byte replaced by '?', which ate the closing quote and left
        # `doctor --json` structurally invalid (ConvertFrom-Json threw at checks.os).
        # Escaping every non-ASCII code unit keeps the document code-page independent.
        $document = ConvertTo-AsciiJson ([pscustomobject]@{ os = "Microsoft Windows 11 专业版 64 位" } | ConvertTo-Json -Depth 5)
        ([regex]::IsMatch($document, '[^\x00-\x7F]')) | Should -Be $false
        ($document | ConvertFrom-Json).os | Should -Be "Microsoft Windows 11 专业版 64 位"
    }

    It "Warns when a host memory index approaches its load cap" {
        $root = Join-Path $TestDrive "memories"
        $crowded = Join-Path $root "crowded-project\memory"
        $wide = Join-Path $root "wide-project\memory"
        $small = Join-Path $root "small-project\memory"
        New-Item -ItemType Directory -Force $crowded, $wide, $small | Out-Null
        $memory = "---`nname: sample`ndescription: short`nmetadata:`n  type: reference`n---`n`n[Current Memory]`nrule`n`n[Memory History]`n"
        $wideMemory = "---`nname: sample`ndescription: $('x' * 6000)`nmetadata:`n  type: reference`n---`n`n[Current Memory]`nrule`n`n[Memory History]`n"
        foreach ($i in 1..175) { Set-Content -LiteralPath (Join-Path $crowded "m$i.md") -Value $memory -Encoding UTF8 -NoNewline }
        foreach ($i in 1..4) { Set-Content -LiteralPath (Join-Path $wide "w$i.md") -Value $wideMemory -Encoding UTF8 -NoNewline }
        foreach ($i in 1..5) { Set-Content -LiteralPath (Join-Path $small "s$i.md") -Value $memory -Encoding UTF8 -NoNewline }

        $status = Get-DoctorMemoryIndexStatus -Roots @($root)

        $status.read_only | Should -Be $true
        $status.scanned | Should -Be 3
        @($status.alerts | ForEach-Object project) | Should -Be @('crowded-project', 'wide-project')
        ($status.alerts | Where-Object project -eq 'crowded-project').memory_files | Should -Be 175
        # Read-only contract: the patrol leaves every file in place.
        @(Get-ChildItem -LiteralPath $root -Recurse -File).Count | Should -Be 184
    }

    It "Uses the actual MEMORY.md index when estimating its load cap" {
        $root = Join-Path $TestDrive "memories"
        $memoryDir = Join-Path $root "indexed-project\memory"
        New-Item -ItemType Directory -Force $memoryDir | Out-Null
        Set-Content -LiteralPath (Join-Path $memoryDir "topic.md") -Value "---`nname: topic`ndescription: short`n---`n" -Encoding UTF8 -NoNewline
        $indexText = ('x' * 22000)
        Set-Content -LiteralPath (Join-Path $memoryDir "MEMORY.md") -Value $indexText -Encoding UTF8 -NoNewline

        $status = Get-DoctorMemoryIndexStatus -Roots @($root)

        $alert = @($status.alerts | Where-Object project -eq 'indexed-project')
        $alert.Count | Should -Be 1
        $alert[0].index_source | Should -Be 'MEMORY.md'
        $alert[0].index_chars | Should -Be 22000
        $alert[0].approx_index_chars | Should -Be 22000
        $alert[0].index_lines | Should -Be 1
    }

    It "Scans a project that only has a MEMORY.md index" {
        $root = Join-Path $TestDrive "memories"
        $memoryDir = Join-Path $root "index-only-project\memory"
        New-Item -ItemType Directory -Force $memoryDir | Out-Null
        Set-Content -LiteralPath (Join-Path $memoryDir "MEMORY.md") -Value ('x' * 22000) -Encoding UTF8 -NoNewline

        $status = Get-DoctorMemoryIndexStatus -Roots @($root)

        @($status.alerts | ForEach-Object project) | Should -Contain 'index-only-project'
        @($status.alerts | Where-Object project -eq 'index-only-project').Count | Should -Be 1
    }
}
