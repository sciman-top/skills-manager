# 六宿主事实的唯一登记点（单一真源）。收编此前散布在
# RuleDiscovery、GlobalRuleProjection、SkillProjection 等处的平行枚举：
# 宿主清单与顺序、全局规则文件名、用户根目录名、显示名。宿主能力、加载
# 语义与各适配器差异留在用点建模，不在注册表内预抽象。
# 新增/退役宿主：在此增删一条 fact，并按 CONTRIBUTING 的宿主触点地图同步
# rules/ 源、skills.json targets 与各宿主适配器。
# 语义说明：
# - verified_on 为仓内宿主契约复核日期（不等同于 rules/global/platforms/*.md 顶部的官方文档/实测日期）。
# - workbuddy 的 root_dir 默认指向国际版 .workbuddy-ai（规则面探测顺序为 .workbuddy-ai > .workbuddy > .codebuddy 并支持 peer 自动发现）；
#   技能投影 targets 当前仅在 skills.json 登记国内版 ~/.workbuddy/skills，两版须视为独立投影根。

function Get-AgentHostFacts {
    return @(
        [pscustomobject]@{ id = 'codex'; display = 'Codex'; label = 'OpenAI ChatGPT Work / Codex App / Codex CLI'; file = 'AGENTS.md'; discovery_files = @('AGENTS.override.md', 'AGENTS.md'); root_dir = '.codex'; contract_version = '2026-10'; verified_on = '2026-12-24'; verification_level = 'repo_verified' }
        [pscustomobject]@{ id = 'claude'; display = 'Claude'; label = 'Claude Code'; file = 'CLAUDE.md'; discovery_files = @('CLAUDE.md'); root_dir = '.claude'; contract_version = '2026-10'; verified_on = '2026-12-24'; verification_level = 'repo_verified' }
        [pscustomobject]@{ id = 'zcode'; display = 'ZCode'; label = 'ZCode / GLM'; file = 'AGENTS.md'; discovery_files = @('AGENTS.md'); root_dir = '.zcode'; contract_version = '2026-10'; verified_on = '2026-12-24'; verification_level = 'repo_verified' }
        [pscustomobject]@{ id = 'antigravity'; display = 'Antigravity'; label = 'Antigravity / Gemini'; file = 'GEMINI.md'; discovery_files = @('GEMINI.md'); root_dir = '.gemini'; contract_version = '2026-10'; verified_on = '2026-12-24'; verification_level = 'repo_verified' }
        [pscustomobject]@{ id = 'workbuddy'; display = 'WorkBuddy'; label = 'WorkBuddy / CodeBuddy'; file = 'CODEBUDDY.md'; discovery_files = @('CODEBUDDY.md', 'CODEBUDDY.mdc'); root_dir = '.workbuddy-ai'; contract_version = '2026-10'; verified_on = '2026-12-24'; verification_level = 'repo_verified' }
        [pscustomobject]@{ id = 'dsh'; display = 'DeepSeek Harness'; label = 'DeepSeek Harness'; file = 'AGENTS.md'; discovery_files = @('AGENTS.md'); root_dir = '.dsh'; contract_version = '2026-11'; verified_on = '2026-12-24'; verification_level = 'repo_verified' }
    )
}

function Get-AgentHostCompatibilityMaxAgeDays {
    # Freshness window (days) for repo-verified host contract declarations.
    return 30
}

function Get-AgentHostCompatibilityStatus {
    [CmdletBinding()]
    param(
        [datetime]$AsOf = (Get-Date),
        [int]$MaxAgeDays = (Get-AgentHostCompatibilityMaxAgeDays)
    )

    if ($MaxAgeDays -lt 0) { throw 'MaxAgeDays must be non-negative.' }
    foreach ($fact in @(Get-AgentHostFacts)) {
        $verifiedOn = $null
        $parseOk = $false
        try {
            # verified_on 是操作者写下的本地日历日期，与 AsOf 按本地日历日
            # 粒度比较。之前的 AssumeUniversal+ToUniversalTime 折算会在
            # UTC+ 时区的当天清晨把同日复验误判为 future。
            $verifiedOn = [datetime]::ParseExact(
                [string]$fact.verified_on,
                'yyyy-MM-dd',
                [Globalization.CultureInfo]::InvariantCulture,
                [Globalization.DateTimeStyles]::AssumeLocal
            )
            $parseOk = $true
        }
        catch { $parseOk = $false }
        $ageDays = $null
        $status = 'missing'
        if ($parseOk) {
            $ageDays = [math]::Floor(($AsOf.Date - $verifiedOn.Date).TotalDays)
            $status = if ($ageDays -lt 0) { 'future' } elseif ($ageDays -le $MaxAgeDays) { 'current' } else { 'stale' }
        }
        [pscustomobject][ordered]@{
            host = [string]$fact.id
            display = [string]$fact.display
            contract_version = [string]$fact.contract_version
            verified_on = [string]$fact.verified_on
            verification_level = [string]$fact.verification_level
            age_days = $ageDays
            status = $status
            host_loaded = $false
            live_accepted = $false
        }
    }
}

function Get-AgentHostIds {
    return @((Get-AgentHostFacts) | ForEach-Object { [string]$_.id })
}

function Get-AgentHostFact([string]$HostName) {
    $fact = @(Get-AgentHostFacts) | Where-Object { $_.id -eq $HostName }
    if (@($fact).Count -eq 0) { throw ("unknown_agent_host: {0}" -f $HostName) }
    return $fact[0]
}

function Get-AgentHostSupportSurface {
    # This is a repository capability declaration, not a host-load or live-task
    # ZCode and DSH consume the shared skills root. DSH has no verified MCP adapter.
    foreach ($fact in @(Get-AgentHostFacts)) {
        [pscustomobject][ordered]@{
            host = [string]$fact.id
            rules_projection = 'supported'
            skill_projection = if ($fact.id -in @('zcode', 'dsh')) { 'shared_agents_root' } else { 'profiled' }
            mcp_projection = if ($fact.id -eq 'dsh') { 'not_verified' } else { 'adapter_available' }
            live_acceptance = 'separate_probe'
        }
    }
}
