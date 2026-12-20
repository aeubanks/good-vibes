#!/usr/bin/env bash
# Hermetic deterministic checks for design-discipline scripts.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
INSTALL_SCRIPT="$ROOT_DIR/scripts/install.sh"
PRE_MERGE_SCRIPT="$ROOT_DIR/skills/design-gate/scripts/pre-merge-check.sh"
LAND_SCRIPT="$ROOT_DIR/skills/design-gate/scripts/land-branch.sh"

TMP_DIR="$(mktemp -d /tmp/good-vibes-checks.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

export HOME="$TMP_DIR/home"
export CARGO_HOME="$TMP_DIR/cargo"
export XDG_CONFIG_HOME="$TMP_DIR/xdg"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME="Test"
export GIT_AUTHOR_EMAIL="test@example.com"
export GIT_COMMITTER_NAME="Test"
export GIT_COMMITTER_EMAIL="test@example.com"
unset CARGO_REGISTRY_GLOBAL_MIN_PUBLISH_AGE \
  GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR \
  GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT \
  GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX
mkdir -p "$HOME" "$CARGO_HOME" "$XDG_CONFIG_HOME"

PASS_COUNT=0
FAIL_COUNT=0

fail_check() {
  echo "[FAIL] $*" >&2
  FAIL_COUNT=$((FAIL_COUNT + 1))
}

assert_ok() {
  local label="$1"; shift
  local out=""
  if out="$("$@" 2>&1)"; then
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    fail_check "$label (expected exit 0)"
    printf '%s\n' "$out" >&2
  fi
}

assert_fail() {
  local label="$1" expect="$2"; shift 2
  local out=""
  if out="$("$@" 2>&1)"; then
    fail_check "$label (expected non-zero exit)"
    printf '%s\n' "$out" >&2
  elif [[ -n "$expect" && "$out" != *"$expect"* ]]; then
    fail_check "$label (output missing '$expect')"
    printf '%s\n' "$out" >&2
  else
    PASS_COUNT=$((PASS_COUNT + 1))
  fi
}

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$actual" == "$expected" ]]; then
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    fail_check "$label (expected '$expected', got '$actual')"
  fi
}

commit_file() {
  local dir="$1" rel="$2" content="$3" msg="$4"
  mkdir -p "$dir/$(dirname "$rel")"
  printf '%s\n' "$content" > "$dir/$rel"
  git -C "$dir" add "$rel"
  git -C "$dir" commit -q -m "$msg"
}

init_repo() {
  local dir="$1"
  mkdir -p "$dir"
  git init -q "$dir"
  git -C "$dir" symbolic-ref HEAD refs/heads/main
  commit_file "$dir" "base.txt" "base" "Initial commit"
}

run_in() {
  local repo="$1"; shift
  (cd "$repo" && unset DESIGN_PRE_MERGE_ACTIVE && "$@")
}

# 1. Bash syntax check across all repository scripts
for rel in \
  "scripts/install.sh" \
  "skills/design-gate/scripts/pre-merge-check.sh" \
  "skills/design-gate/scripts/land-branch.sh" \
  ".design-checks.sh"; do
  assert_ok "bash -n $rel" bash -n "$ROOT_DIR/$rel"
done

# 2a. pre-merge-check.sh: REV_RANGE vs DIFF_ARGS merge-commit handling
r_range="$TMP_DIR/range"
init_repo "$r_range"
git -C "$r_range" checkout -q -b feat main
commit_file "$r_range" "feat.txt" "feat" "Add feature file"

git -C "$r_range" checkout -q -b side main
commit_file "$r_range" "side.txt" "side" "Add side file"
git -C "$r_range" checkout -q main
commit_file "$r_range" "main2.txt" "main2" "Advance main"
git -C "$r_range" merge -q --no-ff side -m "Merge side into main"

git -C "$r_range" checkout -q feat
assert_ok "pre-merge ignores merge commit on base branch" run_in "$r_range" "$PRE_MERGE_SCRIPT" --base main

