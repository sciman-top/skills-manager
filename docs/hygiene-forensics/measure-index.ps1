#requires -Version 7.0
# 只读：按 memory/ 下的文件重算"投影索引"（一行一条），对照 200 行 / 25,000 字符上限。
# 标题沿用现有 MEMORY.md 里的生成标题；新文件暂用文件名代替，故字符数略有出入。
param(
    [Parameter(Mandatory)][string]$MemoryDir
)
$ErrorActionPreference = 'Stop'
$indexPath = Join-Path $MemoryDir 'MEMORY.md'
$titles = @{}
$currentChars = 0
$currentLines = 0
if (Test-Path -LiteralPath $indexPath) {
    $current = [IO.File]::ReadAllLines($indexPath)
    $currentLines = $current.Count
    $currentChars = ([IO.File]::ReadAllText($indexPath)).Length
    foreach ($l in $current) { if ($l -match '^- \[(?<title>[^\]]*)\]\((?<file>[^)]*)\)') { $titles[$Matches.file] = $Matches.title } }
}
$rows = foreach ($f in Get-ChildItem -LiteralPath $MemoryDir -Filter *.md -File | Where-Object Name -ne 'MEMORY.md') {
    $lines = [regex]::Split([IO.File]::ReadAllText($f.FullName), '\r?\n')
    $desc = ''
    if ($lines[0].TrimEnd() -eq '---') {
        for ($k = 1; $k -lt $lines.Count; $k++) {
            if ($lines[$k].TrimEnd() -eq '---') { break }
            if ($lines[$k] -match '^description\s*:\s*(.*)$') {
                $desc = $Matches[1].Trim()
                $k2 = $k + 1
                while ($k2 -lt $lines.Count -and $lines[$k2] -match '^[ \t]+\S') { $desc += ' ' + $lines[$k2].Trim(); $k2++ }
                break
            }
        }
    }
    $t = if ($titles.ContainsKey($f.Name)) { $titles[$f.Name] } else { $f.BaseName }
    [pscustomobject]@{ file = $f.Name; title = $t; desc = $desc }
}
$proj = @($rows | ForEach-Object { '- [{0}]({1}) — {2}' -f $_.title, $_.file, $_.desc })
$chars = 16 + 2 + (($proj | Measure-Object Length -Sum).Sum) + $proj.Count
'{0}' -f (Split-Path (Split-Path $MemoryDir -Parent) -Leaf)
'  current index : {0} lines / {1} chars' -f $currentLines, $currentChars
'  projected     : {0} lines / {1} chars | over-200-char lines={2} | empty descriptions={3} | new (untitled) files={4}' -f ($proj.Count + 2), $chars, @($proj | Where-Object Length -gt 200).Count, @($rows | Where-Object { -not $_.desc }).Count, @($rows | Where-Object { -not $titles.ContainsKey($_.file) }).Count
