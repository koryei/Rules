# Shared by the test suites: pretend devices, and a pretend remote.
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d)"
REMOTE="$ROOT/remote.git"
pass=0
fail=0

t() { # name expected actual
  if [ "$2" = "$3" ]; then
    printf '  ✓ %s\n' "$1"; pass=$((pass+1))
  else
    printf '  ✗ %s (want %s, got %s)\n' "$1" "$2" "$3"; fail=$((fail+1))
    printf '%s\n' "$OUT" | sed 's/^/      | /'
  fi
}

# A device with the CLI, some rules and nothing else. The copy of the CLI gets
# one change: PERSON=1 stands in for a human at a real terminal, which a test
# cannot provide.
new_device() {
  local home="$ROOT/$1"
  mkdir -p "$home/app" "$home/.agents/skills"
  cp -R "$REPO/bin" "$REPO/hooks" "$home/app/"
  sed 's/^agent_detected() {$/&  [ "${PERSON:-0}" = 1 ] \&\& return 1/' \
    "$REPO/bin/rules" > "$home/app/bin/rules"
  printf '# Rules from %s\n' "$1" > "$home/AGENTS.md"
  person "$1" "" approve
}

skill() { # device name content
  mkdir -p "$ROOT/$1/.agents/skills/$2"
  printf '%s\n' "$3" > "$ROOT/$1/.agents/skills/$2/SKILL.md"
}
skill_text() { cat "$ROOT/$1/.agents/skills/$2/SKILL.md" 2>/dev/null || echo missing; }
rules_text() { cat "$ROOT/$1/AGENTS.md"; }

run() { # person? device answers args...
  local person=$1 home="$ROOT/$2" answers=$3; shift 3
  OUT="$(printf '%s' "$answers" | env -i HOME="$home" PATH="$PATH" TERM=dumb \
    GIT_CONFIG_NOSYSTEM=1 FLEET_LOCK_WAIT=1 PERSON="$person" "$home/app/bin/rules" "$@" 2>&1)"
  STATUS=$?
}
person() { run 1 "$@"; }
agent()  { run 0 "$1" "" "${@:2}"; }
said()   { case "$OUT" in *"$1"*) echo yes ;; *) echo no ;; esac; }
# Joining asks two things: is this your fleet, and may it replace your files.
join_fleet() { person "$1" "y
y
" fleet join "$REMOTE"; }
device_id() { cat "$ROOT/$1/app/state/fleet.device"; }
let_share() { person "$1" "y
" fleet trust "$(device_id "$2")"; } # device that is trusted, device that asks
remote_has() { git --git-dir="$REMOTE" cat-file -e "fleet:$1" 2>/dev/null && echo yes || echo no; }

finish() {
  rm -rf "$ROOT"
  printf '\n  %d passed' "$pass"
  [ "$fail" -eq 0 ] && { printf '\n\n'; exit 0; }
  printf ', %d failed\n\n' "$fail"
  exit 1
}
