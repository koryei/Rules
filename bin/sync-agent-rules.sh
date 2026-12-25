#!/usr/bin/env bash
# Link ~/AGENTS.md into every AI tool used on this machine.
# Safe to run again, for example after installing a new tool.
set -uo pipefail

SYNC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CANON="${RULES_FILE:-$HOME/AGENTS.md}"
[ -f "$CANON" ] || { echo "missing $CANON" >&2; exit 1; }
# shellcheck source=bin/tools.sh
. "$SYNC_DIR/tools.sh"

linked=0
own=0

link() { # file
  if [ -L "$1" ] && [ "$(readlink "$1")" = "$CANON" ]; then
    echo "  ok       $1"; return
  fi
  if [ -s "$1" ] && [ ! -L "$1" ]; then
    echo "  own      $1 has rules of its own, so it was left alone"
    own=$((own + 1)); return
  fi
  mkdir -p "$(dirname "$1")"
  rm -f "${1:?}"   # a link to somewhere else, or an empty file
  ln -s "$CANON" "$1"
  echo "  linked   $1"
  linked=$((linked + 1))
}

link_claude() { # file
  if grep -qsF "@$CANON" "$1"; then
    echo "  ok       $1 (import present)"
  else
    mkdir -p "$(dirname "$1")"
    printf '\n# Shared rules\n\n@%s\n' "$CANON" >> "$1"
    echo "  import   $1"
    linked=$((linked + 1))
  fi
  if [ -n "$(tool_own_rules "$1")" ]; then
    echo "           it also has rules of its own, which only Claude Code sees"
    own=$((own + 1))
  fi
}

# Takes back what an earlier version left for a tool that is not used here: our
# link, and the folders around it if nothing else is in them.
unlink_unused() { # id file
  local folder
  if [ "$1" = "claude" ]; then
    [ -f "$2" ] && [ ! -L "$2" ] && [ -z "$(tool_own_rules "$2")" ] || return
  else
    tool_is_linked "$1" "$2" || return
  fi
  rm -f "${2:?}"
  folder=$(dirname "$2")
  while [ "$folder" != "$HOME" ] && [ "$folder" != "$HOME/.config" ] && rmdir "$folder" 2>/dev/null; do
    folder=$(dirname "$folder")
  done
  echo "  removed  $2 (this tool is not installed)"
}

echo "Linking $CANON into the AI tools on this machine:"
while IFS='|' read -r id _ file folder command; do
  if ! tool_is_used "$file" "$folder" "$command"; then unlink_unused "$id" "$file"
  elif [ "$id" = "claude" ]; then link_claude "$file"
  else link "$file"; fi
done <<EOF
$RULES_TOOLS
EOF

echo
[ -n "$(tools_used)" ] || echo "no AI tools found yet. after installing one, run: rules sync"
echo "linked/updated: $linked   with rules of their own: $own"
[ "$own" -eq 0 ] || echo "to bring those into the shared rules: rules import"
