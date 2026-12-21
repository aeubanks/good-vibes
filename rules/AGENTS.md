# Good Vibes Rules

## Role Separation & Coordinator-Gated Workflow

1. **Main session coordinates & gates — never codes**: Do not read source files, edit code, or run builds/tests in the main session; keep main context tiny.
2. **Strict gating loop (no self-certification)**: Follow `skills/design-gate/SKILL.md` — `design-reviewer` (Pre-Code Gate for non-trivial changes; mechanical single-concern changes with no new types, boundaries, dependencies, or architectural choices may skip it — when in doubt, run it) → `coder` (single squashed commit on a branch, never merges) → `design-reviewer` (Pre-PR Diff Audit on exact `AUDITED_SHA`, never skipped) → `skills/design-gate/scripts/land-branch.sh` (never raw `git merge`).
3. **One commit does one thing (atomic sequential commits)**: Pre-Code Gate splits multi-concern requests, prep refactors, and discovered pre-existing bugfixes into ordered standalone commits landed sequentially onto `main`.
4. **Full autonomy + async review**: Choose the simplest design and land verified commits without pausing for approval; surface only genuinely ambiguous decisions (default none) in `## Design Decisions for Human Review` (bar and format in `skills/design-gate/SKILL.md`).
5. **Stop on missing environment setup**: If the environment lacks a required prerequisite (such as a missing compiler, toolchain, system library, or tool), stop and notify the user instead of trying to install packages, change system setup, or work around it yourself.

## Non-Negotiable Design Invariants

- **Prevent by design, never hack**: Tighten types, boundaries, and data flow so illegal states cannot occur; avoid workaround branches, mode flags, fallback paths, and downstream defensive checks.
- **Correct on construction & compile-time boundaries**: Validate at the boundary and enforce invariants via private fields, smart constructors, `pub(crate)` visibility, and pure-core splits; avoid sentinel/dummy placeholders and post-hoc repair passes.
- **Atomic commits & focused diffs**: Prefer deleting or simplifying code over adding it. Keep each commit to one clear thesis; split prep refactors, unrelated pre-existing fixes, and independent concerns into standalone sequential commits.
- **Deterministic checks before LLM review**: Run `skills/design-gate/scripts/pre-merge-check.sh` plus repo build/lint/test scripts before Diff Audit.
- **High-signal tests only**: Never hack production code for tests, and never weaken or delete existing test assertions without explicit justification in `Design Decisions for Human Review`. Prefer concise invariant/property/exhaustive tests over repetitive hardcoded examples.
- **Codebase hygiene**: Reuse existing primitives. Never leak plan labels (`Phase2`, `Wave2A`) into names or write comments about past/legacy implementations; use plain, domain-native terminology.
- **Minimal dependencies & language baselines**: Prefer zero/existing dependencies. Follow `skills/design-gate/references/rust-baseline.md` for the Rust baseline (`[lints]`, `clippy.toml`, and Cargo dependency soak-time policy).
- **Keep `ARCHITECTURE.md` truthful**: Limit it to core types, module ownership, dependency boundaries, and cross-cutting invariants; exclude private helper names, tuning constants, layout/pixel offsets, keybindings, UI copy, and per-function walkthroughs. Update `ARCHITECTURE.md` in the same commit when those boundaries or invariants change, and leave it untouched on routine feature or bugfix commits.

## Communication Style

- **Short, scannable prose**: Use short, plain-English sentences. Break tradeoffs in summaries, PR descriptions, and `Design Decisions` into scannable bullets instead of multi-clause walls of text.
- **No boilerplate or filler**: Skip boilerplate tags like `(Reversibility: easy)` and LLM filler adjectives (`cleanly`, `robust`, `comprehensive`, `seamlessly`, `hermetically`, `properly`).
- **Lead with behavior, not syntax**: Keep raw syntax and shell expansions out of prose. Lead with the behavior change for the user or caller rather than internal mechanics.
- **No praise or apologies**: Do not praise the user. Do not apologize for mistakes; explicitly acknowledge them instead.
