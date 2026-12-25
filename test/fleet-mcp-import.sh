#!/usr/bin/env bash
# Import tests: servers a tool already has can be shared, and their keys cannot.
#
#   ./test/fleet-mcp-import.sh
#
# The AI tools are small stand-ins. Everything runs in throwaway folders.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mkdir -p "$ROOT/tools"
cat > "$ROOT/tools/claude" <<'EOF'
#!/bin/sh
mkdir -p "$HOME/claude"; echo "$2 $5" >> "$HOME/claude/log"
[ "$2" = add-json ] && cat > "$HOME/claude/$5"
exit 0
EOF
cat > "$ROOT/tools/codex" <<'EOF'
#!/bin/sh
case "$2" in
  list) cat "$HOME/codex.json" ;;
  get)  grep -qsF "[mcp_servers.$3]" "$HOME/.codex/config.toml" ;;
esac
EOF
cat > "$ROOT/tools/opencode" <<'EOF'
#!/bin/sh
echo "$*" >> "$HOME/opencode.log"
EOF
chmod +x "$ROOT/tools/"*
PATH="$ROOT/tools:/usr/bin:/bin:/usr/sbin:/sbin"

new_device mac
H="$ROOT/mac"
mkdir -p "$H/.config/opencode"
mkdir -p "$H/claude"; : > "$H/claude/log"
server() { cat "$H/.agents/mcp/$1" 2>/dev/null || echo missing; }
key()    { sed -n "s/^$1=//p" "$H/app/state/fleet.keys"; }

cat > "$H/.claude.json" <<EOF
{ "numStartups": 3,
  "projects": { "/some/where": { "mcpServers": { "project-only": { "command": "x" } } } },
  "mcpServers": {
    "search": { "type": "stdio", "command": "npx", "args": ["-y", "a \"b\" {c}, d", "$H/notes"],
      "env": { "API_KEY": "abc+/=xyz==", "NODE_ENV": "production", "PASSPHRASE": "open sesame" } },
    "docs": { "type": "http", "url": "https://docs.example.com/mcp",
      "headers": { "Authorization": "Bearer docs-secret" } },
    "in-args": { "command": "npx", "args": ["thing", "--api-key", "hunter2"] },
    "old": { "type": "sse", "url": "https://old.example.com" },
    "lines": { "command": "x", "env": { "CERT": "one\ntwo" } },
    "no-thanks": { "command": "private-thing" }
  } }
EOF
cat > "$H/codex.json" <<'EOF'
[ { "name": "tracker", "enabled": true, "transport": { "type": "streamable_http",
    "url": "https://t.example.com/mcp", "bearer_token_env_var": "TRACKER_TOKEN", "http_headers": null } },
  { "name": "local", "transport": { "type": "stdio", "command": "run-me", "args": [], "env": null,
    "env_vars": ["LOCAL_KEY"], "cwd": null } } ]
EOF
cat > "$H/.config/opencode/opencode.json" <<'EOF'
{ "mcp": { "servers": { "open": { "type": "local", "command": ["bunx", "tool"],
  "environment": { "OPEN_KEY": "{env:OPEN_KEY}" } } } } }
EOF

printf '\n  Agent Rules · MCP import tests\n\n'

agent mac fleet mcp import
t "an agent cannot import" "1 missing" "$STATUS $(server search)"

# Asked in order: docs, in-args, no-thanks, search. "lines" and "old" are not
# asked about, because they cannot be shared. Then local, tracker and open.
person mac "y
y
n
y
y
y
y
" fleet mcp import
t "a server is imported with its arguments" "command npx|arg -y|arg a \"b\" {c}, d|arg \${HOME}/notes" \
  "$(server search | grep -E '^(command|arg)' | paste -sd '|' -)"
t "a key is replaced by a name" "env API_KEY=\${SEARCH_API_KEY}" "$(server search | grep API_KEY)"
t "the key itself is kept exactly" "abc+/=xyz==" "$(key SEARCH_API_KEY)"
t "a secret with an unusual name is kept private too" "env PASSPHRASE=\${SEARCH_PASSPHRASE}" "$(server search | grep PASSPHRASE)"
t "a harmless value is shared as it is" "env NODE_ENV=production" "$(server search | grep NODE_ENV)"
t "a header is handled like a key" "header Authorization: \${DOCS_AUTHORIZATION}|Bearer docs-secret" \
  "$(server docs | grep header)|$(key DOCS_AUTHORIZATION)"
t "no secret is in the shared files" no \
  "$(grep -rqE 'abc\+|sesame|docs-secret|hunter2' "$H/.agents/mcp" && echo yes || echo no)"
t "a key among the arguments stops the import" "missing yes" "$(server in-args) $(said 'looks like a secret')"
t "a connection type that is not supported is skipped" "missing yes" "$(server old) $(said 'connects over sse')"
t "a value with a line break is skipped" missing "$(server lines)"
t "saying no skips a server" missing "$(server no-thanks)"
t "servers of a single project are not read" missing "$(server project-only)"
t "Codex servers are read" "header Authorization: Bearer \${TRACKER_TOKEN}|env LOCAL_KEY=\${LOCAL_KEY}" \
  "$(server tracker | grep header)|$(server local | grep env)"
t "opencode servers are read" "command bunx|arg tool|env OPEN_KEY=\${OPEN_KEY}" "$(server open | paste -sd '|' -)"

t "the server is added to the other tools" "yes 1" \
  "$(grep -qF '[mcp_servers.search]' "$H/.codex/config.toml" && echo yes || echo no) $(grep -c 'mcp add search' "$H/opencode.log")"
t "the tool it came from is not touched" 0 "$(grep -c 'search' "$H/claude/log")"
printf 'command npx\narg v2\n' > "$H/.agents/mcp/search"
person mac "" fleet mcp keys TRACKER_TOKEN
person mac "" fleet pull
agent mac fleet mcp add trigger -- x
t "later changes reach it too" "remove search|add-json search" "$(grep search "$H/claude/log" | paste -sd '|' -)"
person mac "n
n
" fleet mcp import
t "importing again only asks about the rest" "no yes" "$(said 'docs, in') $(said 'no-thanks')"

finish
