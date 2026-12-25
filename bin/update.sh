# rules update: move to the newest release.
#
# Loaded by bin/rules, never run on its own.
#
# Releases are tags in the git repo this program was installed from. Work that
# is not released yet is never installed. An update replaces the code that asks
# for human approval, so it is for a person too.

rgit() { git -C "$RULES_HOME" "$@"; }

update_newest() { rgit tag -l 'v[0-9]*' --sort=-v:refname | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | head -1; }

cmd_update() {
  local newest branch
  [ "${1:-}" = "--check" ] || require_human
  banner "update"
  printf '\n'

  if ! rgit rev-parse --git-dir >/dev/null 2>&1; then
    bad "$RULES_HOME is not a git clone, so it cannot update itself"
    dim "install it again the way the README describes"
    printf '\n'; return 1
  fi
  if ! rgit fetch -q --tags origin; then
    bad "could not reach $(rgit remote get-url origin)"; printf '\n'; return 1
  fi

  newest=$(update_newest)
  if [ -z "$newest" ]; then bad "no release found"; printf '\n'; return 1; fi
  if rgit merge-base --is-ancestor "$newest" HEAD; then
    ok "you have the newest release, $newest"; printf '\n'; return 0
  fi
  printf '  You have %s. The newest release is %s.\n' "$VERSION" "${newest#v}"
  if [ "${1:-}" = "--check" ]; then
    printf '\n'; dim "to install it: rules update"; printf '\n'; return 0
  fi

  # Someone who changed the code gets to decide what happens to their changes.
  branch=$(rgit branch --show-current)
  if [ -n "$(rgit status --porcelain --untracked-files=no)" ] ||
     { [ -n "$branch" ] && [ "$branch" != "main" ]; } ||
     ! rgit merge-base --is-ancestor HEAD "$newest"; then
    printf '\n'
    bad "$RULES_HOME has changes of its own, so it was left alone"
    dim "look at them with: git -C \"$RULES_HOME\" status"
    printf '\n'; return 1
  fi

  printf '\n'
  update_notes "$newest"
  case "$(menu "Install it?" "y|yes" "n|no")" in
    y|Y) printf '\n' ;;
    *)   printf '\n'; dim "cancelled"; printf '\n'; return 1 ;;
  esac
  rgit merge -q --ff-only "$newest" || { bad "could not update, so nothing was changed"; return 1; }
  audit "updated to $newest"
  # The new installer adds anything a new version needs. It keeps what is there.
  exec "$RULES_HOME/install.sh"
}

# The changelog of every version newer than this one.
update_notes() {
  rgit show "$1:CHANGELOG.md" 2>/dev/null | awk -v mine="## $VERSION" '
    $0 == mine { exit }
    /^## /     { on = 1 }
    on         { print "  " $0 }
  '
}
