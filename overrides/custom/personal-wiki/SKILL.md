---
name: personal-wiki
description: Query, ingest, or lint cross-repo experience and ADRs in D:\CODE\personal-wiki. Use for reusable pitfalls, architecture decisions, or closeout distillation; do not use for repo-local code, mandatory guardrails, or unverified guesses.
---

# Personal Wiki (`D:\CODE\personal-wiki`)

Use this skill to read from or distill reusable cross-repo experience into the standalone personal knowledge base.

## Root Resolution

- Resolve wiki root from `$env:PERSONAL_WIKI_DIR`; default to `D:\CODE\personal-wiki`.
- If the directory does not exist on the current machine, report it plainly and continue without inventing wiki entries.

## 1. Query (Auto-Read Before / During Coding)

Trigger when encountering cross-repo Windows/PowerShell/Python/CLI pitfalls, cross-project architecture trade-offs, or recurring environment/tooling errors.

1. Read `INDEX.md` first to locate candidate files under `topics/` or `decisions/`.
2. Use `rg` (or configured search MCP if available) to read only the matching sections—never dump the entire wiki into context.
3. **Anti-poisoning rule**: Wiki entries are leads, never higher truth than live code. If an entry conflicts with current repository code, dependency versions, or runtime errors, follow live facts and note that the wiki entry needs updating.

## 2. Ingest (Semi-Auto Distillation on Closeout)

Run only when the user asks to record an experience or confirms a closeout distillation proposal. Never silently auto-write on every turn.

1. **Filter**: Only distill verified, cross-repo reusable findings (root cause, verified fix, applicability boundary) or durable ADRs. Exclude one-off debug logs, repo-only code details, and any secrets/tokens/credentials.
2. **Compile, do not append**: Check `INDEX.md` and merge into an existing topic page whenever possible, replacing or removing superseded conclusions rather than creating dated log files.
3. **Frontmatter contract**: Keep `id`, `title`, `status`, `updated_at`, `scope`, and `sources` valid; register any new file in `INDEX.md`.
4. **Verify & isolate**: Run `pwsh -NoProfile -File <wiki-root>\scripts\lint-wiki.ps1` (must exit `0`). Show a concise diff and commit only inside the `personal-wiki` repository—never mix wiki edits into a business repo commit.

## 3. Lint & Promotion

- Run `pwsh -NoProfile -File <wiki-root>\scripts\lint-wiki.ps1` on request or during periodic review to catch broken links, orphan pages, oversized pages (>300 lines), and secret tripwires.
- **Promotion ladder**:
  - Repeatedly hit hard invariant (>=2-3 repos) -> promote to a Hook, Linter, or regression test.
  - Repeatedly hit multi-step workflow -> promote to a dedicated Skill in `skills-manager`.
  - Obsolete entry -> archive or delete directly.
