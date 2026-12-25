#!/usr/bin/env bash
# History tests: every approved version is kept, and a person can go back.
#
#   ./test/history.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PATH="/usr/bin:/bin:/usr/sbin:/sbin"
last() { tail -1 "$ROOT/$1/AGENTS.md"; }
line() { printf '%s\n' "$2" >> "$ROOT/$1/AGENTS.md"; }

printf '\n  Agent Rules · history tests\n\n'
new_device mac
# As if this device was set up before history existed.
rm -rf "$ROOT/mac/app/state/history"
person mac "" undo
t "without history there is nothing to undo" "1 yes" "$STATUS $(said 'no earlier version')"

echo "Use tabs." > "$ROOT/body"
agent_propose() { env -i HOME="$ROOT/$1" PATH="$PATH" TERM=dumb "$ROOT/$1/app/bin/rules" propose --section Tabs < "$ROOT/body" >/dev/null 2>&1; }
agent_propose mac
person mac "a
y
" review
t "a proposal can be accepted" "0 Use tabs." "$STATUS $(last mac)"
agent mac undo
t "an agent cannot undo" "1 Use tabs." "$STATUS $(last mac)"
person mac "n
" undo
t "saying no keeps the rules" "1 Use tabs." "$STATUS $(last mac)"
person mac "y
" undo
t "undo brings back the version before" "0 # Rules from mac" "$STATUS $(last mac)"
agent mac check
t "the older version counts as approved" yes "$(said 'matches last human approval')"
person mac "y
" undo
t "an undo can be undone" "Use tabs." "$(last mac)"

line mac "sneaked in"
person mac "y
" undo
t "undo drops a change nobody approved" "Use tabs." "$(last mac)"

person mac "y
" undo 1
t "it can go back to any version" "# Rules from mac" "$(last mac)"
person mac "y
" undo 99
t "a version that is not there is refused" "1 # Rules from mac" "$STATUS $(last mac)"
person mac "y
" undo ../../x
t "only numbers are accepted" 1 "$STATUS"
agent mac history
t "the history says what happened" yes "$(said 'accepted proposal')"

for i in 1 2 3 4 5 6 7 8 9 10 11 12; do line mac "rule $i"; person mac "" approve; done
person mac "y
" undo
t "it keeps counting past version 8" "rule 11" "$(last mac)"
sed 's/^HISTORY_KEEP=.*/HISTORY_KEEP=5/' "$REPO/bin/history.sh" > "$ROOT/mac/app/bin/history.sh"
line mac "one more"; person mac "" approve
t "only the newest versions are kept" "5 5" \
  "$(ls "$ROOT"/mac/app/state/history/*.md | grep -c .) $(grep -c . "$ROOT/mac/app/state/history/list")"

# Rules that arrive from the fleet can be undone too.
git init -q --bare "$REMOTE"
new_device server
person mac "y
" fleet init "$REMOTE"
person server "y
" fleet join "$REMOTE"
t "the fleet brings new rules" "one more" "$(last server)"
person server "y
" undo
t "they can be undone here" "# Rules from server" "$(last server)"
t "it says how to share that" yes "$(said 'rules fleet push')"

finish
