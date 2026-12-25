# rules fleet mcp import: share MCP servers that a tool already has.
#
# Loaded by bin/fleet-mcp.sh, never run on its own.
#
# Each tool's own list is read, and the person picks what to share. The server
# stays as it is in the tool it came from.
#
# These settings often hold keys, and what is imported will be shared. So a value
# is only written out if it is plainly harmless, like "true" or "8080". Every
# other value is kept on this device, and the shared file gets a name for it.

MCP_FOUND="$STATE/fleet.found"      # tool<TAB>server<TAB>field<TAB>name<TAB>value
HARMLESS='^(true|false|on|off|yes|no|[0-9]{1,5}|debug|info|warn|warning|error|production|development|test)$'

# Turns JSON into one line per value: the path to it, a tab, and the value. Parts
# of a path are split by the "unit separator" character, which no name contains.
# Leaves out null. A text with a line break in it is given as a lone \001,
# because the server files cannot hold one.
json_lines() {
  LC_ALL=C awk '
    function text(s,   out, c) {   # a JSON string, without quotes and escapes
      s = substr(s, 2, length(s) - 2); out = ""
      while ((c = index(s, "\\")) > 0) {
        out = out substr(s, 1, c - 1); c = substr(s, c + 1, 1); s = substr(s, index(s, "\\") + 2)
        if (c == "n" || c == "r" || c == "u") return "\001"
        out = out (c == "t" ? " " : c)
      }
      return out s
    }
    function show(value,   i, path) {
      path = at[1]; for (i = 2; i <= depth; i++) path = path "\037" at[i]
      gsub(/\t/, " ", value); print path "\t" value
    }
    {
      line = $0
      while (match(line, /^[ \t\r]*("([^"\\]|\\.)*"|[^][{}:," \t\r]+|[][{}:,])/)) {
        token = substr(line, 1, RLENGTH); line = substr(line, RLENGTH + 1)
        sub(/^[ \t\r]+/, "", token); first = substr(token, 1, 1)
        if (first == "{" || first == "[") { depth++; kind[depth] = first; at[depth] = 0; name[depth] = (first == "{") }
        else if (first == "}" || first == "]") depth--
        else if (first == ",") { if (kind[depth] == "[") at[depth]++; else name[depth] = 1 }
        else if (first == ":") name[depth] = 0
        else if (first == "\"" && kind[depth] == "{" && name[depth]) at[depth] = text(token)
        else if (token != "null") show(first == "\"" ? text(token) : token)
      }
    }'
}

# One reader per tool. Each prints: server, field, name, value.
# Fields: url, command, arg, env, header, or "no" with the reason in the value.
claude_servers() {
  [ -f "$HOME/.claude.json" ] || return 0
  json_lines < "$HOME/.claude.json" | awk -F'\t' '{
    split($1, p, "\037"); if (p[1] != "mcpServers") next
    f = p[3]
    if (f == "type") { if ($2 != "stdio" && $2 != "http") print p[2] "\tno\t\tit connects over " $2 ", which is not supported" }
    else if (f == "url" || f == "command") print p[2] "\t" f "\t\t" $2
    else if (f == "args") print p[2] "\targ\t\t" $2
    else if (f == "env") print p[2] "\tenv\t" p[4] "\t" $2
    else if (f == "headers") print p[2] "\theader\t" p[4] "\t" $2
    else if (f == "headersHelper") print p[2] "\tno\t\tit gets its sign-in from a program"
  }'
}

codex_servers() {
  command -v codex >/dev/null 2>&1 || return 0
  codex mcp list --json </dev/null 2>/dev/null | json_lines | awk -F'\t' '{
    n = split($1, p, "\037"); f = p[3]
    if (n == 2 && p[2] == "name") { server[p[1]] = $2; next }
    if (p[2] != "transport") next
    if (f == "url" || f == "command") print server[p[1]] "\t" f "\t\t" $2
    else if (f == "args") print server[p[1]] "\targ\t\t" $2
    else if (f == "env") print server[p[1]] "\tenv\t" p[4] "\t" $2
    else if (f == "env_vars") print server[p[1]] "\tenv\t" $2 "\t${" $2 "}"
    else if (f == "http_headers") print server[p[1]] "\theader\t" p[4] "\t" $2
    else if (f == "env_http_headers") print server[p[1]] "\theader\t" p[4] "\t${" $2 "}"
    else if (f == "bearer_token_env_var") print server[p[1]] "\theader\tAuthorization\tBearer ${" $2 "}"
    else if (f == "http_headers_helper") print server[p[1]] "\tno\t\tit gets its sign-in from a program"
  }'
}

opencode_servers() {
  [ -f "$OPENCODE_CONFIG_FILE" ] || return 0
  # {env:NAME} is how opencode writes what ${NAME} means here.
  json_lines < "$OPENCODE_CONFIG_FILE" | sed 's/{env:\([A-Za-z_][A-Za-z0-9_]*\)}/${\1}/g' | awk -F'\t' '{
    split($1, p, "\037"); if (p[1] != "mcp") next
    i = (p[2] == "servers") ? 3 : 2; f = p[i + 1]
    if (f == "url") print p[i] "\turl\t\t" $2
    else if (f == "command") print p[i] "\t" (p[i + 2] == 0 ? "command" : "arg") "\t\t" $2
    else if (f == "environment") print p[i] "\tenv\t" p[i + 2] "\t" $2
    else if (f == "headers") print p[i] "\theader\t" p[i + 2] "\t" $2
  }'
}

