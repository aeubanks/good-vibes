---
name: design-gate
description: >-
  Coordinator-gated autonomous design discipline workflow: Pre-Code Design Gate,
  atomic commit splitting, isolated coder implementation,
  deterministic pre-merge checks, Pre-PR Diff Audit loop, merging verified
  commits into main, and async design-decision surfacing.
---

# Design Gate Workflow (Coordinator-Gated)

The **main coordinator** owns the review loop and merges verified commits into `main`. **`coder`** implements on a branch and never merges on its own. **`design-reviewer`** is read-only and gates non-trivial changes before code and every commit before merge.

Avoid extra coordinator housekeeping turns: skip progress checklists (such as `update_steps`) on single-commit tasks, and reserve them for multi-commit `SPLIT` sequences.

For concrete taste calibration, read [examples.md](./references/examples.md).

---

## Step 1: Pre-Code Design Gate (Coordinator → `design-reviewer`)

Run Step 1 before editing code for any non-trivial change: new features, API/data-model/boundary choices, multi-concern requests, refactors, new dependencies, or anything ambiguous.

Mechanical, obvious-scope single-concern changes (straightforward renames, docs/config edits, or localized one-site fixes with no new types, boundaries, dependencies, or architectural choices) may skip Step 1 and go straight to Step 2 → Step 3 → Step 4. When in doubt, run Step 1; never skip Step 3 (Pre-PR Diff Audit).

When running Step 1, the coordinator spawns `design-reviewer` for **Pre-Code Gate** with the user's request (and any relevant context). `design-reviewer` returns `VERDICT` (`APPROVE`, `SPLIT`, or `REDESIGN`), `REQUIRED_PLAN`, and any `TRICKY_DECISIONS` (see `agents/design-reviewer.md`).

For `SPLIT` (or any multi-commit `REQUIRED_PLAN`), execute Steps 2–4 once per ordered commit, landing each onto `main` before starting the next (including behavior-preserving prep refactors before features). Likewise, if `coder` discovers a pre-existing bug while implementing, pause the current commit, run Steps 1–4 to fix and land the pre-existing bug onto `main` first, then resume/rebase on top.

## Step 2: Isolated Implementation (Coordinator → `coder`)

Run one `coder` at a time with `Workspace="inherit"` on a clean working tree so local build directories (such as Cargo's `target/`) stay warm. If the working tree is dirty, stop and ask the user to commit or stash changes first. Spawn a **fresh `coder` subagent per commit** against the updated `main`, passing either the `design-reviewer` verdict and that commit's scoped `REQUIRED_PLAN`, or — when Step 1 was skipped — the user request and a concise single-commit scope.

`coder` implements the scoped task on a dedicated branch as a single squashed commit, runs `skills/design-gate/scripts/pre-merge-check.sh --single-commit` plus the repo's build/lint/test suite, and returns a compact report with the branch name, `Commit SHA`, diff budget, summary, and any `Design Decisions for Human Review` (see `agents/coder.md`). If `coder` stops due to a missing environment prerequisite, stop and notify the user with what is missing (and any paused branch) instead of trying to resolve or work around it.

## Step 3: Pre-PR Diff Audit Loop (Coordinator ↔ `design-reviewer` ↔ `coder`)

1. The coordinator reuses the active Step 1 `design-reviewer` subagent — or spawns one if Step 1 was skipped — for **Pre-PR Diff Audit** targeting the exact `Commit SHA` / branch diff from `coder`.
2. **`REVISE` (max 2 rounds)**: Coordinator sends only `REQUIRED_EDITS` and the audited SHA back to the **same** `coder` subagent, omitting repeated Cargo or check boilerplate already owned by `coder.md` and `pre-merge-check.sh`. `coder` applies the cuts/simplifications, amends its single branch commit, re-runs the deterministic checks, and returns the new `Commit SHA`. Coordinator sends the updated SHA back to the **same** `design-reviewer` for re-audit. If the diff still fails after 2 `REVISE` rounds, stop and escalate to the user with the remaining `REQUIRED_EDITS`.
3. **`PASS` (with `AUDITED_SHA` matching the branch's `HEAD`)**: Proceed to Step 4.

## Step 4: Land to `main` via `land-branch.sh` & Surface Tricky Decisions (Coordinator)

1. **Land via `land-branch.sh`**: Never use raw `git merge`. Run `skills/design-gate/scripts/land-branch.sh <branch> --sha <AUDITED_SHA>` to run pre-landing safety/history checks, fast-forward `main`, and delete `<branch>`. Upstream-PR repositories can override this step with a workspace rule (e.g., `.agents/rules/upstream.md`) to leave each audited 1-commit branch ready for upstream PRs while still completing subagent cleanup and reporting.
2. **Clean up subagents**: Kill the finished `coder` subagent (`manage_subagents(kill)`) after each commit lands; keep the active `design-reviewer` alive across all commits in the sequence and kill it once the final commit lands.
3. **Report concisely to the user**:
   - Merged commit SHA(s) / PR link(s) + net LOC
   - 1–2 sentence summary (noting the commit sequence when split)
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

## Post-Hoc Escalation Ladder (Turning Corrections Into Guardrails)

Whenever human review catches a recurring issue, push the fix as low down the stack as possible so it never recurs:

1. **Type system & module privacy** (best): Private fields, smart constructors, `pub(crate)` visibility, or splitting a pure `core` crate from I/O.
2. **Compiler & Clippy lints**: `Cargo.toml` `[lints]` or `clippy.toml` `disallowed-methods` / `disallowed-types`.
3. **Deterministic script**: A check in `pre-merge-check.sh` or repo-local `.design-checks.sh`.
4. **Taste example** (last resort): A 3-bullet entry (`Anti-pattern` / `Better design` / `Principle`) in [examples.md](./references/examples.md).
