#requires -Version 7.0
<#
.SYNOPSIS
只读：列出仓库远端分支最近若干提交的 CI 结论，并用「父提交对照」给出归因。
.DESCRIPTION
  绿            最新提交的检查全部通过
  既有红        某项失败在更早的提交上同名同红——与最新提交无关，但说明门禁已失效，须单独立案
  本次引入      父提交上没有这项失败，最新提交上才有
  混合 / 进行中
  查不了        没有 origin、origin 不是 GitHub、或远端不可达（退出码 1；不是「红」）
只查远端（gh api），不读本地分支，未推送的本地提交不会混进来。依赖已登录的 gh。
两个盲区：推送后 check-run 的创建可能延迟几分钟；CI 只由 PR 事件触发的仓（如 skills-manager）在分支提交上没有检查记录，要以已合并 PR 的检查为准。
.EXAMPLE
pwsh -NoProfile -File Get-CiStatus.ps1 -RepoPath D:\CODE\PhysicsVizLab -Commits 6
#>
param(
    [Parameter(Mandatory)][string]$RepoPath,
    [string]$Branch = 'main',
    [int]$Commits = 5,
    [switch]$Json
)
$ErrorActionPreference = 'Stop'

function Invoke-GhJson([string]$ApiPath) {
    # gh 输出 UTF-8，而 zh-CN 控制台默认按 GBK 解码：中文提交信息会把 JSON 弄坏。
    # 只在这次调用期间把解码切成 UTF-8，调完还原，不改用户的控制台设置。
    $previous = [Console]::OutputEncoding
    $switched = $false
    try {
        try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $switched = $true } catch { }
        $text = (gh api $ApiPath 2>$null) -join "`n"
        $code = $LASTEXITCODE
    } finally {
        if ($switched) { [Console]::OutputEncoding = $previous }
    }
    if ($code -ne 0) { throw "gh api exit $code for $ApiPath" }
    $text | ConvertFrom-Json
}

# 「查不了」单行带过并以退出码标出，不让一次多仓巡检中途夭折。
$unavailable = $null
$slug = $null
$rows = @()
$remote = git -C $RepoPath remote get-url origin 2>$null
if ($LASTEXITCODE -ne 0 -or -not $remote) { $unavailable = '没有 origin 远端（仅本地仓）' }
elseif ($remote -notmatch 'github\.com[/:](?<slug>[^/]+/[^/]+?)(?:\.git)?/?$') { $unavailable = "origin 不是 GitHub 远端：$remote" }
else {
    $slug = $Matches.slug
    try {
        # 变量名不能与参数同名：PowerShell 变量不区分大小写，$commits 就是 [int]$Commits。
        $commitList = @(Invoke-GhJson "repos/$slug/commits?sha=$Branch&per_page=$Commits")
        # skipped/neutral 是按条件不跑的作业（如 release），cancelled 另计，都不算失败。
        $failureConclusions = @('failure', 'timed_out', 'action_required', 'startup_failure')
        $rows = @(foreach ($c in $commitList) {
            $runs = @(Invoke-GhJson "repos/$slug/commits/$($c.sha)/check-runs" | Select-Object -ExpandProperty check_runs)
            [pscustomobject]@{
                sha     = $c.sha.Substring(0, 8)
                date    = ([datetime]$c.commit.committer.date).ToLocalTime().ToString('MM-dd HH:mm')
                subject = ($c.commit.message -split "`n")[0]
                failed  = @($runs | Where-Object { $_.status -eq 'completed' -and $_.conclusion -in $failureConclusions } | ForEach-Object { $_.name -replace '\s+', ' ' })
                pending = @($runs | Where-Object { $_.status -ne 'completed' }).Count
                passed  = @($runs | Where-Object { $_.status -eq 'completed' -and $_.conclusion -in @('success', 'skipped', 'neutral') }).Count
            }
        })
        if ($rows.Count -eq 0) { $unavailable = "远端分支 $Branch 上没有提交" }
    } catch { $unavailable = "远端不可达：$($_.Exception.Message)" }
}

$verdict = '查不了'
if (-not $unavailable) {
    $head = $rows[0]
    $older = @($rows | Select-Object -Skip 1)
    $verdict = '绿'
    if ($head.passed + $head.failed.Count + $head.pending -eq 0) { $verdict = '无 CI 检查（若本仓 CI 只由 PR 触发，以已合并 PR 的检查为准）' }
    elseif ($head.failed.Count -eq 0 -and $head.pending -gt 0) { $verdict = '进行中' }
    elseif ($head.failed.Count -gt 0) {
        if ($older.Count -eq 0) { $verdict = '红（未对照父提交，把 -Commits 调到 2 以上）' }
        else {
            # 父提交对照：最新提交的每项失败，在更早提交上是否同名同红。
            $inherited = @($head.failed | Where-Object { $name = $_; @($older | Where-Object { $name -in $_.failed }).Count -gt 0 })
            $fresh = @($head.failed | Where-Object { $_ -notin $inherited })
            if ($fresh.Count -eq 0) {
                $redRows = @($older | Where-Object { @($_.failed | Where-Object { $_ -in $inherited }).Count -gt 0 })
                $verdict = '既有红：至少自 {0} {1} 起（{2}）' -f $redRows[-1].date, $redRows[-1].sha, ($inherited -join '; ')
            }
            elseif ($inherited.Count -eq 0) { $verdict = '本次引入：{0}' -f ($fresh -join '; ') }
            else { $verdict = '混合：既有 {0}；本次新引入 {1}' -f ($inherited -join '; '), ($fresh -join '; ') }
        }
    }
}

$label = if ($slug) { "$slug ($Branch)" } else { "$(Split-Path $RepoPath -Leaf) ($Branch)" }
if ($Json) {
    [ordered]@{ repo = (Split-Path $RepoPath -Leaf); slug = $slug; branch = $Branch; verdict = $verdict; unavailable = $unavailable; commits = $rows } | ConvertTo-Json -Depth 4
} else {
    if ($unavailable) { '{0}  查不了：{1}' -f $label, $unavailable }
    else { '{0}  {1}' -f $label, $verdict }
    foreach ($r in $rows) {
        '{0}  {1}  pass={2} fail={3} pending={4}  {5}' -f $r.sha, $r.date, $r.passed, $r.failed.Count, $r.pending, $r.subject.Substring(0, [Math]::Min(60, $r.subject.Length))
        foreach ($f in $r.failed) { '        failed: ' + $f }
    }
}
if ($unavailable) { exit 1 }
