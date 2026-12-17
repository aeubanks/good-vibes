---
name: design-gate
description: >-
  Coordinator-gated autonomous design discipline workflow: Pre-Code Design Gate,
  refactor-first commit/PR splitting, isolated coder implementation,
  deterministic pre-merge checks, Pre-PR Diff Audit loop, merging verified
  commits into main, and async design-decision surfacing.
---

# Design Gate Workflow (Coordinator-Gated)

The **main coordinator** owns the review loop and merges verified commits into `main`. **`coder`** implements on a branch and never merges on its own. **`design-reviewer`** is read-only and gates every change before code and before merge.

For concrete taste calibration, read [examples.md](./references/examples.md).

---

## Step 1: Pre-Code Design Gate (Coordinator → `design-reviewer`)

Before any code is edited, the coordinator spawns `design-reviewer` in **Mode 1: Pre-Code Gate** with the user's request (and any relevant context).

`design-reviewer` reads `ARCHITECTURE.md` (if present), relevant code, and [examples.md](./references/examples.md), and returns:
- `VERDICT: APPROVE | REDESIGN | REFACTOR_FIRST`
- `REQUIRED_PLAN`
- `TRICKY_DECISIONS` (if any)

If `VERDICT` is `REFACTOR_FIRST`, execute Steps 2–4 **first** for the behavior-preserving prep refactor and land it onto `main`, then repeat Steps 2–4 for the feature/fix cleanly on top of the updated `main`. Likewise, if `coder` discovers a pre-existing bug while implementing, pause the feature, run Steps 1–4 to fix and land the pre-existing bug onto `main` first, then resume/rebase the feature on top.

## Step 2: Isolated Implementation (Coordinator → `coder`)

