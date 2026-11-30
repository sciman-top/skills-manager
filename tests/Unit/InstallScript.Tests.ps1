BeforeAll {
    $ErrorActionPreference = "Stop"

}
Describe "Install script" {
    BeforeAll {
function New-TestFile([string]$Path, [string]$Content = "fixture") {
        $parent = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($Path))
        if (-not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        Set-Content -LiteralPath $Path -Value $Content -Encoding UTF8
    }
function New-InstallFixture([string]$Workspace) {
        New-Item -ItemType Directory -Path $Workspace -Force | Out-Null
        New-TestFile (Join-Path $Workspace "skills.lock.json") "{}"
        New-TestFile (Join-Path $Workspace "build.ps1") @'
$callLog = Join-Path $PSScriptRoot 'calls.log'
Add-Content -LiteralPath $callLog -Value 'build'
exit 0
'@
        New-TestFile (Join-Path $Workspace "skills.ps1") @'
$callLog = Join-Path $PSScriptRoot 'calls.log'
Add-Content -LiteralPath $callLog -Value ("skills " + ($args -join " "))
exit 0
'@
    }
}

    It "Installs for the current user by rebuilding locked sources, optionally syncing MCP, then running doctor" {
        $repoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..\..")).Path
        $installPath = Join-Path $repoRoot "install.ps1"
        $workspace = Join-Path $TestDrive "install-current-user"
        New-InstallFixture $workspace

        & pwsh -NoProfile -ExecutionPolicy Bypass -File $installPath -Root $workspace -Mode CurrentUser -SyncMcp -SkipEnvironmentCheck | Out-Null
        $LASTEXITCODE | Should -Be 0

        $calls = Get-Content -LiteralPath (Join-Path $workspace "calls.log")
        ($calls -join "|") | Should -Be "skills 更新 -Locked|skills 同步MCP|skills doctor --strict"
    }

    It "Supports portable-only validation without applying skills or MCP configuration" {
        $repoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..\..")).Path
        $installPath = Join-Path $repoRoot "install.ps1"
        $workspace = Join-Path $TestDrive "install-portable"
        New-InstallFixture $workspace

        & pwsh -NoProfile -ExecutionPolicy Bypass -File $installPath -Root $workspace -Mode PortableOnly -SyncMcp -SkipEnvironmentCheck | Out-Null
        $LASTEXITCODE | Should -Be 0

        $calls = Get-Content -LiteralPath (Join-Path $workspace "calls.log")
        ($calls -join "|") | Should -Be "build|skills doctor --strict"
    }

    It 'forwards only the explicit host-projection override through the snapshot install path' -ForEach @(
        @{ Override = $false }, @{ Override = $true }
    ) {
        $repoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
        $workspace = Join-Path $TestDrive ('install-snapshot-' + [string]$Override)
        New-InstallFixture $workspace
        $overrideArgs = @('-AllowUnverifiedHostProjection') | Where-Object { $Override }
        $overrideArgs = @($overrideArgs)
        & pwsh -NoProfile -File (Join-Path $repoRoot 'install.ps1') -Root $workspace -Mode CurrentUser -SkipRebuildLocked -SkipEnvironmentCheck @overrideArgs | Out-Null
        $LASTEXITCODE | Should -Be 0
        $expected = if ($Override) { 'build|skills 构建生效 -AllowUnverifiedHostProjection|skills doctor --strict' } else { 'build|skills 构建生效|skills doctor --strict' }
        ((Get-Content -LiteralPath (Join-Path $workspace 'calls.log')) -join '|') | Should -Be $expected
    }

    It "keeps managed-link-only whole-root migration inside the rollback transaction" {
        $repoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..\..")).Path
        $source = Get-Content -LiteralPath (Join-Path $repoRoot 'src\Commands\Install.ps1') -Raw
        $source | Should -Match '(?s)\$migratedWholeRootLink = \$false.*?try \{\s*if \(Test-Path -LiteralPath \$targetRoot'
        $source | Should -Match '(?s)\$migratedWholeRootLink = \$true.*?New-Item -ItemType Directory -Path \$targetRoot'
        $source | Should -Match '(?s)rollback/recovery required'
    }
}