mcp_import() {
  local tool server found=0
  require_fleet_human "mcp import"
  ensure_dirs
  touch "$MCP_ADDED"
  mkdir -p "$MCP_DIR"
  ( umask 077; : > "$MCP_FOUND"
    for tool in $MCP_TOOLS; do "${tool}_servers" | awk -v tool="$tool" '{ print tool "\t" $0 }'; done >> "$MCP_FOUND" )

  # Read on 3, so the answers can still come from the keyboard.
  while IFS=$'\t' read -r tool server <&3; do
    # Already shared, or put there by this program.
    [ -e "$MCP_DIR/$server" ] && continue
    [ -n "$(mcp_added_id "$tool" "$server")" ] && continue
    found=$((found+1))
    mcp_import_one "$tool" "$server" || break
  done 3<<EOF
$(cut -f1,2 "$MCP_FOUND" | sort -u)
EOF
  rm -f "${MCP_FOUND:?}"

  if [ "$found" -eq 0 ]; then ok "every server your tools have is already shared"; return 0; fi
  mcp_apply
  dim "to share them with your other devices: rules fleet push"
}

mcp_import_one() { # tool server
  local tool=$1 server=$2 what why line draft="$STATE/fleet.draft" keys="$STATE/fleet.draft-keys"
  what=$(mcp_found_values "$tool" "$server" url)
  [ -n "$what" ] || what=$(mcp_found_values "$tool" "$server" command)
  printf '  %s%s%s, in %s: %s\n' "$C_B" "$server" "$C_RST" "$tool" "$what"

  why=$(mcp_found_values "$tool" "$server" no | head -1)
  case "$server" in *[!A-Za-z0-9_-]*|-*) why="its name has characters that are not supported" ;; esac
  if [ -z "$why" ] && cut -f1,2,5 "$MCP_FOUND" | grep -q "^$tool$TAB$server$TAB"$'\001'; then
    why="one of its values has a line break or special characters"
  fi
  if [ -n "$why" ]; then warn "skipped: $why"; printf '\n'; return 0; fi

  case "$(menu "Use it in every tool, on every device?" "y|yes" "n|no, skip it" "q|quit")" in
    y|Y) printf '\n' ;;
    n|N) printf '\n'; dim "skipped"; printf '\n'; return 0 ;;
    *)   printf '\n'; return 1 ;;
  esac

  ( umask 077; : > "$keys"; mcp_draft "$tool" "$server" "$keys" > "$draft" )
  cp "$draft" "$MCP_DIR/$server" && chmod 644 "$MCP_DIR/$server"
  rm -f "${draft:?}"
  # The usual checks decide. They refuse secrets in arguments and addresses.
  why=$(mcp_load "$server") || true
  if [ -z "$why" ] && grep -qE -e "$SECRET_TEXT" "$MCP_DIR/$server"; then why="it holds something shaped like a key"; fi
  if [ -n "$why" ]; then
    rm -f "${MCP_DIR:?}/$server" "${keys:?}"
    warn "skipped: $why"
    dim "add it by hand instead: rules fleet mcp add $server ..."
    printf '\n'; return 0
  fi

  # Not split by "read", which would drop a "=" at the end. Many keys have one.
  while IFS= read -r line; do mcp_store_value "${line%%=*}" "${line#*=}"; done < "$keys"
  if [ -s "$keys" ]; then dim "kept on this device only: $(cut -d= -f1 "$keys" | paste -sd ' ' -)"; fi
  rm -f "${keys:?}"
  # The tool it came from has it already. Remembering that keeps it untouched
  # there now, and lets later changes to the shared file reach it.
  mcp_remember "$tool" "$server" "$(mcp_id "$server")"
  ok "saved $MCP_DIR/$server"
  printf '\n'
}

mcp_found_values() { # tool server field
  awk -F'\t' -v t="$1" -v s="$2" -v f="$3" '$1 == t && $2 == s && $3 == f { print $5 }' "$MCP_FOUND"
}

# Writes the server file, and the private values into another file.
mcp_draft() { # tool server keys-file
  local found_tool found_server field name value prefix secret
  # Named after the server, so two servers with an API_KEY do not get mixed up.
  prefix=$(printf '%s' "$2" | tr 'a-z-' 'A-Z_')
  case "$prefix" in [0-9]*) prefix="MCP_$prefix" ;; esac

  # Tabs would swallow empty fields, so they are swapped for a visible stand-in.
  tr '\t' '\037' < "$MCP_FOUND" | while IFS=$'\037' read -r found_tool found_server field name value; do
    [ "$found_tool" = "$1" ] && [ "$found_server" = "$2" ] || continue
    case "$field" in
      env|header)
        case "$value" in
          *'${'*) ;;
          *) if ! printf '%s' "$value" | grep -qiE "$HARMLESS"; then
               secret="${prefix}_$(printf '%s' "$name" | tr 'a-z-' 'A-Z_' | tr -cd 'A-Z0-9_')"
               printf '%s=%s\n' "$secret" "$value" >> "$3"
               value="\${$secret}"
             fi ;;
        esac ;;
      *) value=${value//"$HOME"/'${HOME}'} ;;
    esac
    case "$field" in
      env)    printf 'env %s=%s\n' "$name" "$value" ;;
      header) printf 'header %s: %s\n' "$name" "$value" ;;
      *)      printf '%s %s\n' "$field" "$value" ;;
    esac
  done
}
