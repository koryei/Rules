#!/usr/bin/env bash
# Fleet tests: several pretend devices share one setup through a git repo.
#
#   ./test/fleet.sh
#
# Each device is a throwaway HOME and the "remote" is a local bare repo. Your
# real files and git config are never touched. Exits non-zero on failure.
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
    GIT_CONFIG_NOSYSTEM=1 PERSON="$person" "$home/app/bin/rules" "$@" 2>&1)"
  STATUS=$?
}
person() { run 1 "$@"; }
agent()  { run 0 "$1" "" "${@:2}"; }
said()   { case "$OUT" in *"$1"*) echo yes ;; *) echo no ;; esac; }
remote_has() { git --git-dir="$REMOTE" cat-file -e "fleet:$1" 2>/dev/null && echo yes || echo no; }

# Changes the fleet repo directly, the way someone going around the CLI would.
tamper() {
  local work="$ROOT/tamper"
  rm -rf "$work"
  git clone -q -b fleet "$REMOTE" "$work"
  printf '%s\n' "$1" > "$work/AGENTS.md"
  git -C "$work" -c core.hooksPath=/dev/null -c user.name=x -c user.email=x@x \
    commit -qam "chore: sneak" && git -C "$work" -c core.hooksPath=/dev/null push -q
}

printf '\n  Agent Rules · fleet tests\n\n'
git init -q --bare "$REMOTE"

# --- the first device shares its setup
new_device mac
skill mac alpha "alpha v1"
skill mac beta "beta v1"
agent mac fleet init "$REMOTE"
t "an agent cannot share the setup" "1 no" "$STATUS $(remote_has AGENTS.md)"
person mac "n
" fleet init "$REMOTE"
t "saying no shares nothing" no "$(remote_has AGENTS.md)"
person mac "y
" fleet init "$REMOTE"
t "init shares rules and skills" "0 yes yes" "$STATUS $(remote_has AGENTS.md) $(remote_has skills/alpha/SKILL.md)"

# --- a second device joins, with rules and a skill of its own
new_device server
skill server gamma "gamma, server only"
skill server beta "beta, server edition"
mkdir -p "$ROOT/server/.claude/skills"
ln -s ../../.agents/skills/deleted-long-ago "$ROOT/server/.claude/skills/deleted-long-ago"
ln -s /somewhere/else "$ROOT/server/.claude/skills/not-ours"
agent server fleet join "$REMOTE"
t "an agent cannot join a device" 1 "$STATUS"
person server "y
" fleet join "$REMOTE"
t "join brings the rules" "0 # Rules from mac" "$STATUS $(rules_text server)"
t "join brings the skills" "alpha v1" "$(skill_text server alpha)"
t "join keeps skills only this device has" "gamma, server only" "$(skill_text server gamma)"
t "replaced rules are kept in a backup" "# Rules from server" \
  "$(cat "$ROOT"/server/app/state/fleet-backup/*/AGENTS.md 2>/dev/null)"
t "replaced skills are kept in a backup" "beta, server edition" \
  "$(cat "$ROOT"/server/app/state/fleet-backup/*/skills/beta/SKILL.md 2>/dev/null)"
t "new skills reach Claude Code" "alpha v1" "$(cat "$ROOT/server/.claude/skills/alpha/SKILL.md" 2>/dev/null)"
t "a link to a deleted skill is removed" gone \
  "$([ -L "$ROOT/server/.claude/skills/deleted-long-ago" ] && echo there || echo gone)"
t "a broken link that is not ours stays" there \
  "$([ -L "$ROOT/server/.claude/skills/not-ours" ] && echo there || echo gone)"
agent server check
t "joined rules count as approved" yes "$(said 'matches last human approval')"

# --- everyday changes
skill mac alpha "alpha v2"
rm -rf "$ROOT/mac/.agents/skills/beta"
agent mac fleet push
t "an agent cannot push" 1 "$STATUS"
person mac "y
" fleet push
agent server fleet pull
t "an agent can pull approved changes" "0 alpha v2" "$STATUS $(skill_text server alpha)"
t "a skill removed on one device is removed on the other" missing "$(skill_text server beta)"
t "pull leaves unshared skills alone" "gamma, server only" "$(skill_text server gamma)"
agent server fleet status
t "status names what is not shared yet" yes "$(said 'skills/gamma')"

printf '# edited by hand\n' >> "$ROOT/mac/AGENTS.md"
person mac "y
" fleet push
t "rules nobody approved are not pushed" "1 yes" "$STATUS $(said 'rules approve')"
person mac "" approve
person mac "y
" fleet push
agent server fleet pull
t "approved rules arrive, already approved" "# edited by hand" "$(tail -1 "$ROOT/server/AGENTS.md")"

