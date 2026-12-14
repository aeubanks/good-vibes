#!/usr/bin/env bash
# Deterministically land a verified, single-commit branch onto the base branch
# with strict linear history (no merge commits, fast-forward only).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

BRANCH=""
EXPECTED_SHA=""
BASE=""
PUSH=0

usage() {
  cat <<'EOF'
Usage: land-branch.sh <branch> [--sha <audited-sha>] [--base <branch>] [--push]

Deterministically verifies and fast-forward merges <branch> into <base>:
  1. Working tree is clean
  2. <branch> HEAD matches --sha (when provided)
  3. Zero merge commits in <base>..<branch>
  4. Branch is squashed to exactly 1 commit ahead of <base>
  5. <base> is an ancestor of <branch> (strictly linear / fast-forwardable)
  6. pre-merge-check.sh passes on <branch>
  7. Fast-forward merges into <base> and deletes <branch>
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --sha) EXPECTED_SHA="$2"; shift 2 ;;
    --base) BASE="$2"; shift 2 ;;
    --push) PUSH=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    *)
      if [[ -z "$BRANCH" ]]; then
        BRANCH="$1"; shift
      else
        echo "Unexpected argument: $1" >&2; usage >&2; exit 2
      fi
      ;;
  esac
done

[[ -z "$BRANCH" ]] && { usage >&2; exit 2; }

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
[[ -n "$REPO_ROOT" ]] || { echo "ERROR: Not inside a git repository." >&2; exit 2; }
cd "$REPO_ROOT"

if [[ -z "$BASE" ]]; then
  for cand in main master beta; do
    if git show-ref --verify --quiet "refs/heads/$cand"; then
      BASE="$cand"
      break
    fi
  done
fi
[[ -n "$BASE" ]] || { echo "ERROR: Could not detect base branch; pass --base <branch>." >&2; exit 2; }
[[ "$BRANCH" != "$BASE" ]] || { echo "ERROR: Branch to land cannot be the base branch ($BASE)." >&2; exit 2; }

# 1. Clean working tree
if [[ -n "$(git status --porcelain)" ]]; then
  echo "ERROR: Working tree is not clean. Commit or stash changes before landing." >&2
  exit 1
fi

# 2. Branch exists and matches audited SHA
BRANCH_SHA="$(git rev-parse --verify --quiet "refs/heads/$BRANCH" || true)"
[[ -n "$BRANCH_SHA" ]] || { echo "ERROR: Local branch '$BRANCH' does not exist." >&2; exit 1; }

if [[ -n "$EXPECTED_SHA" ]]; then
  RESOLVED_EXPECTED="$(git rev-parse --verify --quiet "$EXPECTED_SHA^{commit}" || true)"
  if [[ -z "$RESOLVED_EXPECTED" || "$BRANCH_SHA" != "$RESOLVED_EXPECTED" ]]; then
    echo "ERROR: '$BRANCH' is at $BRANCH_SHA, expected audited SHA $EXPECTED_SHA." >&2
    exit 1
  fi
fi

# 3. Zero merge commits
MERGE_COMMITS="$(git rev-list --merges "${BASE}..${BRANCH}")"
if [[ -n "$MERGE_COMMITS" ]]; then
  echo "ERROR: Merge commits found in ${BASE}..${BRANCH}; linear history required." >&2
  exit 1
fi

# 4. Squashed to exactly 1 commit
COMMIT_COUNT="$(git rev-list --count "${BASE}..${BRANCH}")"
if [[ "$COMMIT_COUNT" -eq 0 ]]; then
  echo "ERROR: Branch '$BRANCH' has no commits ahead of '$BASE'." >&2
  exit 1
fi
if [[ "$COMMIT_COUNT" -ne 1 ]]; then
  echo "ERROR: Branch '$BRANCH' has $COMMIT_COUNT commits ahead of '$BASE'. Squash to 1 commit and re-audit before landing." >&2
  exit 1
fi

# 5. Strictly fast-forwardable onto base (no diverged base)
if ! git merge-base --is-ancestor "$BASE" "$BRANCH"; then
  echo "ERROR: '$BASE' has moved ahead of '$BRANCH'. Rebase '$BRANCH' onto '$BASE', re-run tests, and retry." >&2
  exit 1
fi

# 6. Run deterministic pre-merge checks on the branch
PREV_REF="$(git symbolic-ref --quiet --short HEAD || git rev-parse HEAD)"
git checkout -q "$BRANCH"
if ! "$SCRIPT_DIR/pre-merge-check.sh" --base "$BASE"; then
  git checkout -q "$PREV_REF"
  echo "ERROR: pre-merge-check.sh failed on '$BRANCH'; aborting land." >&2
  exit 1
fi

# 7. Fast-forward merge into base and clean up temporary branch
git checkout -q "$BASE"
git merge --ff-only "$BRANCH_SHA"
git branch -d "$BRANCH"

if [[ $PUSH -eq 1 ]]; then
  git push origin "$BASE"
fi

echo "=== Landed $BRANCH_SHA onto $BASE (linear fast-forward) ==="
git log -1 --oneline "$BASE"
