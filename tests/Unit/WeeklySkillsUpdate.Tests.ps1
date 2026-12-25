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

    # PR#290 的解析回归钉已于 2026-12-26 泛化为 BuildScript.Tests.ps1 的全仓扫描。

    It 'requires a clean main worktree and rejects unexpected tracked writes' {
        $text = Get-Content -LiteralPath $runnerPath -Raw -Encoding UTF8

        $text | Should -Match "branch -ne 'main'"
        $text | Should -Match 'tracked_worktree_dirty'
        $text | Should -Match 'unexpected tracked write set'
        $text | Should -Match 'FileShare]::None'
    }
}
