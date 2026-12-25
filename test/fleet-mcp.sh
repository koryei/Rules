#!/usr/bin/env bash
# MCP tests: servers reach every tool on every device, and secrets do not.
#
#   ./test/fleet-mcp.sh
#
# Claude Code, Codex and opencode are replaced by small stand-ins that behave
# the way the real commands were seen to. Everything runs in throwaway folders.
. "$(dirname "${BASH_SOURCE[0]}")/fleet-lib.sh"

# Each stand-in keeps its servers where the tests can read them.
mkdir -p "$ROOT/tools"
cat > "$ROOT/tools/claude" <<'EOF'
#!/bin/sh
# mcp add-json -s user NAME -   |   mcp remove -s user NAME
mkdir -p "$HOME/claude"; file="$HOME/claude/$5"
case "$2" in
  add-json) [ -e "$file" ] && { echo "MCP server $5 already exists in user config"; exit 1; }; cat > "$file" ;;
  remove)   [ -e "$file" ] && rm "$file" ;;
esac
EOF
cat > "$ROOT/tools/codex" <<'EOF'
#!/bin/sh
# mcp get NAME   |   mcp remove NAME
config="$HOME/.codex/config.toml"
[ -e "$HOME/codex-is-broken" ] && exit 1
case "$2" in
  get)    grep -qsF "[mcp_servers.$3]" "$config" ;;
  remove) awk -v h="[mcp_servers.$3]" '/^\[/ { skip = ($0 == h) } !skip' "$config" > "$config.new" && mv "$config.new" "$config" ;;
  *)      exit 1 ;;
esac
EOF
cat > "$ROOT/tools/opencode" <<'EOF'
#!/bin/sh
# mcp add NAME --global ...
[ "$2" = add ] || exit 1
mkdir -p "$HOME/.config/opencode"
printf '"%s" %s\n' "$3" "$*" >> "$HOME/.config/opencode/opencode.json"
EOF
chmod +x "$ROOT/tools/"*
PATH="$ROOT/tools:$PATH"

claude_has()   { cat "$ROOT/$1/claude/$2" 2>/dev/null || echo missing; }
codex_has()    { grep -cF "[mcp_servers.$2]" "$ROOT/$1/.codex/config.toml" 2>/dev/null; }
opencode_has() { grep -F "\"$2\"" "$ROOT/$1/.config/opencode/opencode.json" 2>/dev/null | tail -1; }
in_file()      { grep -qF -- "$2" "$1" 2>/dev/null && echo yes || echo no; }

printf '\n  Agent Rules · fleet MCP tests\n\n'
git init -q --bare "$REMOTE"
new_device mac
new_device server

# --- adding a server reaches every tool here
agent mac fleet mcp add docs --url https://docs.example.com/mcp
t "a url server reaches Claude Code" \
  '{"type": "http", "url": "https://docs.example.com/mcp", "headers": {}}' "$(claude_has mac docs)"
t "a url server reaches Codex" yes "$(in_file "$ROOT/mac/.codex/config.toml" 'url = "https://docs.example.com/mcp"')"
t "a url server reaches opencode" '"docs" mcp add docs --global --url https://docs.example.com/mcp' "$(opencode_has mac docs)"

agent mac fleet mcp add files --env LEVEL=info -- npx -y 'a "quoted" \ arg' '${HOME}/notes'
t "arguments survive quoting, and HOME fills itself in" \
  "{\"type\": \"stdio\", \"command\": \"npx\", \"args\": [\"-y\", \"a \\\"quoted\\\" \\\\ arg\", \"$ROOT/mac/notes\"], \"env\": {\"LEVEL\": \"info\"}}" \
  "$(claude_has mac files)"

# --- secrets
agent mac fleet mcp add bad --env API_KEY=hunter2 -- npx thing
t "a secret in env is refused" "1 no" "$STATUS $([ -e "$ROOT/mac/.agents/mcp/bad" ] && echo yes || echo no)"
agent mac fleet mcp add bad --url https://x.example.com --header 'Authorization: Bearer hunter2'
t "a secret in a header is refused" 1 "$STATUS"
agent mac fleet mcp add bad -- npx thing --api-key hunter2
t "a secret in an argument is refused" 1 "$STATUS"
agent mac fleet mcp add bad --url 'https://x.example.com/mcp?a=1&token=hunter2'
t "a secret in a url is refused" 1 "$STATUS"
agent mac fleet mcp add ../../escape --url https://x.example.com
t "a name cannot leave the folder" "1 no" "$STATUS $([ -e "$ROOT/mac/escape" ] && echo yes || echo no)"

