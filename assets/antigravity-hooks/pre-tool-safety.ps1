# Antigravity PreToolUse deterministic safety guard for run_command.
# Follows ~/.gemini/antigravity/builtin/skills/agy-customizations/docs/hooks.md
#
# Managed asset: source of truth lives in this repo; deploy to
# ~/.gemini/config/hooks/pre-tool-safety.ps1 with
# scripts/deploy-antigravity-hook.ps1 (-Check verifies parity, -Rollback
# restores the newest .bak). Wire-up lives in ~/.gemini/config/hooks.json.
#
# v2.4 (2026-12-06). Changes vs v2.3:
#   - Downgrade all `force_ask` decisions to cache-respecting `ask` (Plan B:
#     keep catastrophic `deny` hard blocks and full audit logging, stop forcing
#     non-rememberable confirmation dialogs under global `command(*)` grants;
#     when `command(*)` is not granted, `ask` allows UI Always-Allow options 2/3).
# v2.3 (2026-12-06). Changes vs v2.2:
#   - Add local user allowlist (~/.gemini/config/hooks/guard-allowlist.txt,
#     overridable via AG_GUARD_ALLOWLIST for tests). Because Antigravity disables
#     UI options 2/3 ("Always Allow") on `force_ask` decisions and `ask` is
#     silently bypassed by global `command(*)`, this provides a controlled
#     permanent-allow channel for exact commands (or explicit `regex:` patterns).
#     Evaluated ONLY right before `force_ask` (zero I/O on normal allow, and
#     NEVER overrides catastrophic `deny`).
# v2.2 (2026-12-05). Changes vs v2.1:
#   - Stop triggering false `unparseable-command` prompts on benign PowerShell
#     syntax/quoting errors (e.g. `\"` inside nested `pwsh -Command "..."` or
#     `node -e "..."`). Antigravity executes `run_command` via `pwsh.exe` using
#     the exact same parser, so syntax-broken commands abort with ParserError
#     without running any statement; deny/ask regexes still scan raw text, and
#     unparseable commands containing obfuscation/encoding markers (`-enc`/
#     `-EncodedCommand`/`FromBase64String`) or unparseable `cmd /c` nesting
#     `pwsh`/`powershell` remain fail-closed (`force_ask`).
#   - Fix `recursive-delete` regex so `-Force`, `-Filter`, `-ErrorAction`, and
#     filename substrings like `foo-rf.txt` no longer match POSIX `rm -fr`.
#   - Fix `Get-DeleteTargets` to handle single-quoted paths, comma-separated
#     path lists, and value-taking common parameters (`-ErrorAction SilentlyContinue`).
#   - Make `git-branch-force-delete` match case-sensitive `-D` only (not safe `-d`).
# v2.1 (2026-12-04). Changes vs v2.0:
#   - Read stdin and write stdout as raw UTF-8 bytes (stripping an optional
#     UTF-8 BOM, fail-closed on invalid UTF-8). On Chinese Windows (CP936),
#     [Console]::In decoded UTF-8 JSON payloads (e.g. non-ASCII lastUserInput)
#     with GBK, consuming closing quotes/escapes and causing ConvertFrom-Json
#     to fail closed on every command in that conversation.
#   - Strip only a single outer pair of braces/quotes when unwrapping
#     ScriptBlock and ExpandableString wrapper arguments so nested `}}` or `""`
#     do not trigger false unparseable-command prompts.
#   - Record `payload-parse-error` rule and error-type note in guard-audit.jsonl.
# v2.0 (2026-12-03). Changes vs v1 (deployed 2026-12-01):
#   - Context-aware downgrades: git destructive ops and recursive deletes are
#     auto-allowed ONLY inside verified scratch scopes (TEMP / AG brain scratch /
#     dirs holding a `.ag-scratch-authorized` marker) or for workspace build
#     artifacts; reparse points (junctions/symlinks) are resolved before any
#     scope decision so a junction cannot fake a scratch path.
#   - New ask rules for dynamic execution (Invoke-Expression, & $var call
#     operator, web-cradle pipes) and machine-scope writes (HKLM/HKU registry,
#     service config, scheduled tasks, power/boot control, machine execution
#     policy). These close v1 fail-open gaps; they are rare in normal coding.
#   - Fail-closed: any unparseable command text or unexpected guard error now
#     force_ask (v1 allowed parse errors and used cache-respecting 'ask' for
#     payload failures, which is silently auto-allowed by command(*) grants).
#   - Expandable-string wrapper payloads are inspected as source text (nested
#     expressions are parseable), removing false force_ask on benign read-only
#     pwsh -Command payloads that use $variables.
#   - Best-effort JSONL audit log at ~/.gemini/config/hooks/guard-audit.jsonl.
# This guard is a confirmation aid, not a sandbox or a complete shell analyser.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$GuardVersion = '2.4-20261206'
# Testability seams: AG_GUARD_AUDIT_LOG and AG_GUARD_ALLOWLIST redirect local
# state files (used by contract tests so runs do not touch real user files).
$AuditLog = if (-not [string]::IsNullOrWhiteSpace($env:AG_GUARD_AUDIT_LOG)) {
    $env:AG_GUARD_AUDIT_LOG
} else {
    Join-Path $HOME '.gemini\config\hooks\guard-audit.jsonl'
}
$AllowlistPath = if (-not [string]::IsNullOrWhiteSpace($env:AG_GUARD_ALLOWLIST)) {
    $env:AG_GUARD_ALLOWLIST
} else {
    Join-Path $HOME '.gemini\config\hooks\guard-allowlist.txt'
}
$script:AuditCmd = ''
$script:AuditCwd = ''

