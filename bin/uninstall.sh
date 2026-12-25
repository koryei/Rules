# rules uninstall: take Agent Rules off this machine.
#
# Loaded by bin/rules, never run on its own.
#
# It undoes what the installer did and nothing more. The person's rules, skills
# and MCP servers are theirs, so they stay. ~/AGENTS.md keeps working without
# this program, because the tools read it directly.

GIT_HOOKS_DIR="$HOME/.git-hooks"

cmd_uninstall() {
  local answer
  require_human
  banner "uninstall"
  printf '\n  This removes:\n\n'
  printf '    the rules command\n'
  printf '    the git hooks that Agent Rules installed\n'
  if fleet_joined; then printf '    this device from the fleet, and its background pulls\n'; fi
  printf '\n  This stays:\n\n'
  printf '    %s\n' "$CANON"
  printf '    your skills and MCP servers\n'
  printf '    your fleet repo and every other device\n'

  answer=$(menu "Your AI tools read the rules through links. What about those?" \
    "k|uninstall, but keep the links, so the tools still follow your rules" \
    "r|uninstall, and remove the links too" \
    "n|do not uninstall")
  printf '\n'
  case "$answer" in
    k|K) ;;
    r|R) uninstall_links ;;
    *) dim "nothing was changed"; printf '\n'; return 1 ;;
  esac

  if fleet_joined; then fleet_lock; fleet_disconnect; ok "left the fleet"; fi
  uninstall_hooks
  uninstall_command
  uninstall_goodbye
}

uninstall_links() {
  local id name file rest
  tools_used | while IFS='|' read -r id name file _; do
    tool_is_linked "$id" "$file" || continue
    if [ "$id" = "claude" ]; then
      # Its file can hold the person's own text, so only our lines go.
      rest=$(tool_own_rules "$file")
      if [ -n "$rest" ]; then printf '%s\n' "$rest" > "$file"; else rm -f "${file:?}"; fi
    else
      rm -f "${file:?}"
    fi
    ok "$name no longer reads the shared rules"
  done
}

uninstall_hooks() {
  local dispatcher="$GIT_HOOKS_DIR/_dispatch" hook current
  # Without this file the installer was never here, or the hooks are not ours.
  [ -f "$GIT_HOOKS_DIR/_policy" ] || return 0
  rm -f "${GIT_HOOKS_DIR:?}/_policy"

  if ! cmp -s "$dispatcher" "$HOOKDIR/_dispatch"; then
    warn "your version of $dispatcher was left in place, with the hooks that use it"
    return 0
  fi
  for hook in "$GIT_HOOKS_DIR"/*; do
    if [ -L "$hook" ] && [ "$(readlink "$hook")" = "_dispatch" ]; then rm -f "${hook:?}"; fi
  done
  rm -f "${dispatcher:?}"

  if rmdir "$GIT_HOOKS_DIR" 2>/dev/null; then
    current=$(git config --global --path --get core.hooksPath 2>/dev/null)
    [ "$current" = "$GIT_HOOKS_DIR" ] && git config --global --unset core.hooksPath
    ok "removed the git hooks"
  else
    ok "removed the Agent Rules git hooks"
    dim "$GIT_HOOKS_DIR still has hooks of your own, so git keeps using it"
  fi
}

uninstall_command() {
  local link="${BIN_DIR:-$HOME/.local/bin}/rules"
  if [ -L "$link" ] && [ "$(readlink "$link")" = "$RULES_HOME/bin/rules" ]; then
    rm -f "${link:?}"
    ok "removed $link"
  fi
}

# The folder is not deleted here: it holds the only copies of replaced rules.
uninstall_goodbye() {
  printf '\n  Agent Rules is uninstalled. One folder is left:\n\n    %s\n\n' "$RULES_HOME"
  if [ -d "$STATE/imported" ] || [ -d "$FLEET_BACKUPS" ]; then
    warn "it holds copies of files that were replaced, in state/. save what you need"
  fi
  if [ -s "$MCP_KEYS" ]; then warn "it holds your MCP keys, in state/fleet.keys"; fi
  dim "when you no longer need it, delete that folder"
  printf '\n'
}
