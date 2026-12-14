#!/usr/bin/env bash
# Installer for design-discipline (Antigravity global plugin and per-repo setup).
# Keeps this directory as the single canonical source of truth.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
PLUGIN_NAME="design-discipline"
PRE_MERGE_SCRIPT="$ROOT_DIR/skills/design-gate/scripts/pre-merge-check.sh"

usage() {
  cat <<'EOF'
Usage: install.sh <target> [options]

Targets:
  antigravity [--force]
      Link global Antigravity plugin (~/.gemini/config/plugins/design-discipline)
  repo <path> [--arch] [--hook] [--force]
      Link skills into <path>/.agents/skills/, optionally scaffold ARCHITECTURE.md
      (--arch) and install a git pre-push hook calling pre-merge-check.sh (--hook)

Options:
  --force   Replace existing non-symlink target paths or an existing pre-push hook
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }
usage_err() { echo "ERROR: $*" >&2; usage >&2; exit 2; }

check_symlink_dest() {
  local src="$1"
  local dest="$2"
  local force="$3"
  if [[ ! -L "$dest" && -e "$dest" ]]; then
    if [[ -d "$dest" && "$(cd "$dest" && pwd -P)" == "$src" ]]; then
      die "Target is already the canonical source directory: $dest"
    fi
    if [[ "$force" -ne 1 ]]; then
      die "Refusing to overwrite existing non-symlink path: $dest (re-run with --force to replace)"
    fi
  fi
}

place_symlink() {
  local src="$1"
  local dest="$2"
  local force="$3"
  check_symlink_dest "$src" "$dest" "$force"
  mkdir -p "$(dirname "$dest")"
  if [[ -L "$dest" ]]; then
    rm -f "$dest"
  elif [[ -e "$dest" ]]; then
    rm -rf "$dest"
  fi
  ln -s "$src" "$dest"
}

install_antigravity() {
  local force=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --force) force=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) usage_err "Unknown antigravity option: $1" ;;
    esac
  done

  [[ -n "${HOME:-}" ]] || die "HOME is not set."
  local dest="$HOME/.gemini/config/plugins/$PLUGIN_NAME"
  place_symlink "$ROOT_DIR" "$dest" "$force"
  echo "Linked Antigravity plugin: $dest -> $ROOT_DIR"
}

install_repo() {
  local repo_path="" add_arch=0 add_hook=0 force=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --arch) add_arch=1; shift ;;
      --hook) add_hook=1; shift ;;
      --force) force=1; shift ;;
      -h|--help) usage; exit 0 ;;
      -*) usage_err "Unknown repo option: $1" ;;
      *)
        [[ -z "$repo_path" ]] || usage_err "Unexpected argument: $1"
        repo_path="$1"; shift
        ;;
    esac
  done

  [[ -n "$repo_path" ]] || usage_err "Missing <path> argument for repo target."
  [[ -d "$repo_path" ]] || die "Repository path does not exist or is not a directory: $repo_path"
  repo_path="$(cd "$repo_path" && pwd -P)"

  local skills_dest="$repo_path/.agents/skills"
  local skill_dir name
  for skill_dir in "$ROOT_DIR"/skills/*; do
    [[ -d "$skill_dir" ]] || continue
    name="$(basename "$skill_dir")"
    check_symlink_dest "$skill_dir" "$skills_dest/$name" "$force"
  done

  local hooks_dir="" pre_push=""
  if [[ $add_hook -eq 1 ]]; then
    [[ -x "$PRE_MERGE_SCRIPT" ]] || die "Missing executable pre-merge script: $PRE_MERGE_SCRIPT"
    if ! hooks_dir="$(git -C "$repo_path" rev-parse --git-path hooks 2>/dev/null)"; then
      die "--hook requires a git repository: $repo_path"
    fi
    if [[ "$hooks_dir" != /* ]]; then
      hooks_dir="$repo_path/$hooks_dir"
    fi
    pre_push="$hooks_dir/pre-push"
    if [[ -e "$pre_push" || -L "$pre_push" ]]; then
      if [[ ! -L "$pre_push" && -d "$pre_push" ]]; then
        die "Git pre-push hook path is a directory: $pre_push"
      fi
      if [[ $force -ne 1 ]]; then
        die "Git pre-push hook already exists: $pre_push (re-run with --force to overwrite, or invoke \"$PRE_MERGE_SCRIPT\" from your existing hook)"
      fi
    fi
  fi

  for skill_dir in "$ROOT_DIR"/skills/*; do
    [[ -d "$skill_dir" ]] || continue
    name="$(basename "$skill_dir")"
    place_symlink "$skill_dir" "$skills_dest/$name" "$force"
  done
  echo "Linked skills in $skills_dest/"

  if [[ $add_arch -eq 1 ]]; then
    if [[ -f "$repo_path/ARCHITECTURE.md" ]]; then
      echo "Skipped ARCHITECTURE.md (already exists)"
    else
      cp "$ROOT_DIR/templates/ARCHITECTURE.md" "$repo_path/ARCHITECTURE.md"
      echo "Scaffolded $repo_path/ARCHITECTURE.md"
    fi
  fi

  if [[ $add_hook -eq 1 ]]; then
    mkdir -p "$hooks_dir"
    rm -f "$pre_push"
    cat > "$pre_push" <<EOF
#!/usr/bin/env bash
set -euo pipefail
exec "$PRE_MERGE_SCRIPT"
EOF
    chmod +x "$pre_push"
    echo "Installed git pre-push hook: $pre_push"
  fi
}

[[ $# -lt 1 ]] && { usage >&2; exit 2; }

case "$1" in
  antigravity)
    shift
    install_antigravity "$@"
    ;;
  repo)
    shift
    install_repo "$@"
    ;;
  -h|--help) usage ;;
  *) usage_err "Unknown target: $1" ;;
esac