function Write-Audit {
    param([string]$Decision, [string[]]$Rules, [string]$Note = '')
    try {
        if ((Test-Path -LiteralPath $AuditLog) -and ((Get-Item -LiteralPath $AuditLog -ErrorAction Stop).Length -gt 5MB)) {
            Move-Item -LiteralPath $AuditLog ($AuditLog + '.old') -Force -ErrorAction SilentlyContinue
        }
        $cmd = ($script:AuditCmd -replace '\s+', ' ')
        if ($cmd.Length -gt 400) { $cmd = $cmd.Substring(0, 400) }
        $entry = [ordered]@{
            ts = (Get-Date).ToString('o'); version = $GuardVersion
            decision = $Decision; rules = @($Rules); note = $Note
            cmd = $cmd; cwd = $script:AuditCwd
        }
        [IO.File]::AppendAllText($AuditLog, (($entry | ConvertTo-Json -Depth 4 -Compress) + "`n"), [Text.UTF8Encoding]::new($false))
    } catch { }
}

function Read-Utf8Stdin {
    $stdin = [Console]::OpenStandardInput()
    $ms = [IO.MemoryStream]::new()
    try {
        $stdin.CopyTo($ms)
        $bytes = $ms.ToArray()
    } finally {
        $ms.Dispose()
    }
    if ($bytes.Length -eq 0) { return '' }
    $offset = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $offset = 3
    }
    $utf8Strict = [Text.UTF8Encoding]::new($false, $true)
    return $utf8Strict.GetString($bytes, $offset, $bytes.Length - $offset)
}

function Emit-Decision {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('allow', 'ask', 'deny', 'force_ask')][string]$Decision,
        [string]$Reason = '',
        [string[]]$Rules = @(),
        [string]$Note = ''
    )
    Write-Audit -Decision $Decision -Rules $Rules -Note $Note
    $out = [ordered]@{ decision = $Decision }
    if (-not [string]::IsNullOrWhiteSpace($Reason)) { $out.reason = $Reason }
    $jsonOut = ($out | ConvertTo-Json -Depth 4 -Compress) + "`n"
    $outBytes = [Text.UTF8Encoding]::new($false).GetBytes($jsonOut)
    $stdout = [Console]::OpenStandardOutput()
    $stdout.Write($outBytes, 0, $outBytes.Length)
    $stdout.Flush()
    exit 0
}

