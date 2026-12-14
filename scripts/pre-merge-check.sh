#!/usr/bin/env bash
# Deterministic pre-merge gate: runs repo checks, formatters/linters on changed
# files, mechanical hygiene checks, and emits a diff budget report.
set -euo pipefail

BASE=""
STAGED=0
STRICT=0
FAST=0

usage() {
  cat <<'EOF'
Usage: pre-merge-check.sh [--base <ref>] [--staged] [--fast] [--strict]

Options:
  --base <ref>   Compare against <ref>...HEAD (auto-detected if omitted)
  --staged       Check staged changes (--cached) instead of branch diff
  --fast         Fast mode for pre-commit hooks (skips slower lint/build checks like clippy and repo scripts)
  --strict       Treat hygiene warnings as errors
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --base) BASE="$2"; shift 2 ;;
    --staged) STAGED=1; shift ;;
    --fast) FAST=1; shift ;;
    --strict) STRICT=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -z "$REPO_ROOT" ]]; then
  echo "ERROR: Not inside a git repository." >&2
  exit 2
fi
cd "$REPO_ROOT"

FAILURES=0
WARNINGS=0

fail() { echo "[FAIL] $*" >&2; FAILURES=$((FAILURES + 1)); }
warn() { echo "[WARN] $*" >&2; WARNINGS=$((WARNINGS + 1)); }
pass() { echo "[PASS] $*"; }

# Determine diff range
if [[ $STAGED -eq 1 ]]; then
  DIFF_ARGS=(--cached)
  RANGE_LABEL="staged"
else
  if [[ -z "$BASE" ]]; then
    for cand in origin/main origin/beta origin/master main beta master; do
      if git rev-parse --verify --quiet "$cand" >/dev/null; then
        BASE="$cand"
        break
      fi
    done
  fi
  if [[ -n "$BASE" && "$(git rev-parse HEAD)" != "$(git rev-parse "$BASE")" ]]; then
    DIFF_ARGS=("${BASE}...HEAD")
    RANGE_LABEL="${BASE}...HEAD"
  elif git rev-parse --verify --quiet HEAD~1 >/dev/null; then
    DIFF_ARGS=("HEAD~1..HEAD")
    RANGE_LABEL="HEAD~1..HEAD"
  else
    DIFF_ARGS=()
    RANGE_LABEL="working-tree"
  fi
fi

echo "=== Deterministic Pre-Merge Check ($RANGE_LABEL) ==="

# 1. Repo-specific deterministic check script (highest priority; skipped in --fast mode)
if [[ $FAST -eq 0 ]]; then
  for local_script in ".design-checks.sh" ".agents/pre-merge.sh" "scripts/pre-merge.sh"; do
    if [[ -x "$local_script" ]]; then
      echo "--- Running repo check: $local_script ---"
      if "./$local_script"; then
        pass "$local_script"
      else
        fail "$local_script failed"
      fi
    fi
  done
fi

# 2. Universal git whitespace & conflict-marker check
if git diff --check "${DIFF_ARGS[@]}"; then
  pass "git diff --check (whitespace & conflict markers)"
else
  fail "git diff --check found whitespace or conflict-marker issues"
fi

# Collect changed and added files
mapfile -t CHANGED_FILES < <(git diff --name-only --diff-filter=ACMR "${DIFF_ARGS[@]}")
mapfile -t ADDED_FILES < <(git diff --name-only --diff-filter=A "${DIFF_ARGS[@]}")

