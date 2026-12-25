# rules fleet mcp: the same MCP servers in every tool, on every device.
#
# Loaded by bin/fleet.sh, never run on its own.
#
# Each server is one small text file in ~/.agents/mcp, named after the server:
#
#   url https://example.com/mcp              command npx
#   header Authorization: Bearer ${MY_KEY}   arg -y
#   only mac                                 arg some-server
#                                            env API_KEY=${API_KEY}
#
# Those files are shared like skills are. ${NAME} stands for a value that is
# different on each device, or secret. Values are typed in once per device, kept
# in a private file there, and never shared. ${HOME} fills itself in.
#
# Every tool stores servers its own way, so each has an "add" and a "remove"
# function below. They only touch servers this command added itself.

MCP_DIR="$SKILLS_PARENT/mcp"
MCP_KEYS="$STATE/fleet.keys"   # NAME=value, one per line
MCP_ADDED="$STATE/fleet.mcp"   # tool<TAB>server<TAB>id of what was added
MCP_TOOLS="claude codex opencode"
SECRET_WORDS='(key|token|secret|password|passwd|authorization|credential|cookie)$'
OPENCODE_CONFIG_FILE="$HOME/.config/opencode/opencode.json"
# shellcheck source=bin/fleet-mcp-import.sh
. "$SELF_DIR/fleet-mcp-import.sh"

# --------------------------------------------------------- reading files ----
# Reads one server file into the M_ variables. Prints why if it cannot be used.
mcp_load() {
  local line field value
  M_NAME=$1; M_URL=""; M_COMMAND=""
  M_ARGS=(); M_ENV=(); M_HEADERS=(); M_ONLY=()

  case "$1" in
    ''|-*|*[!A-Za-z0-9_-]*) echo "a name can only have letters, numbers, - and _"; return 1 ;;
  esac
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    field=${line%% *}; value=${line#* }
    case "$field" in
      url)     M_URL=$value ;;
      command) M_COMMAND=$value ;;
      arg)     M_ARGS+=("$value") ;;
      env)     M_ENV+=("$value") ;;
      header)  M_HEADERS+=("$value") ;;
      only)    M_ONLY+=("$value") ;;
      *)       echo "it has a line that starts with '$field', which means nothing here"; return 1 ;;
    esac
  done < "$MCP_DIR/$1"

  if [ -n "$M_URL" ] && [ -n "$M_COMMAND" ]; then echo "it has both a url and a command"; return 1; fi
  if [ -z "$M_URL$M_COMMAND" ]; then echo "it needs a url or a command"; return 1; fi
  mcp_check_values
}

# Refuses values that look like a secret written out in full, because these
# files are shared. This goes by name: "API_KEY=abc" is refused, and
# "API_KEY=${API_KEY}" is fine. Prints the reason.
mcp_check_values() {
  local item name previous="" rest

  for item in ${M_ENV[@]+"${M_ENV[@]}"}; do
    case "$item" in *=*) ;; *) echo "'env $item' needs a value: NAME=value"; return 1 ;; esac
    mcp_secret_written_out "${item%%=*}" "${item#*=}" && return 1
  done
  for item in ${M_HEADERS[@]+"${M_HEADERS[@]}"}; do
    case "$item" in *': '*) ;; *) echo "a header is written like 'Name: value'"; return 1 ;; esac
    mcp_secret_written_out "${item%%: *}" "${item#*: }" && return 1
  done
  for item in ${M_ARGS[@]+"${M_ARGS[@]}"}; do
    # Both "--api-key=abc" and "--api-key abc", which is two args.
    case "$item" in *=*) mcp_secret_written_out "${item%%=*}" "${item#*=}" && return 1 ;; esac
    case "$item" in -*) ;; *) mcp_secret_written_out "$previous" "$item" && return 1 ;; esac
    case "$item" in -*) previous=$item ;; *) previous="" ;; esac
  done
  case "$M_URL" in *://*:*@*) echo "the url has a password in it"; return 1 ;; esac
  rest=${M_URL#*\?}
  while [ "$rest" != "$M_URL" ] && [ -n "$rest" ]; do
    item=${rest%%&*}
    mcp_secret_written_out "${item%%=*}" "${item#*=}" && return 1
    case "$rest" in *'&'*) rest=${rest#*&} ;; *) rest="" ;; esac
  done

  # Whatever is left after removing every ${NAME} should hold no "${".
  if sed 's/\${[A-Za-z_][A-Za-z0-9_]*}//g' "$MCP_DIR/$M_NAME" | grep -qF '${'; then
    echo 'it has a ${...} that is not a plain name like ${API_KEY}'; return 1
  fi
  return 0
}

