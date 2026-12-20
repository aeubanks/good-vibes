#!/usr/bin/env bash
# Deterministic pre-merge gate: runs repo checks, formatters/linters on changed
# files, mechanical hygiene checks, and emits a diff budget report.
set -euo pipefail

BASE=""
SINGLE_COMMIT=0

usage() {
  cat <<'EOF'
Usage: pre-merge-check.sh [--base <ref>] [--single-commit]

Options:
  --base <ref>      Compare against <ref>...HEAD (auto-detected if omitted)
  --single-commit   Require exactly 1 commit ahead of base
EOF
}

die() { echo "ERROR: $*" >&2; exit 2; }
usage_err() { echo "ERROR: $*" >&2; usage >&2; exit 2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --base)
      [[ $# -ge 2 && -n "$2" ]] || usage_err "--base requires a ref argument."
      BASE="$2"
      shift 2
      ;;
    --single-commit)
      SINGLE_COMMIT=1
      shift
      ;;
    -h|--help) usage; exit 0 ;;
    *) usage_err "Unknown option: $1" ;;
  esac
done

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
[[ -n "$REPO_ROOT" ]] || die "Not inside a git repository."
cd "$REPO_ROOT"
REPO_ROOT="$(pwd -P)"

git rev-parse --verify --quiet HEAD >/dev/null || die "Repository has no commits yet (unborn HEAD)."

if [[ -n "$BASE" ]]; then
  git rev-parse --verify --quiet "${BASE}^{commit}" >/dev/null || die "Invalid --base ref: $BASE"