git -C "$r_range" checkout -q -b feat-side feat~1
commit_file "$r_range" "fside.txt" "fside" "Add feature side file"
git -C "$r_range" checkout -q feat
git -C "$r_range" merge -q --no-ff feat-side -m "Merge feat-side into feat"
assert_fail "pre-merge rejects merge commit on feature branch" "Merge commit(s) detected" run_in "$r_range" "$PRE_MERGE_SCRIPT" --base main

# 2b. pre-merge-check.sh: local .design-checks.sh execution + recursion guard
r_local="$TMP_DIR/local-check"
local_log="$TMP_DIR/local-check.log"
init_repo "$r_local"
git -C "$r_local" checkout -q -b feat main
cat > "$r_local/.design-checks.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
echo "ran" >> "$local_log"
[[ "\$(wc -l < "$local_log")" -le 2 ]] || exit 1
"$PRE_MERGE_SCRIPT" --base main >/dev/null
EOF
chmod +x "$r_local/.design-checks.sh"
git -C "$r_local" add .design-checks.sh
git -C "$r_local" commit -q -m "Add recursive local check"
assert_ok "pre-merge runs local .design-checks.sh with recursion guard" run_in "$r_local" "$PRE_MERGE_SCRIPT" --base main
assert_eq "local .design-checks.sh ran exactly once" "ran" "$(cat "$local_log" 2>/dev/null || true)"

# 2c. pre-merge-check.sh: Rust file filter and Cargo soak-time validation
STUB_BIN="$TMP_DIR/stub-bin"
CARGO_LOG="$TMP_DIR/cargo.log"
mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/cargo" <<'EOF'
#!/usr/bin/env bash
printf '%s|PATH=%s|\n' "$*" "${PATH:-}" >> "$CARGO_LOG"
EOF
chmod +x "$STUB_BIN/cargo"

r_rust="$TMP_DIR/rust"
init_repo "$r_rust"
commit_file "$r_rust" "Cargo.toml" $'[package]\nname = "demo"\nversion = "0.1.0"' "Add Cargo.toml"
run_rust_check() {
  run_in "$r_rust" env PATH="$STUB_BIN:$PATH" CARGO_LOG="$CARGO_LOG" "$PRE_MERGE_SCRIPT" --base main
}

git -C "$r_rust" checkout -q -b non-rust main
commit_file "$r_rust" "README.md" "hello" "Add readme"
rm -f "$CARGO_LOG"
assert_ok "pre-merge skips Rust checks for non-Rust diff" run_rust_check
assert_ok "stub cargo not invoked for non-Rust diff" test ! -s "$CARGO_LOG"

git -C "$r_rust" checkout -q -b rs-change main
commit_file "$r_rust" "src/lib.rs" "pub fn ok() {}" "Add lib.rs"
assert_fail "pre-merge fails when Cargo soak age is missing" "global-min-publish-age" run_rust_check

git -C "$r_rust" checkout -q -b cargo-cfg main
commit_file "$r_rust" ".cargo/config.toml" $'[registry]\nglobal-min-publish-age = "0 days"' "Set zero soak age"
assert_fail "pre-merge rejects zero Cargo soak age" "disabled/invalid" run_rust_check

commit_file "$r_rust" ".cargo/config.toml" $'[registry]\nglobal-min-publish-age = "7 days"' "Set valid soak age"
rm -f "$CARGO_LOG"
assert_ok "pre-merge accepts valid Cargo soak age" run_rust_check
assert_ok "stub cargo invoked for valid .cargo/config.toml diff" grep -Fq "clippy" "$CARGO_LOG"

NO_CARGO_BIN="$TMP_DIR/no-cargo-bin"
mkdir -p "$NO_CARGO_BIN"
ln -s "$BASH" "$NO_CARGO_BIN/bash"
ln -s "$(python3 -c 'import sys; print(sys.executable)')" "$NO_CARGO_BIN/python3"
for util in git sed tail basename env grep tr; do
  util_path="$(command -v "$util" 2>/dev/null || true)"
  [[ -n "$util_path" ]] && ln -s "$util_path" "$NO_CARGO_BIN/$util"
