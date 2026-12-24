#requires -Version 7.0
# 把旧格式记忆文件机械转换成标准布局：正文前加 [Current Memory]，末尾加 [Memory History]；正文逐字节不动。
# 已是标准布局的文件跳过。转换后自检：去掉两行标记必须与原正文完全一致。
param(
    [Parameter(Mandatory)][string]$MemoryDir,
    [Parameter(Mandatory)][string[]]$Names
)
$ErrorActionPreference = 'Stop'
$utf8 = [Text.UTF8Encoding]::new($false)
$converted = 0
foreach ($name in $Names) {
    $path = Join-Path $MemoryDir "$name.md"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing: $name" }
    $bytes = [IO.File]::ReadAllBytes($path)
    $hadBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $offset = if ($hadBom) { 3 } else { 0 }
    $text = $utf8.GetString($bytes, $offset, $bytes.Length - $offset)
    $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = [regex]::Split($text, '\r?\n')
    if ($lines[0].TrimEnd() -ne '---') { throw "no frontmatter: $name" }
    $end = -1
    for ($k = 1; $k -lt $lines.Count; $k++) { if ($lines[$k].TrimEnd() -eq '---') { $end = $k; break } }
    if ($end -lt 1) { throw "unterminated frontmatter: $name" }
    $body = ($lines[($end + 1)..($lines.Count - 1)] -join $newline)
    if ($body.TrimStart().StartsWith('[Current Memory]')) { "skip (already standard layout): $name"; continue }
    if ($body.Contains('[Current Memory]') -or $body.Contains('[Memory History]')) { throw "unexpected markers inside legacy body: $name" }

    $combined = ($lines[0..$end] -join $newline) + $newline + $newline + '[Current Memory]' + $newline + $body.Trim() + $newline + $newline + '[Memory History]' + $newline
    $out = $utf8.GetBytes($combined)
    if ($hadBom) { $out = [byte[]](0xEF, 0xBB, 0xBF) + $out }
    [IO.File]::WriteAllBytes($path, $out)

    $after = $utf8.GetString([IO.File]::ReadAllBytes($path))
    $afterBody = $after.Substring($after.Length - ($combined.Length - (($lines[0..$end] -join $newline).Length)))
    $stripped = $afterBody.Replace("[Current Memory]$newline", '').Replace("[Memory History]$newline", '').Trim()
    if ($stripped -ne $body.Trim()) { throw "verification failed: body changed for $name" }
    $converted++
    "converted: $name (body {0} chars preserved)" -f $body.Trim().Length
}
"converted=$converted"
