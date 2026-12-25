BeforeAll {
    $repoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
    $runnerPath = Join-Path $repoRoot 'scripts\weekly-skills-update.ps1'
}

Describe 'Weekly skills-only update automation' {
    It 'updates and commits only the skills lock without MCP or push mutations' {
        $text = Get-Content -LiteralPath $runnerPath -Raw -Encoding UTF8

        $text | Should -Match "'check-updates', '--json'"
        $text | Should -Match "'更新', '-Upgrade'"
        $text | Should -Match "'add', '--', 'skills.lock.json'"
        $text | Should -Match "'-Profile', 'quick', '-Verifier', 'lock'"
        $text | Should -Not -Match '同步MCP'
        # 2026-12-25 裁决：锁定提交后自动推 weekly-lock/* 分支并开 PR（不合并），
        # 但永不直接推 main。
        $text | Should -Match 'weekly-lock/'
        $text | Should -Match "'pr', 'create'"
        $text | Should -Not -Match "push', 'origin', 'main'"
        $text | Should -Not -Match 'AllowFlaggedContent'
    }

    # 2026-12-25 回归钉：PR#290 的 param 块语法错误靠文本断言抓不住，
    # 必须真实解析脚本（解析错误会让周五计划任务当场失败）。
    It 'parses as valid PowerShell (no syntax errors)' {
        $tokens = $null
        $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile($runnerPath, [ref]$tokens, [ref]$errors) | Out-Null
        @($errors).Count | Should -Be 0
    }

    It 'requires a clean main worktree and rejects unexpected tracked writes' {
        $text = Get-Content -LiteralPath $runnerPath -Raw -Encoding UTF8

        $text | Should -Match "branch -ne 'main'"
        $text | Should -Match 'tracked_worktree_dirty'
        $text | Should -Match 'unexpected tracked write set'
        $text | Should -Match 'FileShare]::None'
    }
}