done

rm -f "$CARGO_LOG"
assert_fail "pre-merge fails loudly when cargo is missing for Rust diff" \
  "cargo not found on PATH" \
  run_in "$r_rust" env PATH="$NO_CARGO_BIN" CARGO_LOG="$CARGO_LOG" "$PRE_MERGE_SCRIPT" --base main

CARGO_HOME_FALLBACK="$TMP_DIR/cargo-home-fallback"
mkdir -p "$CARGO_HOME_FALLBACK/bin"
ln -s "$STUB_BIN/cargo" "$CARGO_HOME_FALLBACK/bin/cargo"
rm -f "$CARGO_LOG"
assert_ok "pre-merge resolves cargo from CARGO_HOME/bin fallback" \
  run_in "$r_rust" env PATH="$NO_CARGO_BIN" CARGO_HOME="$CARGO_HOME_FALLBACK" CARGO_LOG="$CARGO_LOG" \
    "$PRE_MERGE_SCRIPT" --base main
assert_ok "CARGO_HOME fallback invokes stub cargo" grep -Fq "clippy" "$CARGO_LOG"
assert_ok "CARGO_HOME fallback prepends CARGO_HOME/bin to PATH" \
  grep -Fq "|PATH=${CARGO_HOME_FALLBACK}/bin:${NO_CARGO_BIN}|" "$CARGO_LOG"

HOME_FALLBACK="$TMP_DIR/home-fallback"
mkdir -p "$HOME_FALLBACK/.cargo/bin"
ln -s "$STUB_BIN/cargo" "$HOME_FALLBACK/.cargo/bin/cargo"
rm -f "$CARGO_LOG"
assert_ok "pre-merge resolves cargo from HOME/.cargo/bin when CARGO_HOME is unset" \
  run_in "$r_rust" env -u CARGO_HOME HOME="$HOME_FALLBACK" PATH="$NO_CARGO_BIN" CARGO_LOG="$CARGO_LOG" \
    "$PRE_MERGE_SCRIPT" --base main
assert_ok "HOME/.cargo/bin fallback invokes stub cargo" grep -Fq "clippy" "$CARGO_LOG"
assert_ok "HOME/.cargo/bin fallback prepends HOME/.cargo/bin to PATH" \
  grep -Fq "|PATH=${HOME_FALLBACK}/.cargo/bin:${NO_CARGO_BIN}|" "$CARGO_LOG"

# 2d. pre-merge-check.sh: commit message hygiene (filler words & bullet lists)
r_msg="$TMP_DIR/commit-msg"
init_repo "$r_msg"
check_commit_msg() {
  local label="$1" expect="$2" msg="$3"
  git -C "$r_msg" checkout -q -B msg-case main
  commit_file "$r_msg" "msg.txt" "$label" "$msg"
  if [[ -z "$expect" ]]; then
    assert_ok "$label" run_in "$r_msg" "$PRE_MERGE_SCRIPT" --base main
  else
    assert_fail "$label" "$expect" run_in "$r_msg" "$PRE_MERGE_SCRIPT" --base main
  fi
}

prose_msg=$'Update parser boundary handling\n\nQuote `cleanly` in code spans while keeping robustness and cleanly_shutdown identifiers.\n\n--base flag\n-5% delta\n---\n\nSigned-off-by: Test <test@example.com>'
check_commit_msg "pre-merge accepts prose with backticked filler and lookalikes" "" "$prose_msg"
check_commit_msg "pre-merge rejects mixed-case filler word in subject" "banned filler word: robust" "Make parser Robust"
check_commit_msg "pre-merge rejects filler word with punctuation boundary in body" "banned filler word: seamlessly" $'Update parser\n\nHandles input (seamlessly), with no extra pass.'
check_commit_msg "pre-merge rejects filler word after unmatched backtick" "banned filler word: properly" $'Update parser\n\nHandle `unclosed span properly in fallback.'
check_commit_msg "pre-merge rejects dash bullet after prose paragraph" "bullet list" $'Update parser\n\nSummary paragraph.\n\n- First item'
check_commit_msg "pre-merge rejects indented asterisk bullet" "bullet list" $'Update parser\n\n  * Indented item'

