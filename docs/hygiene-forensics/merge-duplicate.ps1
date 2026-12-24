#requires -Version 7.0
# 索引去重：把同题的重复记忆正文逐字并入保留文件末尾，然后删除重复文件。
# 默认预演，-Apply 才写盘并删除。写盘后自检：被并入文件的正文必须逐字出现在保留文件中。
# 被并入条目的 description 随文件消失：若它含保留条目没有的关键词，先用 set-descriptions.ps1 更新保留条目。
param(
    [Parameter(Mandatory)][string]$MemoryDir,
    [Parameter(Mandatory)][string]$Keep,
    [Parameter(Mandatory)][string]$Merge,
    [string]$MergedOn = (Get-Date).ToString('yyyy-MM-dd'),
    [switch]$Apply
)
$ErrorActionPreference = 'Stop'
$keepPath = Join-Path $MemoryDir "$Keep.md"
$mergePath = Join-Path $MemoryDir "$Merge.md"
foreach ($p in $keepPath, $mergePath) { if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "missing: $p" } }

$keepBytes = [IO.File]::ReadAllBytes($keepPath)
$hadBom = $keepBytes.Length -ge 3 -and $keepBytes[0] -eq 0xEF -and $keepBytes[1] -eq 0xBB -and $keepBytes[2] -eq 0xBF
$offset = if ($hadBom) { 3 } else { 0 }
$keepText = [Text.UTF8Encoding]::new($false).GetString($keepBytes, $offset, $keepBytes.Length - $offset)
$newline = if ($keepText.Contains("`r`n")) { "`r`n" } else { "`n" }

$mergeLines = [regex]::Split([IO.File]::ReadAllText($mergePath), '\r?\n')
if ($mergeLines[0].TrimEnd() -ne '---') { throw 'merge file has no frontmatter' }
$end = -1
for ($k = 1; $k -lt $mergeLines.Count; $k++) { if ($mergeLines[$k].TrimEnd() -eq '---') { $end = $k; break } }
if ($end -lt 1) { throw 'merge frontmatter unterminated' }
$mergeBody = ($mergeLines[($end + 1)..($mergeLines.Count - 1)] -join $newline).Trim()
if ($mergeBody.Length -eq 0) { throw 'merge file has an empty body' }

$header = '---', '', "## 已并入的同题记录（$Merge，$MergedOn 索引去重时逐字并入）", ''
$combined = $keepText.TrimEnd() + $newline + $newline + (($header -join $newline) + $newline + $mergeBody + $newline)

if (-not $Apply) {
    'dry-run  would append {0} body chars from {1}.md into {2}.md, then delete {1}.md (add -Apply to write)' -f $mergeBody.Length, $Merge, $Keep
    return
}

$out = [Text.UTF8Encoding]::new($false).GetBytes($combined)
if ($hadBom) { $out = [byte[]](0xEF, 0xBB, 0xBF) + $out }
[IO.File]::WriteAllBytes($keepPath, $out)

# 证明：被并入文件的正文逐字出现在保留文件中
$after = [IO.File]::ReadAllText($keepPath)
if (-not $after.Contains($mergeBody)) { throw 'verification failed: merged body not found in keep file' }
Remove-Item -LiteralPath $mergePath
'kept={0} (now {1} bytes) merged_and_removed={2} body_chars={3} verified_substring=True' -f $Keep, $out.Length, $Merge, $mergeBody.Length
