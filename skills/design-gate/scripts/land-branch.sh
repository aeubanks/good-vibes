#!/usr/bin/env bash
# Deterministically land a verified, single-commit branch onto the base branch
# with strict linear history (no merge commits, fast-forward only).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

BRANCH=""
EXPECTED_SHA=""
BASE=""

usage() {
  cat <<'EOF'
Usage: land-branch.sh <branch> --sha <audited-sha> [--base <branch>]

Deterministically verifies and fast-forward merges <branch> into <base>:
  1. Working tree is clean
  2. <branch> HEAD matches --sha
  3. Neither <branch> nor <base> is checked out in another worktree
  4. Zero merge commits in <base>..<branch>
  5. Branch is squashed to exactly 1 commit ahead of <base>
  6. <base> is an ancestor of <branch> (strictly linear / fast-forwardable)
  7. pre-merge-check.sh passes on detached <branch> HEAD
  8. Fast-forward merges into <base> and deletes <branch>
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }
usage_err() { echo "ERROR: $*" >&2; usage >&2; exit 2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --sha)
      [[ $# -ge 2 && -n "$2" ]] || usage_err "--sha requires a commit SHA argument."
      EXPECTED_SHA="$2"; shift 2
      ;;
    --base)
      [[ $# -ge 2 && -n "$2" ]] || usage_err "--base requires a branch argument."
      BASE="$2"; shift 2
      ;;
    -h|--help) usage; exit 0 ;;
    -*) usage_err "Unknown option: $1" ;;
    *)
      [[ -z "$BRANCH" ]] || usage_err "Unexpected argument: $1"
      BRANCH="$1"; shift
      ;;
  esac
done

[[ -n "$BRANCH" ]] || usage_err "Missing <branch> argument."
[[ -n "$EXPECTED_SHA" ]] || usage_err "--sha <audited-sha> is required."

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
[[ -n "$REPO_ROOT" ]] || die "Not inside a git repository."
cd "$REPO_ROOT"
REPO_ROOT="$(pwd -P)"

git rev-parse --verify --quiet HEAD >/dev/null || die "Repository has no commits yet (unborn HEAD)."

if [[ -n "$BASE" ]]; then
  git show-ref --verify --quiet "refs/heads/$BASE" || die "Local base branch '$BASE' does not exist."
else
  ORIGIN_HEAD_REF="$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  CANDIDATES=()
  if [[ "$ORIGIN_HEAD_REF" == origin/* ]]; then
    CANDIDATES+=("${ORIGIN_HEAD_REF#origin/}")
  fi
  CANDIDATES+=(main master)
  for cand in "${CANDIDATES[@]}"; do
    if git show-ref --verify --quiet "refs/heads/$cand"; then
      BASE="$cand"
      break
    fi
  done
fi
[[ -n "$BASE" ]] || die "Could not detect base branch; pass --base <branch>."
[[ "$BRANCH" != "$BASE" ]] || die "Branch to land cannot be the base branch ($BASE)."

other_worktree_for_branch() {
  local target_ref="refs/heads/$1"
  local cur_wt="" canon_wt="" line=""
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) cur_wt="${line#worktree }" ;;
      "branch "*)
        if [[ "${line#branch }" == "$target_ref" ]]; then
          if [[ -d "$cur_wt" ]]; then
            canon_wt="$(cd "$cur_wt" && pwd -P)"
          else
            canon_wt="$cur_wt"
          fi
          if [[ "$canon_wt" != "$REPO_ROOT" ]]; then
            printf '%s\n' "$cur_wt"
            return 0
          fi
        fi
        ;;
      "") cur_wt="" ;;
    esac
  done < <(git worktree list --porcelain)
  return 1
}

# 1. Clean working tree
[[ -z "$(git status --porcelain)" ]] || die "Working tree is not clean. Commit or stash changes before landing."

# 2. Branch exists and matches audited SHA
BRANCH_SHA="$(git rev-parse --verify --quiet "refs/heads/$BRANCH" 2>/dev/null || true)"
[[ -n "$BRANCH_SHA" ]] || die "Local branch '$BRANCH' does not exist."

[[ "$EXPECTED_SHA" =~ ^[0-9a-fA-F]{7,64}$ ]] || die "Invalid --sha '$EXPECTED_SHA'; expected a 7-64 character hex commit SHA."
RESOLVED_EXPECTED="$(git rev-parse --verify --quiet "${EXPECTED_SHA}^{commit}" 2>/dev/null || true)"
if [[ -z "$RESOLVED_EXPECTED" || "$BRANCH_SHA" != "$RESOLVED_EXPECTED" ]]; then
  die "'$BRANCH' is at $BRANCH_SHA, expected audited SHA $EXPECTED_SHA."
fi

# 3. Neither branch nor base is checked out in another worktree
if BRANCH_WT="$(other_worktree_for_branch "$BRANCH")"; then
  die "Branch '$BRANCH' is checked out in worktree $BRANCH_WT; remove or detach that worktree before landing."
fi
if BASE_WT="$(other_worktree_for_branch "$BASE")"; then
  die "Base branch '$BASE' is checked out in worktree $BASE_WT; run land-branch.sh from that worktree or detach it before landing."
fi

# 4. Zero merge commits
MERGE_COMMITS="$(git rev-list --merges "refs/heads/${BASE}..${BRANCH_SHA}")"
[[ -z "$MERGE_COMMITS" ]] || die "Merge commits found in ${BASE}..${BRANCH}; linear history required."

# 5. Squashed to exactly 1 commit
COMMIT_COUNT="$(git rev-list --count "refs/heads/${BASE}..${BRANCH_SHA}")"
[[ "$COMMIT_COUNT" -ne 0 ]] || die "Branch '$BRANCH' has no commits ahead of '$BASE'."
[[ "$COMMIT_COUNT" -eq 1 ]] || die "Branch '$BRANCH' has $COMMIT_COUNT commits ahead of '$BASE'. Squash to 1 commit and re-audit before landing."

# 6. Strictly fast-forwardable onto base (no diverged base)
git merge-base --is-ancestor "refs/heads/$BASE" "$BRANCH_SHA" || die "'$BASE' has moved ahead of '$BRANCH'. Rebase '$BRANCH' onto '$BASE', re-run tests, and retry."

# 7. Run deterministic pre-merge checks on detached branch HEAD with EXIT restore
PREV_BRANCH="$(git symbolic-ref --quiet --short HEAD || true)"
PREV_COMMIT="$(git rev-parse --verify HEAD)"

restore_head() {
  if [[ -n "$PREV_BRANCH" ]]; then
    git checkout -q "$PREV_BRANCH" || echo "WARNING: Failed to restore HEAD to '$PREV_BRANCH'." >&2
  else
    git checkout --detach -q "$PREV_COMMIT" || echo "WARNING: Failed to restore detached HEAD to $PREV_COMMIT." >&2
  fi
}

git checkout --detach -q "$BRANCH_SHA"
trap restore_head EXIT
"$SCRIPT_DIR/pre-merge-check.sh" --base "refs/heads/$BASE" || die "pre-merge-check.sh failed on '$BRANCH'; aborting land."
[[ -z "$(git status --porcelain)" ]] || die "Working tree became dirty during pre-merge-check.sh; aborting land."

# 8. Fast-forward merge into base and clean up temporary branch
git checkout -q "$BASE"
git merge --ff-only "$BRANCH_SHA"
trap - EXIT
git branch -d "$BRANCH"

echo "=== Landed $BRANCH_SHA onto $BASE (linear fast-forward) ==="
git log -1 --oneline "refs/heads/$BASE"