# 2e. pre-merge-check.sh: clean working tree & --single-commit
r_tree="$TMP_DIR/clean-tree"
init_repo "$r_tree"
git -C "$r_tree" checkout -q -b feat main
commit_file "$r_tree" "feat.txt" "v1" "Add feature"

printf '%s\n' "scratch" > "$r_tree/untracked.txt"
assert_ok "pre-merge allows untracked files" run_in "$r_tree" "$PRE_MERGE_SCRIPT" --base main
rm -f "$r_tree/untracked.txt"

printf '%s\n' "v2" > "$r_tree/feat.txt"
assert_fail "pre-merge rejects unstaged tracked edit" "uncommitted changes" run_in "$r_tree" "$PRE_MERGE_SCRIPT" --base main
git -C "$r_tree" checkout -q -- feat.txt

printf '%s\n' "staged" > "$r_tree/staged.txt"
git -C "$r_tree" add staged.txt
assert_fail "pre-merge rejects staged uncommitted file" "uncommitted changes" run_in "$r_tree" "$PRE_MERGE_SCRIPT" --base main
git -C "$r_tree" rm -q -f staged.txt

assert_ok "pre-merge --single-commit accepts 1 commit ahead" run_in "$r_tree" "$PRE_MERGE_SCRIPT" --base main --single-commit
commit_file "$r_tree" "feat2.txt" "v2" "Second feature commit"
assert_fail "pre-merge --single-commit rejects 2 commits ahead" "found 2" run_in "$r_tree" "$PRE_MERGE_SCRIPT" --base main --single-commit

git -C "$r_tree" checkout -q main
commit_file "$r_tree" "base2.txt" "base2" "Advance main"
assert_fail "pre-merge --single-commit rejects 0 commits ahead" "found 0" run_in "$r_tree" "$PRE_MERGE_SCRIPT" --base main --single-commit

git -C "$r_tree" branch -m main trunk
assert_fail "pre-merge --single-commit fails without resolved base" "requires a resolved base ref" run_in "$r_tree" "$PRE_MERGE_SCRIPT" --single-commit

# 3. land-branch.sh invariants
r_land="$TMP_DIR/land"
init_repo "$r_land"
main_sha="$(git -C "$r_land" rev-parse refs/heads/main)"

git -C "$r_land" checkout -q -b feat main
commit_file "$r_land" "feat.txt" "ok" "Add clean feature"
feat_sha="$(git -C "$r_land" rev-parse HEAD)"

git -C "$r_land" checkout -q -b two-commits main
commit_file "$r_land" "one.txt" "1" "First commit"
commit_file "$r_land" "two.txt" "2" "Second commit"
two_sha="$(git -C "$r_land" rev-parse HEAD)"

git -C "$r_land" checkout -q -b bad-feat main
commit_file "$r_land" "bad.txt" "bad" "WIP bad commit"
bad_sha="$(git -C "$r_land" rev-parse HEAD)"

git -C "$r_land" checkout -q main

assert_fail "land-branch rejects HEAD as --sha" "Invalid --sha" run_in "$r_land" "$LAND_SCRIPT" feat --sha HEAD --base main

assert_fail "land-branch rejects >1 commit ahead of base" "has 2 commits ahead of 'main'" run_in "$r_land" "$LAND_SCRIPT" two-commits --sha "$two_sha" --base main

assert_fail "land-branch aborts when pre-merge-check fails" "pre-merge-check.sh failed" run_in "$r_land" "$LAND_SCRIPT" bad-feat --sha "$bad_sha" --base main
assert_eq "land-branch restores previous HEAD branch on failure" "main" "$(git -C "$r_land" symbolic-ref --quiet --short HEAD || true)"
assert_eq "land-branch leaves base unchanged on failure" "$main_sha" "$(git -C "$r_land" rev-parse refs/heads/main)"

