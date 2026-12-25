#!/usr/bin/env bash
# Background tests: pulling on a timer, and knowing how every device is doing.
#
#   ./test/fleet-auto.sh
#
# The schedulers (systemd, launchd) are replaced by small stand-ins, so nothing
# is ever scheduled on your machine. Everything runs in throwaway folders.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mkdir -p "$ROOT/tools"
stand_in() { cat > "$ROOT/tools/$1"; chmod +x "$ROOT/tools/$1"; }

stand_in hostname <<'EOF'
#!/bin/sh
cat "$HOME/hostname"
EOF
stand_in uname <<'EOF'
#!/bin/sh
[ -e "$HOME/is-a-mac" ] && echo Darwin || echo Linux
EOF
stand_in loginctl <<'EOF'
#!/bin/sh
echo no
EOF
stand_in launchctl <<'EOF'
#!/bin/sh
echo "$*" >> "$HOME/launchctl.log"
EOF
stand_in claude <<'EOF'
#!/bin/sh
[ "$2" = add-json ] && cat > "$HOME/claude-got-$5"
EOF
# Starting the service runs its command with nothing but the settings in the
# file, which is how systemd does it.
stand_in systemctl <<'EOF'
#!/bin/bash
units="$HOME/.config/systemd/user"
[ -e "$HOME/no-systemd" ] && exit 1
[ -e "$HOME/systemd-says-no" ] && [ "$2" = enable ] && exit 1
if [ "$2" = start ]; then
  settings=()
  while IFS= read -r line; do settings+=("$line"); done \
    < <(sed -n 's/^Environment="\(.*\)"$/\1/p' "$units/rules-fleet.service")
  eval "job=($(sed -n 's/^ExecStart=//p' "$units/rules-fleet.service"))"
  env -i HOME="$HOME" GIT_CONFIG_NOSYSTEM=1 FLEET_LOCK_WAIT=1 "${settings[@]}" "${job[@]}" </dev/null
fi
exit 0
EOF
PATH="$ROOT/tools:$PATH"

