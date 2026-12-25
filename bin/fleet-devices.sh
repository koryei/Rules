# rules fleet devices: which devices are current, behind, or need a person.
#
# Loaded by bin/fleet.sh, never run on its own.
#
# Each device leaves a one-line note in the fleet repo saying which version it
# has, whether it is stuck, and the key it signs with. Each device writes only its own note, so two
# devices can never get in each other's way. Notes sit beside the shared setup,
# not in it, so they never count as a change.

DEVICE_NOTES="refs/fleet-devices"
FLEET_LAST="$STATE/fleet.last"      # state<TAB>time of the last successful pull
FLEET_NOTED="$STATE/fleet.noted"    # the note this device last left
NOTE_EVERY=21600                    # refresh "last seen" every 6 hours at most

# Two Macs can both be called "MacBook-Pro", so the name gets a random ending
# the first time it is needed. The ending is only used to tell notes apart.
fleet_device_id() {
  local file="$STATE/fleet.device"
  if [ ! -s "$file" ]; then
    printf '%s-%s\n' "$(hostname | tr -cd 'A-Za-z0-9_-' | cut -c1-40)" \
      "$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')" > "$file"
  fi
  cat "$file"
}

# States: ok, keys (a server needs a value), choice (a conflict), approval,
# outdated, offline, problem.
fleet_state_text() {
  case "$1" in
    ok)       echo "up to date" ;;
    keys)     echo "an MCP server needs a value" ;;
    choice)   echo "a conflict needs a choice" ;;
    approval) echo "changes need approval" ;;
    outdated) echo "Agent Rules needs an update" ;;
    offline)  echo "could not reach the repo" ;;
    *)        echo "the last pull did not work" ;;
  esac
}

# Remembers how a pull or push went, here and in the fleet repo.
fleet_note() {
  local state=$1 last
  [ "$state" = "ok" ] && [ -n "$(mcp_all_missing)" ] && state=keys
  last=$(cut -f2 "$FLEET_LAST" 2>/dev/null)
  case "$state" in ok|keys) last=$(date +%s) ;; esac
  printf '%s\t%s\n' "$state" "${last:-0}" > "$FLEET_LAST"
  [ "$state" = "offline" ] || fleet_leave_note "$state"
}

fleet_leave_note() {
  local text key commit
  fleet_make_key
  key=$(fleet_public_key)
  text="$(fgit rev-parse -q --verify "$FLEET_BASE" || echo none) $1 $(hostname)"
  # Nothing new to say, and said recently.
  if [ "$text $key" = "$(cat "$FLEET_NOTED" 2>/dev/null)" ] &&
     [ $(( $(date +%s) - $(mtime "$FLEET_NOTED") )) -lt "$NOTE_EVERY" ]; then
    return 0
  fi
  commit=$(fgit -c user.name="$(hostname)" -c user.email="rules@localhost" \
    commit-tree -m "$text" -m "$key" "$(fgit mktree </dev/null)") || return 0
  # The "+" replaces this device's previous note. A device that may read the
  # repo but not write to it still works; it just does not show up in the list.
  if fgit push -q origin "+$commit:$DEVICE_NOTES/$(fleet_device_id)" 2>/dev/null; then
    printf '%s\n' "$text $key" > "$FLEET_NOTED"
  else
    dim "could not tell the other devices about this one. can it write to the repo?"
  fi
}

fleet_get_notes() { fgit fetch -q --prune origin "+$DEVICE_NOTES/*:$DEVICE_NOTES/*" 2>/dev/null; }

# Prints "id<TAB>time<TAB>version<TAB>state<TAB>name" for each device. Anything
# unprintable is dropped, because this text comes from other machines.
fleet_notes() {
  fgit for-each-ref --format='%(refname:lstrip=2)%09%(committerdate:unix)%09%(contents:subject)' "$DEVICE_NOTES" \
    | LC_ALL=C tr -cd '\11\12\40-\176' \
    | awk -F'\t' '{ split($3, w, " "); print $1 "\t" $2 "\t" w[1] "\t" w[2] "\t" substr($3, length(w[1]) + length(w[2]) + 3) }'
}