The coordinator spawns a fresh `coder` subagent with the user request and the exact `design-reviewer` verdict and `REQUIRED_PLAN`:
- **Single sequential change on a clean working tree**: Use `Workspace="inherit"` so local build directories (such as Cargo's `target/`) stay warm.
- **Parallel independent commits (or a dirty main working tree)**: Use `Workspace="share"` to give each `coder` an isolated linked git worktree (with its own `target/`) while sharing `.git` refs and objects. Pair with `sccache` (see Rust baseline below) to avoid cold recompiles across worktrees.

`coder`:
1. Creates a dedicated branch from `main`.
2. Implements minimally following the plan and invariants.
3. Commits a single squashed commit ahead of `main` (following `../commit-message/SKILL.md`), then runs `./scripts/pre-merge-check.sh` plus the repository's build, lint, and test suite (fixing, amending, and re-running checks on any mechanical failure).
4. Returns only a compact report containing the branch name, exact `Commit SHA`, diff budget, summary, and any `Design Decisions for Human Review`.

## Step 3: Pre-PR Diff Audit Loop (Coordinator ↔ `design-reviewer` ↔ `coder`)

1. The coordinator reuses the active Step 1 `design-reviewer` subagent in **Mode 2: Pre-PR Diff Audit** targeting the exact `Commit SHA` / branch diff from `coder` (spawn a new one only if none is active, e.g., Commit 2 of a `REFACTOR_FIRST` split).
2. **`REVISE`**: Coordinator sends only `REQUIRED_EDITS` and the audited SHA back to the **same** `coder` subagent, omitting repeated Cargo, `sccache`, or check boilerplate already owned by `coder.md` and `pre-merge-check.sh`. `coder` applies the cuts/simplifications, amends its single branch commit, re-runs Step 2.3 deterministic checks, and returns the new `Commit SHA`. Coordinator sends the updated SHA back to the **same** `design-reviewer` for re-audit.
3. **`PASS` (with `AUDITED_SHA` matching the branch's `HEAD`)**: Proceed to Step 4.

## Step 4: Land to `main` via `land-branch.sh` & Surface Tricky Decisions (Coordinator)

1. Keep both `coder` and `design-reviewer` alive across `REVISE` rounds and any rebase onto updated `main` (e.g., after an earlier parallel branch lands: have `coder` rebase onto `main`, re-run deterministic checks, and send the new SHA to the same `design-reviewer` for re-audit) until after `land-branch.sh` succeeds.
2. Once `design-reviewer` returns `PASS` on a commit fast-forwardable onto current `main`, terminate a `Workspace="share"` `coder` (`manage_subagents(kill)`) **before** calling `land-branch.sh` so its linked worktree releases the branch checkout while preserving commits in shared `.git`.
3. Never merge with raw `git merge`. Land the branch via `./scripts/land-branch.sh <branch> --sha <AUDITED_SHA>`, which runs all pre-landing safety/history checks, fast-forwards `main`, and deletes `<branch>`. Upstream-PR repositories can override this step with a workspace rule (e.g., `.agents/rules/upstream.md`) to leave each audited 1-commit branch ready for upstream PRs while still completing subagent cleanup and final reporting.
4. Terminate any remaining finished `coder` and `design-reviewer` subagents once `land-branch.sh` succeeds (`manage_subagents(kill)` in Antigravity) so idle subagents don't pile up.
5. Report concisely to the user:
   - Merged commit SHA / PR link + net LOC
   - 1–2 sentence summary (noting if split into refactor + feature commits)
   - `## Design Decisions for Human Review` — default to omitting the section (or returning `None` in subagent reports); most commits have zero entries.
     - **Include only when genuinely ambiguous**: a reasonable engineer could plausibly prefer the alternative — product/UX ambiguity, two defensible architectures with no clear winner, a breaking or hard-to-reverse contract, an intentional behavior regression, or a weakened/deleted existing test assertion.
     - **Never include obviously-right engineering calls**: failing closed, enforcing invariants at boundaries, cutting dead code, or following standard conventions.

```markdown
## Design Decisions for Human Review

- **<Topic>** (`path/to/file`)
  - **Chose**: <What was chosen in plain English.>
  - **Instead of**: <The main alternative considered.>
  - **Why**: <Why this option was picked over the alternative; mention breaking/format/API impact only if applicable.>
```

---

## New Rust Project Baseline

When initializing a new Rust crate (or workspace, under `[workspace.lints.*]`), include these standard lints in `Cargo.toml`:

```toml
[lints.rust]
unsafe_code = "forbid"
unused = { level = "deny", priority = -1 }

[lints.clippy]
unwrap_used = "deny"
expect_used = "deny"
panic = "deny"
todo = "deny"
unimplemented = "deny"
dbg_macro = "deny"
```

And add `clippy.toml` at the repo root so unit tests stay ergonomic without `#[allow(...)]` clutter:

```toml
allow-unwrap-in-tests = true
allow-expect-in-tests = true
allow-panic-in-tests = true
```

These `allow-*-in-tests = true` settings cover `#[cfg(test)]` modules and `#[test]` functions, not non-`#[test]` helpers in `tests/*.rs` integration test crates; prefer pattern matching, assertions, or returning `Result` in those helpers instead of `unwrap()` or `expect()`.

Also ensure Cargo's dependency soak time (`[registry] global-min-publish-age = "7 days"`) is configured and never bypassed via `--config` or `CARGO_REGISTRY_GLOBAL_MIN_PUBLISH_AGE=0` (verified automatically by `pre-merge-check.sh`). Never silence lints with `#[allow(...)]` or `#[expect(...)]` without clear justification. For recurring repo-specific API bans (e.g., disallowing `HashMap` where determinism matters or `SystemTime::now` in favor of an injected clock), use Clippy's built-in `disallowed-methods` / `disallowed-types` entries in `clippy.toml` with a `reason` pointing to the preferred replacement.

For shared compilation caching across linked worktrees, use `sccache >= 0.21.0` with `[build] rustc-wrapper = "sccache"` in `~/.cargo/config.toml` and keep Cargo's default incremental compilation enabled. Invoke Cargo with `SCCACHE_BASEDIRS="$(git rev-parse --show-toplevel)"` (must be the worktree root itself, never a parent directory like `/tmp`) and `SCCACHE_ALLOW_INCREMENTAL=cache`; `pre-merge-check.sh` exports both defaults automatically.

---

## Post-Hoc Escalation Ladder (Turning Corrections Into Guardrails)

Whenever human review catches a recurring issue, push the fix as low down the stack as possible so it never recurs:

1. **Type system & module privacy** (best): Private fields, smart constructors, `pub(crate)` visibility, or splitting a pure `core` crate from I/O.
2. **Compiler & Clippy lints**: `Cargo.toml` `[lints]` or `clippy.toml` `disallowed-methods` / `disallowed-types`.
3. **Deterministic script**: A check in `pre-merge-check.sh` or repo-local `.design-checks.sh`.
4. **Taste example** (last resort): A 3-bullet entry (`Anti-pattern` / `Better design` / `Principle`) in [examples.md](./references/examples.md).