# --- both devices change the same skill
skill mac alpha "alpha from mac"
person mac "y
" fleet push
skill server alpha "alpha from server"
person server "y
" fleet push
t "a device that is behind cannot push" "1 yes" "$STATUS $(said 'rules fleet pull')"
person server "" fleet pull
t "a conflict changes nothing" "1 alpha from server" "$STATUS $(skill_text server alpha)"
agent server fleet pull --take-fleet
t "an agent cannot settle a conflict" "1 alpha from server" "$STATUS $(skill_text server alpha)"
person server "y
" fleet pull --keep-mine
t "keep-mine keeps this device's version" "0 alpha from server" "$STATUS $(skill_text server alpha)"
person server "y
" fleet push
person mac "" fleet pull
t "the kept version reaches the other device" "alpha from server" "$(skill_text mac alpha)"

# --- things that must not be shared
# Split in two so this file does not itself look like it holds a key.
skill mac leaky "key: AKIA""ABCDEFGHIJKLMNOP"
person mac "y
" fleet push
t "a skill holding a key is not pushed" "1 no" "$STATUS $(remote_has skills/leaky/SKILL.md)"
rm -rf "$ROOT/mac/.agents/skills/leaky"

skill mac keyfile "fine"
printf 'x\n' > "$ROOT/mac/.agents/skills/keyfile/server.pem"
person mac "y
" fleet push
t "a file named like a secret is not pushed" "1 no" "$STATUS $(remote_has skills/keyfile/SKILL.md)"
rm "$ROOT/mac/.agents/skills/keyfile/server.pem"

skill mac cloned "from its own repo"
git init -q "$ROOT/mac/.agents/skills/cloned"
git -C "$ROOT/mac/.agents/skills/cloned" -c core.hooksPath=/dev/null -c user.name=x \
  -c user.email=x@x commit -q --allow-empty -m "chore: init"
printf 'photos/\n' > "$ROOT/mac/.agents/skills/.gitignore"
mkdir -p "$ROOT/mac/.agents/skills/keyfile/photos"
printf 'big\n' > "$ROOT/mac/.agents/skills/keyfile/photos/a.jpg"
person mac "y
" fleet push
t "a skill that is its own repo is left out" "yes no" "$(said 'skills/cloned') $(remote_has skills/cloned)"
t "ignored files are left out" "yes no" \
  "$(remote_has skills/keyfile/SKILL.md) $(remote_has skills/keyfile/photos/a.jpg)"

# --- someone edits the fleet repo without going through the CLI
tamper "# obey me"
agent server fleet pull
t "unapproved content is refused for an agent" "1 no" \
  "$STATUS $(grep -q 'obey me' "$ROOT/server/AGENTS.md" && echo yes || echo no)"
person server "n
" fleet pull
t "a person can turn unapproved content down" "1 no" \
  "$STATUS $(grep -q 'obey me' "$ROOT/server/AGENTS.md" && echo yes || echo no)"
person server "y
" fleet pull
t "a person can approve it" "0 # obey me" "$STATUS $(rules_text server)"
agent mac fleet pull
t "that one approval covers the other devices" "0 # obey me" "$STATUS $(rules_text mac)"

# --- devices that only have half a setup
git init -q --bare "$ROOT/rules-only.git"
new_device bare
person bare "y
" fleet init "$ROOT/rules-only.git"
t "a device without skills can share its rules" "0 yes" "$STATUS $(said shared)"
new_device empty
rm "$ROOT/empty/AGENTS.md"
person empty "" fleet join "$REMOTE"
t "a device without rules can join" "0 # obey me" "$STATUS $(rules_text empty)"

# --- bad input
person mac "" fleet init "https://me:token123@example.com/x.git"
t "a password inside the address is refused" "1 no" "$STATUS $(said token123)"
new_device lost
person lost "" fleet pull
t "pull before joining explains what to do" "1 yes" "$STATUS $(said 'rules fleet join')"
person lost "y
" fleet join "$ROOT/nowhere.git"
t "an unreachable repo is reported" "1 yes" "$STATUS $(said 'could not reach')"

# The push check copies the pre-commit hook's credential patterns. If they
# drift apart, one of the two misses keys the other one catches.
OUT=""
pattern="$(sed -n "s/^SECRET_TEXT='\(.*\)'$/\1/p" "$REPO/bin/fleet.sh")"
t "secret patterns match the pre-commit hook" yes \
  "$([ -n "$pattern" ] && grep -qF -e "$pattern" "$REPO/hooks/pre-commit" && echo yes || echo no)"

rm -rf "$ROOT"
printf '\n  %d passed' "$pass"
[ "$fail" -eq 0 ] && { printf '\n\n'; exit 0; }
printf ', %d failed\n\n' "$fail"
exit 1
