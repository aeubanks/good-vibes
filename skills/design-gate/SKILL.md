---
name: design-gate
description: >-
  Coordinator-gated autonomous design discipline workflow: builder Design
  Proposal and Pre-Code Design Gate, atomic commit splitting, warm builder
  implementation, deterministic pre-merge checks, Pre-PR Diff Audit loop,
  merging verified commits into main, and async design-decision surfacing.
---

# Design Gate Workflow (Coordinator-Gated)

The **main coordinator** owns the review loop and merges verified commits into `main`. **`builder`** stays warm across proposal, implementation, and split commits on dedicated branches and never merges on its own. **`design-reviewer`** is read-only and gates non-trivial changes before code and every commit before merge.

Avoid extra coordinator housekeeping turns: skip progress checklists (such as `update_steps`) on single-commit tasks, and reserve them for multi-commit `SPLIT` sequences.

For concrete taste calibration, read [examples.md](./references/examples.md).

---

## Step 1: Design Proposal & Pre-Code Gate (Coordinator → `builder` → `design-reviewer`)

**Skip Step 1 by default** for docs, prompts, config edits, straightforward renames, and localized single-file fixes with no new types, cross-module boundaries, dependencies, or multi-concern scope — go straight to Step 2 → Step 3 → Step 4. Never skip Step 3 (Pre-PR Diff Audit).

Run Step 1 before editing code for non-trivial changes: new features, API/data-model/boundary choices, multi-concern requests, cross-file refactors, new dependencies, or anything ambiguous:

1. **Prior `research` handoff**: If a `research` subagent already investigated the repo or external docs, forward its concrete findings or scratch path to `builder` and `design-reviewer` so neither repeats those lookups.
2. **Design Proposal (`builder`, read-only)**: Spawn `builder` with `Workspace="inherit"` in **Design Proposal** mode to inspect the codebase once and return a compact proposal (`file:line` references, relevant APIs, proposed design, commit split if multi-concern, and open risks).
3. **Pre-Code Gate (`design-reviewer`)**: Spawn `design-reviewer` in **Pre-Code Gate** mode with the user's request, `builder`'s proposal, and any forwarded `research` findings. `design-reviewer` verifies cited references/APIs and returns `VERDICT` (`APPROVE`, `SPLIT`, or `REDESIGN`), `REQUIRED_PLAN`, and any `TRICKY_DECISIONS` (see `agents/design-reviewer.md`).
4. **Forward verdict**: Pass the verdict and `REQUIRED_PLAN` (including `REDESIGN`'s concrete replacement plan) back to the **same warm `builder`** in Step 2. For `SPLIT` (or any multi-commit `REQUIRED_PLAN`), execute Steps 2–4 once per ordered commit, landing each onto `main` before starting the next (including behavior-preserving prep refactors before features).

## Step 2: Implementation (Coordinator → `builder`)

Run one `builder` at a time with `Workspace="inherit"` so local build directories (such as Cargo's `target/`) stay warm. Do **not** run a coordinator pre-dispatch `git status` check — `builder` verifies a clean working tree on Turn 1 before branching and stops to report if dirty (in which case ask the user to commit or stash changes first).

Reuse the **same warm `builder`** from Step 1 and across sequential `SPLIT` commits (landing each commit onto `main` before starting the next so `builder` branches from updated `main`). Spawn a fresh `builder` only when Step 1 was skipped, or if the existing `builder`'s context is heavily polluted by a noisy debugging detour or approaches compaction. Pass either the `design-reviewer` verdict and that commit's scoped `REQUIRED_PLAN`, or — when Step 1 was skipped — the user request, a concise single-commit scope, and any forwarded `research` findings.

`builder` implements the scoped task as a single squashed, verified commit on a dedicated branch and returns a compact audit report (see `agents/builder.md`). If `builder` stops on an unrelated pre-existing bug, land that fix onto `main` first via Steps 1–4 and resume/rebase; if `builder` stops on any other blocker, escalate the blocker and any paused branch name to the user.

## Step 3: Pre-PR Diff Audit Loop (Coordinator ↔ `design-reviewer` ↔ `builder`)

1. The coordinator reuses the active Step 1 `design-reviewer` subagent — or spawns one if Step 1 was skipped — for **Pre-PR Diff Audit** targeting the exact `Commit SHA` / branch diff from `builder`.
2. **`REVISE` (max 2 rounds)**: Coordinator sends only `REQUIRED_EDITS` and the audited SHA back to the **same** `builder` subagent, omitting repeated Cargo or check boilerplate already owned by `builder.md` and `pre-merge-check.sh`. `builder` applies the cuts/simplifications, amends its single branch commit, re-runs the deterministic checks, and returns the new `Commit SHA`. Coordinator sends the updated SHA back to the **same** `design-reviewer` for re-audit. If the diff still fails after 2 `REVISE` rounds, stop and escalate to the user with the remaining `REQUIRED_EDITS`.
3. **`PASS` (with `AUDITED_SHA` matching the branch's `HEAD`)**: Proceed to Step 4.

## Step 4: Land via `land-branch.sh` & Cleanup (Coordinator)

1. **Land via `land-branch.sh`**: Never use raw `git merge`. Run `skills/design-gate/scripts/land-branch.sh <branch> --sha <AUDITED_SHA>` to run pre-landing safety/history checks, fast-forward `main`, and delete `<branch>`. Upstream-PR repositories can override this step with a workspace rule (e.g., `.agents/rules/upstream.md`) to leave each audited 1-commit branch ready for upstream PRs while still completing subagent cleanup and reporting.
2. **Clean up subagents**: Keep both `builder` and `design-reviewer` alive across intermediate commits of a `SPLIT` sequence. On the final commit (or single-commit task), batch `land-branch.sh` and `manage_subagents(kill)` for both subagents in the same turn.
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
