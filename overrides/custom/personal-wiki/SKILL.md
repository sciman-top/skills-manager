---
name: personal-wiki
description: Query, ingest, or lint cross-repo experience and ADRs in D:\CODE\personal-wiki. Use for reusable pitfalls, architecture decisions, or closeout distillation; do not use for repo-local code, mandatory guardrails, or unverified guesses.
---

# Personal Wiki (`D:\CODE\personal-wiki`)

Use this skill to read from or distill reusable cross-repo experience into the standalone personal knowledge base.

## Root Resolution

- Resolve wiki root from `$env:PERSONAL_WIKI_DIR`; default to `D:\CODE\personal-wiki`.
- If the directory does not exist on the current machine, report it plainly and continue without inventing wiki entries.
- **Contract preflight**: read `<wiki-root>\scripts\contract.json`, the data-plane contract that this skill's own `contract.json` snapshots. If it is missing or its `version` is lower than 3, report that the wiki checkout is older than this skill expects (`git -C <wiki-root> pull`), stay read-only with `rg`, and do not run the scripts below.

## 1. Query (Search First; Never Dump the Wiki)

Trigger when encountering cross-repo Windows/PowerShell/Python/CLI pitfalls, cross-project architecture trade-offs, or recurring environment/tooling errors.

1. **Route by query shape** (latencies measured on the reference machine; rationale in the wiki's `decisions/adr-004-local-hybrid-index.md`):
   - ASCII identifiers, error codes, commands: `qmd search "<term>" -c personal-wiki` (BM25, about 0.5 s) or `rg` over `topics/` and `decisions/`.
   - Chinese natural language or a paraphrase: `qmd vsearch "<phrase>" -c personal-wiki` (local vector model, about 10 s). Chinese BM25 only matches exact character runs, so also try short terms taken verbatim from the error text.
   - `qmd query` (17–93 s) is for librarian-style sweeps only. `INDEX.md` is a generated catalog for browsing, not the first thing to read.
   - When `qmd` is not installed, use `rg`. Pages under `archive/` are history and stay out of the default retrieval set.
2. Read only the matched sections (`rg -n`, then the surrounding lines); never whole pages by default.
3. **Anti-poisoning rule**: Wiki entries are leads, never higher truth than live code. If an entry conflicts with current repository code, dependency versions (`applies_to`), or runtime errors, follow live facts and note that the wiki entry needs updating.

## 2. Ingest (Semi-Auto Distillation on Closeout)

Run only when the user asks to record an experience (e.g. "沉淀wiki") or confirms a closeout distillation proposal. Never silently auto-write on every turn.

1. **Triage first (route by asset type before writing)**: Classify candidate learnings into their true home and present a concise routing list—write **only** L3 items into `personal-wiki`:
   - Cross-repo pitfall, troubleshooting fix, toolchain boundary, or durable ADR -> **write to `personal-wiki`** (`topics/` or `decisions/`).
   - Cross-repo recurring multi-step workflow or specialist capability -> **route to `skills-manager`** (create/update a Skill, not wiki).
   - Non-negotiable guardrail (format, generated-file lock, secret, regression bug) -> **route to repo Hook / Linter / regression test** (not wiki).
   - Repo-local commands, structure, or single-repo conventions -> **route to that repo's `AGENTS.md`** (not wiki).
2. **Quick L4 capture (optional)**: If there is no time to compile during a task, drop a raw note into `raw/` via `pwsh -NoProfile -File <wiki-root>\scripts\capture-raw.ps1 -Title "<title>" -Source "<repo>" -Note "<summary>"` (excluded from `INDEX.md` and `qmd` search; more than 5 notes or a note older than 30 days raises a warning).
3. **Filter**: Only distill verified, cross-repo reusable findings (root cause, verified fix, applicability boundary) or durable ADRs. Exclude one-off debug logs, repo-only code details, and any secrets/tokens/credentials.
4. **Compile, do not append**: Check `INDEX.md` and merge into an existing topic page whenever possible, replacing or removing superseded conclusions rather than creating dated log files.
5. **Frontmatter (single source: the wiki's `scripts/contract.json`)**: keep `id` (must equal the file name), `title`, `summary`, `status` (`active|deprecated|archived`), `verified_at` (YYYY-MM-DD: the date the claims were last re-verified against reality, not the edit date, and never in the future), `scope` (first tag is the primary domain), and `sources` valid, plus optional `keywords` (synonyms, English names, error terms), `applies_to`, and `supersedes`. Then run `pwsh -NoProfile -File <wiki-root>\scripts\build-index.ps1` to regenerate `INDEX.md`.
6. **Retire by moving**: to replace a page, write the new page with `supersedes: [<old id>]`, set the old page to `status: deprecated` (or `archived` when nothing replaces it), and `git mv` it into `archive/`. Pages that are not `active` may not stay in `topics/` or `decisions/`.
7. **Verify & isolate**: Run `pwsh -NoProfile -File <wiki-root>\scripts\lint-wiki.ps1` (must exit `0`; the wiki's `pre-commit` hook runs the same lint). Show a concise diff and commit only inside the `personal-wiki` repository—never mix wiki edits into a business repo commit.

## 3. Lint & Promotion

- Run `pwsh -NoProfile -File <wiki-root>\scripts\lint-wiki.ps1` on request or during periodic review to catch contract violations, broken links, index drift, invalid status or location, oversized pages (>300 lines), and secret tripwires. `scripts/test-lint.ps1` is the wiki's regression suite; its CI runs it on every push.
- **Promotion ladder** (judged in the wiki's Librarian Lint, not by page-level source counts):
  - The same hard invariant hit in >=3 repos -> promote to a Hook, Linter, or regression test.
  - Repeatedly hit multi-step workflow -> promote to a dedicated Skill in `skills-manager`.
  - Obsolete entry -> move it to `archive/` (ingest step 6) or delete it directly.
