---
name: commit-message
description: >-
  Write and verify concise, high-signal git commit messages: plain imperative
  subject matching repo style, short prose body explaining why/design/impact
  (no bullet-point file dumps or LLM filler), and strict factual accuracy
  against the final diff. Use before committing or amending any commit.
---

# Commit Message Guide

Write commit messages for a human reading `git log` six months later. Optimize for signal density and factual accuracy against the final diff.

## Rules

1. **Match repo convention first**: Inspect `git log -n 10 --oneline`. Only use prefixes like `feat:` or `fix:` if the repo consistently uses them. Otherwise use a **plain, capitalized imperative subject** with no trailing period.
2. **Concise prose body (1–3 short paragraphs)**:
   - **Why**: The problem or motivation in plain language.
   - **Key design / invariant**: Only what isn't obvious from the subject.
   - **Impact or tradeoffs**: Concrete measurements (speedup, size reduction) or accepted behavior changes/regressions, when applicable.
   - A 1-line subject alone is fine only for genuinely self-explanatory trivial changes.
3. **Zero LLM slop**:
   - No file-by-file or function-by-function bullet walls restating the diff.
   - No filler adjectives (`cleanly`, `robust`, `comprehensive`, `seamlessly`, `properly`).
   - Never narrate review/iteration history (`Address review feedback`, `Apply REVISE edits`, `Fix clippy warnings`). Every commit should read as if written cleanly on the first try.
4. **Factual accuracy after revisions**: Whenever you amend or update a commit, re-read the entire commit message against the final `git diff` and fix any claim, symbol name, or number that no longer matches.

## Examples

### Good

```text
Remove dead TapNote attack fields

Simfile loaders never constructed a TapNote attack (see commented out `case 'A'`).

Makes it smaller and now trivially copyable/destructible.

Speeds up uncached startup by ~5%.
```

```text
Remove NotesLoader::GetMainAndSubTitlesFromFullTitle

Assign main_title_ directly instead of attempting to split title/subtitle in
DWILoader and Song::TidyUpData's empty-title fallback. (DWILoader doesn't
have a subtitle field.)

Avoids bad pattern matching (#1684).

This moves subtitles for DWI files into the title, which is an acceptable
tradeoff.
```

```text
Cache fstat file size in RageFileObjDirect::GetFileSize

Saves redundant syscalls on repeated size queries.
```

### Bad (Avoid)

```text
# Too thin + unprompted conventional prefix
feat: implement CLI tic-tac-toe game
```

```text
# File-by-file bullet dump + filler + stale review narration
Refactor board and address review feedback

- Updated src/main.rs to cleanly separate Board and Square
- Removed unused derives from Board for better hygiene
- Replaced GameOver branch with unreachable!()
- Consolidated tests into 5 comprehensive unit tests
- Tracked Cargo.lock in git
```
