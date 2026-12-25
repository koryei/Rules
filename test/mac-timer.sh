#!/usr/bin/env bash
# Mac timer test: the real launchd runs a real background pull.
#
#   CI=true ./test/mac-timer.sh
#
# Unlike the other suites, this one uses the real home folder and schedules a
# real job, because launchd offers no way around that. It is meant for a CI
# machine that is thrown away afterwards, and refuses to run anywhere else.
if [ "$(uname -s)" != "Darwin" ] || [ "${CI:-}" != "true" ]; then
  printf '\n  skipped: this only runs on a throwaway Mac in CI\n\n'
  exit 0
fi
. "$(dirname "${BASH_SOURCE[0]}")/fleet-lib.sh"

# This Mac: the CLI copy the helpers made, but with the real home folder.
this_mac() { # answers args...
  local answers=$1; shift
  OUT="$(printf '%s' "$answers" | env -i HOME="$HOME" PATH="$PATH" TERM=dumb PERSON=1 \
    "$ROOT/this-mac/app/bin/rules" "$@" 2>&1)"
  STATUS=$?
}
job_loaded() {
  launchctl print "gui/$(id -u)/agent-rules.fleet" >/dev/null 2>&1 ||
    launchctl print "user/$(id -u)/agent-rules.fleet" >/dev/null 2>&1
}
arrived() { cat "$HOME/.agents/skills/timer-test/SKILL.md" 2>/dev/null || echo missing; }

printf '\n  Agent Rules · Mac timer test\n\n'
git init -q --bare "$REMOTE"
new_device other
new_device this-mac
person other "y
" fleet init "$REMOTE"
this_mac "y
" fleet join "$REMOTE"
t "this Mac joins" 0 "$STATUS"

skill other timer-test "sent by the other device"
person other "y
" fleet push
this_mac "" fleet auto on 5
t "launchd accepts the timer" "0 yes" "$STATUS $(job_loaded && echo yes || echo no)"

# launchd starts the first pull by itself. Give a busy CI machine some time.
tries=0
while [ "$(arrived)" = "missing" ] && [ "$tries" -lt 45 ]; do sleep 1; tries=$((tries+1)); done
OUT="$(cat "$ROOT/this-mac/app/state/fleet-auto.log" 2>&1)"
t "launchd pulls without anyone asking" "sent by the other device" "$(arrived)"

this_mac "" fleet auto off
t "turning it off unloads the job" "0 no" "$STATUS $(job_loaded && echo yes || echo no)"

finish
