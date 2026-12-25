#!/usr/bin/env bash
# Update tests: only releases are installed, and only when a person agrees.
#
#   ./test/update.sh
#
# The "origin" is a throwaway git repo with made-up releases.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PATH="/usr/bin:/bin:/usr/sbin:/sbin"
ORIGIN="$ROOT/origin"
APP="$ROOT/user/.config/git-policy"
ogit() { git -C "$ORIGIN" -c core.hooksPath=/dev/null -c user.name=x -c user.email=x@x "$@"; }

# Makes a version in the origin. A second argument also releases it.
version() {
  sed "s/^VERSION=.*/VERSION=\"$1\"/" "$ORIGIN/bin/rules" > "$ORIGIN/new"
  cat "$ORIGIN/new" > "$ORIGIN/bin/rules"; rm "$ORIGIN/new"
  { printf '## %s\n\nnotes for %s\n\n' "$1" "$1"; cat "$ORIGIN/CHANGELOG.md" 2>/dev/null; } > "$ORIGIN/log"
  mv "$ORIGIN/log" "$ORIGIN/CHANGELOG.md"
  ogit add -A; ogit commit -qm "chore: $1"
  [ -z "${2:-}" ] || ogit tag "v$1"
}
rules() { # person? answers args...
  local person=$1 answers=$2; shift 2
  OUT="$(printf '%s' "$answers" | env -i HOME="$ROOT/user" PATH="$PATH" TERM=dumb \
    GIT_CONFIG_NOSYSTEM=1 PERSON="$person" "$APP/bin/rules" "$@" 2>&1)"
  STATUS=$?
}
has() { env -i HOME="$ROOT/user" PATH="$PATH" TERM=dumb "$APP/bin/rules" version </dev/null; }

printf '\n  Agent Rules · update tests\n\n'

mkdir -p "$ORIGIN" "$ROOT/user"
cp -R "$REPO/bin" "$REPO/hooks" "$REPO/install.sh" "$ORIGIN/"
sed 's/^agent_detected() {$/&  [ "${PERSON:-0}" = 1 ] \&\& return 1/' "$REPO/bin/rules" > "$ORIGIN/bin/rules"
printf 'state/\nproposals/\n' > "$ORIGIN/.gitignore"
git init -q "$ORIGIN"; ogit checkout -q -b main
version 1.9.0 release
git clone -q "$ORIGIN" "$APP"

rules 1 "" update
t "the newest release has nothing to update" "0 yes" "$STATUS $(said 'you have the newest release')"

version 1.10.0 release
version 2.0.0
rules 0 "" update --check
t "an agent can check" "0 yes" "$STATUS $(said 'The newest release is 1.10.0')"
rules 0 "" update
t "an agent cannot update" "1 rules 1.9.0" "$STATUS $(has)"
rules 1 "n
" update
t "saying no changes nothing" "1 rules 1.9.0" "$STATUS $(has)"
t "it shows what changed" "yes no" "$(said 'notes for 1.10.0') $(said 'notes for 1.9.0')"

echo "# mine" >> "$APP/bin/rules"
rules 1 "y
" update
t "changed code is left alone" "1 rules 1.9.0 # mine" "$STATUS $(has) $(tail -1 "$APP/bin/rules")"
git -C "$APP" checkout -q -- bin/rules

rules 1 "y
" update
t "it installs the release, not unfinished work" "0 rules 1.10.0" "$STATUS $(has)"
t "it runs the installer" yes "$([ -L "$ROOT/user/.local/bin/rules" ] && echo yes || echo no)"

mv "$ORIGIN" "$ORIGIN.away"
rules 1 "" update
t "an unreachable origin is reported" "1 yes" "$STATUS $(said 'could not reach')"

finish
