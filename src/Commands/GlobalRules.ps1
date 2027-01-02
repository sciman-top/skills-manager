function Parse-GlobalRuleOptions([object[]]$Tokens,[ValidateSet('check','plan','apply','rollback')][string]$Mode) {
    $userProfile=[Environment]::GetFolderPath('UserProfile')
    $codexFromEnv=-not[string]::IsNullOrWhiteSpace($env:CODEX_HOME)
    $claudeFromEnv=-not[string]::IsNullOrWhiteSpace($env:CLAUDE_CONFIG_DIR)
    $antigravityDefaultRoot=Join-Path $userProfile '.gemini'
    # WorkBuddy/CodeBuddy has shipped both names for its user config root, and a
    # machine can carry the international (~/.workbuddy-ai) and Chinese
    # (~/.workbuddy) editions side by side. The host resolver picks one, but the
    # rule projection must not: a single-root default left the other edition on
    # stale rules with `global-rules-check` still reporting pass, because it only
    # ever inspected the one root it knew about.
    $workbuddyEnvName = if(-not[string]::IsNullOrWhiteSpace($env:WORKBUDDY_CONFIG_DIR)){'WORKBUDDY_CONFIG_DIR'}elseif(-not[string]::IsNullOrWhiteSpace($env:CODEBUDDY_CONFIG_DIR)){'CODEBUDDY_CONFIG_DIR'}else{''}
    $workbuddyFromEnv = $workbuddyEnvName -ne ''
    $workbuddyDefaultRoot = if($workbuddyFromEnv){if($workbuddyEnvName -eq 'WORKBUDDY_CONFIG_DIR'){$env:WORKBUDDY_CONFIG_DIR}else{$env:CODEBUDDY_CONFIG_DIR}}elseif(Test-Path -LiteralPath (Join-Path $userProfile '.workbuddy-ai') -PathType Container){Join-Path $userProfile '.workbuddy-ai'}elseif(Test-Path -LiteralPath (Join-Path $userProfile '.workbuddy') -PathType Container){Join-Path $userProfile '.workbuddy'}else{Join-Path $userProfile '.codebuddy'}
    # The additional root is discovered, never created, and never overrides an
    # explicit environment or CLI selection: an operator who names one root is
    # addressing that root, and the fix for the silent-gap case must not turn
    # into an unrequested second write.
    # Explicit CLI roots are resolved below, after option parsing, so they can
    # suppress discovery as well as environment selection.
    $workbuddyPeerDiscoveryEnabled = -not$workbuddyFromEnv
    $workbuddyPeerRoot = ''
    if($workbuddyPeerDiscoveryEnabled){
        $peerCandidates = @((Join-Path $userProfile '.workbuddy-ai'), (Join-Path $userProfile '.workbuddy'), (Join-Path $userProfile '.codebuddy')) |
            Where-Object { -not (Test-GlobalRulePathEqual ([IO.Path]::GetFullPath($_)) ([IO.Path]::GetFullPath([string]$workbuddyDefaultRoot))) }
        foreach($peer in $peerCandidates){
            if(-not (Test-Path -LiteralPath $peer -PathType Container)){ continue }
            # Skip a retired legacy ~/.codebuddy directory that no longer has an
            # active CODEBUDDY.md/.mdc file and carries an explicit retired marker.
            if(([IO.Path]::GetFileName($peer) -ieq '.codebuddy') -and
               -not (Test-Path -LiteralPath (Join-Path $peer 'CODEBUDDY.md') -PathType Leaf) -and
               -not (Test-Path -LiteralPath (Join-Path $peer 'CODEBUDDY.mdc') -PathType Leaf) -and
               @(Get-ChildItem -LiteralPath $peer -Filter 'CODEBUDDY.md.retired*' -File -ErrorAction SilentlyContinue).Count -gt 0){
                continue
            }
            $workbuddyPeerRoot = [IO.Path]::GetFullPath($peer); break
        }
    }
    # DeepSeek Harness keeps a single user home. An explicit DSH_HOME wins like
    # CODEX_HOME; otherwise enable by directory existence like Antigravity, so
    # hosts without the harness degrade to no entry.  Do not create a root here.
    $dshFromEnv=-not[string]::IsNullOrWhiteSpace($env:DSH_HOME)
    $dshDefaultRoot=if($dshFromEnv){$env:DSH_HOME}else{Join-Path $userProfile '.dsh'}
    # 默认启用只看宿主根目录是否存在，不依赖已投影文件（宿主重置删除规则文件后可自动重建投影）；
    # CODEBUDDY_CONFIG_DIR 指向不存在目录时由 Resolve-OptionalWorkBuddyGlobalRuleRoot 抛错。
    $antigravityDefaultEnabled=Test-Path -LiteralPath $antigravityDefaultRoot -PathType Container
    $workbuddyDefaultEnabled=$workbuddyFromEnv -or (Test-Path -LiteralPath $workbuddyDefaultRoot -PathType Container)
    $dshDefaultEnabled=$dshFromEnv -or (Test-Path -LiteralPath $dshDefaultRoot -PathType Container)
    $result=[ordered]@{
        repo_root=$Root
        codex_user_root=$(if($codexFromEnv){$env:CODEX_HOME}else{Join-Path $userProfile '.codex'})
        codex_user_root_source=$(if($codexFromEnv){'CODEX_HOME'}else{'default'})
        claude_user_root=$(if($claudeFromEnv){$env:CLAUDE_CONFIG_DIR}else{Join-Path $userProfile '.claude'})
        claude_user_root_source=$(if($claudeFromEnv){'CLAUDE_CONFIG_DIR'}else{'default'})
        zcode_user_root=(Join-Path $userProfile '.zcode')
        zcode_user_root_source='default'
        antigravity_user_root=$(if($antigravityDefaultEnabled){$antigravityDefaultRoot}else{''})
        antigravity_user_root_source=$(if($antigravityDefaultEnabled){'default'}else{'disabled_until_explicit_root'})
        workbuddy_user_root=$(if($workbuddyDefaultEnabled){$workbuddyDefaultRoot}else{''})
        workbuddy_user_root_source=$(if(-not$workbuddyDefaultEnabled){'disabled_until_explicit_root'}elseif($workbuddyFromEnv){$workbuddyEnvName}else{'default'})
        workbuddy_peer_user_root=$workbuddyPeerRoot
        workbuddy_peer_user_root_source=$(if([string]::IsNullOrWhiteSpace($workbuddyPeerRoot)){'not_present'}else{'discovered_peer_of_default'})
        dsh_user_root=$(if($dshDefaultEnabled){$dshDefaultRoot}else{''})
        dsh_user_root_source=$(if(-not$dshDefaultEnabled){'disabled_until_explicit_root'}elseif($dshFromEnv){'DSH_HOME'}else{'default'})
        plan=$null;receipt=$null;token=$null;out_path=$null;json=$false;resume=$false
    }
    for($i=0;$i-lt@($Tokens).Count;$i++){
        $token=[string]$Tokens[$i]
        if($token-eq'--json'){$result.json=$true;continue}
        if($token-eq'--resume'){$result.resume=$true;continue}
        if($token-notin@('--repo-root','--codex-user-root','--claude-user-root','--zcode-user-root','--antigravity-user-root','--workbuddy-user-root','--workbuddy-peer-user-root','--dsh-user-root','--plan','--receipt','--token','--out')){throw('Unknown global-rules-{0} option: {1}'-f$Mode,$token)}
        if($i+1-ge@($Tokens).Count){throw('{0} requires a value.'-f$token)};$i++;$value=[string]$Tokens[$i]
        switch($token){
            '--repo-root'{$result.repo_root=$value}
            '--codex-user-root'{$result.codex_user_root=$value;$result.codex_user_root_source='cli'}
            '--claude-user-root'{$result.claude_user_root=$value;$result.claude_user_root_source='cli'}
            '--zcode-user-root'{$result.zcode_user_root=$value;$result.zcode_user_root_source='cli'}
            '--antigravity-user-root'{$result.antigravity_user_root=$value;$result.antigravity_user_root_source='cli'}
            '--workbuddy-user-root'{$result.workbuddy_user_root=$value;$result.workbuddy_user_root_source='cli';$result.workbuddy_peer_user_root='';$result.workbuddy_peer_user_root_source='not_present'}
            '--workbuddy-peer-user-root'{$result.workbuddy_peer_user_root=$value;$result.workbuddy_peer_user_root_source='cli'}
            '--dsh-user-root'{$result.dsh_user_root=$value;$result.dsh_user_root_source='cli'}
            '--plan'{$result.plan=$value}
            '--receipt'{$result.receipt=$value}
            '--token'{$result.token=$value}
            '--out'{$result.out_path=$value}
        }
    }
    if($result.workbuddy_peer_user_root_source -eq 'cli' -and
       [string]::IsNullOrWhiteSpace([string]$result.workbuddy_user_root)){
        throw '--workbuddy-peer-user-root requires an explicit WorkBuddy primary root.'
    }
    if($result.workbuddy_peer_user_root_source -eq 'cli' -and
       (Test-GlobalRulePathEqual ([IO.Path]::GetFullPath([string]$result.workbuddy_peer_user_root)) ([IO.Path]::GetFullPath([string]$result.workbuddy_user_root)))){
        throw 'WorkBuddy peer root must differ from its primary root.'
    }
    if($Mode-ne'apply'-and$result.resume){throw('--resume is only valid for global-rules-apply.')}
    if($Mode-eq'plan'-and[string]::IsNullOrWhiteSpace($result.out_path)){throw 'global-rules-plan requires --out.'}
    if($Mode-eq'apply'-and(@($result.plan,$result.token,$result.out_path)|Where-Object{[string]::IsNullOrWhiteSpace([string]$_)}).Count-gt0){throw 'global-rules-apply requires --plan, --token, and --out.'}
    if($Mode-eq'rollback'-and(@($result.receipt,$result.token)|Where-Object{[string]::IsNullOrWhiteSpace([string]$_)}).Count-gt0){throw 'global-rules-rollback requires --receipt and --token.'}
    return [pscustomobject]$result
}

