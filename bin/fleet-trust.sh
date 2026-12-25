# rules fleet trust: who may approve changes for every device.
#
# Loaded by bin/fleet.sh, never run on its own.
#
# A pull can install skills and programs, so being able to write to the fleet
# repo must not be enough to reach every device. Each device has its own signing
# key, and every approval is signed:
#
#   approved       what was approved: a number that only goes up, the device that
#                  approved it, and git's id for everything in the setup
#   approved.sig   that device's signature on it
#   signers        the devices that may approve. It is part of what is signed
#
# Every device remembers the list and the number it last accepted, on its own
# disk. A new version counts only if a device on the REMEMBERED list signed it,
# and its number is higher. So a stranger cannot add themselves to the list, and
# cannot bring back an older setup that was approved once.

FLEET_KEY="$STATE/fleet.signing"        # this device's key, and .pub next to it
FLEET_SIGNERS="$STATE/fleet.signers"    # remembered: one "device-id type key" per line
FLEET_NUMBER="$STATE/fleet.number"      # remembered: the last accepted number
FLEET_CHECK="$STATE/fleet.check"        # scratch files while checking and signing
SIGNERS_NEXT="$FLEET_SIGNERS.next"      # what will be remembered once accepted
NUMBER_NEXT=0
SIGNER_LINE='^[A-Za-z0-9_-]+ ssh-ed25519 [A-Za-z0-9+/=]+$'

fleet_make_key() {
  [ -f "$FLEET_KEY" ] && return 0
  if ! command -v ssh-keygen >/dev/null 2>&1; then
    bad "ssh-keygen is missing. install OpenSSH, then try again"; return 1
  fi
  ssh-keygen -q -t ed25519 -N "" -C "" -f "$FLEET_KEY" </dev/null
}

fleet_public_key() { cut -d' ' -f1,2 "$FLEET_KEY.pub" 2>/dev/null; }
fleet_my_line()    { printf '%s %s\n' "$(fleet_device_id)" "$(fleet_public_key)"; }

# A short code for a key, so a person can compare two screens. Args: type, key.
fleet_code() { printf '%s %s\n' "$1" "$2" | ssh-keygen -lf - 2>/dev/null | cut -d' ' -f2; }

# May this device approve? Yes if it is on the list, or if there is no list yet.
fleet_may_approve() { # signers file
  [ -s "$1" ] || return 0
  grep -qxF "$(fleet_my_line)" "$1"
}

fleet_explain_not_trusted() {
  bad "this device may get changes, but not approve or share them yet"
  dim "on a device that can, run: rules fleet trust $(hostname)"
  # shellcheck disable=SC2046  # the key is two words, its type and itself
  dim "it asks you to compare this code: $(fleet_code $(fleet_public_key))"
}

# -------------------------------------------------------------- checking ----
# The text that gets signed for a version. Args: version, number, device.
fleet_statement() {
  printf 'agent-rules-fleet %s\nnumber %s\nby %s\n' "$FLEET_FORMAT" "$2" "$3"
  fgit ls-tree "$1" $FLEET_PATHS signers
}

# Copies a version's list of signers to a file. Fails if any line is not a plain
# device and key, because ssh-keygen gives other lines special powers.
fleet_read_signers() { # version, file
  fgit cat-file blob "$1:signers" > "$2" 2>/dev/null && [ -s "$2" ] &&
    ! grep -qvE "$SIGNER_LINE" "$2"
}

# Is this version signed by a device on the given list? Sets FOUND_NUMBER.
fleet_is_signed() { # version, signers file
  local by
  fgit cat-file blob "$1:approved" > "$FLEET_CHECK" 2>/dev/null &&
    fgit cat-file blob "$1:approved.sig" > "$FLEET_CHECK.sig" 2>/dev/null || return 1
  FOUND_NUMBER=$(sed -n '2s/^number \([1-9][0-9]*\)$/\1/p' "$FLEET_CHECK")
  by=$(sed -n '3s/^by \([A-Za-z0-9_-]*\)$/\1/p' "$FLEET_CHECK")
  [ -n "$FOUND_NUMBER" ] && [ "${#FOUND_NUMBER}" -le 9 ] && [ -n "$by" ] || return 1
  # The signed text has to describe this exact version, not some other one.
  fleet_statement "$1" "$FOUND_NUMBER" "$by" | cmp -s - "$FLEET_CHECK" || return 1
  ssh-keygen -Y verify -f "$2" -I "$by" -n agent-rules -s "$FLEET_CHECK.sig" \
    < "$FLEET_CHECK" >/dev/null 2>&1
}

fleet_forget_check() { : > "$SIGNERS_NEXT"; NUMBER_NEXT=0; }

