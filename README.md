# Design Discipline

A harness-independent, autonomous design-first coding framework built around a **coordinator-gated** architecture so coding agents can never self-certify or skip design review:

```text
Main Session (thin coordinator — never edits code or runs builds; ~20 lines/PR)
  ├─ 1. Spawns `design-reviewer` (Pre-Code Gate) ──► APPROVE / REDESIGN / REFACTOR_FIRST
  ├─ 2. Spawns `coder` on a branch               ──► codes, runs pre-merge-check.sh + tests, commits locally (NO merge)
  ├─ 3. Spawns `design-reviewer` (Diff Audit)    ──► audits exact commit SHA → PASS (AUDITED_SHA) or REVISE
  │       └─ REVISE ──► relays REQUIRED_EDITS back to same `coder`, re-audits until PASS
  └─ 4. Runs `scripts/land-branch.sh <branch> --sha <AUDITED_SHA>` ──► enforces linear 1-commit history + pre-merge-check.sh + fast-forwards `main`
```

*(If `REFACTOR_FIRST` or a pre-existing bug is discovered mid-task, the coordinator lands that standalone refactor/bugfix to `main` first, then runs steps 2–4 for the feature on top.)*

## Components

- **Coordinator & invariant rules** (`rules/AGENTS.md`): Enforces role separation, coordinator-gated review loops, and core design invariants.
- **Branch implementer** (`agents/coder.md`): Disposable single-change coder with no merge authority and no nested subagent dependencies.
- **Adversarial read-only reviewer** (`agents/design-reviewer.md`): Runs **Pre-Code Gate** and **Pre-PR Diff Audit** (signing off on exact `AUDITED_SHA`).
- **Workflow & taste examples** (`skills/design-gate/`): Full procedure plus `references/examples.md` containing real before/after examples mined from past code reviews.
- **Commit message guide** (`skills/commit-message/`): Plain imperative subjects matching repo style, concise why/design/impact prose, no bullet-wall dumps, and accuracy verification against the final diff.
- **Deterministic gates** (`scripts/pre-merge-check.sh` + `scripts/land-branch.sh`): `pre-merge-check.sh` runs repo-local check scripts, auto-detected formatters/linters (`cargo fmt`, `cargo clippy`, `clang-format`, etc.), Cargo bake-time config checks, linear-history & commit hygiene scans, and diff stats; `land-branch.sh` enforces exact `AUDITED_SHA`, zero merge commits, single squashed commit, linear fast-forward onto `main`, and runs `pre-merge-check.sh` before landing.
- **Per-repo mental model template** (`templates/ARCHITECTURE.md`): Invariant-first, <150-line architecture doc template.

## Wire Into Any Harness

```bash
# Antigravity (global plugin — symlinked to this directory)
./scripts/install.sh antigravity

# Claude Code
./scripts/install.sh claude

# Codex
./scripts/install.sh codex

# Gemini CLI
./scripts/install.sh gemini-cli

# Per-repository skill + ARCHITECTURE.md + git pre-push deterministic hook
./scripts/install.sh repo /path/to/repo --arch --hook
```

## Per-Repo Deterministic Checks

Drop an executable `.design-checks.sh` (or `.agents/pre-merge.sh`) in any repo root to run repo-specific deterministic checks (build, unit tests, custom linters) automatically whenever `pre-merge-check.sh` runs.

## Growing Taste Examples Over Time

Whenever you push back on an agent's design, add a 3-bullet entry (`Anti-pattern` / `Better design` / `Principle`) to `skills/design-gate/references/examples.md`. Because every harness links to this canonical directory, all harnesses pick up the new example immediately.
