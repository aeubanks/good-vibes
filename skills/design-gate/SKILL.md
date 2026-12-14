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

The coordinator spawns a fresh `coder` subagent sequentially in the default shared workspace so language build caches (like Cargo's `target/`) stay warm, with:
- The user request
- The exact `design-reviewer` verdict and `REQUIRED_PLAN`

`coder`:
1. Creates a dedicated branch from `main`.
2. Implements minimally following the plan and invariants.
3. Commits a single squashed commit ahead of `main` (following `../commit-message/SKILL.md`), then runs `./scripts/pre-merge-check.sh` plus the repository's build, lint, and test suite (fixing, amending, and re-running checks on any mechanical failure).
4. Returns only a compact report containing the branch name, exact `Commit SHA`, diff budget, summary, and any `Design Decisions for Human Review`.

## Step 3: Pre-PR Diff Audit Loop (Coordinator ↔ `design-reviewer` ↔ `coder`)

1. The coordinator spawns `design-reviewer` in **Mode 2: Pre-PR Diff Audit** targeting the exact `Commit SHA` / branch diff from `coder`.
2. **`REVISE`**: Coordinator sends `REQUIRED_EDITS` back to the **same** `coder` subagent. `coder` applies the cuts/simplifications, amends its single branch commit, re-runs Step 2.3 deterministic checks, and returns the new `Commit SHA`. Coordinator re-runs Diff Audit.
3. **`PASS` (with `AUDITED_SHA` matching the branch's `HEAD`)**: Proceed to Step 4.

## Step 4: Land to `main` via `land-branch.sh` & Surface Tricky Decisions (Coordinator)

1. Never merge with raw `git merge`. Land the branch via `./scripts/land-branch.sh <branch> --sha <AUDITED_SHA>`, which runs all pre-landing safety/history checks, fast-forwards `main`, and deletes `<branch>`. (If `main` moved before landing, have `coder` rebase onto `main`, re-run deterministic checks, and re-audit the new SHA first.)
2. Terminate finished `coder` and `design-reviewer` subagents once the commit is landed (`manage_subagents(kill)` in Antigravity) so idle subagents don't pile up.
3. Report concisely to the user:
   - Merged commit SHA / PR link + net LOC
   - 1–2 sentence summary (noting if split into refactor + feature commits)
   - `## Design Decisions for Human Review` — **only** when genuinely non-obvious tradeoffs exist (omit if straightforward):

```markdown
## Design Decisions for Human Review

- **<Topic>** (`path/to/file`): Chose **<A>** over **<B>** because <1-sentence invariant/simplicity reason>. *(Reversibility: easy / format-breaking / public API)*
```

---

## New Rust Project Baseline

When initializing a new Rust crate (or workspace, under `[workspace.lints.*]`), include these standard lints in `Cargo.toml`:

```toml
[lints.rust]
unsafe_code = "forbid"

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

Also ensure Cargo's dependency soak time (`[registry] global-min-publish-age = "7 days"`) is configured and never bypassed via `--config` or `CARGO_REGISTRY_GLOBAL_MIN_PUBLISH_AGE=0` (verified automatically by `pre-merge-check.sh`). Never silence lints with `#[allow(...)]` or `#[expect(...)]` without clear justification. For recurring repo-specific API bans (e.g., disallowing `HashMap` where determinism matters or `SystemTime::now` in favor of an injected clock), use Clippy's built-in `disallowed-methods` / `disallowed-types` entries in `clippy.toml` with a `reason` pointing to the preferred replacement.

---

## Post-Hoc Escalation Ladder (Turning Corrections Into Guardrails)

Whenever human review catches a recurring issue, push the fix as low down the stack as possible so it never recurs:

1. **Type system & module privacy** (best): Private fields, smart constructors, `pub(crate)` visibility, or splitting a pure `core` crate from I/O.
2. **Compiler & Clippy lints**: `Cargo.toml` `[lints]` or `clippy.toml` `disallowed-methods` / `disallowed-types`.
3. **Deterministic script**: A check in `pre-merge-check.sh` or repo-local `.design-checks.sh`.
4. **Taste example** (last resort): A 3-bullet entry (`Anti-pattern` / `Better design` / `Principle`) in [examples.md](./references/examples.md).
