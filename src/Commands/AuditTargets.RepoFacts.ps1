# 目标仓 repo 扫描与事实采集：多语言/构建系统探测（Add-AuditXxxFacts 系列）、
# 证据/信号/行探测原语、git 状态探测与 New-AuditRepoScan 编排器。从
# AuditTargets.ps1 纯迁移（函数名与实现逐字不变）；配置 CRUD、run 管理、
# needs 合成、coverage 与 profile/receipt 输出留在 AuditTargets.ps1。

function Test-AuditFile([string]$root, [string]$relative) {
    return (Test-Path -LiteralPath (Join-Path $root $relative) -PathType Leaf)
}

function Add-AuditUniqueValue([System.Collections.Generic.List[string]]$items, [string]$value) {
    if ([string]::IsNullOrWhiteSpace($value)) { return }
    if (-not $items.Contains($value)) { $items.Add($value) | Out-Null }
}

function Get-AuditPackageJson([string]$root) {
    $path = Join-Path $root "package.json"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    try { return (Get-ContentUtf8 $path | ConvertFrom-Json) }
    catch { return $null }
}

function Get-AuditPackagePropertyNames($obj, [string]$propertyName) {
    if ($null -eq $obj) { return @() }
    if (-not $obj.PSObject.Properties.Match($propertyName).Count) { return @() }
    $value = $obj.$propertyName
    if ($null -eq $value) { return @() }
    return @($value.PSObject.Properties | ForEach-Object { $_.Name })
}

function Get-AuditPackageScriptNames($pkg) {
    if ($null -eq $pkg) { return @() }
    if (-not $pkg.PSObject.Properties.Match("scripts").Count -or $null -eq $pkg.scripts) { return @() }
    return @($pkg.scripts.PSObject.Properties | ForEach-Object { $_.Name })
}