function Repair-GlobalRuleApplyTokens([string]$Filter, [object[]]$Tokens) {
    # `-Plan`/`--plan` binds to the top-level script switch before dispatch, so
    # the plan option token never reaches $args while its path arrives as a
    # stray positional between other option values. Re-inject the option right
    # before that stray: apply's grammar is strict `--flag value` pairs, so the
    # first non-flag token outside a value slot is the displaced plan path. A
    # filter-provided plan lands first and reproduces the old front prepend.
    $merged=New-Object System.Collections.Generic.List[string]
    if(-not[string]::IsNullOrWhiteSpace($Filter)){$merged.Add($Filter)|Out-Null}
    foreach($t in @($Tokens)){if($null-ne$t){$merged.Add([string]$t)|Out-Null}}
    $knownFlags=@('--json','--resume')
    $repaired=New-Object System.Collections.Generic.List[string]
    $injected=$false;$expectValue=$false
    foreach($t in $merged){
        if(-not$injected -and -not$expectValue -and -not$t.StartsWith('--')){$repaired.Add('--plan')|Out-Null;$injected=$true}
        $repaired.Add($t)|Out-Null
        if($expectValue){$expectValue=$false}elseif($knownFlags-notcontains$t){$expectValue=$true}
    }
    return ,($repaired.ToArray())
}

