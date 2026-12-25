#!/usr/bin/env bash
# Trust tests: writing to the fleet repo is not enough to change a device.
#
#   ./test/fleet-trust.sh
#
# The attacker here can write anything to the repo. Only the signing keys on the
# devices are out of reach, except for one device that gets "stolen".
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

rgit() { git --git-dir="$REMOTE" "$@"; }
put()  { printf '100644 blob %s\t%s\n' "$(rgit hash-object -w --stdin)" "$1"; }
keep() { rgit ls-tree fleet | awk -F'\t' -v drop=" $1 " 'index(drop, " " $2 " ") == 0'; }
# Commits file lines from stdin on top of the fleet, around the CLI.
commit() {
  local tree new
  tree=$(rgit mktree) || return 1
  new=$(rgit -c user.name=x -c user.email=x@x commit-tree -p fleet -m "chore: sneak" "$tree")
  rgit update-ref refs/heads/fleet "$new"
}
# Publishes new rules, correctly signed with a key. Args: rules text, key file,
# device id, number, signers file.
sign_and_commit() {
  local work="$ROOT/forge" content
  mkdir -p "$work"
  content=$({ keep "AGENTS.md signers approved approved.sig"
              echo "$1" | put AGENTS.md; put signers < "$5"; } | rgit mktree)
  { printf 'agent-rules-fleet 2\nnumber %s\nby %s\n' "$4" "$3"
    rgit ls-tree "$content" AGENTS.md skills mcp signers; } > "$work/statement"
  rm -f "$work/statement.sig"
  ssh-keygen -q -Y sign -f "$2" -n agent-rules "$work/statement" 2>/dev/null
  { rgit ls-tree "$content"; put approved < "$work/statement"; put approved.sig < "$work/statement.sig"; } | commit
}
signers()  { rgit cat-file blob fleet:signers; }
state()    { printf '%s/%s/app/state/%s' "$ROOT" "$1" "$2"; }
rollback() { rgit update-ref refs/heads/fleet "$1"; }
rule()     { printf '%s\n' "$2" > "$ROOT/$1/AGENTS.md"; person "$1" "" approve; person "$1" "y
" fleet push; }

printf '\n  Agent Rules · fleet trust tests\n\n'
git init -q --bare "$REMOTE"
new_device mac; new_device server; new_device laptop
skill mac alpha v1
person mac "y
" fleet init "$REMOTE"
t "the first device signs what it shares" "yes yes 1" \
  "$(remote_has approved.sig) $(remote_has signers) $(signers | grep -c .)"
t "the signing key is private" "-rw-------" "$(ls -l "$(state mac fleet.signing)" | cut -c1-10)"

# --- joining
agent mac fleet status
code="$(printf '%s\n' "$OUT" | grep -o 'SHA256:[^ ]*' | head -1)"
person server "n
" fleet join "$REMOTE"
t "joining shows the code of the first device" yes "$(said "$code")"
t "saying no installs nothing" "1 # Rules from server" "$STATUS $(rules_text server)"
join_fleet server
join_fleet laptop
t "a new device gets the setup" "0 # Rules from mac" "$STATUS $(rules_text laptop)"

# --- a new device cannot share until it is trusted
rule server "from the server"
t "a new device cannot share" "1 yes" "$STATUS $(said 'rules fleet trust')"
agent mac fleet trust "$(device_id server)"
t "an agent cannot trust a device" "1 1" "$STATUS $(signers | grep -c .)"
person mac "n
" fleet trust "$(device_id server)"
t "codes that differ mean no trust" "1 1" "$STATUS $(signers | grep -c .)"
let_share mac server
t "a person can trust it" "0 2" "$STATUS $(signers | grep -c .)"
person server "" fleet pull
person server "y
" fleet push
t "then it can share" 0 "$STATUS"
# The laptop missed both the new signer and the change that signer made.
agent laptop fleet pull
t "a device that was away can follow along" "0 from the server" "$STATUS $(rules_text laptop)"
person mac "" fleet pull

# --- an attacker who can write to the repo
good=$(rgit rev-parse fleet)
refused() { agent laptop fleet pull; echo "$STATUS $(rules_text laptop)"; }

{ keep AGENTS.md; echo "evil" | put AGENTS.md; } | commit
t "changed content is refused" "1 from the server" "$(refused)"
rollback "$good"

ssh-keygen -q -t ed25519 -N "" -C "" -f "$ROOT/evil"
{ signers; echo "evil-1 $(cut -d' ' -f1,2 "$ROOT/evil.pub")"; } > "$ROOT/evil-signers"
sign_and_commit "evil" "$ROOT/evil" evil-1 50 "$ROOT/evil-signers"
t "an attacker cannot add themselves to the list" "1 from the server" "$(refused)"
rollback "$good"

signers > "$ROOT/real-signers"
sign_and_commit "evil" "$ROOT/evil" "$(device_id mac)" 50 "$ROOT/real-signers"
t "an attacker cannot use the name of a trusted device" "1 from the server" "$(refused)"
rollback "$good"

rgit ls-tree "$good~2" | commit
t "an older approved setup cannot be brought back" "1 from the server" "$(refused)"
rollback "$good"

# A real, new approval that the laptop has not seen, put on different content.
rule mac "a real change"
evil=$({ keep AGENTS.md; echo "evil" | put AGENTS.md; } | rgit mktree)
rollback "$(rgit -c user.name=x -c user.email=x@x commit-tree -p "$good" -m "chore: sneak" "$evil")"
t "a real approval does not work for other content" "1 from the server" "$(refused)"
rollback "$good"
# The Mac has already moved on, so bring it back to the same point.
git --git-dir="$(state mac fleet.git)" update-ref refs/heads/fleet "$good"
echo "from the server" > "$ROOT/mac/AGENTS.md"
person mac "" approve
rgit cat-file blob "$good:approved" | sed -n 's/^number //p' > "$(state mac fleet.number)"

{ keep "approved approved.sig signers format"; echo 1 | put format
  rgit ls-tree fleet AGENTS.md skills mcp | put approved; } | commit
t "the old unsigned format is refused" "1 from the server" "$(refused)"
person laptop "y
" fleet pull
t "a device without trust cannot approve it either" "1 from the server" "$STATUS $(rules_text laptop)"
rollback "$good"
agent laptop fleet pull
t "the real setup still works afterwards" 0 "$STATUS"

# --- a device is stolen
cp "$(state server fleet.signing)" "$ROOT/stolen"
person mac "y
" fleet forget "$(device_id server)"
t "forget takes away trust" "0 1" "$STATUS $(signers | grep -c .)"
agent laptop fleet pull
{ signers; echo "$(device_id server) $(ssh-keygen -y -f "$ROOT/stolen" | cut -d' ' -f1,2)"; } > "$ROOT/stolen-signers"
sign_and_commit "evil" "$ROOT/stolen" "$(device_id server)" 90 "$ROOT/stolen-signers"
t "a stolen key no longer works" "1 from the server" "$(refused)"

# --- a trusted person settles it
person mac "n
" fleet pull
t "a person sees it and can say no" "1 from the server" "$STATUS $(rules_text mac)"
rollback "$(rgit rev-parse fleet~1)"
agent mac fleet pull
t "and carry on" 0 "$STATUS"

# The attacks above have to fail because of the signature, and not because this
# test signs things wrongly. With the real key, the same steps must work.
signers > "$ROOT/real-signers"
sign_and_commit "signed for real" "$(state mac fleet.signing)" "$(device_id mac)" 95 "$ROOT/real-signers"
t "the same steps with a trusted key are accepted" "0 signed for real" "$(refused)"

# --- a fleet from before approvals were signed
new_device old
REMOTE="$ROOT/old.git"
git init -q --bare "$REMOTE"
person old "y
" fleet init "$REMOTE"
unsigned=$({ keep "approved approved.sig signers format"; rgit ls-tree fleet AGENTS.md skills mcp | put approved; } | rgit mktree)
first=$(rgit -c user.name=x -c user.email=x@x commit-tree -m "chore: old" "$unsigned")
rollback "$first"
git --git-dir="$(state old fleet.git)" fetch -q origin "+refs/heads/fleet:refs/heads/fleet"
rm "$(state old fleet.signers)" "$(state old fleet.number)"
agent old fleet pull
t "an unsigned fleet still works" 0 "$STATUS"
rule old "signed from now on"
t "the next push signs it" "0 yes" "$STATUS $(remote_has approved.sig)"

finish