function Test-UserAllowlist {
    param([string]$Command)
    if ([string]::IsNullOrWhiteSpace($Command) -or [string]::IsNullOrWhiteSpace($AllowlistPath)) { return $null }
    if (-not (Test-Path -LiteralPath $AllowlistPath -PathType Leaf)) { return $null }
    try {
        $lines = [IO.File]::ReadAllLines($AllowlistPath, [Text.UTF8Encoding]::new($false))
    } catch {
        return $null
    }
    $normCmd = ($Command -replace '\s+', ' ').Trim()
    for ($i = 0; $i -lt $lines.Length; $i++) {
        $raw = $lines[$i].Trim()
        if ([string]::IsNullOrWhiteSpace($raw) -or $raw.StartsWith('#')) { continue }
        $lineNo = $i + 1
        if ($raw.StartsWith('regex:', [StringComparison]::OrdinalIgnoreCase)) {
            $pattern = $raw.Substring(6).Trim()
            if ([string]::IsNullOrWhiteSpace($pattern)) { continue }
            try {
                if ([regex]::IsMatch($Command, $pattern, [Text.RegularExpressions.RegexOptions]::IgnoreCase, [TimeSpan]::FromMilliseconds(100))) {
                    return ("regex:L{0}" -f $lineNo)
                }
            } catch { continue }
        } else {
            $expected = if ($raw.StartsWith('exact:', [StringComparison]::OrdinalIgnoreCase)) {
                $raw.Substring(6)
            } else {
                $raw
            }
            $normExpected = ($expected -replace '\s+', ' ').Trim()
            if (-not [string]::IsNullOrWhiteSpace($normExpected) -and
                [string]::Equals($normCmd, $normExpected, [StringComparison]::OrdinalIgnoreCase)) {
                return ("exact:L{0}" -f $lineNo)
            }
        }
    }
    return $null
}

function Emit-ForceAskOrAllowlist {
    param(
        [Parameter(Mandatory = $true)][string]$RuleName,
        [Parameter(Mandatory = $true)][string]$Reason,
        [Parameter(Mandatory = $true)][string]$Command
    )
    $matchTag = Test-UserAllowlist -Command $Command
    if ($matchTag) {
        Emit-Decision -Decision 'allow' -Rules @($RuleName) -Note ("allowlist:{0}" -f $matchTag)
    }
    $hint = ' (To permanently allow this exact command, add it to ~/.gemini/config/hooks/guard-allowlist.txt)'
    Emit-Decision -Decision 'ask' -Rules @($RuleName) -Reason ($Reason + $hint)
}