function Resolve-GlobalRuleControlPath([string]$Path,[string]$RepoRoot,[switch]$MustExist) {
    $resolved=[IO.Path]::GetFullPath($Path);$repo=[IO.Path]::GetFullPath($RepoRoot)
    $controlRoot=Join-Path $repo 'reports\global-rule-projection';$backupRoot=Join-Path $controlRoot 'backups'
    if(-not(Test-OperationPathWithinRoot $resolved $controlRoot)-or(Test-OperationPathWithinRoot $resolved $backupRoot)){throw 'Global rule plans and receipts must stay below reports/global-rule-projection and outside its backups directory.'}
    if(Test-GlobalRuleProjectionReparsePath $resolved $repo){throw 'Global rule control paths must not cross reparse points.'}
    if($MustExist-and-not[IO.File]::Exists($resolved)){throw('Global rule control input does not exist: {0}'-f$resolved)}
    return $resolved
}

function Resolve-OptionalZCodeGlobalRuleRoot($Options) {
    $candidate = [string]$Options.zcode_user_root
    if (Test-Path -LiteralPath $candidate -PathType Container) {
        return [IO.Path]::GetFullPath($candidate)
    }
    if ($Options.zcode_user_root_source -eq 'cli') {
        throw ('ZCode user root does not exist or is not a directory: {0}' -f $candidate)
    }
    return ''
}

