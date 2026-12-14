#!/usr/bin/env bash
# Deterministic cross-harness installer for design-discipline.
# Keeps this directory as the single canonical source of truth.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN_NAME="design-discipline"

usage() {
  cat <<'EOF'
Usage: install.sh <target> [options]

Targets:
  antigravity                  Install/sync global Antigravity plugin (~/.gemini/config/plugins/design-discipline)
  claude                       Wire into Claude Code (~/.claude/agents, ~/.claude/skills, ~/.claude/CLAUDE.md)
  codex                        Wire into Codex (~/.codex/skills, ~/.codex/AGENTS.md)
  gemini-cli                   Wire into Gemini CLI (~/.gemini/skills, ~/.gemini/GEMINI.md)
  repo <path> [--arch] [--hook]
                               Wire into a git repo (.agents/skills/design-gate, optional ARCHITECTURE.md,
                               optional git pre-push hook calling pre-merge-check.sh)
EOF
}

upsert_block() {
  local target_file="$1"
  local block_content="$2"
  local marker_start="<!-- design-discipline:start -->"
  local marker_end="<!-- design-discipline:end -->"

  mkdir -p "$(dirname "$target_file")"
  touch "$target_file"

  python3 - "$target_file" "$marker_start" "$marker_end" "$block_content" <<'PY'
import sys
path, start, end, body = sys.argv[1:5]
with open(path, "r", encoding="utf-8") as f:
    text = f.read()
block = f"{start}\n{body.strip()}\n{end}\n"
if start in text and end in text:
    pre = text.split(start, 1)[0]
    post = text.split(end, 1)[1].lstrip("\n")
    new_text = pre + block + post
else:
    sep = "\n" if text and not text.endswith("\n") else ""
    new_text = text + sep + ("\n" if text else "") + block
with open(path, "w", encoding="utf-8") as f:
    f.write(new_text)
PY
}

link_skills() {
  local dest_dir="$1"
  mkdir -p "$dest_dir"
  for skill_dir in "$ROOT_DIR"/skills/*; do
    [[ -d "$skill_dir" ]] || continue
    local name
    name="$(basename "$skill_dir")"
    rm -rf "$dest_dir/$name"
    ln -s "$skill_dir" "$dest_dir/$name"
  done
}

install_antigravity() {
  local dest="$HOME/.gemini/config/plugins/$PLUGIN_NAME"
  mkdir -p "$(dirname "$dest")"
  rm -rf "$dest"
  ln -s "$ROOT_DIR" "$dest"
  echo "Linked Antigravity plugin: $dest -> $ROOT_DIR"
}

install_claude() {
  mkdir -p "$HOME/.claude/agents"

  # Adapt frontmatter for Claude Code while keeping each agent body verbatim
  python3 - "$ROOT_DIR/agents" "$HOME/.claude/agents" <<'PY'
import os, sys
src_dir, dst_dir = sys.argv[1:3]
agents = [
    ("design-reviewer.md", "design-reviewer",
     "Adversarial, read-only design and diff reviewer (Pre-Code Gate and Pre-PR Diff Audit).",
     "Read, Glob, Grep, Bash"),
    ("coder.md", "coder",
     "Disposable branch implementer for a single coding request (codes on branch, runs deterministic checks, never merges into main).",
     "Read, Edit, Write, Glob, Grep, Bash"),
]
for fname, name, desc, tools in agents:
    with open(os.path.join(src_dir, fname), "r", encoding="utf-8") as f:
        text = f.read()
    parts = text.split("---", 2)
    body = parts[2] if len(parts) == 3 else text
    frontmatter = f"---\nname: {name}\ndescription: {desc}\ntools: {tools}\n---"
    with open(os.path.join(dst_dir, fname), "w", encoding="utf-8") as f:
        f.write(frontmatter + body)
PY

  link_skills "$HOME/.claude/skills"

  local rules_content
  rules_content="$(cat "$ROOT_DIR/rules/AGENTS.md")"$'\n\n'"Deterministic pre-merge script: \`$ROOT_DIR/scripts/pre-merge-check.sh\`"
  upsert_block "$HOME/.claude/CLAUDE.md" "$rules_content"
  echo "Installed into Claude Code (~/.claude)"
}

install_codex() {
  link_skills "$HOME/.codex/skills"

  local rules_content
  rules_content="$(cat "$ROOT_DIR/rules/AGENTS.md")"$'\n\n'"Deterministic pre-merge script: \`$ROOT_DIR/scripts/pre-merge-check.sh\`"
  upsert_block "$HOME/.codex/AGENTS.md" "$rules_content"
  echo "Installed into Codex (~/.codex)"
}

install_gemini_cli() {
  link_skills "$HOME/.gemini/skills"

  local rules_content
  rules_content="$(cat "$ROOT_DIR/rules/AGENTS.md")"$'\n\n'"Deterministic pre-merge script: \`$ROOT_DIR/scripts/pre-merge-check.sh\`"
  upsert_block "$HOME/.gemini/GEMINI.md" "$rules_content"
  echo "Installed into Gemini CLI (~/.gemini)"
}

install_repo() {
  local repo_path="$1"; shift
  local add_arch=0 add_hook=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --arch) add_arch=1; shift ;;
      --hook) add_hook=1; shift ;;
      *) echo "Unknown repo option: $1" >&2; exit 2 ;;
    esac
  done

  repo_path="$(cd "$repo_path" && pwd)"
  link_skills "$repo_path/.agents/skills"
  echo "Linked skills in $repo_path/.agents/skills/"

  if [[ $add_arch -eq 1 ]]; then
    if [[ -f "$repo_path/ARCHITECTURE.md" ]]; then
      echo "Skipped ARCHITECTURE.md (already exists)"
    else
      cp "$ROOT_DIR/templates/ARCHITECTURE.md" "$repo_path/ARCHITECTURE.md"
      echo "Scaffolded $repo_path/ARCHITECTURE.md"
    fi
  fi

  if [[ $add_hook -eq 1 ]]; then
    if [[ -d "$repo_path/.git/hooks" ]]; then
      local pre_commit="$repo_path/.git/hooks/pre-commit"
      cat > "$pre_commit" <<EOF
#!/usr/bin/env bash
set -euo pipefail
exec "$ROOT_DIR/scripts/pre-merge-check.sh" --staged --fast
EOF
      chmod +x "$pre_commit"
      echo "Installed git pre-commit hook (fast): $pre_commit"

      local pre_push="$repo_path/.git/hooks/pre-push"
      cat > "$pre_push" <<EOF
#!/usr/bin/env bash
set -euo pipefail
exec "$ROOT_DIR/scripts/pre-merge-check.sh"
EOF
      chmod +x "$pre_push"
      echo "Installed git pre-push hook (full): $pre_push"
    else
      echo "Skipped --hook: $repo_path is not a git repo root" >&2
    fi
  fi
}

[[ $# -lt 1 ]] && { usage >&2; exit 2; }

case "$1" in
  antigravity) install_antigravity ;;
  claude) install_claude ;;
  codex) install_codex ;;
  gemini-cli) install_gemini_cli ;;
  repo)
    [[ $# -lt 2 ]] && { usage >&2; exit 2; }
    shift
    install_repo "$@"
    ;;
  -h|--help) usage ;;
  *) echo "Unknown target: $1" >&2; usage >&2; exit 2 ;;
esac
