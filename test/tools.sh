#!/usr/bin/env bash
# Tool tests: only tools that are used get linked, and rules a person already
# wrote are never lost.
#
#   ./test/tools.sh
#
# Everything runs in throwaway home folders.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Only the system's own commands, so tools on your machine do not count.
PATH="$ROOT/tools:/usr/bin:/bin:/usr/sbin:/sbin"
mkdir -p "$ROOT/tools"

home_with() { new_device "$1"; H="$ROOT/$1"; }
own_file()  { mkdir -p "$(dirname "$H/$1")"; printf '%s\n' "$2" > "$H/$1"; }
is_link()   { [ -L "$H/$1" ] && echo yes || echo no; }
exists()    { [ -e "$H/$1" ] || [ -L "$H/$1" ] && echo yes || echo no; }

printf '\n  Agent Rules · tool tests\n\n'

home_with bare
agent bare sync
t "no tools means no folders are made" "no no no" "$(exists .codex) $(exists .gemini) $(exists .claude)"
t "it says no tools were found" yes "$(said 'no AI tools found')"
agent bare
t "the dashboard does not claim links" yes "$(said 'none found')"

home_with used
own_file .codex/config.toml 'model = "x"'
printf '#!/bin/sh\n' > "$ROOT/tools/gemini"; chmod +x "$ROOT/tools/gemini"
agent used sync
t "a tool with a folder of its own is linked" yes "$(is_link .codex/AGENTS.md)"
t "a tool whose command is there is linked" yes "$(is_link .gemini/GEMINI.md)"
t "other tools are left out" "no no" "$(exists .vibe) $(exists .codeium)"
agent used
t "the dashboard counts only used tools" yes "$(said '2/2 linked')"
rm "$ROOT/tools/gemini"

# What versions before 0.3.0 left behind.
home_with upgraded
mkdir -p "$H/.codeium/windsurf/memories" "$H/.config/goose" "$H/.claude/skills"
ln -s "$H/AGENTS.md" "$H/.codeium/windsurf/memories/global_rules.md"
ln -s "$H/AGENTS.md" "$H/.config/goose/.goosehints"
echo mine > "$H/.config/goose/notes"
printf '\n# Shared rules\n\n@%s\n' "$H/AGENTS.md" > "$H/.claude/CLAUDE.md"
agent upgraded sync
t "links for tools that are not installed are removed" no "$(exists .codeium)"
t "a folder with other files counts as used" "yes mine" \
  "$(is_link .config/goose/.goosehints) $(cat "$H/.config/goose/notes")"
t "an import for a missing Claude Code is removed" no "$(exists .claude/CLAUDE.md)"

# Rules someone already had.
home_with writer
own_file .gemini/GEMINI.md "Always use tabs."
own_file .codex/AGENTS.md "Never use tabs."
own_file .claude/CLAUDE.md "# Mine
Be brief."
agent writer sync
t "a file with its own rules is left alone" "Always use tabs." "$(cat "$H/.gemini/GEMINI.md")"
t "it says how to bring them in" yes "$(said 'rules import')"
agent writer check
t "the health check says so too" yes "$(said 'has rules of its own')"
agent writer import
t "an agent cannot import" "1 Always use tabs." "$STATUS $(cat "$H/.gemini/GEMINI.md")"
person writer "r
a
a
" import
t "added rules land in the shared file" "1 1 1" \
  "$(grep -c '^## From Gemini CLI$' "$H/AGENTS.md") $(grep -c 'Always use tabs' "$H/AGENTS.md") $(grep -c 'Be brief' "$H/AGENTS.md")"
t "dropped rules do not" 0 "$(grep -c 'Never use tabs' "$H/AGENTS.md")"
t "every tool now follows the shared file" "yes yes yes" \
  "$(is_link .gemini/GEMINI.md) $(is_link .codex/AGENTS.md) $(grep -qF "@$H/AGENTS.md" "$H/.claude/CLAUDE.md" && echo yes || echo no)"
t "the originals are kept" "Never use tabs." "$(cat "$H"/app/state/imported/*/codex.md)"
agent writer check
t "imported rules count as approved" yes "$(said 'matches last human approval')"
person writer "" import
t "importing again finds nothing" "0 yes" "$STATUS $(said 'no tool has rules of its own')"

home_with unread
own_file .gemini/GEMINI.md "Always use tabs."
echo "sneaked in" >> "$H/AGENTS.md"
person unread "a
" import
t "import does not approve changes nobody read" "1 no" "$STATUS $(is_link .gemini/GEMINI.md)"

finish
