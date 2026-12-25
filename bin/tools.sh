# The AI tools Agent Rules knows, and which of them are used on this machine.
#
# Loaded by bin/rules and bin/sync-agent-rules.sh, never run on its own.

# One line per tool: id | name | the file it reads | its folder | its command
# Claude Code is last because it is linked differently: its file can import
# another file, so the person's own text in it can stay.
RULES_TOOLS="codex|Codex|$HOME/.codex/AGENTS.md|$HOME/.codex|codex
vibe|Mistral Vibe|$HOME/.vibe/AGENTS.md|$HOME/.vibe|vibe
gemini|Gemini CLI|$HOME/.gemini/GEMINI.md|$HOME/.gemini|gemini
opencode|opencode|$HOME/.config/opencode/AGENTS.md|$HOME/.config/opencode|opencode
crush|crush|$HOME/.config/crush/CRUSH.md|$HOME/.config/crush|crush
goose|goose|$HOME/.config/goose/.goosehints|$HOME/.config/goose|goose
continue|Continue|$HOME/.continue/rules/global.md|$HOME/.continue|cn
windsurf|Windsurf|$HOME/.codeium/windsurf/memories/global_rules.md|$HOME/.codeium|windsurf
claude|Claude Code|$HOME/.claude/CLAUDE.md|$HOME/.claude|claude"

# Args: file, folder, command. A tool is used if its command is there, or if its
# folder holds any real file. Links do not count: older versions of Agent Rules
# made folders with only a link in them, for tools that were never installed.
tool_is_used() {
  command -v "$3" >/dev/null 2>&1 && return 0
  if [ -f "$1" ] && [ ! -L "$1" ] && [ -n "$(tool_own_rules "$1")" ]; then return 0; fi
  [ -n "$(find "$2" -type f ! -path "$1" 2>/dev/null | head -1)" ]
}

# Args: id, file.
tool_is_linked() {
  if [ "$1" = "claude" ]; then grep -qsF "@$CANON" "$2"
  else [ -L "$2" ] && [ "$(readlink "$2")" = "$CANON" ]; fi
}

# The rules a person wrote in a tool's own file: everything except the lines
# that Agent Rules adds. Prints nothing if there are none.
tool_own_rules() {
  [ -f "$1" ] && [ ! -L "$1" ] || return 0
  awk -v ours="@$CANON" '
    $0 == ours { next }
    $0 == "# Shared rules" { held = $0; next }   # only ours if the import follows
    { if (held != "" && $0 != "") { print held; held = "" } print }
  ' "$1" | awk '
    { line[NR] = $0 }
    /[^[:space:]]/ { last = NR; if (!first) first = NR }
    END { if (first) for (i = first; i <= last; i++) print line[i] }
  '
}

# Prints the tools used here, in the format of RULES_TOOLS.
tools_used() {
  local id name file folder command
  while IFS='|' read -r id name file folder command; do
    tool_is_used "$file" "$folder" "$command" && printf '%s|%s|%s|%s|%s\n' "$id" "$name" "$file" "$folder" "$command"
  done <<EOF
$RULES_TOOLS
EOF
  return 0
}

# Prints the files of used tools that do not lead to the shared rules.
tools_not_linked() {
  local id file
  tools_used | while IFS='|' read -r id _ file _; do
    tool_is_linked "$id" "$file" || printf '%s\n' "$file"
  done
}