assert_ok "land-branch fast-forwards clean 1-commit branch" run_in "$r_land" "$LAND_SCRIPT" feat --sha "$feat_sha" --base main
assert_eq "land-branch advances main to feature SHA" "$feat_sha" "$(git -C "$r_land" rev-parse refs/heads/main)"
assert_fail "land-branch deletes landed branch" "" git -C "$r_land" show-ref --verify --quiet refs/heads/feat

# 4. install.sh invariants
r_inst="$TMP_DIR/install-repo"
init_repo "$r_inst"
mkdir -p "$r_inst/.agents/skills/design-gate"
printf '%s\n' "keep" > "$r_inst/.agents/skills/design-gate/sentinel"

assert_fail "install.sh refuses overwriting non-symlink path without --force" "Refusing to overwrite" "$INSTALL_SCRIPT" repo "$r_inst"
assert_eq "install.sh leaves existing non-symlink unmodified" "keep" "$(cat "$r_inst/.agents/skills/design-gate/sentinel" 2>/dev/null || true)"
assert_ok "install.sh does not partially link other skills on failure" test ! -e "$r_inst/.agents/skills/commit-message"

assert_ok "install.sh replaces non-symlink path with --force" "$INSTALL_SCRIPT" repo "$r_inst" --force
assert_eq "install.sh links design-gate skill" "$ROOT_DIR/skills/design-gate" "$(readlink "$r_inst/.agents/skills/design-gate" 2>/dev/null || true)"

mkdir -p "$r_inst/.git/hooks"
printf '#!/bin/sh\n# keep-hook\n' > "$r_inst/.git/hooks/pre-push"
chmod +x "$r_inst/.git/hooks/pre-push"

assert_fail "install.sh refuses overwriting pre-push hook without --force" "pre-push hook already exists" "$INSTALL_SCRIPT" repo "$r_inst" --hook
assert_ok "install.sh leaves existing pre-push hook unmodified" grep -Fq "# keep-hook" "$r_inst/.git/hooks/pre-push"

assert_ok "install.sh overwrites pre-push hook with --force" "$INSTALL_SCRIPT" repo "$r_inst" --hook --force
assert_ok "install.sh pre-push hook is executable" test -x "$r_inst/.git/hooks/pre-push"
assert_ok "install.sh pre-push hook calls pre-merge-check.sh" grep -Fq "$PRE_MERGE_SCRIPT" "$r_inst/.git/hooks/pre-push"

r_wt_main="$TMP_DIR/install-wt-main"
r_wt_linked="$TMP_DIR/install-wt-linked"
init_repo "$r_wt_main"
git -C "$r_wt_main" worktree add -q -b wt-hook "$r_wt_linked" main
assert_ok "install.sh --hook succeeds on linked worktree" "$INSTALL_SCRIPT" repo "$r_wt_linked" --hook
assert_ok "linked worktree hook installed in shared hooks dir" test -x "$r_wt_main/.git/hooks/pre-push"
assert_eq "linked worktree links skills in worktree" "$ROOT_DIR/skills/design-gate" "$(readlink "$r_wt_linked/.agents/skills/design-gate" 2>/dev/null || true)"

assert_ok "install.sh antigravity links under isolated HOME" "$INSTALL_SCRIPT" antigravity
assert_eq "antigravity plugin symlink points to repo root" "$ROOT_DIR" "$(readlink "$HOME/.gemini/config/plugins/design-discipline" 2>/dev/null || true)"

if [[ $FAIL_COUNT -gt 0 ]]; then
  echo "=== .design-checks.sh FAILED (passed=$PASS_COUNT, failed=$FAIL_COUNT) ===" >&2
  exit 1
fi
echo "=== .design-checks.sh PASSED ($PASS_COUNT checks) ==="