agent mac fleet mcp add secure --url https://s.example.com/mcp --header 'Authorization: Bearer ${S_TOKEN}'
t "a server waits until its value is known" "yes missing" "$(said 'needs a value for: S_TOKEN') $(claude_has mac secure)"
agent mac fleet mcp keys
t "an agent cannot fill in values" 1 "$STATUS"
person mac "mac-value
" fleet mcp keys
t "a filled-in value reaches the tools" "yes yes yes" \
  "$(in_file "$ROOT/mac/claude/secure" 'Bearer mac-value') $(in_file "$ROOT/mac/.codex/config.toml" '"Authorization" = "Bearer mac-value"') $(in_file "$ROOT/mac/.config/opencode/opencode.json" 'Authorization=Bearer mac-value')"
t "values are kept in a private file" "-rw-------" "$(ls -l "$ROOT/mac/app/state/fleet.keys" | cut -c1-10)"
t "a typed value is not shown" no "$(said mac-value)"

# --- the other device
mkdir -p "$ROOT/server/claude" "$ROOT/server/.agents/mcp"
echo "set up by hand" > "$ROOT/server/claude/docs"
agent mac fleet mcp add mac-thing --only mac-only-device -- run-me
person mac "y
" fleet init "$REMOTE"
t "servers are shared" "0 yes" "$STATUS $(remote_has mcp/secure)"
t "values are not shared" no "$(git --git-dir="$REMOTE" grep -q mac-value fleet && echo yes || echo no)"
person server "y
" fleet join "$REMOTE"
t "servers arrive on the other device" "1 1" "$(codex_has server files) $(codex_has server docs)"
t "HOME is the other device's own" yes "$(in_file "$ROOT/server/claude/files" "$ROOT/server/notes")"
t "a server the person set up by hand is left alone" "yes set up by hand" \
  "$(said 'claude: you already have your own docs') $(claude_has server docs)"
t "a missing value is asked for" "yes 0" "$(said 'needs a value for: S_TOKEN') $(codex_has server secure)"
t "a server for another device is not added" missing "$(claude_has server mac-thing)"
person server "server-value
" fleet mcp keys
t "each device has its own value" yes "$(in_file "$ROOT/server/claude/secure" 'Bearer server-value')"

# --- changes and removals
printf 'command npx\narg v2\n' > "$ROOT/mac/.agents/mcp/files"
person mac "" fleet mcp keys
t "an edited file is applied by mcp keys" yes "$(in_file "$ROOT/mac/.codex/config.toml" 'args = ["v2"]')"
agent mac fleet mcp remove secure
t "removing a server removes it here" "missing 0" "$(claude_has mac secure) $(codex_has mac secure)"
t "opencode's leftover is pointed out" yes "$(said 'opencode cannot remove')"
agent mac fleet mcp remove docs
person mac "y
" fleet push
agent server fleet pull
t "a changed server is replaced, not doubled" "1 yes" \
  "$(codex_has server files) $(in_file "$ROOT/server/.codex/config.toml" 'args = ["v2"]')"
t "a removed server is removed on the other device" "missing 0" "$(claude_has server secure) $(codex_has server secure)"
t "a hand-made server outlives the shared one" "set up by hand" "$(claude_has server docs)"
agent server fleet pull
t "pulling again changes nothing" "no 1" "$(said 'added') $(codex_has server files)"

# --- things going wrong
printf 'model = "x"\n' > "$ROOT/server/.codex/config.toml"
touch "$ROOT/server/codex-is-broken"
agent server fleet mcp add another -- run-me
t "a Codex config it cannot read back is restored" 'model = "x"' "$(cat "$ROOT/server/.codex/config.toml")"
printf 'command npx\nenv API_KEY=hunter2\n' > "$ROOT/mac/.agents/mcp/files"
person mac "y
" fleet push
t "a secret typed into a file is not pushed" "1 no" \
  "$STATUS $(git --git-dir="$REMOTE" grep -q hunter2 fleet && echo yes || echo no)"
agent mac fleet pull
t "a file that cannot be read does not remove the server" 1 "$(codex_has mac files)"

finish