mcp_secret_written_out() { # name value
  case "$2" in ''|*'${'*) return 1 ;; esac
  name=$(printf '%s' "$1" | grep -iE "$SECRET_WORDS") || return 1
  echo "'$name' looks like a secret. write it as \${A_NAME}, so its value stays on each device"
}

# "only" lines name a device, or "mac" or "linux". No lines means every device.
mcp_is_for_this_device() {
  local want host system
  [ "${#M_ONLY[@]}" -eq 0 ] && return 0
  host=$(hostname)
  case "$(uname -s)" in Darwin) system=mac ;; *) system=linux ;; esac
  for want in "${M_ONLY[@]}"; do
    case "$want" in "$host"|"${host%%.*}"|"$system") return 0 ;; esac
  done
  return 1
}

# One name per line. A space becomes "+", which mcp_load then refuses by name.
mcp_names() { [ -d "$MCP_DIR" ] && ls "$MCP_DIR" | tr ' ' '+'; return 0; }

# ---------------------------------------------------------------- values ----
mcp_value() {
  if [ "$1" = "HOME" ]; then printf '%s' "$HOME"; return; fi
  sed -n "s/^$1=//p" "$MCP_KEYS" 2>/dev/null
}

# Keeps a value on this device, in a file only this user can read.
mcp_store_value() { # name value
  ( umask 077
    { grep -v "^$1=" "$MCP_KEYS" 2>/dev/null; printf '%s=%s\n' "$1" "$2"; } > "$MCP_KEYS.new"
    mv "$MCP_KEYS.new" "$MCP_KEYS" )
}

# The ${NAME}s a server uses.
mcp_wants() {
  grep -v '^#' "$MCP_DIR/$1" | grep -oE '\$\{[A-Za-z_][A-Za-z0-9_]*\}' | tr -d '${}' | sort -u
}

mcp_missing() {
  local name
  for name in $(mcp_wants "$1"); do
    [ -n "$(mcp_value "$name")" ] || printf '%s\n' "$name"
  done
}

# Every value this device still needs, on one line.
mcp_all_missing() {
  local name
  for name in $(mcp_names); do
    mcp_load "$name" >/dev/null && mcp_is_for_this_device && mcp_missing "$name"
  done | sort -u | paste -sd ' ' -
}

