#requires -Version 7.0
[CmdletBinding()]
param(
    [switch]$DryRun
)
    [switch]$NoPr
)

$ErrorActionPreference = 'Stop'
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$entryPath = Join-Path $repoRoot 'skills.ps1'
$gatePath = Join-Path $repoRoot 'scripts\quality\run-local-quality-gates.ps1'
$lockFile = Join-Path $repoRoot '.txn\weekly-skills-update.lock'
$logDirectory = Join-Path $repoRoot 'reports\weekly-skills-update'
$lockHandle = $null
$transcriptStarted = $false

function Invoke-WeeklyNative {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string[]]$Arguments,
        [switch]$Capture
    )

    $global:LASTEXITCODE = 0
    if ($Capture) {
        $output = & $FilePath @Arguments 2>&1 | Out-String
    }
    else {
        & $FilePath @Arguments
        $output = ''
    }
    if ($LASTEXITCODE -ne 0) {
        throw ('Command failed with exit code {0}: {1} {2}' -f $LASTEXITCODE, $FilePath, ($Arguments -join ' '))
    }
    return $output.Trim()
}

function Get-WeeklyTrackedStatus {
    $text = Invoke-WeeklyNative -FilePath 'git' -Arguments @('-C', $repoRoot, 'status', '--porcelain', '--untracked-files=no') -Capture
    return @($text -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

function Write-WeeklyResult([string]$Status, [int]$Changed, [bool]$Persisted, [string]$Reason = '', [string]$Pr = 'skipped', [string]$PrBranch = '') {
    [pscustomobject][ordered]@{
        schema_version = 1
        command = 'weekly-skills-update'
        status = $Status
        changed_sources = $Changed
        persisted = $Persisted
        reason = $Reason
        mcp_mutations = 0
        pushed = $false
        pr = $Pr
        pr_branch = $PrBranch
    } | ConvertTo-Json -Compress | Write-Output
}

try {
    if (-not (Test-Path -LiteralPath $entryPath -PathType Leaf)) { throw "Missing CLI entrypoint: $entryPath" }
    if (-not (Test-Path -LiteralPath $gatePath -PathType Leaf)) { throw "Missing quality gate: $gatePath" }

    New-Item -ItemType Directory -Path (Split-Path -Parent $lockFile) -Force | Out-Null
    try {
        $lockHandle = [IO.File]::Open($lockFile, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    }
    catch [System.IO.IOException] {
        # 仅共享/锁定冲突（Win32 32/33）代表真实并发实例；ACL、只读目录等
        # 其他 IO 失败按原样抛出，避免把排障方向误导成“已有实例在跑”。
        if (($_.Exception.HResult -band 0xFFFF) -in @(32, 33)) { throw 'Another weekly skills update is already running.' }
        throw
    }

    New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
    $logPath = Join-Path $logDirectory ((Get-Date).ToString('yyyyMMdd-HHmmss') + '.log')
    Start-Transcript -LiteralPath $logPath -Force | Out-Null
    $transcriptStarted = $true

    $branch = Invoke-WeeklyNative -FilePath 'git' -Arguments @('-C', $repoRoot, 'symbolic-ref', '--quiet', '--short', 'HEAD') -Capture
    if ($branch -ne 'main') {
        if ($DryRun) { Write-WeeklyResult 'blocked' 0 $false "baseline_branch_mismatch:$branch"; return }
        throw "Weekly update requires branch main; observed: $branch"
    }

    $dirty = @(Get-WeeklyTrackedStatus)
    if ($dirty.Count -gt 0) {
        if ($DryRun) { Write-WeeklyResult 'blocked' 0 $false 'tracked_worktree_dirty'; return }
        throw ('Weekly update requires a clean tracked worktree: {0}' -f ($dirty -join ', '))
    }

    $checkText = Invoke-WeeklyNative -FilePath 'pwsh' -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $entryPath, 'check-updates', '--json') -Capture
    $check = $checkText | ConvertFrom-Json
    if (-not $check.complete) { throw 'Update check incomplete; refusing no_update or apply.' }
    $changed = [int]$check.changed
    if ($DryRun) { Write-WeeklyResult 'dry_run' $changed $false; return }
    if ($changed -eq 0) { Write-WeeklyResult 'no_update' 0 $false; return }

    Invoke-WeeklyNative -FilePath 'pwsh' -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $entryPath, '更新', '-Upgrade') | Out-Null

    $afterUpdate = @(Get-WeeklyTrackedStatus)
    if ($afterUpdate.Count -ne 1 -or $afterUpdate[0] -notmatch '^\s*M\s+skills\.lock\.json$') {
        throw ('Weekly update produced an unexpected tracked write set: {0}' -f ($afterUpdate -join ', '))
    }

    # The write set is only skills.lock.json, so retain the quick build/parity
    # path but request its one relevant verifier explicitly. Running the default
    # quick verifier bundle also scans integrity, config, and scheduler state.
    Invoke-WeeklyNative -FilePath 'pwsh' -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $gatePath, '-Profile', 'quick', '-Verifier', 'lock') | Out-Null
    Invoke-WeeklyNative -FilePath 'git' -Arguments @('-C', $repoRoot, 'add', '--', 'skills.lock.json') | Out-Null
    Invoke-WeeklyNative -FilePath 'git' -Arguments @('-C', $repoRoot, 'diff', '--cached', '--check') | Out-Null
    Invoke-WeeklyNative -FilePath 'git' -Arguments @('-C', $repoRoot, 'commit', '-m', 'chore: 每周更新技能来源锁定') | Out-Null

    $finalStatus = @(Get-WeeklyTrackedStatus)
    if ($finalStatus.Count -ne 0) { throw ('Weekly update did not leave a clean tracked worktree: {0}' -f ($finalStatus -join ', ')) }

    # 2026-12-25 裁决（用户授权）：锁定提交后自动推 weekly-lock/<日期-时分> 分支
    # 并开 PR，供人工审阅 lock diff 后合并与双机同步；不合并、不直接推 main、
    # 不同步 MCP。PR 失败不致命：锁定提交已是本运行的权威产物，状态记入结果。
    $prStatus = 'skipped'
    $prBranchName = ''
    if ($DryRun) {
        $prStatus = 'skipped_dry_run'
    }
    elseif ($NoPr) {
        $prStatus = 'skipped_no_pr'
    }
    else {
        try {
            $prBranchName = 'weekly-lock/' + (Get-Date).ToString('yyyyMMdd-HHmm')
            $prBody = @(
                '## 周更锁定（自动开启）',
                '',
                ('- changed_sources: {0}' -f $changed),
                '- 本 PR 通常仅含 skills.lock.json 变更（若本机 main 领先远端则一并出现）；请审阅上游 diff 后合并，供另一台机器拉取同步。',
                '- 合并不自动触发宿主投影（本机已在更新链内生效）。',
                '',
                'Removed: N/A'
            ) -join "`r`n"
            Invoke-WeeklyNative -FilePath 'git' -Arguments @('-C', $repoRoot, 'push', 'origin', ('HEAD:refs/heads/{0}' -f $prBranchName))
            Invoke-WeeklyNative -FilePath 'gh' -Arguments @('pr', 'create', '--base', 'main', '--head', $prBranchName, '--title', ('chore: 每周更新技能来源锁定 ({0})' -f (Get-Date).ToString('yyyy-MM-dd')), '--body', $prBody)
            $prStatus = 'created'
        }
        catch {
            $prStatus = 'failed'
            Write-Host ('[WARN] weekly PR 步骤失败（锁定提交保留，不影响本机生效）：{0}' -f $_.Exception.Message)
        }
    }
    Write-WeeklyResult 'updated' $changed $true '' $prStatus $prBranchName
}
finally {
    if ($transcriptStarted) { Stop-Transcript | Out-Null }
    if ($null -ne $lockHandle) { $lockHandle.Dispose() }
}