# Decides whether the fleet's current version can be trusted. Returns:
#   0  yes, a remembered device approved it
#   1  no
#   2  it is signed, but this device has no list yet, so a person has to look
#   3  it is from before approvals were signed, and matches its old record
fleet_check_trust() {
  local version tip good=""
  fleet_forget_check
  tip=$(fgit rev-parse "$FLEET_REMOTE")

  if [ ! -s "$FLEET_SIGNERS" ]; then
    if [ -z "$(fgit ls-tree "$tip" signers)" ]; then
      [ "$(fgit cat-file blob "$tip:approved" 2>/dev/null)" = "$(fgit ls-tree "$tip" $FLEET_PATHS)" ] && return 3
      return 1
    fi
    fleet_read_signers "$tip" "$SIGNERS_NEXT" && fleet_is_signed "$tip" "$SIGNERS_NEXT" || return 1
    NUMBER_NEXT=$FOUND_NUMBER
    return 2
  fi

  cp "$FLEET_SIGNERS" "$SIGNERS_NEXT"
  NUMBER_NEXT=$(cat "$FLEET_NUMBER")
  [ "$tip" = "$(fgit rev-parse -q --verify "$FLEET_BASE")" ] && return 0
  # Step through every version since the last one. The list may have changed on
  # the way, and each change has to be signed by the list before it.
  for version in $(fgit rev-list --reverse "$FLEET_REMOTE" "^$FLEET_BASE"); do
    fleet_is_signed "$version" "$SIGNERS_NEXT" && [ "$FOUND_NUMBER" -gt "$NUMBER_NEXT" ] || continue
    fleet_read_signers "$version" "$FLEET_CHECK.signers" || continue
    mv "$FLEET_CHECK.signers" "$SIGNERS_NEXT"
    NUMBER_NEXT=$FOUND_NUMBER
    good=$version
  done
  [ "$good" = "$tip" ]
}

# Remembers the version just applied or published, and who may approve the next.
fleet_accept() {
  if [ -s "$SIGNERS_NEXT" ]; then
    mv "$SIGNERS_NEXT" "$FLEET_SIGNERS"
    echo "$NUMBER_NEXT" > "$FLEET_NUMBER"
  fi
  fgit update-ref "$FLEET_BASE" "$FLEET_REMOTE"
}

# The first time, there is nothing to compare with, so a person compares codes.
fleet_confirm_signers() {
  printf '  These devices approve changes for this fleet:\n\n'
  fleet_show_signers "$SIGNERS_NEXT"
  printf '\n  Changes they approve will be installed here. To be sure this is your\n'
  printf '  fleet, run "rules fleet status" on one of them and compare the code.\n'
  case "$(menu "Is this your fleet?" "y|yes, trust these devices" "n|no")" in
    y|Y) printf '\n'; audit "fleet: trusted $(cut -d' ' -f1 "$SIGNERS_NEXT" | paste -sd ' ' -)" ;;
    *)   printf '\n'; dim "cancelled"; return 1 ;;
  esac
}

fleet_show_signers() {
  local id type key
  while read -r id type key; do
    printf '    %-26s %s\n' "$id" "$(fleet_code "$type" "$key")"
  done < "$1"
}

# ------------------------------------------------------------ publishing ----
# Signs a version and saves it to the fleet. Only called after a person said yes.
# Args: version, message, and a new list of signers if that is what changes.
fleet_publish() {
  local content tree commit me parent="" signers="${3:-$SIGNERS_NEXT}" number=$((NUMBER_NEXT + 1))
  fleet_make_key || return 1
  if ! fleet_may_approve "$SIGNERS_NEXT"; then fleet_explain_not_trusted; return 1; fi
  me=$(fleet_device_id)
  [ -s "$signers" ] || fleet_my_line > "$signers"

  content=$({ fgit ls-tree "$1" $FLEET_PATHS
              fleet_entry signers < "$signers"; } | fgit mktree) || return 1
  fleet_statement "$content" "$number" "$me" > "$FLEET_CHECK"
  rm -f "${FLEET_CHECK:?}.sig"
  if ! ssh-keygen -q -Y sign -f "$FLEET_KEY" -n agent-rules "$FLEET_CHECK" 2>/dev/null; then
    bad "could not sign the approval, so nothing was shared"; return 1
  fi
  tree=$({ fgit ls-tree "$content"
           fleet_entry approved < "$FLEET_CHECK"
           fleet_entry approved.sig < "$FLEET_CHECK.sig"
           echo "$FLEET_FORMAT" | fleet_entry format; } | fgit mktree) || return 1

  fgit rev-parse -q --verify "$FLEET_REMOTE" >/dev/null && parent="-p $FLEET_REMOTE"
  # shellcheck disable=SC2086  # parent is two words or none, on purpose
  commit=$(fgit -c user.name="$(hostname)" -c user.email="rules@localhost" \
    commit-tree $parent -m "$2" "$tree") || return 1
  if ! fgit push -q origin "$commit:$FLEET_BASE"; then
    bad "the push did not go through, so nothing was shared"
    dim "if another device pushed first, run: rules fleet pull"
    return 1
  fi
  fgit update-ref "$FLEET_REMOTE" "$commit"
  [ "$signers" = "$SIGNERS_NEXT" ] || cp "$signers" "$SIGNERS_NEXT"
  NUMBER_NEXT=$number
}