# Swaps every ${NAME} for its value on this device.
mcp_fill() {
  local rest=$1 out="" mark
  while [[ "$rest" =~ \$\{([A-Za-z_][A-Za-z0-9_]*)\} ]]; do
    mark=${BASH_REMATCH[0]}
    out="$out${rest%%"$mark"*}$(mcp_value "${BASH_REMATCH[1]}")"
    rest=${rest#*"$mark"}
  done
  printf '%s' "$out$rest"
}

# A filled-in value as a quoted string. JSON and TOML quote these the same way.
mcp_quote() { printf '"%s"' "$(mcp_fill "$1" | sed "s/\\\\/\\\\\\\\/g; s/\"/\\\\\"/g; s/$TAB/\\\\t/g")"; }

mcp_quote_list() { # items...
  local item comma=""
  for item in "$@"; do printf '%s%s' "$comma" "$(mcp_quote "$item")"; comma=", "; done
}

# Pairs as: "name" <between> "value", ... Args: separator inside an item, between, items...
mcp_quote_pairs() {
  local split=$1 between=$2 item comma=""; shift 2
  for item in "$@"; do
    printf '%s%s%s%s' "$comma" "$(mcp_quote "${item%%"$split"*}")" "$between" "$(mcp_quote "${item#*"$split"}")"
    comma=", "
  done
}

# ----------------------------------------------------------------- tools ----
# <tool>_add adds the loaded server. It returns 2 if the person already has a
# server of that name, which is left alone. $1 is "ours" when the server there
# was added by this command.
# <tool>_remove removes a server by name.

claude_add() {
  local entry said rc
  if [ -n "$M_URL" ]; then
    entry="{\"type\": \"http\", \"url\": $(mcp_quote "$M_URL")"
    entry="$entry, \"headers\": {$(mcp_quote_pairs ': ' ': ' ${M_HEADERS[@]+"${M_HEADERS[@]}"})}}"
  else
    entry="{\"type\": \"stdio\", \"command\": $(mcp_quote "$M_COMMAND")"
    entry="$entry, \"args\": [$(mcp_quote_list ${M_ARGS[@]+"${M_ARGS[@]}"})]"
    entry="$entry, \"env\": {$(mcp_quote_pairs '=' ': ' ${M_ENV[@]+"${M_ENV[@]}"})}}"
  fi
  [ "$1" = "ours" ] && claude_remove "$M_NAME"
  # Sent as input, not as an argument, so other programs cannot see the keys.
  said=$(printf '%s' "$entry" | claude mcp add-json -s user "$M_NAME" - 2>&1)
  rc=$?
  case "$said" in *"already exists"*) return 2 ;; esac
  return "$rc"
}
claude_remove() { claude mcp remove -s user "$1" </dev/null >/dev/null 2>&1; }

# Codex has an add command, but for a url it starts a browser sign-in and waits
# for it. The entry is written to its config file instead, and Codex is asked to
# read it back. If it cannot, the file is put back the way it was.
codex_add() {
  local config="${CODEX_HOME:-$HOME/.codex}/config.toml" before="$STATE/codex-before.$$" rc=0
  if codex mcp get "$M_NAME" </dev/null >/dev/null 2>&1; then
    [ "$1" = "ours" ] || return 2
    codex_remove "$M_NAME" || return 1
  fi
  mkdir -p "$(dirname "$config")"
  ( umask 077; touch "$config"; cat "$config" > "$before" )
  {
    printf '\n[mcp_servers.%s]\n' "$M_NAME"
    if [ -n "$M_URL" ]; then
      printf 'url = %s\n' "$(mcp_quote "$M_URL")"
      printf 'http_headers = { %s }\n' "$(mcp_quote_pairs ': ' ' = ' ${M_HEADERS[@]+"${M_HEADERS[@]}"})"
    else
      printf 'command = %s\n' "$(mcp_quote "$M_COMMAND")"
      printf 'args = [%s]\n' "$(mcp_quote_list ${M_ARGS[@]+"${M_ARGS[@]}"})"
      printf 'env = { %s }\n' "$(mcp_quote_pairs '=' ' = ' ${M_ENV[@]+"${M_ENV[@]}"})"
    fi
  } >> "$config"
  codex mcp get "$M_NAME" </dev/null >/dev/null 2>&1 || { cat "$before" > "$config"; rc=1; }
  rm -f "$before"
  return "$rc"
}
codex_remove() { codex mcp remove "$1" </dev/null >/dev/null 2>&1; }

opencode_add() {
  local item options=()
  if [ "$1" != "ours" ] && grep -qsF "\"$M_NAME\"" "$OPENCODE_CONFIG_FILE" "${OPENCODE_CONFIG_FILE}c"; then
    return 2
  fi
  if [ -n "$M_URL" ]; then
    options=(--url "$(mcp_fill "$M_URL")")
    for item in ${M_HEADERS[@]+"${M_HEADERS[@]}"}; do
      options+=(--header "$(mcp_fill "${item%%: *}=${item#*: }")")
    done
  else
    for item in ${M_ENV[@]+"${M_ENV[@]}"}; do options+=(--env "$(mcp_fill "$item")"); done
    options+=(-- "$(mcp_fill "$M_COMMAND")")
    for item in ${M_ARGS[@]+"${M_ARGS[@]}"}; do options+=("$(mcp_fill "$item")"); done
  fi
  opencode mcp add "$M_NAME" --global "${options[@]}" </dev/null >/dev/null 2>&1 || return 1
  # The file may hold keys now, and opencode lets everyone on the machine read it.
  chmod 600 "$OPENCODE_CONFIG_FILE" "${OPENCODE_CONFIG_FILE}c" 2>/dev/null
  return 0
}
# opencode has no remove command.
opencode_remove() {
  warn "opencode cannot remove servers by command. delete \"$1\" from $OPENCODE_CONFIG_FILE"
}

# -------------------------------------------------------------- applying ----
mcp_added_id() { awk -F'\t' -v t="$1" -v n="$2" '$1 == t && $2 == n { print $3 }' "$MCP_ADDED"; }

mcp_remember() { # tool server id, where an empty id forgets it
  awk -F'\t' -v t="$1" -v n="$2" '!($1 == t && $2 == n)' "$MCP_ADDED" > "$MCP_ADDED.new"
  [ -n "$3" ] && printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$MCP_ADDED.new"
  mv "$MCP_ADDED.new" "$MCP_ADDED"
}

# Changes whenever the server file or one of its values does.
mcp_id() {
  { cat "$MCP_DIR/$1"; for name in $(mcp_wants "$1"); do mcp_value "$name"; echo; done; } \
    | git hash-object --stdin
}

# Makes every tool on this device match the server files.
mcp_apply() {
  local name why tool id wanted=" " missing problems=0
  ensure_dirs
  touch "$MCP_ADDED"

  for name in $(mcp_names); do
    # A file that cannot be read is not a request to remove the server.
    if ! why=$(mcp_load "$name"); then
      bad "$name was skipped: $why"; wanted="$wanted$name "; problems=1; continue
    fi
    mcp_load "$name"
    mcp_is_for_this_device || continue
    wanted="$wanted$name "
    missing=$(mcp_missing "$name" | paste -sd ' ' -)
    if [ -n "$missing" ]; then
      warn "$name needs a value for: $missing. run: rules fleet mcp keys"; continue
    fi
    id=$(mcp_id "$name")
    for tool in $MCP_TOOLS; do
      command -v "$tool" >/dev/null 2>&1 || continue
      mcp_apply_one "$tool" "$id" || problems=1
    done
  done

  # Servers added earlier that this device should no longer have.
  while IFS=$'\t' read -r tool name id; do
    [ -n "$tool" ] && [ "$id" != "left" ] || continue
    case "$wanted" in *" $name "*) continue ;; esac
    command -v "$tool" >/dev/null 2>&1 || continue
    if "${tool}_remove" "$name"; then
      # "left" means opencode still lists it, but it is ours to replace later.
      if [ "$tool" = "opencode" ]; then mcp_remember "$tool" "$name" left
      else mcp_remember "$tool" "$name" ""; ok "$tool: removed $name"; fi
    else
      bad "$tool: could not remove $name"; problems=1
    fi
  done <<EOF
$(cat "$MCP_ADDED")
EOF
  return "$problems"
}

mcp_apply_one() { # tool id, for the loaded server
  local before owner=""
  before=$(mcp_added_id "$1" "$M_NAME")
  [ "$before" = "$2" ] && return 0
  [ -n "$before" ] && owner="ours"
  "${1}_add" "$owner"
  case $? in
    0) mcp_remember "$1" "$M_NAME" "$2"
       if [ -n "$owner" ]; then ok "$1: updated $M_NAME"; else ok "$1: added $M_NAME"; fi
       if [ -n "$M_URL" ] && [ "${#M_HEADERS[@]}" -eq 0 ]; then mcp_sign_in_hint "$1"; fi ;;
    2) dim "$1: you already have your own $M_NAME there, so it was left alone" ;;
    *) mcp_remember "$1" "$M_NAME" ""
       bad "$1: could not add $M_NAME"; return 1 ;;
  esac
}