function Resolve-OptionalAntigravityGlobalRuleRoot($Options) {
    $candidate = [string]$Options.antigravity_user_root
    if ([string]::IsNullOrWhiteSpace($candidate)) { return '' }
    if (Test-Path -LiteralPath $candidate -PathType Container) {
        return [IO.Path]::GetFullPath($candidate)
    }
    if ($Options.antigravity_user_root_source -eq 'cli') {
        throw ('Antigravity user root does not exist or is not a directory: {0}' -f $candidate)
    }
    return ''
}

function Resolve-OptionalWorkBuddyGlobalRuleRoot($Options) {
    $candidate = [string]$Options.workbuddy_user_root
    if ([string]::IsNullOrWhiteSpace($candidate)) { return '' }
    if (Test-Path -LiteralPath $candidate -PathType Container) { return [IO.Path]::GetFullPath($candidate) }
    if ($Options.workbuddy_user_root_source -in @('cli','WORKBUDDY_CONFIG_DIR','CODEBUDDY_CONFIG_DIR')) { throw "WorkBuddy user root does not exist or is not a directory: $candidate" }
    return ''
}

function Resolve-OptionalWorkBuddyPeerGlobalRuleRoot($Options) {
    $candidate = [string]$Options.workbuddy_peer_user_root
    if ([string]::IsNullOrWhiteSpace($candidate)) { return '' }
    if (Test-Path -LiteralPath $candidate -PathType Container) { return [IO.Path]::GetFullPath($candidate) }
    if ($Options.workbuddy_peer_user_root_source -eq 'cli') {
        throw "WorkBuddy peer user root does not exist or is not a directory: $candidate"
    }
    return ''
}

function Resolve-OptionalDshGlobalRuleRoot($Options) {
    $candidate = [string]$Options.dsh_user_root
    if ([string]::IsNullOrWhiteSpace($candidate)) { return '' }
    if (Test-Path -LiteralPath $candidate -PathType Container) {
        return [IO.Path]::GetFullPath($candidate)
    }
    if ($Options.dsh_user_root_source -in @('cli','DSH_HOME')) {
        throw ('DSH user root does not exist or is not a directory: {0}' -f $candidate)
    }
    return ''
}

function Get-GlobalRuleRootEnvelope($Options) {
    return [pscustomobject][ordered]@{
        repo_root=[IO.Path]::GetFullPath($Options.repo_root)
        codex_user_root=[IO.Path]::GetFullPath($Options.codex_user_root)
        codex_user_root_source=$Options.codex_user_root_source
        claude_user_root=[IO.Path]::GetFullPath($Options.claude_user_root)
        claude_user_root_source=$Options.claude_user_root_source
        zcode_user_root=(Resolve-OptionalZCodeGlobalRuleRoot $Options)
        zcode_user_root_source=$Options.zcode_user_root_source
        antigravity_user_root=(Resolve-OptionalAntigravityGlobalRuleRoot $Options)
        antigravity_user_root_source=$Options.antigravity_user_root_source
        workbuddy_user_root=(Resolve-OptionalWorkBuddyGlobalRuleRoot $Options)
        workbuddy_user_root_source=$Options.workbuddy_user_root_source
        # A second WorkBuddy edition needs its own projection pass: the engine
        # keys every action, backup and token on the host id, so two targets for
        # one id cannot ride the same plan.
        workbuddy_peer_user_root=(Resolve-OptionalWorkBuddyPeerGlobalRuleRoot $Options)
        workbuddy_peer_user_root_source=$Options.workbuddy_peer_user_root_source
        dsh_user_root=(Resolve-OptionalDshGlobalRuleRoot $Options)
        dsh_user_root_source=$Options.dsh_user_root_source
    }
}

