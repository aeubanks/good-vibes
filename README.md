# Good Vibes

An Antigravity plugin and per-repository skill/hook kit for autonomous, design-first coding built around a **coordinator-gated** architecture so coding agents can never self-certify or skip design review:

```text
Main Session (thin coordinator — never edits code or runs builds; ~20 lines/PR)
  ├─ 1. Spawns `design-reviewer` (Pre-Code Gate, non-trivial) ──► APPROVE / SPLIT / REDESIGN
  ├─ 2. Spawns `coder` on a branch                            ──► codes, squashes 1 commit, runs pre-merge-check.sh + tests (NO merge)
  ├─ 3. Spawns/reuses `design-reviewer` (Diff Audit, always)  ──► audits exact commit SHA → PASS (AUDITED_SHA) or REVISE
  │       └─ REVISE (max 2 rounds) ──► relays REQUIRED_EDITS back to same `coder`, re-audits (escalates if still failing)
  └─ 4. Runs `skills/design-gate/scripts/land-branch.sh <branch> --sha <AUDITED_SHA>` ──► verifies & fast-forwards `main`
```

*(Mechanical, obvious-scope single-concern changes — straightforward renames, docs/config edits, or localized one-site fixes with no new types, boundaries, dependencies, or architectural choices — may skip Step 1; when in doubt, run Step 1, and never skip Step 3. For `SPLIT` plans or pre-existing bugs discovered mid-task, the coordinator lands each standalone commit sequentially to `main` via steps 2–4 with a fresh `coder` per commit, keeping `design-reviewer` alive across the sequence.)*

## Components

- **Coordinator & invariant rules** (`rules/AGENTS.md`): Role separation and non-negotiable design invariants.
- **Branch implementer** (`agents/coder.md`): Disposable single-change coder (1 squashed commit on a branch, no merge authority).
- **Adversarial read-only reviewer** (`agents/design-reviewer.md`): Runs Pre-Code Gate and Pre-PR Diff Audit on exact `AUDITED_SHA`.
- **Design-gate workflow & references** (`skills/design-gate/SKILL.md`, `skills/design-gate/references/examples.md`, `skills/design-gate/references/rust-baseline.md`): Canonical 4-step workflow, Rust project baseline, escalation ladder, and before/after taste examples.
- **Commit message guide** (`skills/commit-message/SKILL.md`): Concise imperative subjects, why/design/impact prose, and accuracy against the final diff.
- **Pre-merge checks** (`skills/design-gate/scripts/pre-merge-check.sh`): Runs repo-local checks, auto-detected formatters/linters, hygiene scans, and diff stats.
- **Branch landing** (`skills/design-gate/scripts/land-branch.sh`): Enforces pre-landing safety/history checks and fast-forwards `main` to `AUDITED_SHA`.
- **Installer** (`scripts/install.sh`): Symlinks the global Antigravity plugin or per-repo skills, and optionally scaffolds `ARCHITECTURE.md` and installs a git `pre-push` hook.
- **Architecture template** (`templates/ARCHITECTURE.md`): Template scoped to core types, ownership, dependency boundaries, and invariants.

## Install

```bash
# Antigravity (global plugin — symlinked to this directory)
./scripts/install.sh antigravity

# Per-repository skills + ARCHITECTURE.md + git pre-push deterministic hook
./scripts/install.sh repo /path/to/repo --arch --hook
```

## Per-Repo Deterministic Checks

Drop an executable `.design-checks.sh` (or `.agents/pre-merge.sh`) in any repo root to run repo-specific deterministic checks (build, unit tests, custom linters) automatically whenever `pre-merge-check.sh` runs.

## Growing Taste Examples Over Time

Whenever you push back on an agent's design, add a 3-bullet entry (`Anti-pattern` / `Better design` / `Principle`) to `skills/design-gate/references/examples.md`. Because `scripts/install.sh` symlinks directly to this repository, Antigravity and linked repositories pick up updates immediately.