else
  ORIGIN_HEAD_REF="$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  CANDIDATES=()
  if [[ "$ORIGIN_HEAD_REF" == origin/* ]]; then
    CANDIDATES+=("refs/heads/${ORIGIN_HEAD_REF#origin/}")
  fi
  CANDIDATES+=(refs/heads/main refs/heads/master)
  if [[ -n "$ORIGIN_HEAD_REF" ]]; then
    CANDIDATES+=("refs/remotes/$ORIGIN_HEAD_REF")
  fi
  CANDIDATES+=(refs/remotes/origin/main refs/remotes/origin/master)
  for ref in "${CANDIDATES[@]}"; do
    if git show-ref --verify --quiet "$ref"; then
      BASE="${ref#refs/*/}"
      break
    fi
  done
fi

FAILURES=0
WARNINGS=0

fail() { echo "[FAIL] $*" >&2; FAILURES=$((FAILURES + 1)); }
warn() { echo "[WARN] $*" >&2; WARNINGS=$((WARNINGS + 1)); }
pass() { echo "[PASS] $*"; }

# Keep diff range ('...' against merge-base) separate from commit range ('..')
# so rev-list inspects only commits on HEAD not reachable from BASE.
if [[ -n "$BASE" && "$(git rev-parse HEAD)" != "$(git rev-parse "${BASE}^{commit}")" ]]; then
  DIFF_ARGS=("${BASE}...HEAD")
  REV_RANGE="${BASE}..HEAD"
  RANGE_LABEL="${BASE}...HEAD"
elif git rev-parse --verify --quiet HEAD~1 >/dev/null; then
  DIFF_ARGS=("HEAD~1..HEAD")
  REV_RANGE="HEAD~1..HEAD"
  RANGE_LABEL="HEAD~1..HEAD"
else
  EMPTY_TREE="$(git hash-object -t tree /dev/null)"
  DIFF_ARGS=("$EMPTY_TREE" "HEAD")
  REV_RANGE="HEAD"
  RANGE_LABEL="root..HEAD"
fi

echo "=== Deterministic Pre-Merge Check ($RANGE_LABEL) ==="

# 0. Clean working tree (unstaged tracked edits or staged-but-uncommitted files)
DIRTY_STATUS="$(git status --porcelain --untracked-files=no)"
if [[ -n "$DIRTY_STATUS" ]]; then
  fail "Working tree has uncommitted changes to tracked files (commit or stash before running)"
  printf '%s\n' "$DIRTY_STATUS" >&2
else
  pass "Working tree clean (no uncommitted tracked changes)"
fi

# 1. Repo-specific deterministic check script (first match only, recursion-guarded)
if [[ "${DESIGN_PRE_MERGE_ACTIVE:-0}" != "1" ]]; then
  for local_script in ".design-checks.sh" ".agents/pre-merge.sh"; do
    if [[ -x "$local_script" ]]; then
      echo "--- Running repo check: $local_script ---"
      if DESIGN_PRE_MERGE_ACTIVE=1 "./$local_script"; then
        pass "$local_script"
      else
        fail "$local_script failed"
      fi
      break
    fi
  done
fi

# 2. Universal git whitespace & conflict-marker check
if git diff --check "${DIFF_ARGS[@]}"; then
  pass "git diff --check (whitespace & conflict markers)"
else
  fail "git diff --check found whitespace or conflict-marker issues"
fi

# Collect changed and added files (Bash 3.2 portable; avoids mapfile)
CHANGED_FILES=()
while IFS= read -r f; do
  [[ -n "$f" ]] && CHANGED_FILES+=("$f")
done < <(git diff --name-only --diff-filter=ACMR "${DIFF_ARGS[@]}")

ADDED_FILES=()
while IFS= read -r f; do
  [[ -n "$f" ]] && ADDED_FILES+=("$f")
done < <(git diff --name-only --diff-filter=A "${DIFF_ARGS[@]}")

filter_changed_files() {
  local pattern="$1" f
  MATCHED_FILES=()
  for f in "${CHANGED_FILES[@]}"; do
    if [[ -f "$f" && "$f" =~ $pattern ]]; then
      MATCHED_FILES+=("$f")
    fi
  done
}

# 3. Auto-detected formatters / linters on changed files only
if [[ ${#CHANGED_FILES[@]} -gt 0 ]]; then
  # C/C++ clang-format
  if [[ -f ".clang-format" ]] && command -v clang-format >/dev/null 2>&1; then
    filter_changed_files '\.(c|cc|cpp|cxx|h|hh|hpp|hxx|mm)$'
    if [[ ${#MATCHED_FILES[@]} -gt 0 ]]; then
      if clang-format --dry-run --Werror "${MATCHED_FILES[@]}"; then
        pass "clang-format (${#MATCHED_FILES[@]} files)"
      else
        fail "clang-format violations in changed C/C++ files"
      fi
    fi
  fi

  # Python ruff
  if command -v ruff >/dev/null 2>&1 && { [[ -f "ruff.toml" || -f ".ruff.toml" ]] || grep -q '\[tool\.ruff' pyproject.toml 2>/dev/null; }; then
    filter_changed_files '\.py$'
    if [[ ${#MATCHED_FILES[@]} -gt 0 ]]; then
      if ruff format --check "${MATCHED_FILES[@]}" && ruff check "${MATCHED_FILES[@]}"; then
        pass "ruff (${#MATCHED_FILES[@]} files)"
      else
        fail "ruff format/lint violations in changed Python files"
      fi
    fi
  fi

  # Go gofmt
  if [[ -f "go.mod" ]] && command -v gofmt >/dev/null 2>&1; then
    filter_changed_files '\.go$'
    if [[ ${#MATCHED_FILES[@]} -gt 0 ]]; then
      UNFMT="$(gofmt -l "${MATCHED_FILES[@]}")"
      if [[ -z "$UNFMT" ]]; then
        pass "gofmt (${#MATCHED_FILES[@]} files)"
      else
        fail "gofmt violations: $UNFMT"
      fi
    fi
  fi

  # Rust cargo fmt + clippy + soak-time config check (only when Rust files changed)
  if [[ -f "Cargo.toml" ]]; then
    RUST_CHANGED=0
    for f in "${CHANGED_FILES[@]}"; do
      [[ "$f" =~ (^|/)([^/]+\.rs|Cargo\.(toml|lock)|\.?clippy\.toml|\.cargo/config(\.toml)?)$ ]] && { RUST_CHANGED=1; break; }
    done
    if [[ $RUST_CHANGED -eq 1 ]]; then
      CARGO_DIR=""
      if ! command -v cargo >/dev/null 2>&1; then
        CARGO_DIR="${CARGO_HOME:-${HOME:+$HOME/.cargo}}"
        if [[ -n "$CARGO_DIR" && -f "$CARGO_DIR/bin/cargo" && -x "$CARGO_DIR/bin/cargo" ]]; then
          export PATH="$CARGO_DIR/bin:$PATH"
        fi
      fi
      if command -v cargo >/dev/null 2>&1; then
        if cargo fmt -- --check; then
          pass "cargo fmt"
        else
          fail "cargo fmt violations"
        fi
        if cargo clippy --all-targets -- -D warnings; then
          pass "cargo clippy --all-targets -- -D warnings"
        else
          fail "cargo clippy violations"
        fi
      else
        fail "cargo not found on PATH or in ${CARGO_DIR:-~/.cargo}/bin (required for Rust changes)"
      fi
      if ! command -v python3 >/dev/null 2>&1; then
        fail "python3 is required to validate Cargo registry.global-min-publish-age"
      elif python3 - "$REPO_ROOT" <<'PY'
import os, re, sys

try:
    import tomllib
except ModuleNotFoundError:
    print("Python 3.11+ (tomllib) is required to validate Cargo registry.global-min-publish-age", file=sys.stderr)
    sys.exit(1)

AGE_RE = re.compile(
    r"^\s*(\d+)\s*(s|sec|secs|seconds?|m|min|mins|minutes?|h|hr|hrs|hours?|d|days?|w|weeks?|mo|months?|y|yr|yrs|years?)?\s*$",
    re.IGNORECASE,
)

def valid_age(val) -> bool:
    if isinstance(val, bool):
        return False
    if isinstance(val, int):
        return val > 0
    if not isinstance(val, str):
        return False
    m = AGE_RE.match(val)
    return bool(m and int(m.group(1)) > 0)

env_val = os.environ.get("CARGO_REGISTRY_GLOBAL_MIN_PUBLISH_AGE")
if env_val is not None:
    if valid_age(env_val):
        print(f"CARGO_REGISTRY_GLOBAL_MIN_PUBLISH_AGE={env_val!r}")
        sys.exit(0)
    print(f"CARGO_REGISTRY_GLOBAL_MIN_PUBLISH_AGE is disabled/invalid: {env_val!r}", file=sys.stderr)
    sys.exit(1)

cur = os.path.abspath(sys.argv[1])
candidates = []
while True:
    candidates.extend([os.path.join(cur, ".cargo", "config.toml"), os.path.join(cur, ".cargo", "config")])
    parent = os.path.dirname(cur)
    if parent == cur:
        break
    cur = parent
cargo_home = os.environ.get("CARGO_HOME") or os.path.expanduser("~/.cargo")
candidates.extend([os.path.join(cargo_home, "config.toml"), os.path.join(cargo_home, "config")])

for path in candidates:
    if not os.path.isfile(path):
        continue
    try:
        with open(path, "rb") as f:
            data = tomllib.load(f)
    except (OSError, tomllib.TOMLDecodeError) as exc:
        print(f"{path}: failed to parse Cargo config: {exc}", file=sys.stderr)
        sys.exit(1)
    registry = data.get("registry")
    if not isinstance(registry, dict):
        continue
    age = registry.get("global-min-publish-age")
    if age is not None:
        if valid_age(age):
            print(f"{path}: registry.global-min-publish-age = {age!r}")
            sys.exit(0)
        print(f"{path}: registry.global-min-publish-age is disabled/invalid: {age!r}", file=sys.stderr)
        sys.exit(1)

print("Missing [registry] global-min-publish-age in Cargo config (e.g. ~/.cargo/config.toml)", file=sys.stderr)
sys.exit(1)
PY
      then
        pass "Cargo registry.global-min-publish-age configured"
      else
        fail "Cargo dependency soak time (registry.global-min-publish-age) invalid or not configured"
      fi
    fi
  fi
fi

# 4. Mechanical hygiene checks on diff
# 4a. Implementation-plan leaks in newly added filenames
if [[ ${#ADDED_FILES[@]} -gt 0 ]]; then
  LEAKED_FILES=()
  for f in "${ADDED_FILES[@]}"; do
    base="$(basename "$f")"
    if [[ "$base" =~ (^|[^A-Za-z])(Wave|Phase|Step|Sprint|Milestone)[0-9]+[A-Za-z0-9_-]* ]]; then
      LEAKED_FILES+=("$f")
    fi
  done
  if [[ ${#LEAKED_FILES[@]} -gt 0 ]]; then
    fail "Implementation-plan leak in added filename(s): ${LEAKED_FILES[*]}"
  else
    pass "No implementation-plan leaks in added filenames"
  fi
fi

# 4b. Linear history, commit count, & commit message hygiene across all commits in range
MERGE_COMMITS="$(git rev-list --merges "$REV_RANGE")"
if [[ -n "$MERGE_COMMITS" ]]; then
  fail "Merge commit(s) detected in ${REV_RANGE} (linear history required)"
else
  pass "Linear history (no merge commits)"
fi

if [[ $SINGLE_COMMIT -eq 1 ]]; then
  if [[ -z "$BASE" ]]; then
    fail "--single-commit requires a resolved base ref (pass --base <ref>)"
  else
    AHEAD_COUNT="$(git rev-list --count "${BASE}..HEAD")"
    if [[ "$AHEAD_COUNT" -ne 1 ]]; then
      fail "Expected exactly 1 commit ahead of ${BASE}, found ${AHEAD_COUNT} (squash or commit first)"
    else
      pass "Single commit ahead of ${BASE}"
    fi
  fi
fi

TEMP_SUBJECT_RE='^(fixup!|squash!|[Ww][Ii][Pp]([^A-Za-z0-9_]|$))'
REVIEW_SUBJECT_RE='([Aa]ddress|[Aa]pply)[[:space:]]+review'
FILLER_WORD_RE='(^|[^a-z0-9_])(cleanly|robust|comprehensive|seamlessly|properly)([^a-z0-9_]|$)'
BULLET_LINE_RE='^[[:space:]]*[-*][[:space:]]+'
COMMIT_COUNT=0
COMMIT_HYGIENE_OK=1
while IFS= read -r sha; do
  [[ -z "$sha" ]] && continue
  COMMIT_COUNT=$((COMMIT_COUNT + 1))
  SHORT_SHA="$(git rev-parse --short "$sha")"
  COMMIT_MSG="$(git log -1 --format=%B "$sha")"
  SUBJECT="$(printf '%s\n' "$COMMIT_MSG" | sed -n '1p')"
  SECOND_LINE="$(printf '%s\n' "$COMMIT_MSG" | sed -n '2p')"
  if [[ -n "$SECOND_LINE" ]]; then
    fail "Commit $SHORT_SHA missing blank line between subject and body"
    COMMIT_HYGIENE_OK=0
  fi
  if [[ "$SUBJECT" =~ $TEMP_SUBJECT_RE ]] || [[ "$SUBJECT" =~ $REVIEW_SUBJECT_RE ]]; then
    fail "Commit $SHORT_SHA subject looks like temporary/review-round narration: $SUBJECT"
    COMMIT_HYGIENE_OK=0
  fi
  COMMIT_PROSE="$(printf '%s\n' "$COMMIT_MSG" | sed 's/`[^`]*`/ /g' | tr '[:upper:]' '[:lower:]')"
  if [[ "$COMMIT_PROSE" =~ $FILLER_WORD_RE ]]; then
    fail "Commit $SHORT_SHA message contains banned filler word: ${BASH_REMATCH[2]}"
    COMMIT_HYGIENE_OK=0
  fi
  COMMIT_BODY="$(printf '%s\n' "$COMMIT_MSG" | sed '1d')"
  if grep -Eq "$BULLET_LINE_RE" <<< "$COMMIT_BODY"; then
    fail "Commit $SHORT_SHA body contains bullet list lines (use concise prose)"
    COMMIT_HYGIENE_OK=0
  fi
done < <(git rev-list "$REV_RANGE")
if [[ $COMMIT_COUNT -gt 0 && $COMMIT_HYGIENE_OK -eq 1 ]]; then
  pass "Commit message hygiene ($COMMIT_COUNT commit(s))"
fi

# 5. Diff Budget Summary (input for design-reviewer Diff Audit)
echo "--- Diff Budget Summary ---"
git diff --stat "${DIFF_ARGS[@]}" | tail -n 15
NUMSTAT="$(git diff --numstat "${DIFF_ARGS[@]}")"
ADDED_LOC=0
DELETED_LOC=0
TEST_FILES=0
PROD_FILES=0
while IFS=$'\t' read -r add del file; do
  [[ -z "${file:-}" ]] && continue
  [[ "$add" =~ ^[0-9]+$ ]] && ADDED_LOC=$((ADDED_LOC + add))
  [[ "$del" =~ ^[0-9]+$ ]] && DELETED_LOC=$((DELETED_LOC + del))
  if [[ "$file" =~ (^|/)(tests?|__tests__|spec)/|(_test\.|\.test\.|\.spec\.|test_[^/]+$) ]]; then
    TEST_FILES=$((TEST_FILES + 1))
  else
    PROD_FILES=$((PROD_FILES + 1))
  fi
done <<< "$NUMSTAT"
NET_LOC=$((ADDED_LOC - DELETED_LOC))
echo "Summary: +${ADDED_LOC} / -${DELETED_LOC} (net ${NET_LOC} LOC) | prod files: ${PROD_FILES}, test files: ${TEST_FILES}"

HEAD_BODY="$(git log -1 --format=%b HEAD | sed '/^[[:space:]]*$/d')"
if [[ $ADDED_LOC -gt 20 && -z "$HEAD_BODY" ]]; then
  warn "Commit has no body despite +${ADDED_LOC} added lines (add concise why/impact prose)"
fi

if [[ $FAILURES -gt 0 ]]; then
  echo "=== FAILED (failures=$FAILURES, warnings=$WARNINGS) ===" >&2
  exit 1
fi
echo "=== PASSED (warnings=$WARNINGS) ==="
