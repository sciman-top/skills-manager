#requires -Version 7.0
# 记忆归并：把索引中指定的历史条目移到归档目录，并在 memory/ 生成按主题的指针条目。
# 指针条目的 [Memory History] 逐条保留原描述；正文全文逐字节留在归档目录。默认预演，-Apply 才写盘。
# $GroupsFile 的格式见 groups.example.json；lines 是当前 MEMORY.md 里的行号（从 1 起），跑之前重新量一遍。
# 归档目录放在记忆目录之外（如 ~/.zcode/backup/<日期>-memory-archive/），另写 README 说明恢复方法。
param(
    [Parameter(Mandatory)][string]$MemoryDir,
    [Parameter(Mandatory)][string]$ArchiveDir,
    [Parameter(Mandatory)][string]$GroupsFile,
    [switch]$Apply
)
$ErrorActionPreference = 'Stop'
$utf8 = [Text.UTF8Encoding]::new($false)
$indexPath = Join-Path $MemoryDir 'MEMORY.md'
$lines = [IO.File]::ReadAllLines($indexPath)
$groups = @(Get-Content -LiteralPath $GroupsFile -Raw -Encoding utf8 | ConvertFrom-Json)
$seen = @{}
$movedTotal = 0
$mapping = @()
foreach ($g in $groups) {
    $entries = @(foreach ($n in $g.lines) {
        $line = $lines[$n - 1]
        if ($line -notmatch '^- \[(?<title>[^\]]*)\]\((?<file>[^)]*)\) — (?<desc>.*)$') { throw "line $n does not parse: $line" }
        $file = $Matches.file
        if ($seen.ContainsKey($file)) { throw "file listed twice: $file" }
        $seen[$file] = $g.name
        if (-not (Test-Path -LiteralPath (Join-Path $MemoryDir $file) -PathType Leaf)) { throw "missing memory file: $file" }
        [pscustomobject]@{ title = $Matches.title; file = $file; desc = $Matches.desc }
    })
    $descText = [string]$g.description
    if ([string]::IsNullOrWhiteSpace($descText) -or $descText.Length -gt 200 -or $descText.Contains(': ')) { throw "bad pointer description for $($g.name)" }
    $pointerPath = Join-Path $MemoryDir "$($g.name).md"
    if (Test-Path -LiteralPath $pointerPath) { throw "pointer already exists: $($g.name)" }

    $speed = @(foreach ($e in $entries) {
        $clause = [regex]::Split($e.desc, '[；。]')[0]
        if ($clause.Length -gt 70) { $clause = $clause.Substring(0, 70) + '…' }
        '- {0}｜{1}' -f $e.title, $clause
    })
    $retired = @(foreach ($e in $entries) { '- [retired] {0} — {1}' -f [IO.Path]::GetFileNameWithoutExtension($e.file), $e.desc })
    $content = @(
        '---'
        "name: $($g.name)"
        "description: $descText"
        'metadata:'
        '  type: reference'
        '---'
        ''
        '[Current Memory]'
        [string]$g.note
        ('这些条目的正文逐字节保存在 `{0}`，按文件名取。结论速览（各条原描述首句）：' -f $ArchiveDir)
    ) + $speed + @('', '[Memory History]') + $retired

    '{0,-8} {1}: {2} entries -> 1 pointer (pointer description {3} chars)' -f $(if ($Apply) { 'apply' } else { 'dry-run' }), $g.name, $entries.Count, $descText.Length
    foreach ($e in $entries) {
        '    {0} | {1}' -f $e.file, $e.title
        $mapping += [pscustomobject]@{ group = $g.name; file = $e.file; title = $e.title; description = $e.desc }
    }
    if ($Apply) {
        New-Item -ItemType Directory -Force $ArchiveDir | Out-Null
        foreach ($e in $entries) {
            $target = Join-Path $ArchiveDir $e.file
            if (Test-Path -LiteralPath $target) { throw "archive target exists: $target" }
            Move-Item -LiteralPath (Join-Path $MemoryDir $e.file) -Destination $target
        }
        [IO.File]::WriteAllBytes($pointerPath, $utf8.GetBytes((($content -join "`n") + "`n")))
    }
    $movedTotal += $entries.Count
}
if ($Apply) {
    $mapping | Export-Csv -LiteralPath (Join-Path $ArchiveDir '_archive-manifest.csv') -NoTypeInformation -Encoding utf8
    'moved={0} pointers={1} files_now_in_memory={2}' -f $movedTotal, $groups.Count, @(Get-ChildItem -LiteralPath $MemoryDir -Filter *.md -File | Where-Object Name -ne 'MEMORY.md').Count
}
else {
    'dry-run only: would move {0} files and create {1} pointers' -f $movedTotal, $groups.Count
}
