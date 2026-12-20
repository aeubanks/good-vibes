# Design Taste Calibration Examples

Concrete before/after examples distilled from real code reviews. Use these to pattern-match against subtle hacks, bloat, and over-engineering during Pre-Code Gate and Pre-PR Diff Audit.

---

## 1. Eliminate Dummy/Sentinel Objects — Represent Absence Explicitly

- **Anti-pattern**: Keeping static `DummySegments` or fake default objects inside containers so getters always return a non-null reference, while still needing `if (empty)` special cases everywhere else.
- **Better design**: Allow containers to be genuinely empty and let callers check for null/empty directly (`return nullptr` / `std::optional`).
- **Principle**: Fake sentinel objects add hidden state and duplicate logic. Explicit absence is simpler than pretending something exists.

## 2. Correct on Construction — No Post-Hoc Repair Passes

- **Anti-pattern**: Loading half-valid or malformed objects and relying on a sprawling `TidyUpData()` pass later to patch missing fields, insert defaults, or fix invariants.
- **Better design**: Establish invariants on construction (or reject/filter invalid records at the boundary when loading).
- **Principle**: Downstream code should never wonder whether an object has been "tidied up" yet. Make invalid states unrepresentable after ingestion.

## 3. Reshape Data Flow Instead of Adding Concurrency Machinery

- **Anti-pattern**: Adding a `ScopedInFlightCache` (mutex + condition variable + in-flight map) so concurrent worker threads don't decode the same shared image twice during startup.
- **Better design**: Split into two phases — collect and deduplicate asset paths across all songs first, then decode unique assets in parallel with zero locking/coordination.
- **Principle**: When you reach for a mutex, condvar, or synchronization cache, first ask whether reordering the pipeline eliminates sharing altogether.

## 4. Fix Normalization at the Canonical Boundary

- **Anti-pattern**: Leaving `CollapsePath()` with `remove_leading_dot = false`, then adding defensive `NormalizePath()` calls inside multiple downstream cache functions (and still hitting a `./` dedup mismatch bug).
- **Better design**: Make `CollapsePath()` always strip leading `./` once at the source, and delete the redundant downstream `NormalizePath()` calls.
- **Principle**: Normalize once at the boundary; never sprinkle defensive normalization across callers.

## 5. Precompute Upfront — Avoid Fallback / Dual Code Paths

- **Anti-pattern**: Keeping a fast path alongside a fallback path to preserve legacy behavior or handle uncomputed sort keys lazily.
- **Better design**: Compute all sort keys upfront in one pass and delete the fallback path completely.
- **Principle**: Two code paths mean double the edge cases and review surface. Prefer one unconditional path.

## 6. Kill Unnecessary Boolean Mode Parameters

- **Anti-pattern**: `ReCalculateStepStatsAndLastSecond(bool wipe_note_data)` where almost every caller passes `false` and the one caller that wants wiping can call `ReleaseDiskBackedNoteData()` explicitly.
- **Better design**: Remove the boolean parameter; let the caller perform the extra action when needed.
- **Principle**: Boolean parameters usually signal a function doing two jobs. Audit all callers — if one side is trivial or rare, delete the parameter.

## 7. Drop Redundant Derived Fields Unless Profiled

- **Anti-pattern**: Storing `active_cols`, `active_feet`, `active_count`, and `feet_packed` on a hot struct alongside `foot_col` and bitmasks when they are informationally redundant.
- **Better design**: Keep only canonical fields plus derived fields that benchmarks explicitly prove matter; compute the rest on demand in a few lines.
- **Principle**: Every redundant field creates a sync invariant you can violate. Make derived fields earn their keep with measurements.

## 8. Never Hack Production Code for Tests — Keep Tests High-Signal

- **Anti-pattern**:
  - Adding `USE_CREDIT.IsLoaded() && USE_CREDIT` in production code purely so an isolated unit test doesn't crash without a loaded theme.
  - Adding brittle `static_assert` size/layout checks or "diff tests" that merely restate implementation details alongside redundant overlapping test cases.
  - Copy-pasting nearly identical repo, fixture, or state setup blocks across multiple integration tests.
  - Writing tautological tests that bypass the real entry point or hook or use fixtures that never trigger the guarded branch.
  - Driving the full system (e.g., a full game simulation) just to test a small pure calculation.
