#requires -Version 7.0
# 把记忆文件 frontmatter 的 description 改写成单行短描述。默认只预演，-Apply 才写盘。
param(
    [Parameter(Mandatory)][string]$MemoryDir,
    [Parameter(Mandatory)][string]$MapFile,
    [switch]$Apply
)
$ErrorActionPreference = 'Stop'
$map = Get-Content -LiteralPath $MapFile -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable
foreach ($name in ($map.Keys | Sort-Object)) {
    $path = Join-Path $MemoryDir "$name.md"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing memory file: $name" }
    $new = [string]$map[$name]
    if ($new.Length -gt 200) { throw "description over 200 chars ($($new.Length)): $name" }
    if ($new -match '[\r\n]' -or $new.Contains(': ') -or $new -match '^[ \t\[{&*#!|>''"%@`]') { throw "unsafe YAML plain scalar: $name" }

    $bytes = [IO.File]::ReadAllBytes($path)
    $hadBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $offset = if ($hadBom) { 3 } else { 0 }
    $text = [Text.UTF8Encoding]::new($false).GetString($bytes, $offset, $bytes.Length - $offset)
    $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = [regex]::Split($text, '\r?\n')
    if ($lines[0].TrimEnd() -ne '---') { throw "no frontmatter: $name" }
    $end = -1
    for ($k = 1; $k -lt $lines.Count; $k++) { if ($lines[$k].TrimEnd() -eq '---') { $end = $k; break } }
    if ($end -lt 1) { throw "unterminated frontmatter: $name" }
    $hits = @()
    for ($k = 1; $k -lt $end; $k++) { if ($lines[$k] -match '^description\s*:') { $hits += $k } }
    if ($hits.Count -ne 1) { throw "expected exactly one description key, found $($hits.Count): $name" }
    $i = $hits[0]
    $j = $i + 1
    while ($j -lt $end -and $lines[$j] -match '^[ \t]+\S') { $j++ }
    $oldLength = (($lines[$i..($j - 1)] -join ' ') -replace '^description\s*:\s*', '').Length
    $updated = @($lines[0..($i - 1)]) + @('description: ' + $new) + @($lines[$j..($lines.Count - 1)])
    if ($Apply) {
        $out = [Text.UTF8Encoding]::new($false).GetBytes(($updated -join $newline))
        if ($hadBom) { $out = [byte[]](0xEF, 0xBB, 0xBF) + $out }
        [IO.File]::WriteAllBytes($path, $out)
    }
    '{0,-8} {1}: {2} -> {3} chars' -f $(if ($Apply) { 'applied' } else { 'dry-run' }), $name, $oldLength, $new.Length
}