function Invoke-GlobalRuleCommand([ValidateSet('check','plan','apply','rollback')][string]$Mode,[object[]]$Tokens=@()) {
    $options=Parse-GlobalRuleOptions $Tokens $Mode;$roots=Get-GlobalRuleRootEnvelope $options
    $zcodeRoot = [string]$roots.zcode_user_root
    $antigravityRoot = [string]$roots.antigravity_user_root
    $workbuddyRoot = [string]$roots.workbuddy_user_root
    $workbuddyPeerRoot = [string]$roots.workbuddy_peer_user_root
    $dshRoot = [string]$roots.dsh_user_root
    switch($Mode){
        'check'{
            $result=Test-GlobalRuleProjection $options.repo_root $options.codex_user_root $options.claude_user_root $zcodeRoot $antigravityRoot -WorkBuddyUserRoot $workbuddyRoot -DshUserRoot $dshRoot
            # Verify the peer edition with the same source family, so a stale
            # second edition reports drift instead of hiding behind a pass on the
            # root that happened to be first in the default order.
            if(-not[string]::IsNullOrWhiteSpace($workbuddyPeerRoot)){
                $peerResult=Test-GlobalRuleProjection $options.repo_root $options.codex_user_root $options.claude_user_root $zcodeRoot $antigravityRoot -WorkBuddyUserRoot $workbuddyPeerRoot -DshUserRoot $dshRoot
                $mergedFindings=@(@($result.findings) + @($peerResult.findings) | Sort-Object code, path -Unique)
                $result=[pscustomobject][ordered]@{
                    pass=[bool]($peerResult.pass -and $result.pass)
                    findings=@($mergedFindings)
                    observations=@($result.observations)
                    budget=@($result.budget)
                    truth_boundary=$(if($peerResult.pass -and $result.pass){'filesystem_projected_not_host_loaded'}else{'projection_not_verified'})
                    workbuddy_peer_user_root=$workbuddyPeerRoot
                }
            }
            $exit=if($result.pass){0}else{2}
            $envelope=[pscustomobject][ordered]@{schema_version=2;command='global-rules-check';pass=$result.pass;exit_code=$exit;roots=$roots;result=$result;writes=0;provider_calls=0;native_mutations=0}
        }
        'plan'{
            $out=Resolve-GlobalRuleControlPath $options.out_path $options.repo_root
            $plan=New-GlobalRuleProjectionPlan $options.repo_root $options.codex_user_root $options.claude_user_root $zcodeRoot $antigravityRoot -WorkBuddyUserRoot $workbuddyRoot -DshUserRoot $dshRoot
            $peerPlan=$null
            if(-not[string]::IsNullOrWhiteSpace($workbuddyPeerRoot)){
                $peerPlan=New-GlobalRuleProjectionPlan $options.repo_root $options.codex_user_root $options.claude_user_root $zcodeRoot $antigravityRoot -WorkBuddyUserRoot $workbuddyPeerRoot -DshUserRoot $dshRoot
                $peerPlan|Add-Member -NotePropertyName manifest_kind -NotePropertyValue 'peer'
                $peerPlan|Add-Member -NotePropertyName applied_operation_id -NotePropertyValue $plan.operation_id
                $peerPlan|Add-Member -NotePropertyName primary_plan_hash -NotePropertyValue $plan.plan_hash
                $peerPlan|Add-Member -NotePropertyName root_actions -NotePropertyValue ([object[]]@(Get-GlobalRuleActionManifest @($plan.actions)))
            }
            $envelope=[pscustomobject][ordered]@{schema_version=2;command='global-rules-plan';pass=$true;exit_code=0;roots=$roots;plan=$plan;peer_plan=$peerPlan;writes=1;host_writes=0;provider_calls=0;native_mutations=0}
            Write-Utf8FileAtomic -Path $out -Content ($envelope|ConvertTo-Json -Depth 30 -Compress);$exit=0
        }
        'apply'{
            $planPath=Resolve-GlobalRuleControlPath $options.plan $options.repo_root -MustExist;$out=Resolve-GlobalRuleControlPath $options.out_path $options.repo_root
            if(Test-GlobalRulePathEqual $planPath $out){throw 'Global rule apply receipt path must differ from the plan path.'}
            $document=[IO.File]::ReadAllText($planPath)|ConvertFrom-Json;$plan=if($document.command-eq'global-rules-plan'){$document.plan}else{$document}
            $peerPlan=if($document.command-eq'global-rules-plan'){$document.peer_plan}else{$null}
            $backupRoot=Join-Path ([IO.Path]::GetFullPath($options.repo_root)) 'reports\global-rule-projection\backups'
            # The plan document is the exact preview, including its peer-edition
            # target. Apply must not substitute a later-discovered default root
            # that was not part of the preview.
            # A peer landing gets a complete plan-specific receipt. The peer
            # plan's snapshot authenticates the primary binding while its plan
            # actions name the peer target, allowing a peer-only rollback.
            $primaryApplyBinding=Test-GlobalRulePlanBinding $plan $plan.repo_root $plan.codex_user_root $plan.claude_user_root -ZCodeUserRoot $plan.zcode_user_root -AntigravityUserRoot $plan.antigravity_user_root -WorkBuddyUserRoot $plan.workbuddy_user_root -DshUserRoot $plan.dsh_user_root -AllowAppliedTargets:$options.resume
            if(-not$primaryApplyBinding.pass){throw('Global rule plan preview roots are not canonical: {0}'-f(@($primaryApplyBinding.findings.code)-join', '))}
            # Validate caller-supplied CLI roots, token, and receipt state on the
            # primary plan BEFORE writing any peer target so a bad token or
            # mismatched root cannot leave a half-applied peer CODEBUDDY.md on disk.
            $callerPrimaryBinding=Test-GlobalRulePlanBinding $plan $options.repo_root $options.codex_user_root $options.claude_user_root -ZCodeUserRoot $zcodeRoot -AntigravityUserRoot $antigravityRoot -WorkBuddyUserRoot $workbuddyRoot -DshUserRoot $dshRoot -AllowAppliedTargets:$options.resume
            if(-not$callerPrimaryBinding.pass){throw('Global rule apply plan validation failed: {0}'-f(@($callerPrimaryBinding.findings.code)-join', '))}
            if([string]::IsNullOrWhiteSpace($options.token)-or$options.token-cne[string]$plan.apply.required_token){throw 'Global rule apply token does not match the plan.'}
            if($options.resume-and-not(Test-Path -LiteralPath $out)){throw 'Global rule resume requires an existing receipt.'}
            if((Test-Path -LiteralPath $out)-and-not$options.resume){throw 'Global rule apply receipt already exists; use --resume to continue or choose a new receipt path.'}
            $peerReceipt=$null
            $peerReceiptPath=$null
            if($null-ne$peerPlan){
                # Apply the peer plan with the roots serialized in that plan,
                # not the CLI primary. Both were canonical at planning time; the
                # peer plan, however, names its own WorkBuddy target.
                $peerReceiptPath=[IO.Path]::Combine([IO.Path]::GetDirectoryName($out),([IO.Path]::GetFileNameWithoutExtension($out)+'-workbuddy-peer.json'))
                $peerApplyBinding=Test-GlobalRulePlanBinding $peerPlan $peerPlan.repo_root $peerPlan.codex_user_root $peerPlan.claude_user_root -ZCodeUserRoot $peerPlan.zcode_user_root -AntigravityUserRoot $peerPlan.antigravity_user_root -WorkBuddyUserRoot $peerPlan.workbuddy_user_root -DshUserRoot $peerPlan.dsh_user_root
                if(-not$peerApplyBinding.pass){throw('Global rule peer plan preview roots are not canonical: {0}'-f(@($peerApplyBinding.findings.code)-join', '))}
                # The plan document authenticates the primary WorkBuddy binding;
                # its peer plan supplies the independently named peer action.
                $peerReceipt=Invoke-GlobalRuleProjectionApply -Plan $peerPlan -Token $peerPlan.apply.required_token -BackupRoot $backupRoot -ReceiptPath $peerReceiptPath -RepoRoot $peerPlan.repo_root -CodexUserRoot $peerPlan.codex_user_root -ClaudeUserRoot $peerPlan.claude_user_root -ZCodeUserRoot $peerPlan.zcode_user_root -AntigravityUserRoot $peerPlan.antigravity_user_root -WorkBuddyUserRoot $peerPlan.workbuddy_user_root -DshUserRoot $peerPlan.dsh_user_root
            }
            # The plan is the exact preview of both roots. Applying the primary
            # with today's CLI defaults would repeat the command's default-root
            # discovery and could replace a previewed peer instead of landing it.
            $receipt=Invoke-GlobalRuleProjectionApply -Plan $plan -Token $options.token -BackupRoot $backupRoot -ReceiptPath $out -RepoRoot $options.repo_root -CodexUserRoot $options.codex_user_root -ClaudeUserRoot $options.claude_user_root -Resume:$options.resume -ZCodeUserRoot $zcodeRoot -AntigravityUserRoot $antigravityRoot -WorkBuddyUserRoot $workbuddyRoot -DshUserRoot $dshRoot
            $envelope=[pscustomobject][ordered]@{schema_version=2;command='global-rules-apply';pass=$true;exit_code=0;roots=$roots;receipt=$receipt;peer_receipt=$peerReceipt;provider_calls=0;native_mutations=0};$exit=0
        }
        'rollback'{
            $receiptPath=Resolve-GlobalRuleControlPath $options.receipt $options.repo_root -MustExist
            $backupRoot=Join-Path ([IO.Path]::GetFullPath($options.repo_root)) 'reports\global-rule-projection\backups'
            $result=Invoke-GlobalRuleProjectionRollback -ReceiptPath $receiptPath -Token $options.token -RepoRoot $options.repo_root -CodexUserRoot $options.codex_user_root -ClaudeUserRoot $options.claude_user_root -BackupRoot $backupRoot -ZCodeUserRoot $zcodeRoot -AntigravityUserRoot $antigravityRoot -WorkBuddyUserRoot $workbuddyRoot -DshUserRoot $dshRoot
            $envelope=[pscustomobject][ordered]@{schema_version=2;command='global-rules-rollback';pass=$result.pass;exit_code=0;roots=$roots;result=$result;provider_calls=0;native_mutations=0};$exit=0
        }
    }
    $json=$envelope|ConvertTo-Json -Depth 30 -Compress
    $budgetHeadline=if($Mode-eq'check'){
        # host_char_limit 为兼容保留字段；Antigravity 的值是项目 legacy
        # compatibility ceiling，不表示当前宿主硬限或运行版本。
        # Antigravity 摘要取 source usage_ratio 与字符兼容预算压力的较大值。
        $worstHost='';$worstBudgetKind='';$worstPressure=-1.0
        foreach($entry in @($envelope.result.budget)){
            $limit=[int]$entry.host_char_limit
            $p=[double]$entry.usage_ratio
            $budgetKind='source budget'
            if($limit -gt 0 -and [string]$entry.host -eq 'antigravity'){
                $compatibilityPressure=1.0*[int]$entry.chars/$limit
                if($compatibilityPressure -gt $p){$p=$compatibilityPressure;$budgetKind='legacy compatibility budget'}
                elseif($compatibilityPressure -eq $p){$budgetKind='source and legacy compatibility budgets'}
            }
            if($p -gt $worstPressure){$worstPressure=$p;$worstHost=[string]$entry.host;$worstBudgetKind=$budgetKind}
        }
        if($worstPressure -lt 0){''}else{'{0} {1} {2:P1} used' -f $worstHost,$worstBudgetKind,$worstPressure}
    }else{''}
    $summary=switch($Mode){
        'check'{'Global rules check: pass={0}, findings={1}, budget={2}'-f$envelope.pass,@($envelope.result.findings).Count,$budgetHeadline}
        'plan'{'Global rules plan: actions={0}, token={1}'-f@($envelope.plan.actions).Count,$envelope.plan.apply.required_token}
        'apply'{'Global rules apply: writes={0}, boundary={1}'-f$envelope.receipt.writes,$envelope.receipt.truth_boundary}
        'rollback'{'Global rules rollback: writes={0}'-f$envelope.result.writes}
    }
    return [pscustomobject]@{exit_code=$exit;json=[bool]$options.json;output=$(if($options.json){$json}else{$summary});envelope=$envelope}
}
