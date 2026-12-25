# rules history and rules undo: every approved version, and a way back.
#
# Loaded by bin/rules, never run on its own.
#
# A copy is saved each time the rules are approved, however that happened: an
# edit, an accepted proposal, an import or a fleet pull. Going back is a change
# like any other, so it is saved too and can itself be undone.

HISTORY="$STATE/history"          # 00001.md, 00002.md, ...
HISTORY_LIST="$HISTORY/list"      # number<TAB>time<TAB>what happened
HISTORY_KEEP=50

history_newest() { tail -1 "$HISTORY_LIST" 2>/dev/null | cut -f1; }

# Marks the rules as approved by a person. Every approval goes through here.
mark_approved() { # what happened
  ensure_dirs
  hash_of "$CANON" > "$APPROVED"
  history_save "$1"
}

history_save() { # what happened
  local newest number
  mkdir -p "$HISTORY"
  newest=$(history_newest)
  if [ -n "$newest" ] && cmp -s "$HISTORY/$newest.md" "$CANON"; then return 0; fi
  # 10# stops bash from reading 00008 as an octal number.
  number=$(printf '%05d' $((10#${newest:-0} + 1)))
  cp "$CANON" "$HISTORY/$number.md" || return 1
  printf '%s\t%s\t%s\n' "$number" "$(date +%s)" "$1" >> "$HISTORY_LIST"
  history_trim
}

history_trim() {
  local number
  while [ "$(grep -c . "$HISTORY_LIST")" -gt "$HISTORY_KEEP" ]; do
    number=$(head -1 "$HISTORY_LIST" | cut -f1)
    rm -f "${HISTORY:?}/${number:?}.md"
    sed 1d "$HISTORY_LIST" > "$HISTORY_LIST.new" && mv "$HISTORY_LIST.new" "$HISTORY_LIST"
  done
}

# Called before a change. Rules approved by a version of this program that kept
# no history would otherwise have no copy to go back to.
history_before_change() {
  [ -f "$CANON" ] && [ "$(hash_of "$CANON")" = "$(cat "$APPROVED" 2>/dev/null)" ] || return 0
  history_save "before the first saved change"
}

cmd_history() {
  local number time what mark
  banner "history"
  printf '\n'
  if [ ! -s "$HISTORY_LIST" ]; then dim "nothing saved yet"; printf '\n'; return 0; fi
  while IFS=$'\t' read -r number time what; do
    mark=" "
    cmp -s "$HISTORY/$number.md" "$CANON" && mark="${C_G}•${C_RST}"
    printf '  %s %-4s %-10s %s\n' "$mark" "$((10#$number))" "$(ago "$time")" "$what"
  done <<EOF
$(tail -20 "$HISTORY_LIST")
EOF
  printf '\n'
  dim "• is what you have now. to go back to one: rules undo <number>"
  printf '\n'
}

cmd_undo() {
  local number what
  require_human
  banner "undo"
  printf '\n'
  number=$(history_pick "${1:-}")
  if [ -z "$number" ]; then
    if [ -n "${1:-}" ]; then bad "there is no saved version '$1'. see: rules history"
    else bad "there is no earlier version to go back to"; fi
    printf '\n'; return 1
  fi

  what=$(awk -F'\t' -v n="$number" '$1 == n { print $3 }' "$HISTORY_LIST")
  printf '  Going back to version %s (%s) changes this:\n\n' "$((10#$number))" "$what"
  diff -u "$CANON" "$HISTORY/$number.md" | tail -n +3 | colorize_diff
  case "$(menu "Go back?" "y|yes" "n|no")" in
    y|Y) printf '\n' ;;
    *)   printf '\n'; dim "cancelled"; printf '\n'; return 1 ;;
  esac
  history_before_change
  cp "$HISTORY/$number.md" "$CANON" || { bad "could not write $CANON"; return 1; }
  mark_approved "went back to version $((10#$number))"
  audit "undo: went back to version $((10#$number))"
  ok "your rules are back to version $((10#$number))"
  fleet_joined && dim "to share this with your other devices: rules fleet push"
  printf '\n'
}

# The version asked for, or the newest one that differs from the rules now.
# After an edit outside the CLI, that is the last version a person approved.
history_pick() {
  local number
  if [ -n "$1" ]; then
    case "$1" in *[!0-9]*|??????*) return ;; esac
    number=$(printf '%05d' "$((10#$1))")
    [ -f "$HISTORY/$number.md" ] && printf '%s' "$number"
    return
  fi
  cut -f1 "$HISTORY_LIST" 2>/dev/null | sort -r | while IFS= read -r number; do
    cmp -s "$HISTORY/$number.md" "$CANON" || { printf '%s' "$number"; break; }
  done
}