mcp_sign_in_hint() {
  case "$1" in
    claude)   dim "  if it asks for a sign-in: claude mcp login $M_NAME" ;;
    codex)    dim "  if it asks for a sign-in: codex mcp login $M_NAME" ;;
    opencode) dim "  if it asks for a sign-in: opencode mcp auth $M_NAME" ;;
  esac
}

# Stops a push that would share a broken server, or a secret.
mcp_all_ok() {
  local name why problems=0
  for name in $(mcp_names); do
    why=$(mcp_load "$name") && continue
    bad "$MCP_DIR/$name cannot be shared: $why"
    problems=1
  done
  return "$problems"
}

# -------------------------------------------------------------- commands ----
mcp_list() {
  local name why what state
  if [ -z "$(mcp_names)" ]; then dim "no MCP servers yet"; printf '\n'; mcp_help; return 0; fi
  for name in $(mcp_names); do
    if ! why=$(mcp_load "$name"); then bad "$name: $why"; continue; fi
    mcp_load "$name"
    what="$M_URL"; [ -n "$what" ] || what="$M_COMMAND ${M_ARGS[*]+"${M_ARGS[*]}"}"
    state=$(mcp_missing "$name" | paste -sd ' ' -)
    if ! mcp_is_for_this_device; then dim "- $name  $what  (only on: ${M_ONLY[*]})"
    elif [ -n "$state" ]; then warn "$name  $what  (needs a value for: $state)"
    else ok "$name  $what"; fi
  done
}