# ---------- path resolution (reparse-safe) ----------
function Resolve-RealPath {
    param([string]$PathValue, [string]$Base)
    try {
        if ([string]::IsNullOrWhiteSpace($PathValue)) { return $null }
        $v = [Environment]::ExpandEnvironmentVariables($PathValue.Trim().Trim('"'))
        if ($v.Length -ge 1 -and $v[0] -eq '~') {
            $tail = $v.Substring(1).TrimStart('/', '\')
            $v = if ($tail) { Join-Path $HOME $tail } else { $HOME }
        }
        $full = if ([IO.Path]::IsPathRooted($v)) { [IO.Path]::GetFullPath($v) }
                else { [IO.Path]::GetFullPath((Join-Path $Base $v)) }
        $prefix = [IO.Path]::GetPathRoot($full)
        $rest = @($full.Substring($prefix.Length).Split('\') | Where-Object { $_ })
        $cur = $prefix
        foreach ($seg in $rest) {
            $cur = Join-Path $cur $seg
            if (-not (Test-Path -LiteralPath $cur)) { break }
            $item = Get-Item -LiteralPath $cur -Force -ErrorAction Stop
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                $t = $item.ResolveLinkTarget($true)
                if ($null -eq $t) { return $null }
                $cur = $t.FullName
            }
        }
        return $cur
    } catch { return $null }
}

$ArtifactNames = @('node_modules','dist','build','out','bin','obj','target','.next','.nuxt',
    '.turbo','coverage','__pycache__','.pytest_cache','.mypy_cache','.venv','venv','.gradle','vendor')

# Lazily resolved so benign commands pay no path-walk cost.
$script:ScratchRoots = $null
function Get-ScratchRoots {
    if ($null -eq $script:ScratchRoots) {
        $script:ScratchRoots = @()
        foreach ($r in @($env:TEMP, $env:TMP, (Join-Path $HOME '.gemini\antigravity\brain'), (Join-Path $HOME '.gemini\antigravity\scratch'))) {
            if (-not [string]::IsNullOrWhiteSpace($r)) {
                $rr = Resolve-RealPath -PathValue $r -Base $HOME
                if ($rr) { $script:ScratchRoots += $rr.TrimEnd('\') }
            }
        }
    }
    return $script:ScratchRoots
}

function Test-InScratch {
    param([string]$ResolvedPath)
    if (-not $ResolvedPath) { return $false }
    $p = $ResolvedPath.TrimEnd('\')
    foreach ($root in (Get-ScratchRoots)) {
        $rl = $root.ToLowerInvariant()
        if ($p.Length -ge $rl.Length) {
            $head = $p.Substring(0, $rl.Length).ToLowerInvariant()
            if ($head -eq $rl -and ($p.Length -eq $rl.Length -or $p[$rl.Length] -eq '\')) { return $true }
        }
    }
    $probe = $p
    for ($i = 0; $i -lt 5; $i++) {
        if (Test-Path -LiteralPath (Join-Path $probe '.ag-scratch-authorized')) { return $true }
        $parent = Split-Path -Parent $probe
        if (-not $parent -or $parent -eq $probe) { break }
        $probe = $parent
    }
    return $false
}

$script:WorkspaceRaw = @()
$script:Workspaces = $null
function Get-Workspaces {
    if ($null -eq $script:Workspaces) {
        $script:Workspaces = @()
        foreach ($w in $script:WorkspaceRaw) {
            $wr = Resolve-RealPath -PathValue ([string]$w) -Base $HOME
            if ($wr) { $script:Workspaces += $wr.TrimEnd('\') }
            else { $script:Workspaces += ([string]$w).TrimEnd('\') }
        }
    }
    return $script:Workspaces
}

function Test-WorkspaceArtifact {
    param([string]$ResolvedPath)
    foreach ($ws in (Get-Workspaces)) {
        $w = $ws.TrimEnd('\')
        if ($ResolvedPath.Length -gt $w.Length -and
            $ResolvedPath.Substring(0, $w.Length) -eq $w -and $ResolvedPath[$w.Length] -eq '\') {
            $rel = $ResolvedPath.Substring($w.Length + 1)
            foreach ($seg in $rel.Split('\')) {
                if ($ArtifactNames -contains $seg.ToLowerInvariant()) { return $true }
            }
        }
    }
    return $false
}

# Expand tokens whose only dynamic parts are $env:VAR / $HOME. Returns $null
# for anything that stays non-static (arbitrary variables, subexpressions).
function Expand-StaticToken {
    param([string]$Token)
    $t = $Token.Trim('"')
    $parts = [regex]::Split($t, '(\$[A-Za-z_][A-Za-z0-9_]*(?::[A-Za-z_][A-Za-z0-9_]*)?)')
    $sb = ''
    foreach ($part in $parts) {
        if ($part.Length -gt 0 -and $part[0] -eq '$') {
            $name = $part.Substring(1)
            if ($name -match '^env:(.+)$') { $val = [Environment]::GetEnvironmentVariable($Matches[1]) }
            elseif ($name -eq 'HOME') { $val = $HOME }
            else { return $null }
            if ($null -eq $val) { return $null }
            $sb += $val
        } else {
            if ($part -match '[`$(@]') { return $null }
            $sb += $part
        }
    }
    return $sb
}

# ---------- main ----------
try {
    try {
        $rawInput = Read-Utf8Stdin
    } catch {
        $errType = $_.Exception.GetType().Name
        Emit-Decision -Decision 'ask' -Rules @('payload-parse-error') -Note ("stdin-decode:{0}" -f $errType) -Reason 'Safety guard could not parse PreToolUse payload; requires confirmation.'
    }
    if ([string]::IsNullOrWhiteSpace($rawInput)) {
        Emit-Decision -Decision 'allow' -Note 'empty-stdin'
    }
    try {
        $payload = $rawInput | ConvertFrom-Json -Depth 30 -ErrorAction Stop
    } catch {
        $errType = $_.Exception.GetType().Name
        Emit-Decision -Decision 'ask' -Rules @('payload-parse-error') -Note ("json-parse:{0}" -f $errType) -Reason 'Safety guard could not parse PreToolUse payload; requires confirmation.'
    }

    $toolName = ''
    if ($null -ne $payload -and $payload.PSObject.Properties.Match('toolCall').Count -gt 0 -and $null -ne $payload.toolCall) {
        if ($payload.toolCall.PSObject.Properties.Match('name').Count -gt 0) {
            $toolName = [string]$payload.toolCall.name
        }
    }
    if ($toolName -notmatch '(?i)^run_command$') {
        Emit-Decision -Decision 'allow' -Note 'not-run_command'
    }

    $cmd = ''
    if ($payload.toolCall.PSObject.Properties.Match('args').Count -gt 0 -and $null -ne $payload.toolCall.args) {
        foreach ($key in @('CommandLine', 'commandLine', 'command')) {
            if ($payload.toolCall.args.PSObject.Properties.Match($key).Count -gt 0 -and $null -ne $payload.toolCall.args.$key) {
                $cmd = [string]$payload.toolCall.args.$key
                break
            }
        }
    }
    $script:AuditCmd = $cmd
    if ([string]::IsNullOrWhiteSpace($cmd)) {
        Emit-Decision -Decision 'allow' -Note 'empty-command'
    }

    $cwdRaw = ''
    if ($payload.PSObject.Properties.Match('cwd').Count -gt 0 -and $null -ne $payload.cwd) {
        $cwdRaw = [string]$payload.cwd
    }
    $script:AuditCwd = $cwdRaw
    $cwdResolved = Resolve-RealPath -PathValue $cwdRaw -Base $HOME
    if (-not $cwdResolved -and $cwdRaw) { $cwdResolved = $cwdRaw }

    $script:WorkspaceRaw = @()
    if ($payload.PSObject.Properties.Match('workspacePaths').Count -gt 0 -and $null -ne $payload.workspacePaths) {
        $script:WorkspaceRaw = @($payload.workspacePaths | ForEach-Object { [string]$_ })
    }

    # Parse command syntax without evaluating it, unwrapping pwsh/cmd payloads.
    $commandsToInspect = [System.Collections.Generic.List[string]]::new()
    $pending = [System.Collections.Generic.Queue[object]]::new()
    $pending.Enqueue(@{ Text = $cmd; Depth = 0; Source = 'root' })
    $opaqueWrapper = $false
    $unparseable = $false
    $unparseableEvasion = $false
    $dynamicCall = $false
    while ($pending.Count -gt 0) {
        $entry = $pending.Dequeue()
        if ($entry.Depth -gt 4) { $opaqueWrapper = $true; continue }
        $commandsToInspect.Add($entry.Text)
        $parseTokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($entry.Text, [ref]$parseTokens, [ref]$parseErrors)
        $hasParseErrors = $parseErrors.Count -gt 0
        if ($hasParseErrors) {
            $unparseable = $true
            if ($entry.Text -match '(?i)(?:^|\s)-(?:encodedcommand|enc|ec)\b|\bFromBase64String\b') {
                $unparseableEvasion = $true
            }
            elseif ($entry.Source -eq 'cmd' -and $entry.Text -match '(?i)\b(?:pwsh|powershell)(?:\.exe)?\b') {
                $unparseableEvasion = $true
            }
        }
        foreach ($commandAst in $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true)) {
            $commandsToInspect.Add($commandAst.Extent.Text)
            $elements = @($commandAst.CommandElements)
            if (-not $hasParseErrors -and $elements.Count -gt 0) {
                $first = $elements[0]
                if ($first -is [System.Management.Automation.Language.VariableExpressionAst] -or
                    $first -is [System.Management.Automation.Language.ParenExpressionAst]) {
                    $dynamicCall = $true
                }
            }
            $name = $commandAst.GetCommandName()
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            $leafName = ($name -split '[/\\]')[-1]
            $isPowerShell = $leafName -match '^(?i:pwsh|powershell)(?:\.exe)?$'
            $isCmd = $leafName -match '^(?i:cmd)(?:\.exe)?$'
            if (-not ($isPowerShell -or $isCmd)) { continue }
            for ($i = 1; $i -lt $elements.Count; $i++) {
                $flag = $elements[$i].Extent.Text
                $isEncoded = $isPowerShell -and $flag -match '^(?i:-(?:encodedcommand|enc|ec))$'
                $isPayload = ($isPowerShell -and $flag -match '^(?i:-(?:command|c|commandwithargs))$') -or ($isCmd -and $flag -match '^(?i:/[ck])$')
                if (-not ($isEncoded -or $isPayload)) { continue }
                if ($i + 1 -ge $elements.Count) { $opaqueWrapper = $true; break }
                $argument = $elements[$i + 1]
                $text = $null
                if ($argument -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                    $text = $argument.Value
                }
                elseif ($argument -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) {
                    $sbText = $argument.ScriptBlock.Extent.Text
                    $text = if ($sbText.Length -ge 2 -and $sbText[0] -eq '{' -and $sbText[$sbText.Length - 1] -eq '}') {
                        $sbText.Substring(1, $sbText.Length - 2)
                    } else {
                        $sbText
                    }
                }
                elseif ($argument -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) {
                    # Nested expressions are parseable as source text; inspect them.
                    $exText = $argument.Extent.Text
                    $text = if ($exText.Length -ge 2 -and $exText[0] -eq '"' -and $exText[$exText.Length - 1] -eq '"') {
                        $exText.Substring(1, $exText.Length - 2)
                    } else {
                        $exText
                    }
                }
                else {
                    $opaqueWrapper = $true
                    break
                }
                if ($isEncoded) {
                    try { $text = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($text)) }
                    catch { $opaqueWrapper = $true; break }
                }
                elseif ($i + 2 -lt $elements.Count) {
                    # Unquoted cmd /c and pwsh -Command consume the remaining tokens.
                    $text += ' ' + (($elements[($i + 2)..($elements.Count - 1)] | ForEach-Object { $_.Extent.Text }) -join ' ')
                }
                $sourceKind = if ($isCmd) { 'cmd' } else { 'pwsh' }
                $pending.Enqueue(@{ Text = $text; Depth = $entry.Depth + 1; Source = $sourceKind })
                break
            }
        }
    }

    # 1. Catastrophic commands -> hard deny (no downgrade path).
    $denyPatterns = @(
        @{ Name = 'diskpart'; Regex = '(?i)(?:^|[;&|\r\n]\s*)(?:cmd(?:\.exe)?\s+/c\s+)?diskpart(?:\.exe)?(?:\s|$)' },
        @{ Name = 'format-drive'; Regex = '(?i)(?:^|[;&|\r\n]\s*)(?:cmd(?:\.exe)?\s+/c\s+)?format(?:\.com|\.exe)?\s+[a-z]:' },
        @{ Name = 'rm-rf-root'; Regex = '(?i)(?:^|[;&|\r\n]\s*)rm\s+-[a-zA-Z]*r[a-zA-Z]*f[a-zA-Z]*\s+(?:/\s*$|/\*|[a-z]:\\?\s*$|\$home\b|~/?\s*$)' }
    )
    foreach ($rule in $denyPatterns) {
        if (@($commandsToInspect | Where-Object { $_ -match $rule.Regex }).Count -gt 0) {
            Emit-Decision -Decision 'deny' -Rules @($rule.Name) -Reason ("Blocked catastrophic command by PreToolUse guard ({0})." -f $rule.Name)
        }
    }

    # 2. Context helpers for downgrades.
    function Get-GitOpRoot {
        param([string]$Text, [string]$Base)
        # -C is case-sensitive (git -c is a config flag, not a repo switch).
        if ($Text -match '(?:^|\s)-C\s+(?:"([^"]+)"|([^\s;|&\r\n]+))') {
            $p = if ($Matches[1]) { $Matches[1] } else { $Matches[2] }
            return (Resolve-RealPath -PathValue $p -Base $Base)
        }
        return $null
    }
    function Get-DeleteTargets {
        param([string]$Text, [string]$Base)
        $result = @{ Confident = $true; Targets = @() }
        $ms = [regex]::Matches($Text, '(?i)(?:^|[;&|\r\n(]\s*)(?:Remove-Item|ri|del|erase|rd|rmdir|rm)\b(?<args>[^\r\n;&|]*)')
        if ($ms.Count -eq 0) { $result.Confident = $false; return $result }
        $valueParams = '^(?i:-(?:erroraction|ea|warningaction|wa|informationaction|ia|progressaction|errorvariable|ev|warningvariable|wv|informationvariable|iv|outvariable|ov|outbuffer|ob|pipelinevariable|pv|credential))$'
        foreach ($m in $ms) {
            $argstr = $m.Groups['args'].Value
            $tokens = @([regex]::Matches($argstr, '''[^'']*''|"[^"]*"|[^\s,]+') | ForEach-Object { $_.Value.Trim().TrimEnd(',') })
            $skipNext = $false
            foreach ($rawTok in $tokens) {
                if ($skipNext) { $skipNext = $false; continue }
                $isSingleQuoted = $rawTok.StartsWith("'") -and $rawTok.EndsWith("'") -and $rawTok.Length -ge 2
                $tok = if ($isSingleQuoted) { $rawTok.Substring(1, $rawTok.Length - 2) } else { $rawTok.Trim('"') }
                if ([string]::IsNullOrWhiteSpace($tok)) { continue }
                if ($tok -match '^(?i:-path|-literalpath)$') { continue }
                if ($tok -match $valueParams) { $skipNext = $true; continue }
                if ($tok.StartsWith('-') -or $tok -match '^/[a-z]') {
                    if ($tok -match '^(?i:-include|-exclude|-filter|--%)') { $result.Confident = $false }
                    continue
                }
                if ($tok -match '[*?]') { $result.Confident = $false; continue }
                $staticTok = if ($isSingleQuoted) { $tok } else { Expand-StaticToken -Token $tok }
                if (-not $staticTok) { $result.Confident = $false; continue }
                $rp = Resolve-RealPath -PathValue $staticTok -Base $Base
                if (-not $rp) { $result.Confident = $false; continue }
                $result.Targets += @($rp)
            }
        }
        return $result
    }

    # 3. Destructive shell / git variants -> confirmation unless safely scoped.
    $askPatterns = @(
        @{ Name = 'recursive-delete'; Regex = '(?i)(?:^|[;&|\r\n]\s*)(?:Remove-Item|ri|del|erase|rd|rmdir|rm)\b[^\r\n;&|]*\s(?:-r(?:e(?:c(?:u(?:r(?:s(?:e)?)?)?)?)?)?\b|--recursive\b|/s\b|-[fivxd]*r[fivxd]*\b)' },
        @{ Name = 'git-force-push'; Regex = '(?i)\bgit(?:\.exe)?\b[^\r\n;&|]*\bpush\b[^\r\n;&|]*(?:--force\b|--force-with-lease\b|-f\b)' },
        @{ Name = 'git-reset-hard'; Regex = '(?i)\bgit(?:\.exe)?\b[^\r\n;&|]*\breset\b[^\r\n;&|]*--hard\b' },
        @{ Name = 'git-clean-force'; Regex = '(?i)\bgit(?:\.exe)?\b[^\r\n;&|]*\bclean\b[^\r\n;&|]*-[a-zA-Z]*f' },
        @{ Name = 'git-branch-force-delete'; Regex = '(?i)\bgit(?:\.exe)?\b[^\r\n;&|]*\bbranch\b[^\r\n;&|]*\s(?-i:-D)\b' },
        @{ Name = 'git-discard-worktree'; Regex = '(?i)\bgit(?:\.exe)?\b[^\r\n;&|]*\bcheckout\b[^\r\n;&|]*--\s+(?:\.|\*)' },
        @{ Name = 'invoke-expression'; Regex = '(?i)\b(invoke-expression|iex)\b' },
        @{ Name = 'web-cradle'; Regex = '(?i)(downloadstring|downloadfile|(?:curl|wget|invoke-webrequest|invoke-restmethod|iwr)\b[^\r\n;&|]*\|\s*(?:invoke-expression|iex|sh|bash|pwsh|powershell)\b)' },
        @{ Name = 'registry-machine-write'; Regex = '(?i)\breg(?:\.exe)?\s+(?:add|delete|copy|import|load|restore|unload)\b[^\r\n;&|]*\b(hklm|hkey_local_machine|hku|hkey_users)\b' },
        @{ Name = 'service-control'; Regex = '(?i)\bsc(?:\.exe)?\s+(?:config|delete)\b' },
        @{ Name = 'scheduled-task-write'; Regex = '(?i)\bschtasks(?:\.exe)?\s+/(?:create|delete|change)\b' },
        @{ Name = 'power-control'; Regex = '(?i)\b(shutdown(?:\.exe)?\s+/[sr]|restart-computer|stop-computer)\b' },
        @{ Name = 'boot-config'; Regex = '(?i)\bbcdedit\b' },
        @{ Name = 'execution-policy-machine'; Regex = '(?i)\bset-executionpolicy\b[^\r\n;&|]*(localmachine|machinepolicy)' }
    )

    $finalRule = ''
    $downgrades = @()
    foreach ($rule in $askPatterns) {
        foreach ($text in $commandsToInspect) {
            if ($text -notmatch $rule.Regex) { continue }
            $downgraded = $false
            if (($rule.Name -like 'git-*') -and ($rule.Name -ne 'git-force-push')) {
                $root = Get-GitOpRoot -Text $text -Base $cwdResolved
                if (-not $root) { $root = $cwdResolved }
                if ($root -and (Test-InScratch -ResolvedPath $root)) {
                    $downgraded = $true
                    $downgrades += ("{0}:scratch-git({1})" -f $rule.Name, $root)
                }
            }
            elseif ($rule.Name -eq 'recursive-delete') {
                $t = Get-DeleteTargets -Text $text -Base $cwdResolved
                if ($t.Confident -and @($t.Targets).Count -gt 0) {
                    $allSafe = $true
                    foreach ($p in @($t.Targets)) {
                        if (-not (Test-InScratch -ResolvedPath $p) -and -not (Test-WorkspaceArtifact -ResolvedPath $p)) {
                            $allSafe = $false; break
                        }
                    }
                    if ($allSafe) {
                        $downgraded = $true
                        $downgrades += ("{0}:scratch-or-artifact({1})" -f $rule.Name, (@($t.Targets) -join ', '))
                    }
                }
            }
            if (-not $downgraded) {
                $finalRule = $rule.Name
                break
            }
        }
        if ($finalRule) { break }
    }
    if ($finalRule) {
        Emit-ForceAskOrAllowlist -RuleName $finalRule -Reason ("Destructive command detected by PreToolUse guard ({0}); requires confirmation." -f $finalRule) -Command $cmd
    }

    if ($dynamicCall) {
        Emit-ForceAskOrAllowlist -RuleName 'dynamic-invocation' -Reason 'Dynamic command invocation (& $var) could not be resolved statically; requires confirmation.' -Command $cmd
    }
    if ($unparseableEvasion) {
        Emit-ForceAskOrAllowlist -RuleName 'unparseable-command' -Reason 'Command text could not be fully parsed and contains encoded/nested shell markers; requires confirmation.' -Command $cmd
    }
    if ($opaqueWrapper) {
        Emit-ForceAskOrAllowlist -RuleName 'opaque-wrapper' -Reason 'Shell wrapper payload could not be inspected statically; requires confirmation.' -Command $cmd
    }

    if ($downgrades.Count -gt 0) {
        $dgNote = if ($unparseable) { 'scoped-downgrade;unparseable-passthrough' } else { 'scoped-downgrade' }
        Emit-Decision -Decision 'allow' -Rules $downgrades -Note $dgNote
    }
    $allowNote = if ($unparseable) { 'unparseable-passthrough' } else { 'no-match' }
    Emit-Decision -Decision 'allow' -Note $allowNote
}
catch {
    $msg = $_.Exception.Message
    if ($msg -and $msg.Length -gt 160) { $msg = $msg.Substring(0, 160) }
    Emit-Decision -Decision 'ask' -Rules @('guard-error') -Reason ("Safety guard internal error ({0}); requires confirmation." -f $msg)
}