- **Better design**:
  - Revert the production workaround; only write tests that work against real boundaries (or fix the test harness).
  - Replace low-signal diff/layout tests with a brief comment at the constant and one crisp behavioral test (e.g., asserting a known chart `LDRDL` produces 1 crossover).
  - Factor parameterized shared test helpers upfront when adding multi-test suites so each test states only its inputs and expected behavior.
  - Drive tests through the real entry point or hook with fixtures that trigger the guarded branch so each test fails without the change.
  - Extract and test the pure function directly.
- **Principle**: Tests exist to lock down real behavioral invariants, never to bloat production code or mirror the diff line-for-line.

## 9. One Commit Does One Thing — Keep Diffs Focused

- **Anti-pattern**: Bundling multiple independent concerns, a refactor and feature, or unrelated pre-existing bugfixes into one commit, or leaving commented-out dead code in place while changing surrounding code.
- **Better design**:
  - Split multi-concern requests into ordered, self-contained commits that each build and pass tests.
  - Split prep refactors into their own behavior-preserving commit first, then stack the feature commit on top.
  - Never bundle unrelated pre-existing bugfixes into a feature diff; fix discovered pre-existing issues first in their own standalone commit, then stack the feature on top.
  - When removing dead fields/features, delete already-commented-out dead code in the same commit so reviewers can see it was already unused.
- **Principle**: Optimize diffs for a human reviewer's mental bandwidth — minimal net new code, one clear thesis per commit.

## 10. Clean Codebase Hygiene & Reuse

- **Anti-pattern**:
  - Naming source files after the implementation plan (`Wave2APowers.cs`).
  - Writing comments referencing prior implementations (`// preserve legacy row-0 distance costs`).
  - Inventing opaque local jargon (`"stride-8"`) in comments/names.
  - Reimplementing UI/rendering logic (e.g., custom HP bar drawing) instead of reusing the engine's existing widget.
- **Better design**:
  - Name files strictly by domain concept.
  - Comments explain *why the current code works this way*, never what used to exist.
  - Use plain, domain-native terminology and reuse existing project primitives.
- **Principle**: Source code should read as if the final clean design was written that way from day one.

## 11. Exhaustive Matching on Closed Internal Enums

- **Anti-pattern**: Using a wildcard `_ => ...` arm when matching a closed internal domain enum to save typing or supply a default branch.
- **Better design**: Match every variant explicitly so adding a new enum variant triggers a compile error at every site that must handle it.
- **Principle**: Exhaustive matches turn missing-variant bugs into compile-time checks; reserve `_` for open external types or genuinely non-exhaustive protocols.

## 12. Shell & CLI Boundary Hygiene

- **Anti-pattern**: Tracking temporary-file cleanup with a boolean flag (`created_temp=true`) checked in a trap, or accepting unvalidated SHA strings before passing them into git commands.
- **Better design**: Register the `trap` only after creating the resource and clear it before removing or keeping the resource; validate CLI arguments strictly at the boundary (e.g., exact hex regex for commit SHAs).
- **Principle**: Tie cleanup directly to resource ownership and reject malformed inputs at the CLI edge before they reach subcommands.

## 13. Delete Impossible-State Guards and Trivial Forwarding Wrappers

- **Anti-pattern**: Checking guaranteed non-null singletons (`PROFILEMAN`, `SONGMAN`, `BOOKKEEPER`) inside established invariants, or keeping zero/single-caller forwarding wrappers that add no abstraction.
- **Better design**: Trust invariants established at startup and delete redundant null guards; inline single-caller wrappers and delete dead ones.
- **Principle**: Defensive checks for impossible states hide real ownership guarantees, and trivial wrappers add indirection without value.

## 14. Harden Untrusted Decoding Boundaries Once

- **Anti-pattern**: Accepting Lua `NaN` table keys, missing stack growth before deep recursive deserialization, or allowing unsigned subtraction underflow on zero/out-of-range dates.
- **Better design**: Reject malformed values, grow the stack or bound recursion depth, and use checked or clamped arithmetic once at ingestion.
- **Principle**: Untrusted inputs fail in subtle ways; enforce value, depth, and range safety at the decoding boundary so downstream code can assume valid data.