mcp_add() {
  local name="${1:-}" file why draft=""
  [ $# -gt 0 ] && shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --url|--header|--env|--only)
        [ $# -ge 2 ] || { bad "$1 needs a value"; return 1; } ;;
    esac
    case "$1" in
      --url)    draft="${draft}url $2"$'\n'; shift 2 ;;
      --header) draft="${draft}header $2"$'\n'; shift 2 ;;
      --only)   draft="${draft}only $2"$'\n'; shift 2 ;;
      # A name on its own means "ask for the value on each device".
      --env)    case "$2" in *=*) draft="${draft}env $2"$'\n' ;;
                             *)   draft="${draft}env $2=\${$2}"$'\n' ;; esac; shift 2 ;;
      --)       shift
                [ $# -gt 0 ] && { draft="${draft}command $1"$'\n'; shift; }
                while [ $# -gt 0 ]; do draft="${draft}arg $1"$'\n'; shift; done ;;
      *) bad "unknown option: $1"; dim "a command goes after --"; return 1 ;;
    esac
  done

  file="$MCP_DIR/$name"
  if [ -n "$name" ] && [ -e "$file" ]; then
    bad "$name already exists. edit $file, or run: rules fleet mcp remove $name"; return 1
  fi
  mkdir -p "$MCP_DIR"
  case "$name" in ''|-*|*[!A-Za-z0-9_-]*) ;; *) printf '%s' "$draft" > "$file" ;; esac
  if ! why=$(mcp_load "$name"); then
    [ -f "$file" ] && rm -f "$file"
    bad "not added: $why"; return 1
  fi
  ok "saved $file"
  mcp_apply
  dim "to share it with your other devices: rules fleet push"
}

mcp_remove() {
  local name="${1:-}"
  case "$name" in ''|-*|*[!A-Za-z0-9_-]*) bad "which server? see: rules fleet mcp"; return 1 ;; esac
  [ -f "$MCP_DIR/$name" ] || { bad "there is no server called $name. see: rules fleet mcp"; return 1; }
  rm -f "$MCP_DIR/$name"
  mcp_apply
  dim "to remove it from your other devices: rules fleet push"
}

# Asks for the values this device is missing, or for one by name to change it.
mcp_keys() {
  local names name value
  require_fleet_human "mcp keys"
  names=${1:-$(mcp_all_missing)}
  if [ -z "$names" ]; then
    ok "every value is filled in"
    mcp_apply   # picks up files that were edited by hand
    return
  fi

  ensure_dirs
  dim "stored only on this device, in $MCP_KEYS"
  for name in $names; do
    case "$name" in *[!A-Za-z0-9_]*|[0-9]*) bad "$name is not a valid name"; return 1 ;; esac
    printf '\n  %s (typing is hidden, empty to skip): ' "$name"
    IFS= read -rs value
    printf '\n'
    [ -n "$value" ] || continue
    mcp_store_value "$name" "$value"
  done
  printf '\n'
  mcp_apply
}

mcp_help() {
  printf '  The same MCP servers in Claude Code, Codex and opencode, on every device.\n\n'
  printf '    mcp                       list the servers\n'
  printf '    mcp add <name> --url <url> [--header "Name: value"]\n'
  printf '    mcp add <name> [--env NAME] -- <command> [args]\n'
  printf '    mcp remove <name>\n'
  printf '    mcp import                share servers a tool already has (human only)\n'
  printf '    mcp keys [NAME]           type in secret values      (human only)\n\n'
  printf '  Write a secret as ${NAME}: its value is asked for on each device and\n'
  printf '  never shared. Add --only mac, linux or a device name to limit a server.\n'
}

fleet_mcp() {
  local sub="${1:-list}"
  [ $# -gt 0 ] && shift
  case "$sub" in
    list)   mcp_list ;;
    add)    mcp_add "$@" ;;
    remove) mcp_remove "$@" ;;
    keys)   mcp_keys "$@" ;;
    import) mcp_import ;;
    help|-h|--help) mcp_help ;;
    *) bad "unknown mcp command: $sub"; printf '\n'; mcp_help; return 1 ;;
  esac
}
