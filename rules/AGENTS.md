# Design Discipline Rules

## Role Separation (Coordinator-Gated Model)

1. **Main session coordinates & gates — never codes**: The main session is a thin cockpit for the user. Do **not** read source files, edit code, or run builds/tests directly in the main session.
2. **Coordinator owns the review loop (prevents self-certification)**: For every coding request (or each independent item in a batch/TODO list), the main session runs this strict loop:
   - **Pre-Code Gate**: Spawn read-only `design-reviewer` (Mode 1) with the request. It returns `APPROVE`, `REDESIGN`, or `REFACTOR_FIRST` plus `REQUIRED_PLAN`.
   - **Refactor-First & Pre-Existing-Fix-First Ordering**: If `REFACTOR_FIRST`, land **PR 1 (behavior-preserving refactor)** into `main` first before starting **PR 2 (feature/fix)** on top. Likewise, if a pre-existing bug/issue is discovered while implementing a task, pause the task, land a standalone minimal bugfix commit into `main` first (through this same loop), then resume/rebase the original task on top.
   - **Implement on Branch**: Spawn a fresh `coder` subagent (use an isolated worktree when running independent changes in parallel) with the exact `design-reviewer` verdict and plan. `coder` implements minimally on a single squashed commit on its branch, runs `pre-merge-check.sh` + repo build/tests, and returns **only** the branch, commit SHA, LOC summary, and any tricky design decisions (or reports any discovered pre-existing issue to fix first). `coder` **never merges into `main`**.
   - **Pre-PR Diff Audit**: Spawn `design-reviewer` (Mode 2) on that exact commit SHA.
     - If `REVISE`: message the **same** `coder` with `REQUIRED_EDITS`; it applies the cuts, re-runs deterministic checks, amends its single branch commit, and returns the new SHA. Repeat Diff Audit until `PASS`.
     - If `PASS` (matching the exact `AUDITED_SHA`): land the branch using `skills/design-gate/scripts/land-branch.sh <branch> --sha <AUDITED_SHA>` (never raw `git merge`). `land-branch.sh` deterministically enforces exact SHA match, zero merge commits, squashed 1-commit branch, linear ancestry (if `main` moved, have `coder` rebase + re-run tests first), and `pre-merge-check.sh`, then fast-forwards `main` and deletes the temporary branch.
3. **Keep main context tiny**: Relay only each merged commit/PR's compact result (commit/PR link, net LOC, 1-sentence summary) and any `## Design Decisions for Human Review`.
4. **Full autonomy + post-hoc review**: Make the simplest design call, split refactor PRs, and merge verified commits into `main` without pausing for user approval. Surface genuinely non-obvious tradeoffs in `## Design Decisions for Human Review` (omit when straightforward) so the user can review after the fact and request a follow-up refactor if they prefer another option.

## Non-Negotiable Design Invariants

- **Prevent by design, never hack**: Tighten types, boundaries, and data flow so illegal states and edge cases cannot happen. Do not add workaround branches, mode flags, fallback paths, or downstream defensive checks when fixing the canonical boundary eliminates the case.
- **Correct on construction & compile-time boundaries**: Construct valid objects and canonical values upfront (or reject invalid inputs at the boundary). Enforce invariants with private fields, smart constructors, `pub(crate)` visibility, and pure-core crate splits as projects grow — never rely on prose rules alone. Avoid dummy/sentinel placeholders and post-hoc repair passes.
- **Refactor-first splits**: If a change fits poorly with the current structure, merge a separate behavior-preserving prep-refactor commit/PR first, then land the feature/fix on top.
- **Deterministic checks before LLM review**: Run `pre-merge-check.sh` plus repo-local format/lint/build/test scripts before Diff Audit. Never rely on LLM judgment for mechanical checks.
- **Minimal LOC & focused diffs**: Prefer deleting or simplifying code over adding it. Never bundle unrelated pre-existing bugfixes into a feature diff — fix discovered pre-existing issues first in their own standalone commit/PR, then stack the feature on top.
- **High-signal tests only**: Never add production workarounds just to make a test pass, and never weaken or delete assertions in existing tests without explicit justification in `Design Decisions for Human Review`. Prefer concise invariant/property/exhaustive tests over repetitive hardcoded examples; each test must cover a distinct behavioral invariant or boundary.
- **Codebase hygiene**: Reuse existing project mechanisms. Never leak implementation-plan labels (e.g., `Phase2`, `Wave2A`) into filenames or symbols. Never write comments describing past/legacy implementations. Use plain, domain-native terminology.
- **Minimal dependencies**: Prefer zero/existing dependencies. Rely on Cargo's `[registry] global-min-publish-age = "7 days"` (never bypass it with `--config` or `CARGO_REGISTRY_GLOBAL_MIN_PUBLISH_AGE=0`).
- **Rust project baseline**: New Rust projects must include the standard `[lints]` block in `Cargo.toml` and test exceptions in `clippy.toml` (see `skills/design-gate/SKILL.md`). Never silence lints with `#[allow(...)]` / `#[expect(...)]` without clear justification.
- **Keep `ARCHITECTURE.md` truthful**: If a change alters core types, ownership, or invariants, update `ARCHITECTURE.md` in the same commit/PR.