function Get-AuditRepositoryRelativePath([string]$root, [string]$fullPath) {
    if ([string]::IsNullOrWhiteSpace($root) -or [string]::IsNullOrWhiteSpace($fullPath)) { return $fullPath }
    try {
        $normalizedRoot = [System.IO.Path]::GetFullPath($root).TrimEnd('\', '/')
        $normalizedPath = [System.IO.Path]::GetFullPath($fullPath)
        if ($normalizedPath.StartsWith($normalizedRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $normalizedPath.Substring($normalizedRoot.Length).TrimStart('\', '/').Replace('/', '\')
        }
    }
    catch {
    }
    return $fullPath
}

function Add-AuditCommandsFromText([string]$content, [System.Collections.Generic.List[string]]$buildCommands, [System.Collections.Generic.List[string]]$testCommands) {
    if ([string]::IsNullOrWhiteSpace($content)) { return }
    if ([regex]::IsMatch($content, "(?im)\bdotnet\s+build\b")) { Add-AuditUniqueValue $buildCommands "dotnet build" }
    if ([regex]::IsMatch($content, "(?im)\bdotnet\s+test\b")) { Add-AuditUniqueValue $testCommands "dotnet test" }
    if ([regex]::IsMatch($content, "(?im)\bnpm\s+run\s+build\b")) { Add-AuditUniqueValue $buildCommands "npm run build" }
    if ([regex]::IsMatch($content, "(?im)\bnpm\s+test\b")) { Add-AuditUniqueValue $testCommands "npm test" }
    if ([regex]::IsMatch($content, "(?im)\bpnpm\s+build\b")) { Add-AuditUniqueValue $buildCommands "pnpm build" }
    if ([regex]::IsMatch($content, "(?im)\bpnpm\s+test\b")) { Add-AuditUniqueValue $testCommands "pnpm test" }
    if ([regex]::IsMatch($content, "(?im)\byarn\s+build\b")) { Add-AuditUniqueValue $buildCommands "yarn build" }
    if ([regex]::IsMatch($content, "(?im)\byarn\s+test\b")) { Add-AuditUniqueValue $testCommands "yarn test" }
    if ([regex]::IsMatch($content, "(?im)\buv\s+run\s+pytest\b")) { Add-AuditUniqueValue $testCommands "uv run pytest" }
    if ([regex]::IsMatch($content, "(?im)\bpoetry\s+run\s+pytest\b")) { Add-AuditUniqueValue $testCommands "poetry run pytest" }
    if ([regex]::IsMatch($content, "(?im)\bpytest\b")) { Add-AuditUniqueValue $testCommands "pytest" }
}

function Add-AuditPowerShellFacts([string]$resolvedPath, [System.Collections.Generic.List[string]]$languages, [System.Collections.Generic.List[string]]$buildCommands, [System.Collections.Generic.List[string]]$testCommands, [System.Collections.Generic.List[string]]$notableFiles) {
    $buildPath = Join-Path $resolvedPath "build.ps1"
    if (Test-Path -LiteralPath $buildPath -PathType Leaf) {
        Add-AuditUniqueValue $languages "powershell"
        Add-AuditUniqueValue $buildCommands "pwsh -NoProfile -ExecutionPolicy Bypass -File build.ps1"
        Add-AuditUniqueValue $notableFiles "build.ps1"
    }
    $testPath = Join-Path $resolvedPath "tests\run.ps1"
    if (Test-Path -LiteralPath $testPath -PathType Leaf) {
        Add-AuditUniqueValue $languages "powershell"
        Add-AuditUniqueValue $testCommands "pwsh -NoProfile -ExecutionPolicy Bypass -File tests/run.ps1"
        Add-AuditUniqueValue $notableFiles "tests\run.ps1"
    }
    if (@(Get-ChildItem -LiteralPath $resolvedPath -Filter "*.ps1" -File -ErrorAction SilentlyContinue).Count -gt 0) {
        Add-AuditUniqueValue $languages "powershell"
    }
}

function Add-AuditDocumentedCommandFacts([string]$resolvedPath, [System.Collections.Generic.List[string]]$languages, [System.Collections.Generic.List[string]]$buildCommands, [System.Collections.Generic.List[string]]$testCommands, [System.Collections.Generic.List[string]]$notableFiles) {
    foreach ($relativePath in @("README.md", "AGENTS.md", "CLAUDE.md", "GEMINI.md")) {
        $path = Join-Path $resolvedPath $relativePath
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        try { $content = Get-ContentUtf8 $path }
        catch { continue }
        foreach ($match in [regex]::Matches($content, '`(?<command>(?:pwsh|powershell|python|uv|poetry|pytest|dotnet|npm|pnpm|yarn)\b[^`\r\n]{1,500})`', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
            $command = ([string]$match.Groups["command"].Value).Trim()
            if ([string]::IsNullOrWhiteSpace($command)) { continue }
            if ($command -match "(?i)^(?:pwsh|powershell)(?:\.exe)?\b") { Add-AuditUniqueValue $languages "powershell" }
            if ($command -match "(?i)^(?:python|uv|poetry|pytest)\b") { Add-AuditUniqueValue $languages "python" }
            if ($command -match "(?i)(?:\bbuild(?:\.ps1)?\b|\bpy_compile\b|\bdotnet\s+build\b|\b(?:npm|pnpm|yarn)\s+(?:run\s+)?build\b)") {
                Add-AuditUniqueValue $buildCommands $command
            }
            if ($command -match "(?i)(?:tests?[\\/]run\.ps1\b|\bpytest\b|\bunittest\b|\bdotnet\s+test\b|\b(?:npm|pnpm|yarn)\s+(?:run\s+)?test\b)") {
                Add-AuditUniqueValue $testCommands $command
            }
        }
        Add-AuditUniqueValue $notableFiles $relativePath
    }
}

function Add-AuditCiWorkflowFacts([string]$resolvedPath, [System.Collections.Generic.List[string]]$buildCommands, [System.Collections.Generic.List[string]]$testCommands, [System.Collections.Generic.List[string]]$notableFiles) {
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($fileName in @("azure-pipelines.yml", ".gitlab-ci.yml")) {
        $candidate = Join-Path $resolvedPath $fileName
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            $candidates.Add($candidate) | Out-Null
        }
    }
    $githubWorkflowDir = Join-Path $resolvedPath ".github\workflows"
    if (Test-Path -LiteralPath $githubWorkflowDir -PathType Container) {
        $workflowFiles = @(
            Get-ChildItem -LiteralPath $githubWorkflowDir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in @(".yml", ".yaml") } |
            Select-Object -First 20
        )
        foreach ($wf in $workflowFiles) {
            $candidates.Add($wf.FullName) | Out-Null
        }
    }

    foreach ($filePath in @($candidates)) {
        Add-AuditUniqueValue $notableFiles (Get-AuditRepositoryRelativePath $resolvedPath $filePath)
        try {
            $content = Get-ContentUtf8 $filePath
        }
        catch {
            continue
        }
        Add-AuditCommandsFromText $content $buildCommands $testCommands
    }
}

function Add-AuditPyProjectFacts([string]$resolvedPath, [System.Collections.Generic.List[string]]$frameworks, [System.Collections.Generic.List[string]]$packageManagers, [System.Collections.Generic.List[string]]$buildCommands, [System.Collections.Generic.List[string]]$testCommands, [System.Collections.Generic.List[string]]$notableFiles) {
    $path = Join-Path $resolvedPath "pyproject.toml"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
    Add-AuditUniqueValue $notableFiles "pyproject.toml"
    $content = ""
    try {
        $content = Get-ContentUtf8 $path
    }
    catch {
        return
    }
    if ([regex]::IsMatch($content, "(?im)^\s*\[tool\.poetry\]")) {
        Add-AuditUniqueValue $packageManagers "poetry"
        Add-AuditUniqueValue $buildCommands "poetry build"
    }
    if ([regex]::IsMatch($content, "(?im)^\s*\[tool\.uv\]")) {
        Add-AuditUniqueValue $packageManagers "uv"
        Add-AuditUniqueValue $buildCommands "uv build"
    }
    if ([regex]::IsMatch($content, "(?im)^\s*\[tool\.hatch")) {
        Add-AuditUniqueValue $packageManagers "hatch"
        Add-AuditUniqueValue $buildCommands "hatch build"
    }
    if ([regex]::IsMatch($content, "(?im)^\s*\[tool\.pdm")) {
        Add-AuditUniqueValue $packageManagers "pdm"
        Add-AuditUniqueValue $buildCommands "pdm build"
    }
    if ([regex]::IsMatch($content, "(?i)\bfastapi\b")) { Add-AuditUniqueValue $frameworks "fastapi" }
    if ([regex]::IsMatch($content, "(?i)\bdjango\b")) { Add-AuditUniqueValue $frameworks "django" }
    if ([regex]::IsMatch($content, "(?i)\bflask\b")) { Add-AuditUniqueValue $frameworks "flask" }
    if ([regex]::IsMatch($content, "(?i)\bpytest\b")) { Add-AuditUniqueValue $testCommands "pytest" }
}

function Add-AuditMakefileFacts([string]$resolvedPath, [System.Collections.Generic.List[string]]$buildCommands, [System.Collections.Generic.List[string]]$testCommands, [System.Collections.Generic.List[string]]$notableFiles) {
    foreach ($name in @("Makefile", "makefile", "GNUmakefile")) {
        $path = Join-Path $resolvedPath $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        Add-AuditUniqueValue $notableFiles $name
        $content = ""
        try {
            $content = Get-ContentUtf8 $path
        }
        catch {
            continue
        }
        if ([regex]::IsMatch($content, "(?im)^\s*build\s*:")) { Add-AuditUniqueValue $buildCommands "make build" }
        if ([regex]::IsMatch($content, "(?im)^\s*(test|check)\s*:")) { Add-AuditUniqueValue $testCommands "make test" }
        if ([regex]::IsMatch($content, "(?im)^\s*ci\s*:")) { Add-AuditUniqueValue $testCommands "make ci" }
    }
}

function Add-AuditJavaFacts([string]$resolvedPath, [System.Collections.Generic.List[string]]$languages, [System.Collections.Generic.List[string]]$frameworks, [System.Collections.Generic.List[string]]$packageManagers, [System.Collections.Generic.List[string]]$buildCommands, [System.Collections.Generic.List[string]]$testCommands, [System.Collections.Generic.List[string]]$notableFiles) {
    $pomPath = Join-Path $resolvedPath "pom.xml"
    $gradleCandidates = @("build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts")
    $hasPom = Test-Path -LiteralPath $pomPath -PathType Leaf
    $hasGradle = $false
    foreach ($gradleFile in @($gradleCandidates)) {
        if (Test-Path -LiteralPath (Join-Path $resolvedPath $gradleFile) -PathType Leaf) {
            $hasGradle = $true
            Add-AuditUniqueValue $notableFiles $gradleFile
        }
    }
    if (-not $hasPom -and -not $hasGradle) { return }

    Add-AuditUniqueValue $languages "java"
    if ($hasPom) {
        Add-AuditUniqueValue $notableFiles "pom.xml"
        Add-AuditUniqueValue $packageManagers "maven"
        Add-AuditUniqueValue $buildCommands "mvn -B -DskipTests package"
        Add-AuditUniqueValue $testCommands "mvn -B test"
        try {
            $pomRaw = Get-ContentUtf8 $pomPath
            if ([regex]::IsMatch($pomRaw, "(?i)spring-boot")) { Add-AuditUniqueValue $frameworks "spring-boot" }
            if ([regex]::IsMatch($pomRaw, "(?i)junit")) { Add-AuditUniqueValue $testCommands "mvn -B test" }
        }
        catch {
        }
    }
    if ($hasGradle) {
        Add-AuditUniqueValue $packageManagers "gradle"
        Add-AuditUniqueValue $buildCommands "gradle build"
        Add-AuditUniqueValue $testCommands "gradle test"
        foreach ($gradleFile in @("build.gradle", "build.gradle.kts")) {
            $gradlePath = Join-Path $resolvedPath $gradleFile
            if (-not (Test-Path -LiteralPath $gradlePath -PathType Leaf)) { continue }
            try {
                $gradleRaw = Get-ContentUtf8 $gradlePath
                if ([regex]::IsMatch($gradleRaw, "(?i)spring-boot")) { Add-AuditUniqueValue $frameworks "spring-boot" }
            }
            catch {
            }
        }
    }
    if (Test-Path -LiteralPath (Join-Path $resolvedPath "mvnw") -PathType Leaf) {
        Add-AuditUniqueValue $notableFiles "mvnw"
        Add-AuditUniqueValue $buildCommands "./mvnw -B -DskipTests package"
        Add-AuditUniqueValue $testCommands "./mvnw -B test"
    }
    if (Test-Path -LiteralPath (Join-Path $resolvedPath "gradlew") -PathType Leaf) {
        Add-AuditUniqueValue $notableFiles "gradlew"
        Add-AuditUniqueValue $buildCommands "./gradlew build"
        Add-AuditUniqueValue $testCommands "./gradlew test"
    }
}

function Add-AuditRubyFacts([string]$resolvedPath, [System.Collections.Generic.List[string]]$languages, [System.Collections.Generic.List[string]]$frameworks, [System.Collections.Generic.List[string]]$packageManagers, [System.Collections.Generic.List[string]]$buildCommands, [System.Collections.Generic.List[string]]$testCommands, [System.Collections.Generic.List[string]]$notableFiles) {
    $gemfilePath = Join-Path $resolvedPath "Gemfile"
    $gemspecFiles = @(Get-ChildItem -LiteralPath $resolvedPath -Filter "*.gemspec" -File -ErrorAction SilentlyContinue | Select-Object -First 10)
    $hasGemfile = Test-Path -LiteralPath $gemfilePath -PathType Leaf
    if (-not $hasGemfile -and $gemspecFiles.Count -eq 0) { return }

    Add-AuditUniqueValue $languages "ruby"
    Add-AuditUniqueValue $packageManagers "bundler"
    Add-AuditUniqueValue $buildCommands "bundle install"
    Add-AuditUniqueValue $testCommands "bundle exec rspec"
    if ($hasGemfile) {
        Add-AuditUniqueValue $notableFiles "Gemfile"
        try {
            $gemRaw = Get-ContentUtf8 $gemfilePath
            if ([regex]::IsMatch($gemRaw, "(?i)\brails\b")) { Add-AuditUniqueValue $frameworks "rails" }
            if ([regex]::IsMatch($gemRaw, "(?i)\brspec\b")) { Add-AuditUniqueValue $testCommands "bundle exec rspec" }
            if ([regex]::IsMatch($gemRaw, "(?i)\bminitest\b")) { Add-AuditUniqueValue $testCommands "bundle exec ruby -Itest" }
        }
        catch {
        }
    }
    if (Test-Path -LiteralPath (Join-Path $resolvedPath "Gemfile.lock") -PathType Leaf) {
        Add-AuditUniqueValue $notableFiles "Gemfile.lock"
    }
    if (Test-Path -LiteralPath (Join-Path $resolvedPath "Rakefile") -PathType Leaf) {
        Add-AuditUniqueValue $notableFiles "Rakefile"
        Add-AuditUniqueValue $buildCommands "bundle exec rake build"
    }
    foreach ($gemspec in @($gemspecFiles)) {
        Add-AuditUniqueValue $notableFiles (Get-AuditRepositoryRelativePath $resolvedPath $gemspec.FullName)
    }
}

function Add-AuditPhpFacts([string]$resolvedPath, [System.Collections.Generic.List[string]]$languages, [System.Collections.Generic.List[string]]$frameworks, [System.Collections.Generic.List[string]]$packageManagers, [System.Collections.Generic.List[string]]$buildCommands, [System.Collections.Generic.List[string]]$testCommands, [System.Collections.Generic.List[string]]$notableFiles) {
    $composerPath = Join-Path $resolvedPath "composer.json"
    if (-not (Test-Path -LiteralPath $composerPath -PathType Leaf)) { return }
    Add-AuditUniqueValue $languages "php"
    Add-AuditUniqueValue $packageManagers "composer"
    Add-AuditUniqueValue $notableFiles "composer.json"
    Add-AuditUniqueValue $buildCommands "composer install --no-interaction"
    Add-AuditUniqueValue $testCommands "composer test"
    try {
        $composer = Get-ContentUtf8 $composerPath | ConvertFrom-Json
        $deps = @()
        $deps += Get-AuditPackagePropertyNames $composer "require"
        $deps += Get-AuditPackagePropertyNames $composer "require-dev"
        foreach ($dep in $deps) {
            if ([string]$dep -match "(?i)^laravel/framework$") { Add-AuditUniqueValue $frameworks "laravel" }
            if ([string]$dep -match "(?i)^symfony/") { Add-AuditUniqueValue $frameworks "symfony" }
            if ([string]$dep -match "(?i)^phpunit/phpunit$") { Add-AuditUniqueValue $testCommands "vendor/bin/phpunit" }
        }
        $scripts = Get-AuditPackagePropertyNames $composer "scripts"
        if ($scripts -contains "test") { Add-AuditUniqueValue $testCommands "composer test" }
        if ($scripts -contains "build") { Add-AuditUniqueValue $buildCommands "composer build" }
    }
    catch {
    }
    foreach ($phpunit in @("phpunit.xml", "phpunit.xml.dist")) {
        if (Test-Path -LiteralPath (Join-Path $resolvedPath $phpunit) -PathType Leaf) {
            Add-AuditUniqueValue $notableFiles $phpunit
            Add-AuditUniqueValue $testCommands "vendor/bin/phpunit"
        }
    }
    if (Test-Path -LiteralPath (Join-Path $resolvedPath "composer.lock") -PathType Leaf) {
        Add-AuditUniqueValue $notableFiles "composer.lock"
    }
}

function Add-AuditContainerFacts([string]$resolvedPath, [System.Collections.Generic.List[string]]$frameworks, [System.Collections.Generic.List[string]]$buildCommands, [System.Collections.Generic.List[string]]$notableFiles) {
    $hasContainer = $false
    foreach ($dockerFile in @("Dockerfile", "docker-compose.yml", "docker-compose.yaml", "compose.yml", "compose.yaml")) {
        $path = Join-Path $resolvedPath $dockerFile
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        Add-AuditUniqueValue $notableFiles $dockerFile
        $hasContainer = $true
    }
    if (-not $hasContainer) { return }
    Add-AuditUniqueValue $frameworks "docker"
    Add-AuditUniqueValue $buildCommands "docker build ."
    Add-AuditUniqueValue $buildCommands "docker compose up --build"
}

function Add-AuditMonorepoFacts([string]$resolvedPath, [System.Collections.Generic.List[string]]$frameworks, [System.Collections.Generic.List[string]]$packageManagers, [System.Collections.Generic.List[string]]$buildCommands, [System.Collections.Generic.List[string]]$testCommands, [System.Collections.Generic.List[string]]$notableFiles) {
    if (Test-Path -LiteralPath (Join-Path $resolvedPath "pnpm-workspace.yaml") -PathType Leaf) {
        Add-AuditUniqueValue $notableFiles "pnpm-workspace.yaml"
        Add-AuditUniqueValue $frameworks "monorepo"
        Add-AuditUniqueValue $packageManagers "pnpm"
        Add-AuditUniqueValue $buildCommands "pnpm -r build"
        Add-AuditUniqueValue $testCommands "pnpm -r test"
    }
    if (Test-Path -LiteralPath (Join-Path $resolvedPath "turbo.json") -PathType Leaf) {
        Add-AuditUniqueValue $notableFiles "turbo.json"
        Add-AuditUniqueValue $frameworks "turbo"
        Add-AuditUniqueValue $frameworks "monorepo"
        Add-AuditUniqueValue $buildCommands "npx turbo run build"
        Add-AuditUniqueValue $testCommands "npx turbo run test"
    }
    if (Test-Path -LiteralPath (Join-Path $resolvedPath "nx.json") -PathType Leaf) {
        Add-AuditUniqueValue $notableFiles "nx.json"
        Add-AuditUniqueValue $frameworks "nx"
        Add-AuditUniqueValue $frameworks "monorepo"
        Add-AuditUniqueValue $buildCommands "npx nx run-many -t build"
        Add-AuditUniqueValue $testCommands "npx nx run-many -t test"
    }
    if (Test-Path -LiteralPath (Join-Path $resolvedPath "lerna.json") -PathType Leaf) {
        Add-AuditUniqueValue $notableFiles "lerna.json"
        Add-AuditUniqueValue $frameworks "lerna"
        Add-AuditUniqueValue $frameworks "monorepo"
        Add-AuditUniqueValue $buildCommands "npx lerna run build"
        Add-AuditUniqueValue $testCommands "npx lerna run test"
    }
}

function Get-AuditGeneratedPathSegments([string]$resolvedPath) {
    $cacheKey = [System.IO.Path]::GetFullPath($resolvedPath).TrimEnd('\', '/')
    if ($null -eq $script:AuditGeneratedPathSegmentsCache) { $script:AuditGeneratedPathSegmentsCache = @{} }
    if ($script:AuditGeneratedPathSegmentsCache.ContainsKey($cacheKey)) {
        return @($script:AuditGeneratedPathSegmentsCache[$cacheKey])
    }
    $segments = New-Object System.Collections.Generic.List[string]
    foreach ($name in @(
            '.git', '.runtime', '.worktrees', '.txn', '.agent-build', '.tmp', '.artifacts',
            '.cache', '.pytest_cache', '.next', '.nuxt', '.vite', '.turbo', '.gradle',
            'node_modules', 'vendor', 'imports', 'skills.lib', 'reports', 'artifacts', 'bin', 'obj',
            'dist', 'build', 'out', 'coverage', 'tmp', 'temp', 'target', '__pycache__',
            '.venv', 'venv', 'env'
        )) {
        Add-AuditUniqueValue $segments $name
    }
    $configPath = Join-Path $resolvedPath 'skills.json'
    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        try {
            $cfg = Get-ContentUtf8 $configPath | ConvertFrom-Json
            $managedPath = [string](Get-CfgObjectProperty (Get-CfgObjectProperty $cfg 'skill_projection') 'managed_source_path')
            if (-not [string]::IsNullOrWhiteSpace($managedPath)) {
                $firstSegment = @($managedPath -split '[\\/]' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1)
                if ($firstSegment.Count -eq 1) { Add-AuditUniqueValue $segments ([string]$firstSegment[0]) }
            }
        }
        catch {
            # A malformed local config must not weaken the static generated-path exclusions.
        }
    }
    $resolvedSegments = @($segments.ToArray())
    $script:AuditGeneratedPathSegmentsCache[$cacheKey] = $resolvedSegments
    return @($resolvedSegments)
}

function Get-AuditGitIgnoredPaths([string]$resolvedPath) {
    # A configured target can live below a worktree root, so locate its .git
    # metadata by walking up before asking Git for ignored paths. This keeps
    # non-Git fixtures and folders on the existing filesystem-only path.
    $probePath = [System.IO.Path]::GetFullPath($resolvedPath)
    $isGitWorktree = $false
    while (-not [string]::IsNullOrWhiteSpace($probePath)) {
        if (Test-Path -LiteralPath (Join-Path $probePath '.git')) {
            $isGitWorktree = $true
            break
        }
        $parentPath = [System.IO.Directory]::GetParent($probePath)
        if ($null -eq $parentPath -or $parentPath.FullName -eq $probePath) { break }
        $probePath = $parentPath.FullName
    }
    if (-not $isGitWorktree) { return @() }

    Push-Location $resolvedPath
    try {
        $output = @(Invoke-AuditGitLines @('ls-files', '--others', '--ignored', '--exclude-standard', '--directory', '-z') 'ignored-path listing')
        $raw = -join $output
        if ([string]::IsNullOrEmpty($raw)) { return @() }

        $paths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($entry in $raw.Split([char[]]@([char]0), [System.StringSplitOptions]::RemoveEmptyEntries)) {
            $normalized = $entry.Replace('/', '\')
            while ($normalized.EndsWith('\', [System.StringComparison]::Ordinal)) {
                $normalized = $normalized.Substring(0, $normalized.Length - 1)
            }
            if ($normalized.Length -gt 0) { $null = $paths.Add($normalized) }
        }
        return @($paths)
    }
    finally {
        Pop-Location
    }
}

function Test-AuditGitIgnoredPath([string]$resolvedPath, [string]$fullPath, $ignoredPaths) {
    if ($null -eq $ignoredPaths -or $ignoredPaths.Count -eq 0) { return $false }
    $relativePath = [System.IO.Path]::GetRelativePath($resolvedPath, $fullPath).Replace('/', '\')
    $relativePath = $relativePath.TrimEnd([char[]]@([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar))
    while (-not [string]::IsNullOrEmpty($relativePath) -and $relativePath -ne '.') {
        if ($ignoredPaths.Contains($relativePath)) { return $true }
        $separator = $relativePath.LastIndexOf([System.IO.Path]::DirectorySeparatorChar)
        if ($separator -lt 0) { break }
        $relativePath = $relativePath.Substring(0, $separator)
    }
    return $false
}

function Get-AuditPrunedFiles([string]$resolvedPath, [string]$filter = '*') {
    $ignored = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($segment in @(Get-AuditGeneratedPathSegments $resolvedPath)) { $null = $ignored.Add($segment) }
    # Respect the target repository's own ignore rules before descending. This
    # avoids treating local profiles and third-party/runtime payloads as product
    # evidence, and avoids enumerating their contents altogether.
    $ignoredGitPaths = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($path in @(Get-AuditGitIgnoredPaths $resolvedPath)) { $null = $ignoredGitPaths.Add([string]$path) }
    $pending = [Collections.Generic.Stack[string]]::new()
    $pending.Push($resolvedPath)
    while ($pending.Count -gt 0) {
        $directory = $pending.Pop()
        # Enumerate each directory once, then split files from child directories.
        # Reparse points and ignored directories are pruned before they enter the stack.
        $entries = @(Get-ChildItem -LiteralPath $directory -ErrorAction SilentlyContinue)
        $files = @($entries | Where-Object { -not $_.PSIsContainer -and $_.Name -like $filter -and -not $ignored.Contains($_.Name) })
        if ($ignoredGitPaths.Count -gt 0) {
            $files = @($files | Where-Object { -not (Test-AuditGitIgnoredPath $resolvedPath $_.FullName $ignoredGitPaths) })
        }
        $files
        $children = @($entries | Where-Object { $_.PSIsContainer -and -not $ignored.Contains($_.Name) -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
            Sort-Object Name -Descending)
        if ($ignoredGitPaths.Count -gt 0) {
            $children = @($children | Where-Object { -not (Test-AuditGitIgnoredPath $resolvedPath $_.FullName $ignoredGitPaths) })
        }
        foreach ($child in $children) { $pending.Push($child.FullName) }
    }
}

function Get-AuditTargetFileIndex([string]$resolvedPath) {
    # 每个目标仓只做一次剪枝后的完整文件枚举；源码索引与各 manifest 探测
    # （*.csproj、requirements*.txt 等）共享同一份列表，目录树不再按过滤器
    # 重复遍历。列表为剪枝后的普通文件（含 FullName/Length/Extension）。
    $cacheKey = [System.IO.Path]::GetFullPath($resolvedPath).TrimEnd('\', '/')
    if ($null -eq $script:AuditTargetFileIndexCache) { $script:AuditTargetFileIndexCache = @{} }
    if ($script:AuditTargetFileIndexCache.ContainsKey($cacheKey)) {
        return @($script:AuditTargetFileIndexCache[$cacheKey])
    }
    $result = @(Get-AuditPrunedFiles $resolvedPath)
    $script:AuditTargetFileIndexCache[$cacheKey] = $result
    return @($result)
}

function Get-AuditRecursiveFiles([string]$resolvedPath, [string]$filter, [int]$limit = 40) {
    # Several manifest probes ask for the same bounded recursive listing.  All
    # listings share the single per-target file index and apply the wildcard and
    # limit in memory (case-insensitive, matching the filesystem -Filter
    # semantics these probes were written against), so one scan never walks the
    # tree once per (filter, limit) pair.  The cache is scoped to this scan
    # process; a new scan always observes fresh filesystem state and no evidence
    # semantics change.
    $matches = @(Get-AuditTargetFileIndex $resolvedPath | Where-Object { $_.Name -like $filter })
    return @($matches | Select-Object -First ([Math]::Max(0, $limit)))
}

function Get-AuditSourceFileIndex([string]$resolvedPath) {
    # Source scanning is the hot path.  The filtered index reuses the single
    # per-target file listing so the expensive recursive enumeration is neither
    # repeated per probe nor per extension set.
    $cacheKey = [System.IO.Path]::GetFullPath($resolvedPath).TrimEnd('\', '/')
    if ($null -eq $script:AuditSourceFileIndexCache) { $script:AuditSourceFileIndexCache = @{} }
    if ($script:AuditSourceFileIndexCache.ContainsKey($cacheKey)) {
        return @($script:AuditSourceFileIndexCache[$cacheKey])
    }
    $extensions = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($extension in @('.cs', '.fs', '.vb', '.py', '.js', '.jsx', '.ts', '.tsx', '.java', '.kt', '.go', '.rs', '.rb', '.php', '.ps1')) {
        $null = $extensions.Add($extension)
    }
    $files = New-Object System.Collections.Generic.List[object]
    foreach ($file in @(Get-AuditTargetFileIndex $resolvedPath)) {
        if (-not $extensions.Contains($file.Extension)) { continue }
        $files.Add($file) | Out-Null
    }
    $result = @($files.ToArray() | Sort-Object FullName)
    $script:AuditSourceFileIndexCache[$cacheKey] = $result
    return $result
}

function Get-AuditSourceEvidenceKind([string]$RelativePath) {
    $normalized = ([string]$RelativePath).Replace('/', '\')
    if ($normalized -match '(?i)(^|\\)(tests?|spec|__tests__|testdata)(\\|$)|(test|spec)\.[a-z0-9]+$|(^|\\)test_[^\\]+\.py$|_test\.py$') { return "test" }
    if ($normalized -match '(?i)(^|\\)(examples?|samples?|fixtures?|mocks?|stubs?|benchmarks?|demos?)(\\|$)') { return "non_product_code" }
    if ($normalized -match '(?i)(^|\\)(tools|scripts|build|migrations?)(\\|$)') { return "supporting_code" }
    return "source_code"
}

function Select-AuditBalancedSourceFiles([string]$resolvedPath, [object[]]$Files, [int]$Limit = 600) {
    if ($Limit -le 0 -or @($Files).Count -eq 0) { return @() }
    if (@($Files).Count -le $Limit) { return @($Files) }

    # A lexical prefix can omit entire applications in a large repository.  Round-robin
    # across two-level source areas so a bounded scan remains representative and repeatable.
    $buckets = @{}
    foreach ($file in @($Files | Sort-Object FullName)) {
        $relative = Get-AuditRepositoryRelativePath $resolvedPath $file.FullName
        $segments = @($relative -split '[\\/]' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $directoryCount = [Math]::Max(0, $segments.Count - 1)
        $bucketDepth = [Math]::Min(2, $directoryCount)
        $bucket = if ($bucketDepth -eq 0) { '(root)' } else { ($segments | Select-Object -First $bucketDepth) -join '/' }
        if (-not $buckets.ContainsKey($bucket)) {
            $buckets[$bucket] = New-Object System.Collections.Generic.Queue[object]
        }
        $buckets[$bucket].Enqueue($file)
    }

    $selected = New-Object System.Collections.Generic.List[object]
    $keys = @($buckets.Keys | Sort-Object)
    while ($selected.Count -lt $Limit) {
        $added = $false
        foreach ($key in $keys) {
            $queue = $buckets[$key]
            if ($queue.Count -eq 0) { continue }
            $selected.Add($queue.Dequeue()) | Out-Null
            $added = $true
            if ($selected.Count -ge $Limit) { break }
        }
        if (-not $added) { break }
    }
    return @($selected.ToArray() | Sort-Object FullName)
}

function New-AuditEvidenceStats {
    # 证据条目的 O(1) 记账 sidecar：key 去重集（与旧 "-eq" 大小写不敏感比较
    # 对齐用 OrdinalIgnoreCase）+ group→条数增量计数，替代每次插入时的全表
    # 去重扫描与全表 group 重算。
    # worst* 缓存「当前表内最差槽位」（round 最大、平局取 rank 最高、再取最小
    # 下标）。表满后绝大多数候选不改变任何状态，判定只读该缓存；只有一次替换
    # 改变了 group 计数才置回 -1 重算。
    return [pscustomobject]@{
        evidenceKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        evidenceGroupCounts = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::OrdinalIgnoreCase)
        worstSlot = -1
        worstRound = 0
        worstRank = 0
    }
}

function Add-AuditEvidenceGroupCount($Stats, [string]$Group, [int]$Delta) {
    $value = 0
    if (-not $Stats.evidenceGroupCounts.TryGetValue($Group, [ref]$value)) { $value = 0 }
    $Stats.evidenceGroupCounts[$Group] = $value + $Delta
}

function Get-AuditEvidenceKindRanks {
    if ($null -eq $script:AuditEvidenceKindRanks) {
        $script:AuditEvidenceKindRanks = @{ source_code = 0; test = 1; supporting_code = 2; dependency = 3; project_file = 3; documentation = 4 }
    }
    return $script:AuditEvidenceKindRanks
}

function Add-AuditBoundedEvidence($Evidence, $Item, $Stats = $null, [string]$ItemKey = "") {
    # 淘汰算法与旧实现逐项一致：满 48 条后选「group 轮次最高、平局取 kind 权重
    # 最高（首次出现的最大值）」的受害者替换。$Stats 存在时用增量计数与 key 集
    # 替代全表重算/去重，判定依据（group 计数、rank）数值不变；无 Stats 时保留
    # 旧的全表路径。
    $incomingGroup = '{0}|{1}' -f $Item.target, $Item.kind
    if ($Evidence.Count -lt 48) {
        $Evidence.Add($Item) | Out-Null
        if ($null -ne $Stats) {
            Add-AuditEvidenceGroupCount $Stats $incomingGroup 1
            if ($ItemKey -ne "") { $Stats.evidenceKeys.Add($ItemKey) | Out-Null }
        }
        return
    }
    # Keep representative target/kind groups before retaining more hits from one group.
    $ranks = Get-AuditEvidenceKindRanks
    $incomingRank = if ($ranks.ContainsKey([string]$Item.kind)) { $ranks[[string]$Item.kind] } else { 5 }
    if ($null -ne $Stats) {
        # 表满后每次候选都要找受害者：画像合并阶段单次调用数千次，原先每次都
        # 复制计数表并扫描 48 个槽位。最差槽位只随替换变化，缓存后未入表的
        # 候选是 O(1) 比较，替换后重算一次，选中结果与逐槽扫描逐次一致。
        $counts = $Stats.evidenceGroupCounts
        $incomingRound = [int]$counts[$incomingGroup] + 1
        if ([int]$Stats.worstSlot -lt 0) {
            $worstSlot = 0
            $existing = $Evidence[0]
            $worstRound = [int]$counts[('{0}|{1}' -f $existing.target, $existing.kind)]
            $worstRank = if ($ranks.ContainsKey([string]$existing.kind)) { $ranks[[string]$existing.kind] } else { 5 }
            for ($index = 1; $index -lt $Evidence.Count; $index++) {
                $existing = $Evidence[$index]
                $round = [int]$counts[('{0}|{1}' -f $existing.target, $existing.kind)]
                $rank = if ($ranks.ContainsKey([string]$existing.kind)) { $ranks[[string]$existing.kind] } else { 5 }
                if ($round -gt $worstRound -or ($round -eq $worstRound -and $rank -gt $worstRank)) {
                    $worstSlot = $index
                    $worstRound = $round
                    $worstRank = $rank
                }
            }
            $Stats.worstSlot = $worstSlot
            $Stats.worstRound = $worstRound
            $Stats.worstRank = $worstRank
        }
        $victim = -1
        if ([int]$Stats.worstRound -gt $incomingRound -or ([int]$Stats.worstRound -eq $incomingRound -and [int]$Stats.worstRank -gt $incomingRank)) { $victim = [int]$Stats.worstSlot }
        if ($victim -ge 0) {
            $existing = $Evidence[$victim]
            Add-AuditEvidenceGroupCount $Stats ('{0}|{1}' -f $existing.target, $existing.kind) -1
            Add-AuditEvidenceGroupCount $Stats $incomingGroup 1
            if ($ItemKey -ne "") {
                $Stats.evidenceKeys.Add($ItemKey) | Out-Null
                $victimKey = "{0}|{1}|{2}|{3}" -f [string]$existing.kind, [string]$existing.path, [string]$existing.signal, [string]$existing.target
                $Stats.evidenceKeys.Remove($victimKey) | Out-Null
            }
            $Evidence[$victim] = $Item
            $Stats.worstSlot = -1
        }
        elseif ($ItemKey -ne "") {
            # 未入表的候选不能留在去重集，否则后续同 key 候选会被提前跳过而偏离旧语义。
            $Stats.evidenceKeys.Remove($ItemKey) | Out-Null
        }
        return
    }
    $counts = @{}
    foreach ($existing in $Evidence) {
        $group = '{0}|{1}' -f $existing.target, $existing.kind
        $counts[$group] = [int]$counts[$group] + 1
    }
    $incomingRound = [int]$counts[$incomingGroup] + 1
    $victim = -1
    $worstRound = $incomingRound
    $worstRank = $incomingRank
    for ($index = 0; $index -lt $Evidence.Count; $index++) {
        $existing = $Evidence[$index]
        $group = '{0}|{1}' -f $existing.target, $existing.kind
        $round = [int]$counts[$group]
        $rank = if ($ranks.ContainsKey([string]$existing.kind)) { $ranks[[string]$existing.kind] } else { 5 }
        if ($round -gt $worstRound -or ($round -eq $worstRound -and $rank -gt $worstRank)) {
            $victim = $index
            $worstRound = $round
            $worstRank = $rank
        }
    }
    if ($victim -ge 0) {
        $Evidence[$victim] = $Item
    }
}

function Add-AuditArtifactEvidence {
    param(
        $Accumulator,
        [string]$Artifact,
        [string]$Action,
        [string]$Kind,
        [string]$Path,
        [string]$Signal,
        [string]$Target = ""
    )
    if ($null -eq $Accumulator -or [string]::IsNullOrWhiteSpace($Artifact) -or [string]::IsNullOrWhiteSpace($Action)) { return }
    $artifactKey = $Artifact.Trim().ToLowerInvariant()
    $actionKey = $Action.Trim().ToLowerInvariant()
    if (-not $Accumulator.ContainsKey($artifactKey)) {
        $Accumulator[$artifactKey] = [pscustomobject]@{
            artifact = $artifactKey
            actions = New-Object System.Collections.Generic.List[string]
            evidence = New-Object System.Collections.Generic.List[object]
            targets = New-Object System.Collections.Generic.List[string]
            stats = New-AuditEvidenceStats
        }
    }
    $entry = $Accumulator[$artifactKey]
    Add-AuditUniqueValue $entry.actions $actionKey
    if (-not [string]::IsNullOrWhiteSpace($Target)) { Add-AuditUniqueValue $entry.targets $Target.Trim() }
    $evidenceKey = "{0}|{1}|{2}|{3}" -f $Kind, $Path, $Signal, $Target
    if ($entry.stats.evidenceKeys.Contains($evidenceKey)) { return }
    $evidence = [ordered]@{
        kind = $Kind
        path = $Path
        signal = $Signal
        # 写入时就带上动作：signal 只在工件侧编码 "{artifact}:{action}@{loc}"，
        # 需求侧是 "{domain}:{subject}@{loc}" 根本不含动作。让下游从 signal
        # 反推会把 domain 或工件名当成动作（实测 16/16 画像全部错配）。
        action = $actionKey
    }
    if (-not [string]::IsNullOrWhiteSpace($Target)) { $evidence.target = $Target.Trim() }
    Add-AuditBoundedEvidence $entry.evidence ([pscustomobject]$evidence) $entry.stats $evidenceKey
}

function Get-AuditArtifactConfidence($entry) {
    $kinds = @($entry.evidence | ForEach-Object { [string]$_.kind })
    if (@($kinds | Where-Object { $_ -in @("source_code", "supporting_code") }).Count -gt 0) { return "high" }
    if (@($kinds | Where-Object { $_ -eq "test" }).Count -gt 0) { return "medium" }
    if (@($kinds | Where-Object { $_ -eq "dependency" }).Count -gt 0) { return "medium" }
    return "low"
}

function Get-AuditArtifactEvidenceStatus($entry) {
    $kinds = @($entry.evidence | ForEach-Object { [string]$_.kind })
    if (@($kinds | Where-Object { $_ -in @("source_code", "supporting_code") }).Count -gt 0) { return "implemented" }
    if (@($kinds | Where-Object { $_ -eq "test" }).Count -gt 0) { return "test_covered" }
    if (@($kinds | Where-Object { $_ -eq "dependency" }).Count -gt 0) { return "dependency_indicated" }
    return "documented"
}

function ConvertTo-AuditArtifactCapabilityArray($Accumulator) {
    if ($null -eq $Accumulator) { return @() }
    $result = New-Object System.Collections.Generic.List[object]
    foreach ($entry in @($Accumulator.Values | Sort-Object artifact)) {
        $result.Add([pscustomobject]([ordered]@{
                    artifact = [string]$entry.artifact
                    actions = @($entry.actions | Sort-Object)
                    confidence = Get-AuditArtifactConfidence $entry
                    evidence_status = Get-AuditArtifactEvidenceStatus $entry
                    targets = @($entry.targets | Sort-Object)
                    evidence = @($entry.evidence.ToArray())
                })) | Out-Null
    }
    return @($result.ToArray())
}

function Add-AuditRequirementEvidence {
    param(
        $Accumulator,
        [string]$Domain,
        [string]$Subject,
        [string]$Action,
        [string]$Kind,
        [string]$Path,
        [string]$Signal,
        [string]$Target = ""
    )
    if ($null -eq $Accumulator -or [string]::IsNullOrWhiteSpace($Domain) -or [string]::IsNullOrWhiteSpace($Subject) -or [string]::IsNullOrWhiteSpace($Action)) { return }
    $domainKey = $Domain.Trim().ToLowerInvariant()
    $subjectKey = $Subject.Trim().ToLowerInvariant()
    $key = "{0}|{1}" -f $domainKey, $subjectKey
    if (-not $Accumulator.ContainsKey($key)) {
        $Accumulator[$key] = [pscustomobject]@{
            domain = $domainKey
            subject = $subjectKey
            actions = New-Object System.Collections.Generic.List[string]
            evidence = New-Object System.Collections.Generic.List[object]
            targets = New-Object System.Collections.Generic.List[string]
            stats = New-AuditEvidenceStats
        }
    }
    $entry = $Accumulator[$key]
    Add-AuditUniqueValue $entry.actions $Action.Trim().ToLowerInvariant()
    if (-not [string]::IsNullOrWhiteSpace($Target)) { Add-AuditUniqueValue $entry.targets $Target.Trim() }
    $evidenceKey = "{0}|{1}|{2}|{3}" -f $Kind, $Path, $Signal, $Target
    if ($entry.stats.evidenceKeys.Contains($evidenceKey)) { return }
    $evidence = [ordered]@{
        kind = $Kind
        path = $Path
        signal = $Signal
        # 与工件侧同理：需求 signal 是 "{domain}:{subject}@{loc}"，不含动作。
        # 下游若从 signal 前缀回退只会得到 domain，必须由写入方显式携带。
        action = $Action.Trim().ToLowerInvariant()
    }
    if (-not [string]::IsNullOrWhiteSpace($Target)) { $evidence.target = $Target.Trim() }
    Add-AuditBoundedEvidence $entry.evidence ([pscustomobject]$evidence) $entry.stats $evidenceKey
}

function Get-AuditRequirementSignalConfidence($entry) {
    $kinds = @($entry.evidence | ForEach-Object { [string]$_.kind })
    if (@($kinds | Where-Object { $_ -in @("source_code", "supporting_code") }).Count -gt 0) { return "high" }
    if (@($kinds | Where-Object { $_ -eq "test" }).Count -gt 0) { return "medium" }
    if (@($kinds | Where-Object { $_ -in @("dependency", "project_file") }).Count -gt 0) { return "medium" }
    return "low"
}

function Get-AuditRequirementSignalStatus($entry) {
    $kinds = @($entry.evidence | ForEach-Object { [string]$_.kind })
    if (@($kinds | Where-Object { $_ -in @("source_code", "supporting_code") }).Count -gt 0) { return "implemented" }
    if (@($kinds | Where-Object { $_ -eq "test" }).Count -gt 0) { return "test_covered" }
    if (@($kinds | Where-Object { $_ -in @("dependency", "project_file") }).Count -gt 0) { return "dependency_indicated" }
    return "documented"
}

function ConvertTo-AuditRequirementSignalArray($Accumulator) {
    if ($null -eq $Accumulator) { return @() }
    $result = New-Object System.Collections.Generic.List[object]
    foreach ($entry in @($Accumulator.Values | Sort-Object domain, subject)) {
        $result.Add([pscustomobject]([ordered]@{
                    domain = [string]$entry.domain
                    subject = [string]$entry.subject
                    actions = @($entry.actions | Sort-Object)
                    confidence = Get-AuditRequirementSignalConfidence $entry
                    evidence_status = Get-AuditRequirementSignalStatus $entry
                    targets = @($entry.targets | Sort-Object)
                    evidence = @($entry.evidence.ToArray())
                })) | Out-Null
    }
    return @($result.ToArray())
}

function Test-AuditScannerSelfFile([string]$RelativePath) {
    # When a configured target IS this repository, the scanner's own sources and
    # fixtures describe signal vocabulary; they must not become target evidence.
    $normalized = ([string]$RelativePath).Replace('/', '\')
    return [regex]::IsMatch($normalized, '(?i)(^|\\)src\\Commands\\AuditTargets(\.[^\\]+)?\.ps1$') -or
        [regex]::IsMatch($normalized, '(?i)(^|\\)src\\Application\\CapabilityInventory\.ps1$') -or
        [regex]::IsMatch($normalized, '(?i)(^|\\)tests\\(Unit|E2E)\\(AuditTargets[^\\]*|SkillAudit[^\\]*|CapabilityInventory[^\\]*|ReadOnlyCli[^\\]*)\.Tests\.ps1$')
}

function Test-AuditSelfRepository([string]$ResolvedPath) {
    # The scanner's own test suite exercises the scanner with format names; those
    # strings describe the tool, not the target's product capabilities. Only a
    # repository carrying all three of these markers counts as this tool.
    foreach ($relative in @('skills.ps1', 'build.ps1', 'src\Commands\AuditTargets.ps1')) {
        if (-not (Test-Path -LiteralPath (Join-Path $ResolvedPath $relative) -PathType Leaf)) { return $false }
    }
    return $true
}

function Test-AuditSelfUsageSurface([string]$RelativePath) {
    # The CLI usage text lives in this file and names format examples (for instance
    # "docx pdf" as filter arguments). It describes the tool's syntax, not a product need.
    $normalized = ([string]$RelativePath).Replace('/', '\')
    return [regex]::IsMatch($normalized, '(?i)(^|\\)src\\Commands\\Utils\.ps1$')
}

function Test-AuditSelfReferentialAnalysisFile([string]$Content) {
    if ([string]::IsNullOrWhiteSpace($Content)) { return $false }
    # 大文件上四条静态正则各自建立/查缓存并逐条扫描全文；先在
    # OrdinalIgnoreCase 下排除不可能命中的文件。只作快速否定预筛，
    # 原正则仍是最终裁决。
    if ($Content.IndexOf("Add-AuditArtifactFactsFromText", [StringComparison]::OrdinalIgnoreCase) -ge 0 -and
        $Content.IndexOf("Add-AuditRequirementFactsFromText", [StringComparison]::OrdinalIgnoreCase) -ge 0) {
        $definesBothExtractors = [regex]::IsMatch($Content, "(?i)function\s+Add-AuditArtifactFactsFromText\b") -and
            [regex]::IsMatch($Content, "(?i)function\s+Add-AuditRequirementFactsFromText\b")
        if ($definesBothExtractors) { return $true }
    }
    if ($Content.IndexOf("New-AuditRepoScan", [StringComparison]::OrdinalIgnoreCase) -lt 0 -or
        $Content.IndexOf("Set-ContentUtf8", [StringComparison]::OrdinalIgnoreCase) -lt 0 -or
        ($Content.IndexOf("artifact_capabilities", [StringComparison]::OrdinalIgnoreCase) -lt 0 -and
            $Content.IndexOf("requirement_signals", [StringComparison]::OrdinalIgnoreCase) -lt 0)) {
        return $false
    }

    # Fixture code for the scanner describes hypothetical target repositories.  It is
    # evidence about the scanner, not a capability supplied by the scanned target.
    return [regex]::IsMatch($Content, "(?i)\bNew-AuditRepoScan\b") -and
        [regex]::IsMatch($Content, "(?i)\bSet-ContentUtf8\b") -and
        [regex]::IsMatch($Content, "(?i)\b(?:artifact_capabilities|requirement_signals)\b")
}

function Split-AuditLines([string]$Content) {
    # 与 [regex]::Split($Content, "\r?\n") 逐元素等价，但不为一次按行切分付
    # 正则开销（8 仓 184k 行实测 142 ms -> 17 ms）。'\r?\n' 只认 LF 与 CRLF：
    # 按 '\n' 切再剥行尾 '\r' 得到同样的行数组，单独 '\r' 在两种实现下都不
    # 断行，空行也一并保留，因此行号与证据位置不变。
    if ([string]::IsNullOrEmpty($Content)) { return @('') }
    $split = $Content.Split([char[]]@([char]10), [System.StringSplitOptions]::None)
    # 只有被 '\n' 终止的段才可能带 CRLF 的 '\r'；末段没有 '\n' 收尾，
    # 它自身末尾的 '\r' 是普通字符（'\r?\n' 不把孤立的 '\r' 当分隔符）。
    # 因此只在非末段剥 '\r'——对末段剥会把 "a\r" 错切成 "a"。
    $lastIndex = $split.Length - 1
    for ($index = 0; $index -lt $lastIndex; $index++) {
        $line = $split[$index]
        if ($line.Length -gt 0 -and $line[$line.Length - 1] -eq [char]13) {
            $split[$index] = $line.Substring(0, $line.Length - 1)
        }
    }
    # 直接返回数组：单元素时会被管道解包成裸字符串，调用方的 $lines[0]
    # 就退化成「字符串的第 0 个字符」——单行文件因此丢失全部证据。调用方
    # 一律用 @() 重新收集，与 [regex]::Split 的数组形态保持一致。
    return $split
}

function Get-AuditRequirementSignalTable {
    # 行级热循环里静态 IsMatch 会与其余 pattern 在 15-slot Regex 缓存中互相
    # 驱逐而反复重解析；固定表只建一次并编译执行，降低全文预筛开销。
    if ($null -eq $script:AuditRequirementSignalTable) {
        $script:AuditRequirementSignalTable = @(
            [pscustomobject]@{ domain = "interface"; subject = "web_ui"; action = "deliver"; regex = New-AuditProbeRegex "(?i)\breact\b|\bvue\b|\bsvelte\b|\bnext(?:js)?\b|\bvite\b" },
            [pscustomobject]@{ domain = "interface"; subject = "desktop_ui"; action = "deliver"; regex = New-AuditProbeRegex "(?i)usewpf|\bwpf\b|\bwinforms\b|\bavalonia\b|\bdesktop app\b" },
            [pscustomobject]@{ domain = "integration"; subject = "http_api"; action = "serve"; regex = New-AuditProbeRegex "(?i)map(get|post|put|delete)|\bcontroller\b|fastapi|flask|express\s*\(|asp\.?net\s*(core)?\s*(api)?" },
            [pscustomobject]@{ domain = "data"; subject = "persistence"; action = "store"; regex = New-AuditProbeRegex "(?i)entityframework|\bdbcontext\b|\bpostgres(?:ql)?\b|\bsqlite\b|\bmongodb\b|\bredis\b" },
            [pscustomobject]@{ domain = "automation"; subject = "browser_automation"; action = "automate"; regex = New-AuditProbeRegex "(?i)playwright|puppeteer|selenium|browser[_ -]?automation" },
            [pscustomobject]@{ domain = "workflow"; subject = "document_processing"; action = "process"; regex = New-AuditProbeRegex "(?i)docling|document ai|document[_ -]?(import|extract|process)|openxml|(?:^|[_\W])docx(?:$|[_\W])|(?:^|[_\W])pdf(?:$|[_\W])" },
            [pscustomobject]@{ domain = "workflow"; subject = "ocr"; action = "recognize"; regex = New-AuditProbeRegex "(?i)\bocr\b|rapidocr|paddleocr|tesseract|easyocr" },
            [pscustomobject]@{ domain = "workflow"; subject = "analytics"; action = "analyze"; regex = New-AuditProbeRegex "(?i)assessment analytics|question stats|\banalytics\b|\bctt\b|试题统计" },
            [pscustomobject]@{ domain = "ai"; subject = "content_generation"; action = "generate"; regex = New-AuditProbeRegex "(?i)images api|image generation|\b(?:generate|create|produce)_(?:image|content|article|poster|courseware)\w*\b|\b(?:image|content|article|poster|courseware)_(?:generate|create|produce)\w*\b|(?:generate|produce)\w*[^\r\n]{0,80}\b(?:image|content|article|poster|courseware)\b|\b(?:image|content|article|poster|courseware)\b[^\r\n]{0,80}(?:generate|produce)\w*" },
            [pscustomobject]@{ domain = "ai"; subject = "model_integration"; action = "integrate"; regex = New-AuditProbeRegex "(?i)\bopenai\b|\banthropic\b|\bllm\b|\bmodel provider\b" },
            [pscustomobject]@{ domain = "quality"; subject = "automated_testing"; action = "validate"; regex = New-AuditProbeRegex "(?i)\bpytest\b|\bpester\b|\bdotnet test\b|\bjest\b|\bvitest\b|\bplaywright test\b|\bunit test" },
            # backup/recovery 只在有真实数据/状态恢复语义时才算需求。裸
            # \bbackup\b/\brestore\b 会把包管理器的 NuGet/dotnet restore、
            # 构建 `--no-restore`、以及 `backup/pre-sync` 这类分支名误判为
            # 备份能力（实测 9/9 目标仓被误报）。这里要求更明确的搭配。
            [pscustomobject]@{ domain = "operations"; subject = "backup_recovery"; action = "recover"; regex = New-AuditProbeRegex "(?i)\bback(?:up|ing)[_ -]?(?:and|/|_)?[ _-]?(?:restore|recovery|snapshot|archive|rotation)|(?:^|[_\W])(?:database|db|data|config|state|site|vm|volume|disk|file|storage|registry)[_ -]?(?:backup|snapshot|restore|recovery|restoration)|(?:^|[_\W])(?:backup|restore|recovery|restoration)[_ -]?(?:plan|strategy|policy|point|job|task|script|tool|service|rotation)|\bdisaster recovery\b|\bwinpe\b|(?:数据|系统|配置|库)?(?:备份|还原|恢复)(?:点|策略|方案|任务|脚本|工具|服务|计划)|(?:(?:备份|还原|恢复)(?:数据库|数据|系统|配置|状态))" }
        )
    }
    return $script:AuditRequirementSignalTable
}

function Add-AuditRequirementFactsFromText {
    param(
        $Accumulator,
        [string]$Content,
        [string]$Kind,
        [string]$RelativePath
    )
    if ($null -eq $Accumulator -or [string]::IsNullOrWhiteSpace($Content)) { return }
    # 文件级预筛与历史实现相同：信号词不跨行，全内容无命中时任何行也不会命中。
    $candidateSignals = @()
    foreach ($signal in @(Get-AuditRequirementSignalTable)) {
        if ($signal.regex.IsMatch($Content)) { $candidateSignals += $signal }
    }
    if ($candidateSignals.Count -eq 0) { return }
    # 历史形态是逐行循环：每个非空行都要付两次 .NET 方法调用（空白判断 + 并集
    # 探测，各约 5µs），而实测 16 万行里真正命中的只有约 1000 行。现在每条候选
    # 信号用一次整文件探测标出命中行（Get-AuditPatternCandidateLines），再只对
    # 这些行执行原样的逐行判定（并集复核 → 规则定义行排除 → 逐信号展开）。
    # 未标记的行不可能命中任何候选信号，所以证据、行号与顺序（行升序×信号
    # 表序）与逐行全表匹配严格一致。
    $combined = Get-AuditLineProbeRegex @($candidateSignals | ForEach-Object { $_.regex })
    $lineIndex = Get-AuditLineIndex $Content
    $lines = $lineIndex.lines
    $marked = [bool[]]::new($lines.Length)
    foreach ($signal in $candidateSignals) { Get-AuditPatternCandidateLines $Content $lineIndex $signal.regex $marked }
    if ($null -eq $script:AuditRuleDefinitionRegex) {
        $script:AuditRuleDefinitionRegex = New-AuditProbeRegex "(?i)\b(?:artifact|domain|subject|pattern|actions)\s*="
    }
    for ($index = 0; $index -lt $marked.Length; $index++) {
        if (-not $marked[$index]) { continue }
        $text = $lines[$index]
        if ([string]::IsNullOrWhiteSpace($text)) { continue }
        if (-not $combined.IsMatch($text)) { continue }
        if ($script:AuditRuleDefinitionRegex.IsMatch($text)) { continue }
        foreach ($signal in $candidateSignals) {
            if ($signal.regex.IsMatch($text)) {
                Add-AuditRequirementEvidence $Accumulator $signal.domain $signal.subject $signal.action $Kind $RelativePath ("{0}:{1}@L{2}" -f $signal.domain, $signal.subject, ($index + 1))
            }
        }
    }
}

function Get-AuditArtifactSignalTable {
    if ($null -eq $script:AuditArtifactSignalTable) {
        $script:AuditArtifactSignalTable = [pscustomobject]([ordered]@{
                artifacts = @(
                    [pscustomobject]@{ artifact = "pdf"; regex = New-AuditProbeRegex "(?i)(?:\.pdf\b|(?:^|[_\W])pdf(?:$|[_\W])|pdftotext|pdftoppm|pdfreader|pdfwriter|questpdf|pdfsharp|pdfpig|pypdf|pdfplumber|pymupdf|pdfjs)" },
                    [pscustomobject]@{ artifact = "docx"; regex = New-AuditProbeRegex "(?i)(?:\.docx\b|(?:^|[_\W])docx(?:$|[_\W])|wordprocessingdocument|openxml.*word|python-docx)" },
                    [pscustomobject]@{ artifact = "pptx"; regex = New-AuditProbeRegex "(?i)(?:\.pptx\b|(?:^|[_\W])pptx(?:$|[_\W])|powerpoint|presentationml|pptxgenjs|幻灯片|课件)" },
                    [pscustomobject]@{ artifact = "xlsx"; regex = New-AuditProbeRegex "(?i)(?:\.xlsx\b|(?:^|[_\W])xlsx(?:$|[_\W])|\bexcel\b|spreadsheetml|openpyxl|closedxml|epplus)" },
                    [pscustomobject]@{ artifact = "image"; regex = New-AuditProbeRegex "(?i)(?:\bimage\b|\bpng\b|\bjpe?g\b|\bsvg\b|\bwebp\b|\bbitmap\b|pillow|imagesharp|skia(?:sharp)?)" }
                )
                actions   = @(
                    [pscustomobject]@{ action = "read"; regex = New-AuditProbeRegex "(?i)\b(?:parse|extract|import|load|open|ingest)(?:[A-Z][\w]*|_[\w]+|s|ed|ing|er|all|async)?\b|\bread(?:_(?:[\w]+)|(?-i:[A-Z])[\w]*|s|ed|ing|er|all|async)?\b|adapter" },
                    [pscustomobject]@{ action = "generate"; regex = New-AuditProbeRegex "(?i)\b(export|generate|create|write|save|output|deliver|produce)\w*\b" },
                    [pscustomobject]@{ action = "render"; regex = New-AuditProbeRegex "(?i)\b(render|preview|rasteri[sz]e|thumbnail)\w*\b|pdftoppm" },
                    [pscustomobject]@{ action = "ocr"; regex = New-AuditProbeRegex "(?i)\bocr\b|tesseract|rapidocr|paddleocr|easyocr" },
                    [pscustomobject]@{ action = "edit"; regex = New-AuditProbeRegex "(?i)\b(edit|modify|transform|resize|crop|compose)\w*\b" }
                )
            })
    }
    return $script:AuditArtifactSignalTable
}

function Get-AuditWholeLineProbeRegex([regex[]]$Regexes) {
    # 整文件候选行探测：每行只匹配一次，且只产出命中的行。`(?m)^` 对齐每个行
    # 起点，前后缀都排除 CR/LF，所以推进是线性的、body 之外的字符不会被跨行
    # 吃掉。pattern 并集缓存键与 Get-AuditLineProbeRegex 相同，实例分开缓存。
    # 信号表 pattern 不得使用 lookaround 或反向引用：它们会看到相邻行的字符，
    # 与逐行判定不再等价。
    if ($null -eq $script:AuditWholeLineProbeRegexCache) { $script:AuditWholeLineProbeRegexCache = @{} }
    $key = ($Regexes | ForEach-Object { $_.ToString() }) -join "|"
    if (-not $script:AuditWholeLineProbeRegexCache.ContainsKey($key)) {
        $bodies = @($Regexes | ForEach-Object { $s = $_.ToString(); if ($s.StartsWith("(?i)")) { $s.Substring(4) } else { $s } })
        $script:AuditWholeLineProbeRegexCache[$key] = New-AuditProbeRegex ("(?m)^[^\r\n]*?(?:(?i)(?:" + ($bodies -join "|") + "))[^\r\n]*")
    }
    return $script:AuditWholeLineProbeRegexCache[$key]
}

function Get-AuditLineIndex([string]$Content) {
    # 单条目 memo：同一份内容先后跑需求提取器与工件提取器，行数组与行起点表
    # 只构建一次。按对象引用命中，换内容即重建。
    if ($null -ne $script:AuditLineIndexCache -and [object]::ReferenceEquals($script:AuditLineIndexCache.content, $Content)) { return $script:AuditLineIndexCache }
    # CRLF 归一成 LF 后，「行」= 两个 LF 之间的字符，与 Split-AuditLines 剥掉行尾
    # CR 得到的行文本逐字符相同；行起点因此只需累加 长度+1。归一保证 body 里
    # 的 `$`（多行模式）落在行尾而不是行尾 CR 之前。
    $scan = if ($Content.IndexOf("`r`n", [StringComparison]::Ordinal) -ge 0) { $Content.Replace("`r`n", "`n") } else { $Content }
    $lines = @(Split-AuditLines $Content)
    $starts = [int[]]::new($lines.Length)
    $position = 0
    for ($index = 0; $index -lt $lines.Length; $index++) {
        $starts[$index] = $position
        $position += $lines[$index].Length + 1
    }
    $script:AuditLineIndexCache = [pscustomobject]@{ content = $Content; scan = $scan; lines = $lines; starts = $starts }
    return $script:AuditLineIndexCache
}

function Get-AuditPatternCandidateLines([string]$Content, $LineIndex, [regex]$Pattern, [bool[]]$Marked) {
    # 在 $Marked 里标出「$Pattern 在该行内命中」的全部行（与逐行 IsMatch 逐一
    # 等价）。每条 pattern 每文件只调一次 Matches()：PowerShell 调 .NET 方法单次
    # 约 5µs，旧的逐行循环对 16 万行各调两次，才是扫描热点的主体。
    # 行内任一位置命中 body 的行必然产生一条从行首开始的匹配；body 借 `\s`/`\W`
    # 跨过行尾时会吞掉下一行的行首，所以匹配结束位置越过本行时只按逐行复核
    # 结果标记本行，并从下一行行首重新起扫——被吞掉的行首因此不会漏检。
    $lines = $LineIndex.lines
    $starts = $LineIndex.starts
    $scan = $LineIndex.scan
    $lineCount = $starts.Length
    $whole = Get-AuditWholeLineProbeRegex @($Pattern)
    $startAt = 0
    while ($startAt -le $scan.Length) {
        $restartAt = -1
        foreach ($match in $whole.Matches($scan, $startAt)) {
            $line = [Array]::BinarySearch($starts, $match.Index)
            if ($line -lt 0) { throw "audit_candidate_line_start_unresolved: $($match.Index)" }
            if ($line + 1 -lt $lineCount -and ($match.Index + $match.Length) -ge $starts[$line + 1]) {
                if ($Pattern.IsMatch($lines[$line])) { $Marked[$line] = $true }
                $restartAt = $starts[$line + 1]
                break
            }
            $Marked[$line] = $true
        }
        if ($restartAt -lt 0) { break }
        $startAt = $restartAt
    }
}

function Get-AuditProbeRegexOptions {
    # 扫描热点全部是「候选并集在单行/单文件上做一次布尔命中判断」，不需要捕获、
    # 回溯或匹配位置。NonBacktracking 在同样输入上实测快 1.5-2.5 倍
    # （8 仓实测：预筛 6266->3341 ms，行探测 4347->1680 ms / 2715->1425 ms），
    # 且这些 pattern 不含 lookaround/backreference/atomic/conditional，布尔结果
    # 与回溯引擎逐元素一致（315 文件 x 17 pattern 实测 0 处差异）。
    # 该选项需 .NET 7+；运行在不支持它的 CLR 上时静默回退到 Compiled，
    # 只损失速度、不改变任何证据。
    if ($null -eq $script:AuditProbeRegexOptions) {
        $base = [System.Text.RegularExpressions.RegexOptions]::Compiled
        try {
            $probe = [regex]::new("a", $base -bor [System.Text.RegularExpressions.RegexOptions]::NonBacktracking)
            $null = $probe.IsMatch("a")
            $script:AuditProbeRegexOptions = $base -bor [System.Text.RegularExpressions.RegexOptions]::NonBacktracking
        }
        catch {
            $script:AuditProbeRegexOptions = $base
        }
    }
    return $script:AuditProbeRegexOptions
}

function New-AuditProbeRegex([string]$Pattern) {
    # 统一入口：任何“只要布尔命中”的探测正则都经这里拿引擎选项。
    # 不支持 NonBacktracking 的运行时会抛，回退到 Compiled 重试一次。
    try { return [regex]::new($Pattern, (Get-AuditProbeRegexOptions)) }
    catch { return [regex]::new($Pattern, [System.Text.RegularExpressions.RegexOptions]::Compiled) }
}

function Get-AuditLineProbeRegex([regex[]]$Regexes) {
    # 行级单次探测用的合并 alternation（(?i) 前缀已在各 pattern 内联，体
    # 为去掉前缀后的原文）。alternation 命中 <=> 某个成员 pattern 命中，
    # 未命中行可整行跳过而不改变任何证据。候选组合在文件间高度重复，
    # 按 pattern 并集缓存实例，避免每次重建。
    if ($null -eq $script:AuditLineProbeRegexCache) { $script:AuditLineProbeRegexCache = @{} }
    $key = ($Regexes | ForEach-Object { $_.ToString() }) -join "|"
    if (-not $script:AuditLineProbeRegexCache.ContainsKey($key)) {
        $bodies = @($Regexes | ForEach-Object { $s = $_.ToString(); if ($s.StartsWith("(?i)")) { $s.Substring(4) } else { $s } })
        $script:AuditLineProbeRegexCache[$key] = New-AuditProbeRegex ("(?:(?i)(?:" + ($bodies -join "|") + "))")
    }
    return $script:AuditLineProbeRegexCache[$key]
}

function Add-AuditArtifactFactsFromText {
    param(
        $Accumulator,
        [string]$Content,
        [string]$Kind,
        [string]$RelativePath
    )
    if ($null -eq $Accumulator -or [string]::IsNullOrWhiteSpace($Content)) { return }
    $table = Get-AuditArtifactSignalTable
    # 与 requirement 同理：artifact 词不跨行，全内容无命中时行级（含 next 行）
    # 必然全空，预筛保持原相对顺序后整表短路。候选集沿用全文预筛口径：带
    # 行首/行尾锚点的 pattern 只在「全文命中」时才参与逐行判定，这是既有语义。
    $candidateArtifacts = @()
    foreach ($artifact in @($table.artifacts)) {
        if ($artifact.regex.IsMatch($Content)) { $candidateArtifacts += $artifact }
    }
    if ($candidateArtifacts.Count -eq 0) { return }
    # 逐行循环改为「标出候选 artifact 命中的行，再处理这些行及其前一行」：
    # 内层每一步命中都要求「当前行或下一行命中某个 artifact」，其余行必然零
    # 证据。被处理的行上执行原样的逐行判定，证据与顺序不变。
    $lineIndex = Get-AuditLineIndex $Content
    $lines = $lineIndex.lines
    $artifactLines = [bool[]]::new($lines.Length)
    foreach ($artifact in $candidateArtifacts) { Get-AuditPatternCandidateLines $Content $lineIndex $artifact.regex $artifactLines }
    $marked = [bool[]]::new($lines.Length)
    for ($line = 0; $line -lt $artifactLines.Length; $line++) {
        if (-not $artifactLines[$line]) { continue }
        $marked[$line] = $true
        if ($line -gt 0) { $marked[$line - 1] = $true }
    }
    # split 行数组 + （候选 artifact ∪ 全部 action）并集单次探测，未命中行零
    # 证据直接跳过。旧版 next 取自行集相邻且原始行号连续的下一行；这里行号
    # 天然连续，next 有效 = 下一行非空且非规则定义行，与旧行集准入一致。
    # 判定树与 location 形态逐分支复刻。
    $all = @($candidateArtifacts) + @($table.actions)
    $combined = Get-AuditLineProbeRegex @($all | ForEach-Object { $_.regex })
    # 内层每一步命中都要求「当前行或下一行命中某个 artifact」，因此当前行与
    # 可接纳的下一行都不含 artifact 时必然零证据。先用仅含候选 artifact 的
    # 并集探一次即可整行短路（实测命中行里 82.6% 属于此类），无需展开
    # |artifact|x|action|x2 次 IsMatch。纯短路，不改变任何证据或顺序。
    $artifactProbe = Get-AuditLineProbeRegex @($candidateArtifacts | ForEach-Object { $_.regex })
    $actions = @($table.actions)
    if ($null -eq $script:AuditRuleDefinitionRegex) {
        $script:AuditRuleDefinitionRegex = New-AuditProbeRegex "(?i)\b(?:artifact|domain|subject|pattern|actions)\s*="
    }
    for ($index = 0; $index -lt $marked.Length; $index++) {
        if (-not $marked[$index]) { continue }
        $text = $lines[$index]
        if ([string]::IsNullOrWhiteSpace($text)) { continue }
        if (-not $combined.IsMatch($text)) { continue }
        if ($script:AuditRuleDefinitionRegex.IsMatch($text)) { continue }
        $nextText = if ($index + 1 -lt $lines.Count) { $lines[$index + 1] } else { $null }
        $nextAdmissible = ($null -ne $nextText) -and (-not [string]::IsNullOrWhiteSpace($nextText)) -and (-not $script:AuditRuleDefinitionRegex.IsMatch($nextText))
        if (-not $artifactProbe.IsMatch($text) -and -not ($nextAdmissible -and $artifactProbe.IsMatch($nextText))) { continue }
        $lineNumber = $index + 1
        # 每行对当前行/下一行只测一次 artifact 与 action 命中，嵌套循环读布尔
        # 数组；判定结果与逐 (artifact×action) 重复 IsMatch 逐布尔一致，命中
        # 行的内层正则调用从 O(|artifact|×|action|×2) 降为 O(|artifact|+|action|)。
        $artifactCount = @($candidateArtifacts).Count
        $artifactCur = [bool[]]::new($artifactCount)
        $artifactNext = [bool[]]::new($artifactCount)
        for ($artifactIndex = 0; $artifactIndex -lt $artifactCount; $artifactIndex++) {
            $artifactCur[$artifactIndex] = $candidateArtifacts[$artifactIndex].regex.IsMatch($text)
            $artifactNext[$artifactIndex] = $nextAdmissible -and $candidateArtifacts[$artifactIndex].regex.IsMatch($nextText)
        }
        $actionCount = @($actions).Count
        $actionCur = [bool[]]::new($actionCount)
        $actionNext = [bool[]]::new($actionCount)
        for ($actionIndex = 0; $actionIndex -lt $actionCount; $actionIndex++) {
            $actionCur[$actionIndex] = $actions[$actionIndex].regex.IsMatch($text)
            $actionNext[$actionIndex] = $nextAdmissible -and $actions[$actionIndex].regex.IsMatch($nextText)
        }
        for ($artifactIndex = 0; $artifactIndex -lt $artifactCount; $artifactIndex++) {
            if (-not $artifactCur[$artifactIndex] -and -not $artifactNext[$artifactIndex]) { continue }
            for ($actionIndex = 0; $actionIndex -lt $actionCount; $actionIndex++) {
                $matched = ($artifactCur[$artifactIndex] -and ($actionCur[$actionIndex] -or $actionNext[$actionIndex])) -or ($actionCur[$actionIndex] -and $artifactNext[$artifactIndex])
                if ($matched) {
                    $location = if ($nextAdmissible -and ($artifactNext[$artifactIndex] -or $actionNext[$actionIndex]) -and -not ($artifactCur[$artifactIndex] -and $actionCur[$actionIndex])) { "L{0}-L{1}" -f $lineNumber, ($lineNumber + 1) } else { "L{0}" -f $lineNumber }
                    Add-AuditArtifactEvidence $Accumulator $candidateArtifacts[$artifactIndex].artifact $actions[$actionIndex].action $Kind $RelativePath ("{0}:{1}@{2}" -f $candidateArtifacts[$artifactIndex].artifact, $actions[$actionIndex].action, $location)
                }
            }
        }
    }
}

function Add-AuditArtifactFactsFromDependencyText {
    param(
        $Accumulator,
        [string]$Content,
        [string]$RelativePath
    )
    if ($null -eq $Accumulator -or [string]::IsNullOrWhiteSpace($Content)) { return }
    $signals = @(
        [pscustomobject]@{ artifact = "pdf"; actions = @("read"); pattern = "(?i)pdfpig|pdfplumber|\bpypdf\b|pymupdf|pdfjs-dist" },
        [pscustomobject]@{ artifact = "pdf"; actions = @("generate", "edit"); pattern = "(?i)questpdf|itext(?:7)?|pdfsharp|pdf-lib|reportlab|weasyprint" },
        [pscustomobject]@{ artifact = "pdf"; actions = @("render"); pattern = "(?i)pdf2image|poppler|pdftoppm" },
        [pscustomobject]@{ artifact = "docx"; actions = @("read", "edit", "generate"); pattern = "(?i)documentformat\.openxml|openxml|python-docx|docxjs|\bdocx\b" },
        [pscustomobject]@{ artifact = "pptx"; actions = @("read", "edit", "generate"); pattern = "(?i)documentformat\.openxml|openxml|python-pptx|pptxgenjs|\bpptx\b" },
        [pscustomobject]@{ artifact = "xlsx"; actions = @("read", "edit", "generate"); pattern = "(?i)documentformat\.openxml|openxml|openpyxl|closedxml|epplus|exceldatareader|exceljs|\bnpoi\b" },
        [pscustomobject]@{ artifact = "image"; actions = @("read", "edit", "render"); pattern = "(?i)pillow|imagesharp|skia(?:sharp)?|\bsharp\b|imagemagick" },
        [pscustomobject]@{ artifact = "image"; actions = @("ocr"); pattern = "(?i)tesseract|rapidocr|paddleocr|easyocr" }
    )
    foreach ($signal in @($signals)) {
        if (-not [regex]::IsMatch($Content, [string]$signal.pattern)) { continue }
        foreach ($action in @($signal.actions)) {
            Add-AuditArtifactEvidence $Accumulator $signal.artifact $action "dependency" $RelativePath ("dependency:{0}" -f $signal.artifact)
        }
    }
}

function Add-AuditArtifactManifestFacts([string]$resolvedPath, $Accumulator, $RequirementAccumulator = $null) {
    $manifestFiles = New-Object System.Collections.Generic.List[object]
    foreach ($relativePath in @("package.json", "pyproject.toml", "requirements.txt", "packages.props", "Directory.Packages.props")) {
        $fullPath = Join-Path $resolvedPath $relativePath
        if (Test-Path -LiteralPath $fullPath -PathType Leaf) { $manifestFiles.Add((Get-Item -LiteralPath $fullPath)) | Out-Null }
    }
    foreach ($file in @(Get-AuditRecursiveFiles $resolvedPath "*.csproj" 80) + @(Get-AuditRecursiveFiles $resolvedPath "requirements*.txt" 24)) {
        if ($null -ne $file) { $manifestFiles.Add($file) | Out-Null }
    }
    $seen = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($file in @($manifestFiles.ToArray())) {
        if ($null -eq $file -or -not $seen.Add([string]$file.FullName)) { continue }
        if ($file.Length -gt 1048576) { continue }
        try {
            $content = Get-ContentUtf8 $file.FullName
            $relativePath = Get-AuditRepositoryRelativePath $resolvedPath $file.FullName
            Add-AuditArtifactFactsFromDependencyText $Accumulator $content $relativePath
            Add-AuditRequirementFactsFromText $RequirementAccumulator $content "dependency" $relativePath
        }
        catch {
            continue
        }
    }
}

function Add-AuditArtifactSourceFacts([string]$resolvedPath, $Accumulator, [System.Collections.Generic.List[string]]$risks, $RequirementAccumulator = $null) {
    $allSourceFiles = @(Get-AuditSourceFileIndex $resolvedPath)
    $limit = 600
    $selectedSourceFiles = @(Select-AuditBalancedSourceFiles $resolvedPath $allSourceFiles $limit)
    if ($allSourceFiles.Count -gt $limit) { Add-AuditUniqueValue $risks "artifact_source_scan_truncated" }
    $sourceScanKindCounts = @{ source_code = 0; supporting_code = 0; test = 0; non_product_code = 0 }
    $sourceScanLargeFileCount = 0
    $sourceScanReadFailureCount = 0
    $sourceScanTextTruncatedCount = 0
    $sourceScanSelfReferentialCount = 0
    $selfRepository = Test-AuditSelfRepository $resolvedPath
    foreach ($file in @($selectedSourceFiles)) {
        if ($file.Length -gt 1048576) { $sourceScanLargeFileCount++; continue }
        try {
            $content = Get-ContentUtf8 $file.FullName
            # UTF-8 每字符至多 4 字节：char 数在 256KiB/4 以下时 byte 必然
            # 不超限，省掉每文件一次的全内容数组分配；超限时 GetByteCount
            # 与 GetBytes().Length 恒等，判定结果不变。
            if ($content.Length -gt 65536) {
                $byteCount = [System.Text.Encoding]::UTF8.GetByteCount($content)
                if ($byteCount -gt 262144) {
                    $sourceScanTextTruncatedCount++
                    $contentBytes = [System.Text.Encoding]::UTF8.GetBytes($content)
                    $cutLength = 262144
                    while ($cutLength -gt 0 -and (($contentBytes[$cutLength] -band 0xC0) -eq 0x80)) { $cutLength-- }
                    $content = [System.Text.Encoding]::UTF8.GetString($contentBytes, 0, $cutLength)
                }
            }
            if (Test-AuditSelfReferentialAnalysisFile $content) {
                $sourceScanSelfReferentialCount++
                continue
            }
            $relativePath = Get-AuditRepositoryRelativePath $resolvedPath $file.FullName
            if (Test-AuditScannerSelfFile $relativePath) {
                $sourceScanSelfReferentialCount++
                continue
            }
            $kind = Get-AuditSourceEvidenceKind $relativePath
            if ($selfRepository -and ($kind -eq "test" -or (Test-AuditSelfUsageSurface $relativePath))) {
                $sourceScanSelfReferentialCount++
                continue
            }
            if ($sourceScanKindCounts.ContainsKey($kind)) { $sourceScanKindCounts[$kind]++ }
            # 两个提取器各自用整文件候选行探测短路无关行（Get-AuditCandidateLineIndexes）。
            # 旧的文件级预筛（17 条 pattern × 每文件全文各扫一遍）只是为了让逐行
            # 循环跳过无信号文件；候选行探测已覆盖这一目的，实测单仓省 2-3 秒。
            Add-AuditArtifactFactsFromText $Accumulator $content $kind $relativePath
            Add-AuditRequirementFactsFromText $RequirementAccumulator $content $kind $relativePath
        }
        catch {
            $sourceScanReadFailureCount++
        }
    }
    $script:AuditLastSourceScanCoverage = [pscustomobject]([ordered]@{
            population_count = @($allSourceFiles).Count
            sampled_count = @($selectedSourceFiles).Count
            sample_limit = $limit
            truncated = (@($allSourceFiles).Count -gt $limit)
            large_file_count = $sourceScanLargeFileCount
            text_truncated_count = $sourceScanTextTruncatedCount
            self_referential_count = $sourceScanSelfReferentialCount
            read_failure_count = $sourceScanReadFailureCount
            sampled_by_kind = [pscustomobject]([ordered]@{
                    source_code = [int]$sourceScanKindCounts.source_code
                    supporting_code = [int]$sourceScanKindCounts.supporting_code
                    test = [int]$sourceScanKindCounts.test
                    non_product_code = [int]$sourceScanKindCounts.non_product_code
                })
            confidence_ceiling = if (@($allSourceFiles).Count -eq 0) { "unknown" } elseif (@($allSourceFiles).Count -le $limit -and $sourceScanLargeFileCount -eq 0 -and $sourceScanTextTruncatedCount -eq 0 -and $sourceScanSelfReferentialCount -eq 0 -and $sourceScanReadFailureCount -eq 0) { "complete_source_population" } else { "representative_sample" }
        })
}

function Add-AuditDotnetFacts([string]$resolvedPath, [System.Collections.Generic.List[string]]$frameworks, [System.Collections.Generic.List[string]]$packageManagers, [System.Collections.Generic.List[string]]$buildCommands, [System.Collections.Generic.List[string]]$testCommands, [System.Collections.Generic.List[string]]$notableFiles) {
    $slnFiles = @(Get-ChildItem -LiteralPath $resolvedPath -Filter "*.sln" -File -ErrorAction SilentlyContinue | Select-Object -First 10)
    $csprojFiles = @(Get-AuditRecursiveFiles $resolvedPath "*.csproj" 40)
    if ($slnFiles.Count -eq 0 -and $csprojFiles.Count -eq 0) { return }
    Add-AuditUniqueValue $packageManagers "nuget"
    Add-AuditUniqueValue $buildCommands "dotnet build"
    $hasTests = $false
    foreach ($sln in @($slnFiles)) {
        Add-AuditUniqueValue $notableFiles (Get-AuditRepositoryRelativePath $resolvedPath $sln.FullName)
    }
    foreach ($proj in @($csprojFiles)) {
        Add-AuditUniqueValue $notableFiles (Get-AuditRepositoryRelativePath $resolvedPath $proj.FullName)
        if ($proj.Name -match "(?i)test") { $hasTests = $true }
        try {
            $xml = [xml](Get-ContentUtf8 $proj.FullName)
        }
        catch {
            continue
        }
        $projectNode = $xml.Project
        if ($null -ne $projectNode -and $projectNode.Attributes["Sdk"]) {
            $sdk = [string]$projectNode.Attributes["Sdk"].Value
            if ($sdk -match "(?i)web") { Add-AuditUniqueValue $frameworks "aspnetcore" }
        }
        $packageRefs = @($xml.SelectNodes("//PackageReference"))
        foreach ($ref in $packageRefs) {
            $include = ""
            if ($ref.Attributes["Include"]) { $include = [string]$ref.Attributes["Include"].Value }
            if ([string]::IsNullOrWhiteSpace($include)) { continue }
            if ($include -match "(?i)Microsoft\.AspNetCore") { Add-AuditUniqueValue $frameworks "aspnetcore" }
            if ($include -match "(?i)EntityFrameworkCore") { Add-AuditUniqueValue $frameworks "efcore" }
            if ($include -match "(?i)xunit|nunit|mstest|Microsoft\.NET\.Test\.Sdk") { $hasTests = $true }
        }
    }
    if ($hasTests -or $slnFiles.Count -gt 0) {
        Add-AuditUniqueValue $testCommands "dotnet test"
    }
}

function Add-AuditDesignDocumentFacts([string]$resolvedPath, [System.Collections.Generic.List[string]]$languages, [System.Collections.Generic.List[string]]$frameworks, [System.Collections.Generic.List[string]]$packageManagers, [System.Collections.Generic.List[string]]$buildCommands, [System.Collections.Generic.List[string]]$testCommands, [System.Collections.Generic.List[string]]$capabilities, [System.Collections.Generic.List[string]]$notableFiles, [System.Collections.Generic.List[string]]$risks, $ArtifactCapabilities = $null, $RequirementSignals = $null) {
    $docCandidates = @(
        "README.md",
        "ALL_IN_ONE_EXECUTIVE_SPEC.md",
        "docs\03_Architecture.md",
        "docs\04_TechnologyStack.md",
        "docs\07_Document_AI_ImportPipeline.md",
        "docs\12_PaperGeneration_ExportLayout.md",
        "docs\13_AssessmentAnalytics.md",
        "docs\14_BackupRecoveryMigration.md",
        "docs\18_TestStrategy.md"
    )
    $contents = New-Object System.Collections.Generic.List[string]
    $designRepoDetected = $false
    foreach ($relativePath in @($docCandidates)) {
        $fullPath = Join-Path $resolvedPath $relativePath
        if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) { continue }
        Add-AuditUniqueValue $notableFiles $relativePath
        try {
            $text = Get-ContentUtf8 $fullPath
            if (-not [string]::IsNullOrWhiteSpace($text)) {
                $contents.Add($text) | Out-Null
                # A repository that is this tool describes its own skills in these docs; that
                # is not target product evidence, so only other repositories keep it.
                if (-not (Test-AuditSelfRepository $resolvedPath)) {
                    Add-AuditArtifactFactsFromText $ArtifactCapabilities $text "documentation" $relativePath
                    Add-AuditRequirementFactsFromText $RequirementSignals $text "documentation" $relativePath
                }
                if ($text -match "编码前设计包" -or $text -match "(?i)\bpre-implementation\b" -or $text -match "(?i)\bdesign package\b") {
                    $designRepoDetected = $true
                }
            }
        }
        catch {
            continue
        }
    }
    if ($contents.Count -eq 0) { return }

    $combined = ($contents -join "`n")
    if ([string]::IsNullOrWhiteSpace($combined)) { return }

    if ($designRepoDetected) {
        Add-AuditUniqueValue $risks "design_package_only"
    }

    if ([regex]::IsMatch($combined, "(?i)react\s*\+\s*typescript|\breact\b")) {
        Add-AuditUniqueValue $languages "javascript"
        Add-AuditUniqueValue $frameworks "react"
        Add-AuditUniqueValue $packageManagers "npm"
    }
    if ([regex]::IsMatch($combined, "(?i)\btypescript\b")) {
        Add-AuditUniqueValue $languages "javascript"
        Add-AuditUniqueValue $packageManagers "npm"
    }
    if ([regex]::IsMatch($combined, "(?i)\bvite\b")) {
        Add-AuditUniqueValue $frameworks "vite"
        Add-AuditUniqueValue $packageManagers "npm"
        Add-AuditUniqueValue $buildCommands "npm run build"
    }
    if ([regex]::IsMatch($combined, "(?i)\basp\.?net\s*core\b")) {
        Add-AuditUniqueValue $languages "dotnet"
        Add-AuditUniqueValue $frameworks "aspnetcore"
        Add-AuditUniqueValue $packageManagers "nuget"
        Add-AuditUniqueValue $buildCommands "dotnet build"
    }
    if ([regex]::IsMatch($combined, "(?i)\bef\s*core\b|EntityFrameworkCore")) {
        Add-AuditUniqueValue $languages "dotnet"
        Add-AuditUniqueValue $frameworks "efcore"
        Add-AuditUniqueValue $packageManagers "nuget"
        Add-AuditUniqueValue $buildCommands "dotnet build"
    }
    if ([regex]::IsMatch($combined, "(?i)\bpython\b|\bdocling\b|\bpaddleocr\b|\bocr\b")) {
        Add-AuditUniqueValue $languages "python"
        Add-AuditUniqueValue $packageManagers "pip"
    }
    if ([regex]::IsMatch($combined, "(?i)\bplaywright\b")) {
        Add-AuditUniqueValue $frameworks "playwright"
        Add-AuditUniqueValue $testCommands "npx playwright test"
    }
    if ([regex]::IsMatch($combined, "(?i)\bnpm run build\b")) {
        Add-AuditUniqueValue $buildCommands "npm run build"
    }
    if ([regex]::IsMatch($combined, "(?i)\bdotnet test\b")) {
        Add-AuditUniqueValue $testCommands "dotnet test"
    }
    if ([regex]::IsMatch($combined, "(?i)\bui smoke\b")) {
        Add-AuditUniqueValue $testCommands "ui smoke"
    }

    if ([regex]::IsMatch($combined, "(?i)\bdocling\b|\bpaddleocr\b|\bocr\b|\bdocument ai\b|\bimport pipeline\b|\bopenxml\b")) {
        Add-AuditUniqueValue $capabilities "document_import"
        Add-AuditUniqueValue $capabilities "ocr_pipeline"
    }
    if ([regex]::IsMatch($combined, "(?i)\bquestion extraction\b|\b题目抽取\b|\bstructured extraction\b")) {
        Add-AuditUniqueValue $capabilities "question_extraction"
    }
    if ([regex]::IsMatch($combined, "(?i)\breview queue\b|\breview workflow\b|\b人工复核\b")) {
        Add-AuditUniqueValue $capabilities "review_queue"
    }
    if ([regex]::IsMatch($combined, "(?i)\bpaper generation\b|\bexport layout\b|\blayout engine\b|\bword export\b|\bdocx export\b|\bpdf export\b|\b试卷生成\b")) {
        Add-AuditUniqueValue $capabilities "paper_generation"
        Add-AuditUniqueValue $capabilities "document_export"
    }
    if ([regex]::IsMatch($combined, "(?i)\bexcel import\b|\bassessment analytics\b|\bctt\b|\bquestion stats\b|\b试题统计\b|\banalytics\b")) {
        Add-AuditUniqueValue $capabilities "assessment_analytics"
        Add-AuditUniqueValue $capabilities "spreadsheet_import"
    }
    # 同 requirement 表的 backup_recovery：裸 \brestore\b 会被包管理器
    # restore、`--no-restore`、`restore point`（git 分支）误触。要求
    # 备份/恢复与数据/状态/快照等词同现，或出现明确的备份产物短语。
    if ([regex]::IsMatch($combined, "(?i)\bback(?:up|ing)[_ -]?(?:and|/|_)?[ _-]?(?:restore|recovery|snapshot|archive|rotation)|(?:^|[_\W])(?:database|db|data|config|state|site|vm|volume|disk|file|storage|registry)[_ -]?(?:backup|snapshot|restore|recovery|restoration)|(?:^|[_\W])(?:backup|restore|recovery|restoration)[_ -]?(?:plan|strategy|policy|point|job|task|script|tool|service|rotation)|\bdisaster recovery\b|\bwinpe\b|(?:数据|系统|配置|库)?(?:备份|还原|恢复)(?:点|策略|方案|任务|脚本|工具|服务|计划)")) {
        Add-AuditUniqueValue $capabilities "backup_recovery"
        Add-AuditUniqueValue $capabilities "migration_recovery"
    }
}

function Invoke-AuditGitLines([string[]]$GitArgs, [string]$Operation) {
    $ok = $false
    # Audit JSON commands must keep stdout machine-readable.  The shared Git
    # capture core logs each command, so suppress only this read-only probe's
    # host output while preserving the fail-closed success bit.
    $previousSuppressAllLogging = $script:SuppressAllLogging
    $script:SuppressAllLogging = $true
    try { $lines = Invoke-GitCaptureCore $GitArgs ([ref]$ok) }
    finally { $script:SuppressAllLogging = $previousSuppressAllLogging }
    if (-not $ok) {
        throw ("审计 git 取证失败：{0}；拒绝生成不完整审计指纹。" -f $Operation)
    }
    # 不用单目逗号防展开：调用点统一以 @(...) 收集，这里再包一层会产生
    # "Count 恒为 1 的嵌套数组"，使空 status 也被判 dirty、取证行被拼接。
    return @($lines)
}

function Get-AuditGitChangedPaths([string]$resolvedPath = "") {
    # Tests and nested probes may share a process or switch cwd. Bind every Git
    # child to the target explicitly so one target cannot fingerprint another.
    $pathArgs = if ([string]::IsNullOrWhiteSpace($resolvedPath)) { @() } else { @("-C", $resolvedPath) }
    $paths = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::Ordinal)
    $pathGroups = @(
        @(Invoke-AuditGitLines ($pathArgs + @("-c", "core.quotepath=false", "diff", "--cached", "--name-only", "--no-ext-diff")) "staged changed paths"),
        @(Invoke-AuditGitLines ($pathArgs + @("-c", "core.quotepath=false", "diff", "--name-only", "--no-ext-diff")) "worktree changed paths"),
        @(Invoke-AuditGitLines ($pathArgs + @("-c", "core.quotepath=false", "ls-files", "--others", "--exclude-standard")) "untracked paths")
    )
    foreach ($group in $pathGroups) {
        foreach ($path in @($group)) {
            $text = [string]$path
            if (-not [string]::IsNullOrWhiteSpace($text)) { $paths.Add($text) | Out-Null }
        }
    }
    return @($paths)
}

function Get-AuditPlainDirectoryFingerprint([string]$dirPath) {
    # 父仓内普通未跟踪目录的内容指纹：git status 对整个目录只报一行，
    # 内部变化只能靠逐文件哈希进入取证（嵌套仓则走 head|status 对，不经过这里）。
    # 遵守父仓 ignore 规则并按目录剪枝：ignored cache 不属于 Git 工作树状态，
    # 递归穿过它既会把无关运行文件算进指纹，也会因拒绝访问而中止 dirty-skip。
    $fullBase = [IO.Path]::GetFullPath($dirPath)
    $ignoredGitPaths = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($path in @(Get-AuditGitIgnoredPaths $fullBase)) { $null = $ignoredGitPaths.Add([string]$path) }
    $pairs = New-Object System.Collections.Generic.List[string]
    $pending = [Collections.Generic.Stack[string]]::new()
    $pending.Push($fullBase)
    while ($pending.Count -gt 0) {
        $directory = $pending.Pop()
        # Do not use -Recurse here: ignored subtrees must be pruned before they
        # are enumerated, while access failures in non-ignored paths stay fail-closed.
        $entries = @(Get-ChildItem -LiteralPath $directory -Force -ErrorAction Stop)
        foreach ($entry in $entries) {
            if (Test-AuditGitIgnoredPath $fullBase $entry.FullName $ignoredGitPaths) { continue }
            if ($entry.PSIsContainer) {
                if (-not ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $pending.Push($entry.FullName) }
                continue
            }
            $relative = [string]$entry.FullName.Substring($fullBase.Length).TrimStart('\', '/').Replace('/', '\')
            # 目录里常含正在写入的运行日志（并发会话/计划任务）。读不了的文件
            # 把不可读状态连同长度与最后写入时间计入指纹，保持 drift 敏感。
            try {
                $hash = [string](Get-FileContentHash $entry.FullName)
            }
            catch {
                $hash = "unreadable:{0}:{1}:{2}" -f $_.Exception.GetType().Name, $entry.Length, $entry.LastWriteTimeUtc.Ticks
            }
            $pairs.Add(("file|{0}|{1}" -f $relative, $hash)) | Out-Null
        }
    }
    $ordered = $pairs.ToArray()
    [Array]::Sort($ordered, [System.StringComparer]::Ordinal)
    return (Get-AuditFingerprintFromVendorFromPairs @($ordered) $true)
}

function Get-AuditGitPathStatePairs($paths, [string]$resolvedPath = "") {
    # 单次全量 ls-files 取代逐路径派生进程（脏路径多时每路径一个 git 进程是扫描
    # 的主要耗时）；pathspec 的目录前缀语义用前缀过滤等价复现。
    $pathList = @($paths | Where-Object { -not [string]::IsNullOrEmpty([string]$_) })
    if ($pathList.Count -eq 0) { return @() }
    # git status/diff/ls-files 输出仓根相对路径：用扫描目录拼接会拼出不存在的
    # 路径（目标指向仓库子目录时）。
    $pathArgs = if ([string]::IsNullOrWhiteSpace($resolvedPath)) { @() } else { @("-C", $resolvedPath) }
    $repoRootLines = @(Invoke-AuditGitLines ($pathArgs + @("rev-parse", "--show-toplevel")) "repository toplevel")
    $repoRoot = ([string]$repoRootLines[0]).Trim()
    # 批量取证失败必须 fail closed：空 index 会生成看似有效的指纹，掩盖 staged
    # blob 变化，削弱 stale/drift 检测。
    $allIndexLines = @(Invoke-AuditGitLines ($pathArgs + @("-c", "core.quotepath=false", "ls-files", "--stage")) "index state (ls-files --stage)")
    $pairs = @()
    foreach ($path in $pathList) {
        $fullPath = Join-Path $repoRoot ([string]$path)
        $prefix = "{0}/" -f [string]$path
        $indexState = @($allIndexLines | Where-Object {
                $tab = $_.IndexOf("`t")
                if ($tab -lt 0) { return $false }
                $indexed = $_.Substring($tab + 1)
                ([string]$indexed -eq [string]$path) -or ([string]$indexed).StartsWith($prefix, [System.StringComparison]::Ordinal)
            })
        $indexFingerprint = Get-AuditFingerprintFromVendorFromPairs $indexState $true
        $worktreeState = "missing"
        if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
            # 编译/代理会话可能正在追加日志；单文件暂时被独占读取时不能让
            # 整轮审查失败。长度与最后写入时间仍参与漂移指纹。
            try {
                $fileHash = Get-FileContentHash $fullPath
            }
            catch {
                $fileHash = $null
                $readFailure = $_.Exception
            }
            if ($null -ne $fileHash) {
                $worktreeState = "file:" + [string]$fileHash
            }
            else {
                $entry = Get-Item -LiteralPath $fullPath -Force -ErrorAction Stop
                $worktreeState = "unreadable:{0}:{1}:{2}" -f $readFailure.GetType().Name, $entry.Length, $entry.LastWriteTimeUtc.Ticks
            }
        }
        elseif (Test-Path -LiteralPath $fullPath -PathType Container) {
            # 只有独立仓根才按嵌套仓取证：rev-parse 对父仓内普通目录返回父仓
            # HEAD/status，会让不同内容的未跟踪目录得到相同 directory 指纹。
            $nestedTopLines = @(Invoke-AuditGitLines @("-C", $fullPath, "rev-parse", "--show-toplevel") ("nested repo toplevel: {0}" -f $path))
            $nestedTop = ([string]$nestedTopLines[0]).Trim()
            if ([string]::Equals($nestedTop, $fullPath, [System.StringComparison]::OrdinalIgnoreCase)) {
                $nestedHead = @(Invoke-AuditGitLines @("-C", $fullPath, "rev-parse", "HEAD") ("nested repo HEAD: {0}" -f $path))
                $nestedStatus = @(Invoke-AuditGitLines @("-C", $fullPath, "status", "--porcelain") ("nested repo status: {0}" -f $path))
                $nestedPairs = @("head|" + ([string]$nestedHead).Trim())
                $nestedPairs += @($nestedStatus | ForEach-Object { "status|" + [string]$_ })
                $worktreeState = "directory:" + (Get-AuditFingerprintFromVendorFromPairs $nestedPairs $true)
            }
            else {
                $worktreeState = "directory:" + (Get-AuditPlainDirectoryFingerprint $fullPath)
            }
        }
        $pairs += ("path|{0}|index|{1}|worktree|{2}" -f [string]$path, $indexFingerprint, $worktreeState)
    }
    return @($pairs)
}

function Get-AuditGitInfo([string]$resolvedPath, [switch]$SkipDirtyFingerprint) {
    # Git 状态是漂移检测的 live 证据；每次调用都必须重新取证，
    # 不能跨调用复用快照，否则会把真实的 HEAD/工作树变化隐藏掉。
    $info = [ordered]@{
        is_repo = $false
        branch = ""
        commit = ""
        dirty = $false
        status_count = 0
        status_fingerprint = ""
    }
    if (-not (Test-Path -LiteralPath $resolvedPath -PathType Container)) { return [pscustomobject]$info }

    $inside = (& git -C $resolvedPath rev-parse --is-inside-work-tree 2>$null)
    if ($LASTEXITCODE -eq 0 -and [string]$inside -eq "true") {
        $info.is_repo = $true
        $targetArgs = @("-C", $resolvedPath)
        $branchLines = @(Invoke-AuditGitLines ($targetArgs + @("rev-parse", "--abbrev-ref", "HEAD")) "branch")
        $commitLines = @(Invoke-AuditGitLines ($targetArgs + @("rev-parse", "HEAD")) "HEAD")
        $statusLines = @(Invoke-AuditGitLines ($targetArgs + @("status", "--porcelain")) "status")
        if ($branchLines.Count -eq 0 -or $commitLines.Count -eq 0) {
            throw "审计 git 取证失败：branch 或 HEAD 为空；拒绝生成不完整审计状态。"
        }
        $info.branch = ([string]$branchLines[0]).Trim()
        $info.commit = ([string]$commitLines[0]).Trim()
        # A clean `git status` proves there are no changed paths to fingerprint.
        # Skip three redundant Git child processes on every clean target.
        $info.dirty = ($statusLines.Count -gt 0)
        $info.status_count = $statusLines.Count
        if (-not ($info.dirty -and $SkipDirtyFingerprint)) {
            $statePairs = @($statusLines | ForEach-Object { "status|" + [string]$_ })
            if ($info.dirty) {
                $changedPaths = @(Get-AuditGitChangedPaths $resolvedPath)
                if ($changedPaths.Count -gt 0) {
                    $statePairs += @(Get-AuditGitPathStatePairs $changedPaths $resolvedPath)
                }
            }
            $info.status_fingerprint = Get-AuditFingerprintFromVendorFromPairs $statePairs $true
        }
        # Re-read HEAD after status to detect a commit/checkout occurring during
        # the fingerprint window; keep every probe bound to the same target.
        $info.branch = ([string](@(Invoke-AuditGitLines ($targetArgs + @("rev-parse", "--abbrev-ref", "HEAD")) "branch after status")[0])).Trim()
        $info.commit = ([string](@(Invoke-AuditGitLines ($targetArgs + @("rev-parse", "HEAD")) "HEAD after status")[0])).Trim()
    }
    return [pscustomobject]$info
}

function New-AuditRepoScan([string]$targetName, [string]$resolvedPath, [string]$inputPath, $gitInfo = $null) {
    # A scan is a single consistency window.  Do not reuse a source index from a
    # prior scan invocation where the target may have changed.  The recursive-file
    # cache added for the per-scan speedup is process-scoped, so it has to be reset
    # here too — otherwise a same-process re-scan (host probes, tests) would keep
    # enumerating the previous filesystem state.
    $script:AuditSourceFileIndexCache = @{}
    $script:AuditTargetFileIndexCache = @{}
    $exists = Test-Path -LiteralPath $resolvedPath -PathType Container
    $risks = New-Object System.Collections.Generic.List[string]
    $languages = New-Object System.Collections.Generic.List[string]
    $packageManagers = New-Object System.Collections.Generic.List[string]
    $frameworks = New-Object System.Collections.Generic.List[string]
    $buildCommands = New-Object System.Collections.Generic.List[string]
    $testCommands = New-Object System.Collections.Generic.List[string]
    $capabilities = New-Object System.Collections.Generic.List[string]
    $artifactCapabilities = @{}
    $requirementSignals = @{}
    $agentRuleFiles = New-Object System.Collections.Generic.List[string]
    $notableFiles = New-Object System.Collections.Generic.List[string]
    $scanCoverage = [pscustomobject]([ordered]@{
            population_count = 0
            sampled_count = 0
            sample_limit = 600
            truncated = $false
            large_file_count = 0
            text_truncated_count = 0
            self_referential_count = 0
            read_failure_count = 0
            sampled_by_kind = [pscustomobject]@{ source_code = 0; supporting_code = 0; test = 0; non_product_code = 0 }
            confidence_ceiling = "unknown"
        })
    $script:AuditLastSourceScanCoverage = $null

    if (-not $exists) {
        Add-AuditUniqueValue $risks "target_missing"
    }

    if ($null -eq $gitInfo) { $gitInfo = Get-AuditGitInfo $resolvedPath }
    if ($exists -and -not $gitInfo.is_repo) {
        Add-AuditUniqueValue $risks "not_a_git_repo"
    }
    if ($gitInfo.dirty) {
        Add-AuditUniqueValue $risks "git_dirty"
    }

    if ($exists) {
        $pkg = Get-AuditPackageJson $resolvedPath
        if ($pkg) {
            Add-AuditUniqueValue $packageManagers "npm"
            Add-AuditUniqueValue $languages "javascript"
            Add-AuditUniqueValue $notableFiles "package.json"

            $deps = @()
            $deps += Get-AuditPackagePropertyNames $pkg "dependencies"
            $deps += Get-AuditPackagePropertyNames $pkg "devDependencies"
            foreach ($dep in $deps) {
                switch -Regex ($dep) {
                    "^vite$" { Add-AuditUniqueValue $frameworks "vite" }
                    "^next$" { Add-AuditUniqueValue $frameworks "nextjs" }
                    "^react$" { Add-AuditUniqueValue $frameworks "react" }
                    "^vue$" { Add-AuditUniqueValue $frameworks "vue" }
                    "^svelte$" { Add-AuditUniqueValue $frameworks "svelte" }
                    "^@playwright/test$" { Add-AuditUniqueValue $frameworks "playwright" }
                }
            }

            $scripts = Get-AuditPackageScriptNames $pkg
            if ($scripts -contains "build") { Add-AuditUniqueValue $buildCommands "npm run build" }
            if ($scripts -contains "test") { Add-AuditUniqueValue $testCommands "npm test" }
            if ($scripts -contains "test:ci") { Add-AuditUniqueValue $testCommands "npm run test:ci" }
            if ($scripts -contains "ci:test") { Add-AuditUniqueValue $testCommands "npm run ci:test" }
            if ($scripts -contains "typecheck") { Add-AuditUniqueValue $buildCommands "npm run typecheck" }
            if ($pkg.PSObject.Properties.Match("packageManager").Count -gt 0 -and -not [string]::IsNullOrWhiteSpace([string]$pkg.packageManager)) {
                $pm = ([string]$pkg.packageManager).Trim().ToLowerInvariant()
                if ($pm.StartsWith("pnpm@")) { Add-AuditUniqueValue $packageManagers "pnpm" }
                elseif ($pm.StartsWith("yarn@")) { Add-AuditUniqueValue $packageManagers "yarn" }
                elseif ($pm.StartsWith("npm@")) { Add-AuditUniqueValue $packageManagers "npm" }
            }
        }

        if (Test-AuditFile $resolvedPath "pnpm-lock.yaml") { Add-AuditUniqueValue $packageManagers "pnpm"; Add-AuditUniqueValue $notableFiles "pnpm-lock.yaml" }
        if (Test-AuditFile $resolvedPath "yarn.lock") { Add-AuditUniqueValue $packageManagers "yarn"; Add-AuditUniqueValue $notableFiles "yarn.lock" }
        if (Test-AuditFile $resolvedPath "package-lock.json") { Add-AuditUniqueValue $packageManagers "npm"; Add-AuditUniqueValue $notableFiles "package-lock.json" }
        if (Test-AuditFile $resolvedPath "pyproject.toml") { Add-AuditUniqueValue $languages "python"; Add-AuditUniqueValue $notableFiles "pyproject.toml"; Add-AuditUniqueValue $packageManagers "pip" }
        if (Test-AuditFile $resolvedPath "requirements.txt") { Add-AuditUniqueValue $languages "python"; Add-AuditUniqueValue $notableFiles "requirements.txt"; Add-AuditUniqueValue $packageManagers "pip" }
        if (Test-AuditFile $resolvedPath "uv.lock") { Add-AuditUniqueValue $packageManagers "uv"; Add-AuditUniqueValue $notableFiles "uv.lock" }
        if (Test-AuditFile $resolvedPath "go.mod") { Add-AuditUniqueValue $languages "go"; Add-AuditUniqueValue $notableFiles "go.mod" }
        if (Test-AuditFile $resolvedPath "Cargo.toml") { Add-AuditUniqueValue $languages "rust"; Add-AuditUniqueValue $notableFiles "Cargo.toml" }

        foreach ($viteFile in @("vite.config.js", "vite.config.ts", "vite.config.mjs", "vite.config.mts")) {
            if (Test-AuditFile $resolvedPath $viteFile) {
                Add-AuditUniqueValue $frameworks "vite"
                Add-AuditUniqueValue $notableFiles $viteFile
            }
        }
        foreach ($nextFile in @("next.config.js", "next.config.ts", "next.config.mjs")) {
            if (Test-AuditFile $resolvedPath $nextFile) {
                Add-AuditUniqueValue $frameworks "nextjs"
                Add-AuditUniqueValue $notableFiles $nextFile
            }
        }
        foreach ($playwrightFile in @("playwright.config.js", "playwright.config.ts", "playwright.config.mjs")) {
            if (Test-AuditFile $resolvedPath $playwrightFile) {
                Add-AuditUniqueValue $frameworks "playwright"
                Add-AuditUniqueValue $notableFiles $playwrightFile
            }
        }
        foreach ($ruleFile in @("AGENTS.md", "CLAUDE.md", "GEMINI.md")) {
            if (Test-AuditFile $resolvedPath $ruleFile) {
                Add-AuditUniqueValue $agentRuleFiles $ruleFile
                Add-AuditUniqueValue $notableFiles $ruleFile
            }
        }
        Add-AuditMonorepoFacts $resolvedPath $frameworks $packageManagers $buildCommands $testCommands $notableFiles
        Add-AuditContainerFacts $resolvedPath $frameworks $buildCommands $notableFiles
        Add-AuditPyProjectFacts $resolvedPath $frameworks $packageManagers $buildCommands $testCommands $notableFiles
        Add-AuditJavaFacts $resolvedPath $languages $frameworks $packageManagers $buildCommands $testCommands $notableFiles
        Add-AuditRubyFacts $resolvedPath $languages $frameworks $packageManagers $buildCommands $testCommands $notableFiles
        Add-AuditPhpFacts $resolvedPath $languages $frameworks $packageManagers $buildCommands $testCommands $notableFiles
        Add-AuditMakefileFacts $resolvedPath $buildCommands $testCommands $notableFiles
        Add-AuditDotnetFacts $resolvedPath $frameworks $packageManagers $buildCommands $testCommands $notableFiles
        Add-AuditPowerShellFacts $resolvedPath $languages $buildCommands $testCommands $notableFiles
        Add-AuditDocumentedCommandFacts $resolvedPath $languages $buildCommands $testCommands $notableFiles
        Add-AuditDesignDocumentFacts $resolvedPath $languages $frameworks $packageManagers $buildCommands $testCommands $capabilities $notableFiles $risks $artifactCapabilities $requirementSignals
        Add-AuditCiWorkflowFacts $resolvedPath $buildCommands $testCommands $notableFiles
        Add-AuditArtifactManifestFacts $resolvedPath $artifactCapabilities $requirementSignals
        Add-AuditArtifactSourceFacts $resolvedPath $artifactCapabilities $risks $requirementSignals
        if ($null -ne $script:AuditLastSourceScanCoverage) { $scanCoverage = $script:AuditLastSourceScanCoverage }
        $slnFiles = @(Get-ChildItem -LiteralPath $resolvedPath -Filter "*.sln" -File -ErrorAction SilentlyContinue)
        $csprojFiles = @(Get-AuditRecursiveFiles $resolvedPath "*.csproj" 1)
        if ($slnFiles.Count -gt 0 -or $csprojFiles.Count -gt 0) {
            Add-AuditUniqueValue $languages "dotnet"
        }
    }

    return [pscustomobject]([ordered]@{
        schema_version = 1
        scanned_at = (Get-Date).ToString("o")
        target = [ordered]@{
            name = $targetName
            path = $inputPath
            resolved_path = $resolvedPath
            exists = $exists
        }
        git = $gitInfo
        detected = [ordered]@{
            languages = @($languages)
            package_managers = @($packageManagers)
            frameworks = @($frameworks)
            build_commands = @($buildCommands)
            test_commands = @($testCommands)
            capabilities = @($capabilities)
            artifact_capabilities = @(ConvertTo-AuditArtifactCapabilityArray $artifactCapabilities)
            requirement_signals = @(ConvertTo-AuditRequirementSignalArray $requirementSignals)
            agent_rule_files = @($agentRuleFiles)
            notable_files = @($notableFiles)
        }
        scan_coverage = $scanCoverage
        risks = @($risks)
    })
}
