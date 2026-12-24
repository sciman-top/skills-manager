#requires -Version 7.0
# 只读快照：把 ZCode 记忆目录整份复制到备份目录，并生成逐文件 SHA256 清单（copy_ok 逐文件核对）。
# 不改源目录。对记忆文件做任何写操作之前先跑它。
# -Dest 必须是尚无 manifest.csv 的目录，避免覆盖上一次备份；-Projects 省略时取全部项目。
param(
    [string[]]$Projects = @(),
    [Parameter(Mandatory)][string]$Dest,
    [string]$Root = (Join-Path $env:USERPROFILE '.zcode\cli\memories\projects')
)
$ErrorActionPreference = 'Stop'
if ($Projects.Count -eq 0) {
    $Projects = @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'memory') -PathType Container } |
        Select-Object -ExpandProperty Name)
}
if (Test-Path -LiteralPath (Join-Path $Dest 'manifest.csv')) { throw "Dest already holds a backup manifest, pick a new directory: $Dest" }
$rows = foreach ($project in $Projects) {
    $src = Join-Path $Root "$project\memory"
    $dst = Join-Path $Dest "$project\memory"
    New-Item -ItemType Directory -Force $dst | Out-Null
    Get-ChildItem -LiteralPath $src -File -Recurse | ForEach-Object {
        $rel = [IO.Path]::GetRelativePath($src, $_.FullName)
        $target = Join-Path $dst $rel
        New-Item -ItemType Directory -Force (Split-Path -Parent $target) | Out-Null
        Copy-Item -LiteralPath $_.FullName -Destination $target -Force
        $sourceHash = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
        $copyHash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
        [pscustomobject]@{ project = $project; file = $rel; bytes = $_.Length; sha256 = $sourceHash; copy_ok = ($sourceHash -eq $copyHash) }
    }
}
$manifest = Join-Path $Dest 'manifest.csv'
$rows | Export-Csv -LiteralPath $manifest -NoTypeInformation -Encoding utf8
$rows | Group-Object project | ForEach-Object {
    '{0}: files={1} bytes={2} copy_mismatch={3}' -f $_.Name, $_.Count, (($_.Group | Measure-Object bytes -Sum).Sum), @($_.Group | Where-Object { -not $_.copy_ok }).Count
}
'manifest=' + $manifest
