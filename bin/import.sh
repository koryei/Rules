# rules import: bring rules a tool already has into the shared file.
#
# Loaded by bin/rules, never run on its own.
#
# Someone who already wrote rules for one tool should not have to copy them by
# hand. Each tool's own text is shown, and the person decides. The original is
# always kept as a copy first.

cmd_import() {
  local id name file found=0 copies
  require_human
  ensure_dirs
  [ -f "$CANON" ] || { bad "no rules file yet. run: rules init"; exit 1; }
  # Importing approves the shared file, so it must not carry in changes that
  # nobody has looked at.
  if [ "$(hash_of "$CANON")" != "$(cat "$APPROVED" 2>/dev/null)" ]; then
    bad "your rules have changes nobody approved. read them, then run: rules approve"
    exit 1
  fi
  banner "import"
  copies="$STATE/imported/$(date +%Y%m%d-%H%M%S)"

  # Read on 3, so the answers can still come from the keyboard.
  while IFS='|' read -r id name file _ <&3; do
    [ -n "$(tool_own_rules "$file")" ] || continue
    found=$((found+1))
    import_one "$id" "$name" "$file" "$copies" || break
  done 3<<EOF
$(tools_used)
EOF

  if [ "$found" -eq 0 ]; then
    printf '\n'; ok "no tool has rules of its own"; printf '\n'
    return 0
  fi
  [ -d "$copies" ] && dim "the originals are in $copies"
  printf '\n'
}

import_one() { # id name file copies
  local text="$STATE/import.$$" lines answer
  tool_own_rules "$3" > "$text"
  lines=$(wc -l < "$text" | tr -d ' ')
  printf '\n  %s%s%s has rules of its own, in %s\n\n' "$C_B" "$2" "$C_RST" "$3"
  sed -n '1,20p' "$text" | sed 's/^/    /'
  [ "$lines" -gt 20 ] && dim "  and $((lines-20)) more lines"

  answer=$(menu "What do you want to do?" "a|add them to the shared rules, for every tool" \
    "r|drop them and use only the shared rules" "s|skip, leave this file alone" "q|quit")
  printf '\n'
  case "$answer" in
    a|A|r|R)
      mkdir -p "$4" && cp "$3" "$4/$1.md" || { bad "could not keep a copy, so nothing was changed"; rm -f "$text"; return 1; } ;;
    q|Q|'') rm -f "$text"; return 1 ;;
    *) dim "skipped"; rm -f "$text"; return 0 ;;
  esac
  case "$answer" in
    a|A)
      history_before_change
      append_section "From $2" "$text"
      mark_approved "imported rules from $2"
      audit "imported rules from $2" ;;
  esac
  # The text is copied, so the file can become a plain link or import now.
  if [ "$1" = "claude" ]; then printf '# Shared rules\n\n@%s\n' "$CANON" > "$3"
  else rm -f "${3:?}" && ln -s "$CANON" "$3"; fi
  rm -f "$text"
  ok "$2 now uses the shared rules"
}