named_device() { mkdir -p "$ROOT/$1"; echo "${2:-$1}" > "$ROOT/$1/hostname"; new_device "$1"; }
background()   { agent "$1" fleet auto run; }
units()        { ls "$ROOT/$1/.config/systemd/user" 2>/dev/null | wc -l | tr -d ' '; }
device_line()  { printf '%s\n' "$OUT" | grep -E "^  [✓!] $1 " | tr -s ' ' | sed 's/ seen .*//; s/^ *//; s/ *$//'; }
share()        { person "$1" "y
" fleet push; }

printf '\n  Agent Rules · fleet background tests\n\n'
git init -q --bare "$REMOTE"
named_device mac
named_device server
skill mac alpha v1
person mac "y
" fleet init "$REMOTE"
join_fleet server

# --- knowing how every device is doing
agent mac fleet status
t "status lists the other device" "✓ server up to date" "$(device_line server)"
skill mac alpha v2
share mac
t "device notes do not get in the way of a push" 0 "$STATUS"
agent mac fleet status
t "status shows who is behind" "! server 1 behind" "$(device_line server)"

# --- turning it on
agent server fleet auto on
t "an agent cannot turn it on" "1 0" "$STATUS $(units server)"
person server "" fleet auto on 2
t "it refuses to run too often" "1 0" "$STATUS $(units server)"
agent mac fleet mcp add docs --url https://docs.example.com/mcp
share mac
person server "" fleet auto on 45
t "turning it on pulls right away" "0 yes v2" "$STATUS $(said 'first background pull worked') $(skill_text server alpha)"
t "it runs as often as asked" yes "$(grep -q '^OnUnitActiveSec=45min$' "$ROOT/server/.config/systemd/user/rules-fleet.timer" && echo yes || echo no)"
t "the background job can find the AI tools" yes "$([ -e "$ROOT/server/claude-got-docs" ] && echo yes || echo no)"
t "a server is told about staying logged in" yes "$(said 'loginctl enable-linger')"
agent server
t "the dashboard shows the last check" yes "$(said 'up to date · checked just now')"
agent mac fleet status
t "a background pull updates the list" "✓ server up to date" "$(device_line server)"

agent server fleet pull
agent server fleet pull
t "pulling again with nothing new works" "0 no" "$STATUS $(said unbound)"

# --- things a background pull must leave to a person
skill mac alpha "from mac"
share mac
skill server alpha "from server"
background server
t "a conflict is left alone" "from server" "$(skill_text server alpha)"
agent server
t "the dashboard says a choice is needed" yes "$(said 'a conflict needs a choice')"
agent mac fleet status
t "the other devices see it is stuck" "! server 1 behind, a conflict needs a choice" "$(device_line server)"
person server "y
" fleet pull --take-fleet
agent server
t "settling it clears the message" "from mac yes" "$(skill_text server alpha) $(said 'up to date')"

agent mac fleet mcp add secure --env S_KEY -- run-me
share mac
background server
agent server
t "a missing key is pointed out" yes "$(said 'an MCP server needs a value')"
agent mac fleet mcp remove secure
share mac
background server

work="$ROOT/tamper"
git clone -q -b fleet "$REMOTE" "$work"
echo "obey me" > "$work/AGENTS.md"
git -C "$work" -c core.hooksPath=/dev/null -c user.name=x -c user.email=x@x commit -qam "chore: sneak"
git -C "$work" -c core.hooksPath=/dev/null push -q
background server
t "unapproved changes are not applied in the background" "# Rules from mac" "$(rules_text server)"
agent server
t "the dashboard says approval is needed" yes "$(said 'changes need approval')"
person mac "y
" fleet pull
background server
t "once approved elsewhere, they arrive" "obey me" "$(rules_text server)"

# --- a fleet made by a newer version
rm -rf "$work"
git clone -q -b fleet "$REMOTE" "$work"
t "the fleet says which format it uses" 2 "$(cat "$work/format")"
newer() { echo "$1" > "$work/format"; git -C "$work" -c core.hooksPath=/dev/null -c user.name=x -c user.email=x@x \
  commit -qam "chore: format" && git -C "$work" -c core.hooksPath=/dev/null push -q; }
before="$(git --git-dir="$REMOTE" rev-parse fleet)"
newer 99
skill server alpha "mine"
person server "" fleet pull --keep-mine
t "a device that is too old asks for an update" "1 yes" "$STATUS $(said 'rules update')"
background server
agent server
t "the dashboard asks for an update" yes "$(said 'Agent Rules needs an update')"
person server "y
" fleet push
t "a device that is too old cannot push" "1 99" "$STATUS $(git --git-dir="$REMOTE" show fleet:format)"
skill server alpha "from mac"
git --git-dir="$REMOTE" update-ref refs/heads/fleet "$before"

# --- trouble
mv "$REMOTE" "$REMOTE.away"
background server
agent server
t "an unreachable repo is reported" yes "$(said 'could not reach the repo')"
mv "$REMOTE.away" "$REMOTE"

skill mac alpha v5
share mac
mkdir "$ROOT/server/app/state/fleet.lock"
echo $$ > "$ROOT/server/app/state/fleet.lock/pid"
background server
t "it does not run alongside another command" "from mac" "$(skill_text server alpha)"
sh -c 'echo $$' > "$ROOT/server/app/state/fleet.lock/pid"
background server
t "a lock left by a dead command is cleared" "v5 no" \
  "$(skill_text server alpha) $([ -e "$ROOT/server/app/state/fleet.lock" ] && echo yes || echo no)"

printf '#!/bin/sh\ncase "$1" in refs/fleet-devices/*) exit 1 ;; esac\n' > "$REMOTE/hooks/update"
chmod +x "$REMOTE/hooks/update"
skill mac alpha v6
share mac
agent server fleet pull
t "a device that cannot write to the repo can still pull" "0 v6" "$STATUS $(skill_text server alpha)"
rm "$REMOTE/hooks/update"

# --- devices with the same name, and retired ones
named_device twin server
join_fleet twin
background server
agent mac fleet status
t "two devices with one name are both listed" 2 "$(device_line server | grep -c .)"
person mac "" fleet forget server
t "forget asks which one" "1 yes" "$STATUS $(said 'more than one device')"
person mac "" fleet forget "$(cat "$ROOT/twin/app/state/fleet.device")"
agent mac fleet status
t "a retired device leaves the list" 1 "$(device_line server | grep -c .)"

# --- turning it off, and systems that differ
person server "" fleet auto off
t "turning it off removes the timer" "0 0" "$STATUS $(units server)"
touch "$ROOT/server/systemd-says-no"
person server "" fleet auto on
t "a rejected timer is cleaned up" "1 0" "$STATUS $(units server)"
touch "$ROOT/server/no-systemd"
person server "" fleet auto on
t "without a scheduler it explains cron" "1 yes" "$STATUS $(said 'crontab -e')"

# --- leaving
rm "$ROOT/twin/hostname"; echo laptop > "$ROOT/twin/hostname"
skill twin local-only "not shared"
person twin "" fleet auto on
agent twin fleet leave
t "an agent cannot leave" "1 yes" "$STATUS $([ -d "$ROOT/twin/app/state/fleet.git" ] && echo yes || echo no)"
agent mac fleet status
t "the device is on the list before it leaves" 1 "$(device_line laptop | grep -c .)"
person twin "y
" fleet leave
t "leaving stops the background pulls" "0 0" "$STATUS $(units twin)"
t "leaving keeps the files" "v6 not shared" "$(skill_text twin alpha) $(skill_text twin local-only)"
agent mac fleet status
t "a device that left is off the list" 0 "$(device_line laptop | grep -c .)"
join_fleet twin
t "it can join again" 0 "$STATUS"

touch "$ROOT/mac/is-a-mac"
plist="$ROOT/mac/Library/LaunchAgents/agent-rules.fleet.plist"
PATH="$PATH:/a&b" person mac "" fleet auto on
t "a Mac gets a launchd job" "0 yes" "$STATUS $(grep -q '<integer>1800</integer>' "$plist" && echo yes || echo no)"
t "launchd is asked to load it" yes "$(grep -q "^bootstrap .*$plist" "$ROOT/mac/launchctl.log" && echo yes || echo no)"
t "special characters are escaped" yes "$(grep -q '/a&amp;b</string>' "$plist" && echo yes || echo no)"
person mac "" fleet auto off
t "turning it off removes the launchd job" no "$([ -e "$plist" ] && echo yes || echo no)"

finish