# Stores what it reads, and prints the line that lists it as a file.
fleet_entry() { printf '100644 blob %s\t%s\n' "$(fgit hash-object -w --stdin)" "$1"; }

# Publishes the same setup with a different list of signers.
fleet_change_signers() { # new list, message
  fleet_check_trust || { bad "the fleet has changes to look at. first run: rules fleet pull"; return 1; }
  if [ "$(fgit rev-parse "$FLEET_REMOTE")" != "$(fgit rev-parse "$FLEET_BASE")" ]; then
    bad "the fleet has newer changes. first run: rules fleet pull"; return 1
  fi
  fleet_publish "$FLEET_REMOTE" "$2" "$1" && fleet_accept
}

# -------------------------------------------------------------- commands ----
# Prints the id of the one device with this name or id, or explains.
fleet_find_device() { # name
  local ids
  ids=$({ fleet_notes | awk -F'\t' -v want="$1" '$1 == want || $5 == want { print $1 }'
          awk -v want="$1" '{ name = $1; sub(/-[^-]*$/, "", name) } $1 == want || name == want { print $1 }' \
            "$FLEET_SIGNERS" 2>/dev/null; } | sort -u)
  case "$(printf '%s' "$ids" | grep -c .)" in
    0) bad "no device called '$1'. see: rules fleet status" >&2; return 1 ;;
    1) printf '%s' "$ids" ;;
    *) bad "more than one device has that name. use one of these instead:" >&2
       printf '%s\n' "$ids" | sed 's/^/    /' >&2; return 1 ;;
  esac
}

# Lets another device approve and share changes.
fleet_trust() {
  local id key
  require_fleet_human "trust <device>"
  require_joined
  fleet_fetch || return 1
  fleet_get_notes
  id=$(fleet_find_device "${1:-}") || return 1
  if [ ! -s "$FLEET_SIGNERS" ]; then
    bad "approvals in this fleet are not signed yet. the next push starts that: rules fleet push"; return 1
  fi
  if grep -q "^$id " "$FLEET_SIGNERS"; then ok "$id can already share changes"; return 0; fi
  if ! fleet_may_approve "$FLEET_SIGNERS"; then fleet_explain_not_trusted; return 1; fi

  # The key comes from a note that anyone with access to the repo could have
  # written. Comparing the code is what makes it safe.
  key=$(fgit for-each-ref --format='%(contents:body)' "$DEVICE_NOTES/$id" | head -1)
  if ! printf '%s %s\n' "$id" "$key" | grep -qE "$SIGNER_LINE"; then
    bad "$id has not sent its key. on that device, run: rules update, then rules fleet pull"; return 1
  fi
  # shellcheck disable=SC2086  # the key is two words, its type and itself
  printf '  %s wants to share changes. Its code is:\n\n    %s\n' "$id" "$(fleet_code $key)"
  printf '\n  Run "rules fleet status" on that device. It has to show the same code.\n'
  case "$(menu "Is it the same?" "y|yes, let it share" "n|no")" in
    y|Y) printf '\n' ;;
    *)   printf '\n'; dim "cancelled"; return 1 ;;
  esac
  { cat "$FLEET_SIGNERS"; printf '%s %s\n' "$id" "$key"; } > "$FLEET_CHECK.list"
  fleet_change_signers "$FLEET_CHECK.list" "chore: trust $id" || return 1
  audit "fleet: trusted $id"
  ok "$id can now approve and share changes"
}

# Takes a device off the list of signers, if it is on it.
fleet_distrust() { # id
  grep -q "^$1 " "$FLEET_SIGNERS" 2>/dev/null || return 0
  grep -v "^$1 " "$FLEET_SIGNERS" > "$FLEET_CHECK.list"
  if [ ! -s "$FLEET_CHECK.list" ]; then
    warn "no other device can approve changes, so this fleet can no longer be changed"
    return 0
  fi
  fleet_change_signers "$FLEET_CHECK.list" "chore: stop trusting $1"
}

fleet_forget_trust() {
  rm -f "${FLEET_KEY:?}" "${FLEET_KEY:?}.pub" "${FLEET_SIGNERS:?}" "${SIGNERS_NEXT:?}" \
    "${FLEET_NUMBER:?}" "${FLEET_CHECK:?}" "${FLEET_CHECK:?}.sig" "${FLEET_CHECK:?}.list"
}