# 3. Auto-detected formatters / linters on changed files only
if [[ ${#CHANGED_FILES[@]} -gt 0 ]]; then
  # C/C++ clang-format
  if [[ -f ".clang-format" ]] && command -v clang-format >/dev/null 2>&1; then
    CPP_FILES=()
    for f in "${CHANGED_FILES[@]}"; do
      [[ -f "$f" && "$f" =~ \.(c|cc|cpp|cxx|h|hh|hpp|hxx|mm)$ ]] && CPP_FILES+=("$f")
    done
    if [[ ${#CPP_FILES[@]} -gt 0 ]]; then
      if clang-format --dry-run --Werror "${CPP_FILES[@]}"; then
        pass "clang-format (${#CPP_FILES[@]} files)"
      else
        fail "clang-format violations in changed C/C++ files"
      fi
    fi
  fi

  # Python ruff
  if command -v ruff >/dev/null 2>&1 && { [[ -f "ruff.toml" || -f ".ruff.toml" ]] || grep -q '\[tool\.ruff' pyproject.toml 2>/dev/null; }; then
    PY_FILES=()
    for f in "${CHANGED_FILES[@]}"; do
      [[ -f "$f" && "$f" =~ \.py$ ]] && PY_FILES+=("$f")
    done
    if [[ ${#PY_FILES[@]} -gt 0 ]]; then
      if ruff format --check "${PY_FILES[@]}" && ruff check "${PY_FILES[@]}"; then
        pass "ruff (${#PY_FILES[@]} files)"
      else
        fail "ruff format/lint violations in changed Python files"
      fi
    fi
  fi

  # Go gofmt
  if [[ -f "go.mod" ]] && command -v gofmt >/dev/null 2>&1; then
    GO_FILES=()
    for f in "${CHANGED_FILES[@]}"; do
      [[ -f "$f" && "$f" =~ \.go$ ]] && GO_FILES+=("$f")
    done
    if [[ ${#GO_FILES[@]} -gt 0 ]]; then
      UNFMT="$(gofmt -l "${GO_FILES[@]}")"
      if [[ -z "$UNFMT" ]]; then
        pass "gofmt (${#GO_FILES[@]} files)"
      else
        fail "gofmt violations: $UNFMT"
      fi
    fi
  fi

  # Rust cargo fmt + clippy + bake-time config check
  if [[ -f "Cargo.toml" ]] && command -v cargo >/dev/null 2>&1; then
    if cargo fmt -- --check; then
      pass "cargo fmt"
    else
      fail "cargo fmt violations"
    fi
    if [[ $FAST -eq 0 ]]; then
      if cargo clippy --all-targets -- -D warnings; then
        pass "cargo clippy --all-targets -- -D warnings"
      else
        fail "cargo clippy violations"
      fi
    fi
    if python3 - "$REPO_ROOT" <<'PY'
import os, re, sys, tomllib

def valid_age(val) -> bool:
    if not isinstance(val, str):
        return False
    m = re.match(r"^\s*(\d+)\s*(seconds?|minutes?|hours?|days?|weeks?|months?)?\s*$", val)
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
cargo_home = os.environ.get("CARGO_HOME", os.path.expanduser("~/.cargo"))
candidates.extend([os.path.join(cargo_home, "config.toml"), os.path.join(cargo_home, "config")])

for path in candidates:
    if not os.path.isfile(path):
        continue
    try:
        with open(path, "rb") as f:
            data = tomllib.load(f)
    except Exception:
        continue
    age = data.get("registry", {}).get("global-min-publish-age")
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
      fail "Cargo dependency soak time (registry.global-min-publish-age) not properly configured"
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

# 4b. Past-state / legacy references in newly added comment lines
PAST_REFS="$(git diff -U0 "${DIFF_ARGS[@]}" -- . ':!*.md' \
  | grep -E '^\+[[:space:]]*(//|#|/\*|\*|--).*(\blegacy\b|\bpreviously\b|\bused to\b|\bold implementation\b|\bprior implementation\b)' \
  || true)"
if [[ -n "$PAST_REFS" ]]; then
  warn "Possible past-state references in added comments (verify during Diff Audit):"
  echo "$PAST_REFS" | head -n 10 >&2
else
  pass "No past-state comment phrases detected"
fi

# 4c. Linear history & commit message hygiene (when checking commits, not staged working tree)
if [[ $STAGED -eq 0 && "$RANGE_LABEL" != "working-tree" ]]; then
  MERGE_COMMITS="$(git rev-list --merges "${DIFF_ARGS[0]}" 2>/dev/null || true)"
  if [[ -n "$MERGE_COMMITS" ]]; then
    fail "Merge commit(s) detected in ${DIFF_ARGS[0]} (linear history required)"
  else
    pass "Linear history (no merge commits)"
  fi

  COMMIT_MSG="$(git log -1 --format=%B HEAD)"
  SUBJECT="$(printf '%s\n' "$COMMIT_MSG" | sed -n '1p')"
  SECOND_LINE="$(printf '%s\n' "$COMMIT_MSG" | sed -n '2p')"
  BODY="$(printf '%s\n' "$COMMIT_MSG" | tail -n +3 | sed '/^[[:space:]]*$/d')"

  if [[ -n "$SECOND_LINE" ]]; then
    fail "Commit message missing blank line between subject and body"
  fi
  if [[ "$SUBJECT" =~ ^(fixup!|squash!|WIP\b|wip\b) ]] || [[ "$SUBJECT" =~ [Aa]ddress\ review|[Aa]pply\ review ]]; then
    fail "Commit subject looks like temporary/review-round narration: $SUBJECT"
  fi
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

if [[ $STAGED -eq 0 && "$RANGE_LABEL" != "working-tree" && $ADDED_LOC -gt 20 && -z "${BODY:-}" ]]; then
  warn "Commit has no body despite +${ADDED_LOC} added lines (add concise why/impact prose)"
fi

if [[ $FAILURES -gt 0 ]] || [[ $STRICT -eq 1 && $WARNINGS -gt 0 ]]; then
  echo "=== FAILED (failures=$FAILURES, warnings=$WARNINGS) ===" >&2
  exit 1
fi
echo "=== PASSED (warnings=$WARNINGS) ==="
