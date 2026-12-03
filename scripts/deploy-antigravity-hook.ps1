# Deploys the Antigravity PreToolUse safety guard from assets/ to the live
# hooks directory (~/.gemini/config/hooks/). This performs an external write
# to the host directory and requires current-task authorization per AGENTS.md.
#
# Modes:
#   (default)   backup live hook with timestamp, copy source over it, verify hash
#   -Check      read-only parity check between source and live (exit 1 on drift)
#   -Rollback   restore the newest pre-tool-safety.ps1.bak-* backup
[CmdletBinding()]
param(
    [switch]$Check,
    [switch]$Rollback
)
$ErrorActionPreference = 'Stop'

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).ProviderPath
$Source = Join-Path $RepoRoot 'assets\antigravity-hooks\pre-tool-safety.ps1'
$LiveDir = Join-Path $HOME '.gemini\config\hooks'
$Live = Join-Path $LiveDir 'pre-tool-safety.ps1'
$HooksJson = Join-Path $HOME '.gemini\config\hooks.json'

function Get-FileSha256([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

# Parity is judged on EOL-normalized (LF) content: autocrlf checkouts rewrite
# the working tree to CRLF, which is cosmetic for a pwsh script. The pinned
# .gitattributes eol=lf rule keeps the working tree LF on standard machines;
# the normalization is defense in depth for machines with different settings.
function Get-CanonicalSha256([string]$Path) {
    $bytes = [IO.File]::ReadAllBytes($Path)
    $normalized = [Text.Encoding]::UTF8.GetString($bytes).Replace("`r`n", "`n")
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($normalized))) -replace '-', '')
    } finally {
        $sha.Dispose()
    }
}

function Assert-HooksWiring {
    if (-not (Test-Path -LiteralPath $HooksJson)) {
        Write-Warning 'hooks.json is missing; the guard script is deployed but NOT wired. PreToolUse protection is off.'
        return
    }
    $raw = Get-Content -LiteralPath $HooksJson -Raw
    if ($raw -notmatch 'pre-tool-safety\.ps1') {
        Write-Warning 'hooks.json does not reference pre-tool-safety.ps1; verify the safety-guard entry.'
    }
}

if (-not (Test-Path -LiteralPath $Source)) {
    throw ("deploy_source_missing: {0}" -f $Source)
}

if ($Check) {
    if (-not (Test-Path -LiteralPath $Live)) {
        Write-Output 'DRIFT: live hook missing.'
        exit 1
    }
    $sourceSha = Get-CanonicalSha256 $Source
    $liveSha = Get-CanonicalSha256 $Live
    if ($sourceSha -eq $liveSha) {
        Write-Output ("OK: live hook matches source (canonical sha256 {0})" -f $sourceSha)
        Assert-HooksWiring
        exit 0
    }
    Write-Output ("DRIFT: source={0} live={1}" -f $sourceSha, $liveSha)
    exit 1
}

if ($Rollback) {
    $bak = Get-ChildItem -LiteralPath $LiveDir -Filter 'pre-tool-safety.ps1.bak-*' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $bak) {
        throw 'rollback_backup_missing: no pre-tool-safety.ps1.bak-* found.'
    }
    Copy-Item -LiteralPath $bak.FullName -Destination $Live -Force
    Write-Output ("rolled back to {0} (sha256 {1})" -f $bak.Name, (Get-FileSha256 $Live))
    exit 0
}

New-Item -ItemType Directory -Path $LiveDir -Force | Out-Null
if (Test-Path -LiteralPath $Live) {
    $backupPath = "{0}.bak-{1}" -f $Live, (Get-Date -Format 'yyyyMMdd-HHmmss')
    Copy-Item -LiteralPath $Live -Destination $backupPath -Force
    Write-Output ("backup: {0}" -f $backupPath)
}
Copy-Item -LiteralPath $Source -Destination $Live -Force
$sourceSha = Get-FileSha256 $Source
$liveSha = Get-FileSha256 $Live
if ($sourceSha -ne $liveSha) {
    throw ("deploy_hash_mismatch: source={0} live={1}" -f $sourceSha, $liveSha)
}
Write-Output ("deployed: {0} (sha256 {1})" -f $Live, $liveSha)
Assert-HooksWiring