fleet_list_devices() {
  local id seen version state name behind text mine readers=0
  mine=$(fleet_device_id)
  [ -n "$(fleet_notes)" ] || return 0
  printf '  Devices:\n\n'
  while IFS=$'\t' read -r id seen version state name; do
    [ "$id" = "$mine" ] && name="$name (this one)"
    behind=$(fgit rev-list --count "$version..$FLEET_REMOTE" 2>/dev/null || echo '?')
    text=$(fleet_state_text "$state")
    if [ "$behind" = "?" ]; then text="unknown version"
    elif [ "$behind" -gt 0 ] && [ "$state" = "ok" ]; then text="$behind behind"
    elif [ "$behind" -gt 0 ]; then text="$behind behind, $text"; fi
    text=$(printf '%-24s %-36s seen %s' "$name" "$text" "$(ago "$seen")")
    if [ -s "$FLEET_SIGNERS" ] && ! grep -q "^$id " "$FLEET_SIGNERS"; then
      text="$text, cannot share"; readers=1
    fi
    if [ "$behind" = "0" ] && [ "$state" = "ok" ]; then ok "$text"; else warn "$text"; fi
  done <<EOF
$(fleet_notes)
EOF
  if [ "$readers" -eq 1 ]; then printf '\n'; dim "to let a device share changes: rules fleet trust <device>"; fi
  printf '\n'
}

# Removes a retired, lost or stolen device: off the list, and no longer able to
# approve changes. If it checks in again it returns to the list, without trust.
fleet_forget() {
  local id
  require_fleet_human "forget <device>"
  require_joined
  fleet_fetch || return 1
  fleet_get_notes
  id=$(fleet_find_device "${1:-}") || return 1
  if [ "$id" = "$(fleet_device_id)" ]; then
    bad "that is this device. to disconnect it, run: rules fleet leave"; return 1
  fi
  fleet_distrust "$id" || return 1
  fgit push -q origin ":$DEVICE_NOTES/$id" 2>/dev/null
  fgit update-ref -d "$DEVICE_NOTES/$id"
  audit "fleet: removed $id"
  ok "removed $id. its files are untouched"
  dim "if it was lost or stolen, also take away its access to the repo"
}

# Disconnects this device. What it already has stays.
fleet_leave() {
  require_fleet_human leave
  require_joined
  printf '  This device stops sharing with the fleet, in both directions.\n'
  printf '  Its rules, skills and MCP servers stay as they are now.\n'
  case "$(menu "Leave the fleet?" "y|yes" "n|no")" in
    y|Y) printf '\n' ;;
    *)   printf '\n'; dim "cancelled"; return 1 ;;
  esac
  fleet_disconnect
  audit "fleet: left"
  ok "this device left the fleet"
  dim "to join again: rules fleet join <private-repo>"
}

fleet_disconnect() {
  local scheduler
  if [ -f "$AUTO_EVERY" ]; then
    scheduler=$(auto_scheduler)
    [ "$scheduler" = "none" ] || "auto_remove_$scheduler"
  fi
  if fleet_fetch >/dev/null 2>&1; then fleet_distrust "$(fleet_device_id)"; fi
  # Offline, this fails. Then the device stays on the list until someone runs
  # "rules fleet forget" on another one.
  fgit push -q origin ":$DEVICE_NOTES/$(fleet_device_id)" 2>/dev/null ||
    dim "could not reach the repo, so other devices still list this one"
  rm -rf "${FLEET_GIT:?}"
  fleet_forget_trust
  rm -f "${FLEET_INDEX:?}" "${FLEET_PLAN:?}" "${FLEET_PLAN:?}.own" "${FLEET_LAST:?}" \
    "${FLEET_NOTED:?}" "${AUTO_EVERY:?}" "${AUTO_LOG:?}" "${STATE:?}/fleet.device"
}

# One line for the dashboard, from what is known without going online.
fleet_summary() {
  local state last
  IFS=$'\t' read -r state last 2>/dev/null < "$FLEET_LAST" || { echo "joined"; return; }
  if [ "$state" = "ok" ]; then
    printf '%sup to date%s · checked %s\n' "$C_G" "$C_RST" "$(ago "$last")"
  else
    printf '%s%s%s · run: rules fleet status\n' "$C_Y" "$(fleet_state_text "$state")" "$C_RST"
  fi
}
