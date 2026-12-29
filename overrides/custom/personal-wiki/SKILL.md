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

1. **Tiered retrieval (fast path first)**:
   - Read `INDEX.md` first to locate candidate files under `topics/` or `decisions/`.
   - For exact symbols, error codes, or small wiki scale, prefer `rg` or `qmd search` (BM25, millisecond latency, zero model cold-start) and read only matching sections—never dump the entire wiki into context.
   - Use `qmd query` (hybrid + rerank) or `qmd` MCP only for fuzzy conceptual lookups or when the wiki scales beyond quick index scanning.
2. **Anti-poisoning rule**: Wiki entries are leads, never higher truth than live code. If an entry conflicts with current repository code, dependency versions (`applies_to`), or runtime errors, follow live facts and note that the wiki entry needs updating.

## 2. Ingest (Semi-Auto Distillation on Closeout)

Run only when the user asks to record an experience (e.g. "沉淀wiki") or confirms a closeout distillation proposal. Never silently auto-write on every turn.

1. **Triage first (route by asset type before writing)**: Classify candidate learnings into their true home and present a concise routing list—write **only** L3 items into `personal-wiki`:
   - Cross-repo pitfall, troubleshooting fix, toolchain boundary, or durable ADR -> **write to `personal-wiki`** (`topics/` or `decisions/`).
   - Cross-repo recurring multi-step workflow or specialist capability -> **route to `skills-manager`** (create/update a Skill, not wiki).
   - Non-negotiable guardrail (format, generated-file lock, secret, regression bug) -> **route to repo Hook / Linter / regression test** (not wiki).
   - Repo-local commands, structure, or single-repo conventions -> **route to that repo's `AGENTS.md`** (not wiki).
2. **Quick L4 capture (optional)**: If there is no time to compile during a task, drop a raw note into `raw/` via `pwsh -NoProfile -File <wiki-root>\scripts\capture-raw.ps1 -Title "<title>" -Source "<repo>" -Note "<summary>"` (excluded from `INDEX.md` and `qmd` search).
3. **Filter**: Only distill verified, cross-repo reusable findings (root cause, verified fix, applicability boundary) or durable ADRs. Exclude one-off debug logs, repo-only code details, and any secrets/tokens/credentials.
4. **Compile, do not append**: Check `INDEX.md` and merge into an existing topic page whenever possible, replacing or removing superseded conclusions rather than creating dated log files.
5. **Frontmatter & single-source index**: Keep `id`, `title`, `summary`, `status` (`active|deprecated|archived`), `updated_at`, `scope`, and `sources` (plus optional `applies_to` / `supersedes`) valid; run `pwsh -NoProfile -File <wiki-root>\scripts\build-index.ps1` to regenerate `INDEX.md`.
6. **Verify & isolate**: Run `pwsh -NoProfile -File <wiki-root>\scripts\lint-wiki.ps1` (must exit `0`). Show a concise diff and commit only inside the `personal-wiki` repository—never mix wiki edits into a business repo commit.

## 3. Lint & Promotion

- Run `pwsh -NoProfile -File <wiki-root>\scripts\lint-wiki.ps1` on request or during periodic review to catch broken links, index drift, invalid status, oversized pages (>300 lines), and secret tripwires.
- **Promotion ladder**:
  - Repeatedly hit hard invariant (>=2-3 repos) -> promote to a Hook, Linter, or regression test.
  - Repeatedly hit multi-step workflow -> promote to a dedicated Skill in `skills-manager`.
  - Obsolete entry -> archive or delete directly.
