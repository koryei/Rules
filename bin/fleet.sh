# rules fleet: the same rules, skills and MCP servers on every device.
#
# Loaded by bin/rules, never run on its own.
#
# One private git repo (the "fleet") holds the setup. Every device pushes to it
# and pulls from it; devices never talk to each other.
#
# To know who changed what, three versions of each item are compared. An item is
# the rules file, one whole skill, or one MCP server:
#
#   base    what this device and the fleet last agreed on
#   live    what is on this device right now
#   fleet   what the fleet holds right now
#
# Changed only here: waiting to be pushed. Changed only in the fleet: waiting to
# be pulled. Changed in both: a conflict, and a person picks a side.
#
# Git stores all three. It is used as a plain content store: there is no second
# copy of the files on disk.

FLEET_GIT="$STATE/fleet.git"
FLEET_INDEX="$STATE/fleet.index"
FLEET_PLAN="$STATE/fleet.plan"
FLEET_BACKUPS="$STATE/fleet-backup"
FLEET_BASE="refs/heads/fleet"
FLEET_REMOTE="refs/remotes/origin/fleet"
FLEET_LIVE=""   # set by fleet_compare

# How the fleet repo is laid out. Raise it when an older version of this program
# would misread a newer repo. That version then asks for an update, instead of
# guessing. Repos made before this number existed count as 1.
FLEET_FORMAT=1

SKILLS_PARENT="$HOME/.agents"
SKILLS_DIR="$SKILLS_PARENT/skills"
CLAUDE_SKILLS="$HOME/.claude/skills"
TAB=$'\t'

# What the fleet holds: the rules file and two folders inside ~/.agents.
FLEET_FOLDERS="skills mcp"
FLEET_PATHS="AGENTS.md $FLEET_FOLDERS"   # always used unquoted: one word per path

# Same credential patterns as hooks/pre-commit. test/fleet.sh fails if they differ.
SECRET_TEXT='AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{36}|gho_[A-Za-z0-9]{36}|ghs_[A-Za-z0-9]{36}|ghu_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{22,}|sk-ant-[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9]{32,}|xox[baprs]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{35}|-----BEGIN [A-Z ]*PRIVATE KEY-----'
SECRET_NAMES='(^|/)(id_(rsa|dsa|ecdsa|ed25519)|credentials\.json|service-account[^/]*\.json|\.npmrc|\.pypirc|\.netrc)$|\.(pem|key|p12|pfx|keystore|jks)$'

# shellcheck source=bin/fleet-mcp.sh
. "$SELF_DIR/fleet-mcp.sh"
# shellcheck source=bin/fleet-devices.sh
. "$SELF_DIR/fleet-devices.sh"
# shellcheck source=bin/fleet-auto.sh
. "$SELF_DIR/fleet-auto.sh"

# ------------------------------------------------------------ git access ----
fgit() { git --git-dir="$FLEET_GIT" "$@"; }

# Git, looking at the real ~/.agents folder on this device.
live_git() {
  ( cd "$SKILLS_PARENT" &&
    GIT_INDEX_FILE="$FLEET_INDEX" git --git-dir="$FLEET_GIT" --work-tree="$SKILLS_PARENT" "$@" )
}

fleet_joined() { fgit rev-parse -q --verify "$FLEET_BASE" >/dev/null 2>&1; }

require_joined() {
  fleet_joined && return 0
  bad "this device is not in a fleet yet"
  dim "first device:   rules fleet init <private-repo>"
  dim "other devices:  rules fleet join <private-repo>"
  exit 1
}

# Sharing, joining and settling conflicts decide what every device will run, so
# they are for a person. The refusal in bin/rules talks about editing rules;
# this one says what to ask for instead.
require_fleet_human() {
  local why
  why=$(agent_detected) || return 0
  bad "this needs a person, and this looks like an AI agent ($why)"
  dim "ask the person to run: rules fleet $1"
  exit 1
}

# Makes sure only one command works on the fleet at a time, so a background pull
# cannot change files while a person is looking at a push.
FLEET_LOCK="$STATE/fleet.lock"
fleet_lock() {
  local tries=0 owner
  ensure_dirs
  until mkdir "$FLEET_LOCK" 2>/dev/null; do
    owner=$(cat "$FLEET_LOCK/pid" 2>/dev/null)
    # Left behind by a command that was cut off.
    if [ -n "$owner" ] && ! kill -0 "$owner" 2>/dev/null; then fleet_unlock; continue; fi
    tries=$((tries+1))
    if [ "$tries" -gt "${FLEET_LOCK_WAIT:-20}" ]; then
      bad "another rules fleet command is still running"
      dim "if that is not true, delete the folder $FLEET_LOCK"
      exit 1
    fi
    sleep 1
  done
  echo "$$" > "$FLEET_LOCK/pid"
  trap fleet_unlock EXIT
}
fleet_unlock() { rm -f "${FLEET_LOCK:?}/pid"; rmdir "$FLEET_LOCK" 2>/dev/null; }

fleet_connect() {
  local repo=$1
  case "$repo" in
    ''|-*) bad "which repo? for example: git@github.com:you/my-fleet.git"; return 1 ;;
    *://*:*@*)
      bad "that address has a password in it, and it would be saved to disk"
      dim "use an SSH address, or let git ask for the password"
      return 1 ;;
  esac
  if fleet_joined; then
    bad "this device is already in a fleet: $(fgit remote get-url origin)"
    return 1
  fi

  ensure_dirs
  git init -q --bare "$FLEET_GIT" || return 1
  fgit remote remove origin 2>/dev/null
  fgit remote add origin "$repo" || return 1

  # Every device has to see the same files as the same content, so personal git
  # settings that skip files or rewrite line endings are switched off here.
  fgit config core.excludesFile /dev/null
  fgit config core.autocrlf false
  fgit config core.quotePath false
  fgit config advice.addEmbeddedRepo false
  mkdir -p "$FLEET_GIT/info"
  printf '%s\n' .DS_Store Thumbs.db node_modules/ __pycache__/ '*.pyc' .venv/ \
    '.env*' '!.env.example' > "$FLEET_GIT/info/exclude"
}

# Gets the fleet's current version. Returns 2 if the repo is reachable but empty,
# and 3 if a newer version of this program is needed to read it.
fleet_fetch() {
  local rc
  fgit ls-remote --exit-code origin "$FLEET_BASE" >/dev/null
  rc=$?
  [ "$rc" -eq 2 ] && return 2
  if [ "$rc" -ne 0 ] || ! fgit fetch -q origin "+$FLEET_BASE:$FLEET_REMOTE"; then
    bad "could not reach $(fgit remote get-url origin)"
    return 1
  fi
  if [ "$(fleet_format "$FLEET_REMOTE")" -gt "$FLEET_FORMAT" ]; then
    bad "the fleet uses a newer version of Agent Rules than this device"
    dim "run: rules update"
    return 3
  fi
}

fleet_format() {
  local found
  found=$(fgit cat-file blob "$1:format" 2>/dev/null)
  case "$found" in ''|*[!0-9]*) echo 1 ;; *) echo "$found" ;; esac
}

# ------------------------------------------------------------- comparing ----
# Lists the items in a version, one per line: "mode type id<TAB>path".
fleet_items() {
  fgit rev-parse -q --verify "$1^{tree}" >/dev/null 2>&1 || return 0
  fgit ls-tree "$1" AGENTS.md skills/ mcp/
}

# The reverse: reads item lines and stores them as one version. Prints its id.
fleet_store() {
  local items folder id
  items=$(cat)
  {
    printf '%s\n' "$items" | grep "${TAB}AGENTS.md$"
    for folder in $FLEET_FOLDERS; do
      id=$(printf '%s\n' "$items" | sed -n "s|${TAB}$folder/|${TAB}|p" | fgit mktree) || exit 1
      if [ -n "$(fgit ls-tree "$id")" ]; then printf '040000 tree %s\t%s\n' "$id" "$folder"; fi
    done
  } | fgit mktree
}

# Records what is on this device as a version, in FLEET_LIVE. Skills that are
# links or git repos of their own already have a home elsewhere, so they are
# left out and listed in $FLEET_PLAN.own.
fleet_snapshot() {
  local name folder tree
  rm -f "$FLEET_INDEX"
  : > "$FLEET_PLAN.own"
  for folder in $FLEET_FOLDERS; do
    if [ -L "$SKILLS_PARENT/$folder" ]; then
      bad "$SKILLS_PARENT/$folder is a link. fleet needs it to be a real folder"
      return 1
    fi
    mkdir -p "$SKILLS_PARENT/$folder"
    [ -n "$(ls -A "$SKILLS_PARENT/$folder")" ] || continue
    live_git add -A -- "$folder" || { bad "could not read $SKILLS_PARENT/$folder"; return 1; }
  done

  # Mode 160000 is a git repo inside a skill, 120000 is a link.
  live_git ls-files -s | awk -F'\t' '{
    split($1, meta, " "); depth = split($2, part, "/")
    if (meta[1] == "160000" || (meta[1] == "120000" && depth == 2)) print part[1] "/" part[2]
  }' | sort -u > "$FLEET_PLAN.own"
  while IFS= read -r name; do
    live_git rm -r -f -q --cached -- "$name" || return 1
  done < "$FLEET_PLAN.own"

  tree=$(live_git write-tree) || return 1
  FLEET_LIVE=$({
    fgit ls-tree "$tree"
    if [ -f "$CANON" ]; then
      printf '100644 blob %s\tAGENTS.md\n' "$(fgit hash-object -w --no-filters "$CANON")"
    fi
  } | fgit mktree)
}

# Compares the three versions and writes the plan, one item per line:
#   state<TAB>live item<TAB>fleet item<TAB>path      ("-" means it is not there)
# States: same, incoming, outgoing, conflict, own.
fleet_compare() {
  fleet_snapshot || return 1
  {
    fleet_items "$FLEET_BASE"   | awk '{ print "base\t" $0 }'
    fleet_items "$FLEET_LIVE"   | awk '{ print "live\t" $0 }'
    fleet_items "$FLEET_REMOTE" | awk '{ print "fleet\t" $0 }'
    awk '{ print "own\t-\t" $0 }' "$FLEET_PLAN.own"
  } | awk -F'\t' '
    !($3 in seen) { seen[$3] = 1; path[++n] = $3 }
    { item[$1, $3] = $2 }
    END {
      for (i = 1; i <= n; i++) {
        p = path[i]; base = item["base", p]; live = item["live", p]; fleet = item["fleet", p]
        if (item["own", p] != "")  state = "own"
        else if (live == fleet)    state = "same"
        else if (live == base)     state = "incoming"
        else if (fleet == base)    state = "outgoing"
        else                       state = "conflict"
        print state "\t" (live == "" ? "-" : live) "\t" (fleet == "" ? "-" : fleet) "\t" p
      }
    }' > "$FLEET_PLAN"
}

fleet_count() { grep -c "^$1$TAB" "$FLEET_PLAN"; }

# Builds the version the plan leads to. $1 is "push" (the fleet gets this
# device's changes) or "pull" (this device gets the fleet's). $2 is who wins a
# conflict while pulling: "fleet" or "live".
fleet_result() {
  awk -F'\t' -v direction="$1" -v winner="${2:-live}" '{
    pick = $2
    if ($1 == "incoming") pick = $3
    if ($1 == "conflict" && winner == "fleet") pick = $3
    if ($1 == "own" && direction == "push") pick = $3
    if (pick != "-") print pick "\t" $4
  }' "$FLEET_PLAN" | fleet_store
}

# Prints the items in one state. $2 names the side the change comes from.
fleet_list() {
  local limit=15 total
  total=$(fleet_count "$1")
  awk -F'\t' -v state="$1" -v from="${2:-live}" -v limit="$limit" '
    $1 == state && ++n <= limit {
      new = (from == "live") ? $2 : $3; old = (from == "live") ? $3 : $2
      what = (state == "conflict") ? "differs" : (old == "-") ? "new" : (new == "-") ? "removed" : "changed"
      printf "    %-9s %s\n", what, $4
    }' "$FLEET_PLAN"
  [ "$total" -gt "$limit" ] && dim "  and $((total-limit)) more"
  return 0
}

# Shows a change and asks. Args: question, version before, version after.
fleet_confirm() {
  while :; do
    case "$(menu "$1" "y|yes" "d|show every changed line" "n|no")" in
      y|Y) printf '\n'; return 0 ;;
      d|D) printf '\n'; fgit diff "$2" "$3" -- $FLEET_PATHS ;;
      *)   printf '\n'; dim "cancelled"; return 1 ;;
    esac
  done
}

# -------------------------------------------------------------- approval ----
# The fingerprint of a version: git's own ids for everything it holds.
# shellcheck disable=SC2086  # FLEET_PATHS is several words on purpose
fleet_fingerprint() { fgit ls-tree "$1" $FLEET_PATHS; }

fleet_approved() {
  [ "$(fgit cat-file blob "$1:approved" 2>/dev/null)" = "$(fleet_fingerprint "$1")" ]
}

# Saves a version to the fleet with its approval next to it. Only called after
# a person said yes. Args: version, message.
fleet_publish() {
  local seal format tree commit parent=""
  seal=$(fleet_fingerprint "$1" | fgit hash-object -w --stdin) || return 1
  format=$(echo "$FLEET_FORMAT" | fgit hash-object -w --stdin) || return 1
  tree=$({ fleet_fingerprint "$1"
           printf '100644 blob %s\tapproved\n' "$seal"
           printf '100644 blob %s\tformat\n' "$format"; } | fgit mktree) || return 1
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
}

# Refuses a version that holds something shaped like a credential.
fleet_secrets_ok() {
  local hits rc
  hits=$(fgit grep -lIE -e "$SECRET_TEXT" "$1")
  rc=$?
  # 0 is "found", 1 is "none". Anything else means the search itself failed.
  [ "$rc" -gt 1 ] && { bad "could not check for secrets"; return 1; }
  hits=$({ printf '%s\n' "$hits" | sed "s/^$1://"
           fgit ls-tree -r --name-only "$1" | grep -E "$SECRET_NAMES"; } | sed '/^$/d' | sort -u)
  [ -z "$hits" ] && return 0

  bad "these files look like they hold a secret, so nothing was shared:"
  printf '%s\n' "$hits" | sed 's/^/    /'
  [ "${GIT_POLICY_SKIP_SECRET_SCAN:-0}" = "1" ] && { warn "shared anyway: GIT_POLICY_SKIP_SECRET_SCAN=1"; return 0; }
  dim "remove the secret, or list the file in $SKILLS_DIR/.gitignore"
  dim "false alarm? GIT_POLICY_SKIP_SECRET_SCAN=1 rules fleet push"
  return 1
}

# --------------------------------------------------------------- sending ----
fleet_send() {
  local result
  if [ ! -f "$CANON" ]; then
    bad "no rules file yet. run: rules init"; return 1
  fi
  if [ "$(hash_of "$CANON")" != "$(cat "$APPROVED" 2>/dev/null)" ]; then
    bad "your rules have changes nobody approved. read them, then run: rules approve"
    return 1
  fi
  mcp_all_ok || return 1
  fleet_compare || return 1
  if [ $(( $(fleet_count incoming) + $(fleet_count conflict) )) -gt 0 ]; then
    bad "the fleet has newer changes. first run: rules fleet pull"
    return 1
  fi
  if [ "$(fleet_count outgoing)" -eq 0 ]; then
    ok "nothing new to share"; return 0
  fi

  result=$(fleet_result push) || return 1
  fleet_secrets_ok "$result" || return 1

  printf '  From this device to %s:\n\n' "$(fgit remote get-url origin)"
  fleet_list outgoing live
  fleet_list_own
  fleet_confirm "Share this with every device?" "$(fleet_before)" "$result" || return 1

  fleet_publish "$result" "chore: update from $(hostname)" || return 1
  fgit update-ref "$FLEET_BASE" "$FLEET_REMOTE"
  audit "fleet: shared changes"
  ok "shared"
}

# The fleet's version, or an empty one before the first push.
fleet_before() {
  fgit rev-parse -q --verify "$FLEET_REMOTE" || fgit mktree </dev/null
}

fleet_list_own() {
  [ "$(fleet_count own)" -eq 0 ] && return 0
  printf '\n  Left out, because they are links or git repos of their own:\n\n'
  sed -n "s/^own${TAB}.*${TAB}/    /p" "$FLEET_PLAN"
}

# ------------------------------------------------------------- receiving ----
# Brings the fleet's changes to this device. $1 is who wins a conflict: "fleet",
# "live", or empty to stop and ask the person to choose. Returns 3 if a person has
# to settle a conflict, and 4 if a person has to approve something.
fleet_receive() {
  local winner=$1 result backup=""
  fleet_compare || return 1

  if ! fleet_approved "$FLEET_REMOTE"; then
    warn "the fleet was changed without anyone approving it"
    ( require_fleet_human pull ) || return 4
    printf '\n'
    fgit diff --stat "$(fgit rev-parse -q --verify "$FLEET_BASE" || fgit mktree </dev/null)" \
      "$FLEET_REMOTE" -- $FLEET_PATHS
    fleet_confirm "Approve this for every device?" \
      "$(fgit rev-parse -q --verify "$FLEET_BASE" || fgit mktree </dev/null)" "$FLEET_REMOTE" || return 4
    fleet_publish "$FLEET_REMOTE" "chore: approve changes on $(hostname)" || return 1
    audit "fleet: approved changes made outside the CLI"
  fi

  if [ "$(fleet_count conflict)" -gt 0 ]; then
    if [ -z "$winner" ]; then
      bad "changed both here and in the fleet, so nothing was touched:"
      printf '\n'; fleet_list conflict; printf '\n'
      dim "use the fleet's version:    rules fleet pull --take-fleet"
      dim "keep this device's version: rules fleet pull --keep-mine"
      return 3
    fi
    if [ "$winner" = "fleet" ]; then
      printf '  These will be replaced by the fleet'"'"'s version. A copy is kept:\n\n'
      fleet_list conflict
      fleet_confirm "Replace them?" "$FLEET_LIVE" "$FLEET_REMOTE" || return 3
      backup="$FLEET_BACKUPS/$(date +%Y%m%d-%H%M%S)"
      fleet_backup "$backup" || { bad "could not write the backup, so nothing was changed"; return 1; }
    fi
  fi

  result=$(fleet_result pull "$winner") || return 1
  fleet_apply "$result" || return 1
  fgit update-ref "$FLEET_BASE" "$FLEET_REMOTE"

  if [ "$(fleet_count incoming)" -gt 0 ]; then
    printf '  Received:\n\n'; fleet_list incoming fleet; printf '\n'
    audit "fleet: received changes"
  fi
  [ -n "$backup" ] && dim "replaced files are in $backup"
  ok "this device has the fleet's latest"
  mcp_apply
  if [ "$(fleet_count outgoing)" -gt 0 ] || [ "$winner" = "live" ]; then
    dim "some changes here are not shared yet. see: rules fleet status"
  fi
  return 0
}

# Copies this device's side of every conflict into a folder.
fleet_backup() {
  local path from
  while IFS= read -r path; do
    case "$path" in
      AGENTS.md) from="$CANON" ;;
      *)         from="$SKILLS_PARENT/$path" ;;
    esac
    [ -e "$from" ] || continue
    mkdir -p "$(dirname "$1/$path")" && cp -RP "$from" "$1/$path" || return 1
  done <<EOF
$(sed -n "s/^conflict${TAB}.*${TAB}//p" "$FLEET_PLAN")
EOF
}

# Makes this device match a version.
fleet_apply() {
  local before after tmp="$STATE/fleet-rules.$$"
  # shellcheck disable=SC2086  # FLEET_FOLDERS is several words on purpose
  before=$(fgit ls-tree "$FLEET_LIVE" $FLEET_FOLDERS | fgit mktree) || return 1
  # shellcheck disable=SC2086
  after=$(fgit ls-tree "$1" $FLEET_FOLDERS | fgit mktree) || return 1

  # Git checks every file before writing any. If something changed since the
  # comparison, or an ignored file is in the way, it stops with nothing changed.
  if ! live_git read-tree -m -u "$before" "$after"; then
    bad "could not update $SKILLS_PARENT, so nothing was changed"
    return 1
  fi

  if [ "$(fgit ls-tree "$1" AGENTS.md)" != "$(fgit ls-tree "$FLEET_LIVE" AGENTS.md)" ]; then
    history_before_change
    # Copying, not moving, keeps ~/AGENTS.md a link if the person made it one.
    fgit cat-file blob "$1:AGENTS.md" > "$tmp" && cp "$tmp" "$CANON" || { rm -f "$tmp"; return 1; }
    rm -f "$tmp"
  fi
  # A person approved the fleet's rules on some device. That counts here too.
  if [ "$(fgit ls-tree "$1" AGENTS.md)" = "$(fgit ls-tree "$FLEET_REMOTE" AGENTS.md)" ]; then
    mark_approved "received from the fleet"
  fi
  fleet_link_skills
}

# Claude Code reads its own skills folder, so each skill that just arrived gets
# a link there. Skills that were already here are not touched: if one has no
# link, the person may have wanted that.
fleet_link_skills() {
  local path name link dead=0
  # Do not make a folder for a tool that is not here.
  [ -d "$HOME/.claude" ] || command -v claude >/dev/null 2>&1 || return 0
  mkdir -p "$CLAUDE_SKILLS"
  [ "$CLAUDE_SKILLS" -ef "$SKILLS_DIR" ] && return 0

  while IFS= read -r path; do
    name=${path#skills/}
    link="$CLAUDE_SKILLS/$name"
    [ -f "$SKILLS_DIR/$name/SKILL.md" ] || continue
    [ -e "$link" ] && continue
    [ -L "$link" ] && rm -f "$link"
    ln -s "$SKILLS_DIR/$name" "$link"
  done <<EOF
$(sed -n "s/^incoming${TAB}-${TAB}.*${TAB}skills/skills/p" "$FLEET_PLAN")
EOF

  # Links left behind by skills that no longer exist.
  for link in "$CLAUDE_SKILLS"/*; do
    [ -L "$link" ] && [ ! -e "$link" ] || continue
    case "$(readlink "$link")" in
      */.agents/skills/*) rm -f "$link"; dead=$((dead+1)) ;;
    esac
  done
  [ "$dead" -gt 0 ] && dim "removed $dead dead skill link(s) from $CLAUDE_SKILLS"
  return 0
}

# -------------------------------------------------------------- commands ----
fleet_init() {
  require_fleet_human "init <private-repo>"
  fleet_connect "${1:-}" || return 1
  fleet_fetch
  case $? in
    3) return 1 ;;
    0) bad "that repo already holds a fleet. run: rules fleet join $1"; return 1 ;;
    1) return 1 ;;
  esac
  warn "use a private repo: anyone who can read it can read everything in it"
  printf '\n'
  fleet_send || return 1
  fleet_note ok
}

fleet_join() {
  require_fleet_human "join <private-repo>"
  fleet_connect "${1:-}" || return 1
  fleet_fetch
  case $? in
    1|3) return 1 ;;
    2) bad "that repo is empty. on the device with your setup, run: rules fleet init $1"; return 1 ;;
  esac
  fleet_receive fleet || return 1
  fleet_note ok
  dim "to pull in the background from now on: rules fleet auto on"
}

fleet_push() {
  require_fleet_human push
  require_joined
  fleet_fetch || return 1
  fleet_send || return 1
  fleet_note ok
}

fleet_pull() {
  local winner=""
  case "${1:-}" in
    '')           ;;
    --take-fleet) winner=fleet; require_fleet_human "pull $1" ;;
    --keep-mine)  winner=live;  require_fleet_human "pull $1" ;;
    *) bad "unknown option: $1"; return 1 ;;
  esac
  require_joined
  fleet_fetch
  case $? in
    0) ;;
    3) fleet_note outdated; return 1 ;;
    *) fleet_note offline; return 1 ;;
  esac
  fleet_receive "$winner"
  case $? in
    0) fleet_note ok ;;
    3) fleet_note choice; return 1 ;;
    4) fleet_note approval; return 1 ;;
    *) fleet_note problem; return 1 ;;
  esac
}

fleet_status() {
  local state missing
  require_joined
  fleet_fetch
  case $? in
    0) fleet_get_notes ;;
    3) return 1 ;;   # what follows would be a guess
    *) dim "showing what was known at the last contact" ;;
  esac
  fleet_compare || return 1

  row "repo" "$(fgit remote get-url origin)"
  row "device" "$(hostname)"
  row "auto" "$(auto_text)"
  printf '\n'
  fleet_approved "$FLEET_REMOTE" || warn "the fleet was changed without anyone approving it"
  if [ "$(grep -cE "^(incoming|outgoing|conflict)$TAB" "$FLEET_PLAN")" -eq 0 ]; then
    ok "this device matches the fleet"
  fi
  for state in incoming outgoing conflict; do
    [ "$(fleet_count "$state")" -eq 0 ] && continue
    case "$state" in
      incoming) printf '  Waiting in the fleet. To get it: rules fleet pull\n\n'; fleet_list incoming fleet ;;
      outgoing) printf '  Only on this device. To share it: rules fleet push\n\n'; fleet_list outgoing live ;;
      conflict) printf '  Changed in both places. To choose: rules fleet pull\n\n'; fleet_list conflict ;;
    esac
    printf '\n'
  done
  missing=$(mcp_all_missing)
  [ -n "$missing" ] && warn "MCP servers need values for: $missing. run: rules fleet mcp keys"
  fleet_list_own
  printf '\n'
  fleet_list_devices
}

fleet_help() {
  printf '  Keep the same rules, skills and MCP servers on every device, through a\n'
  printf '  private git repo.\n\n'
  printf '    init <repo>   first device: share this setup        (human only)\n'
  printf '    join <repo>   every other device                    (human only)\n'
  printf '    push          share changes made here               (human only)\n'
  printf '    pull          get changes made on other devices\n'
  printf '    status        what is waiting, and how every device is doing\n'
  printf '    auto on       pull in the background; also: auto off  (human only)\n'
  printf '    forget <name> take a retired device off the list    (human only)\n'
  printf '    leave         disconnect this device                (human only)\n'
  printf '    mcp           add, remove and list MCP servers\n\n'
}

cmd_fleet() {
  local sub="${1:-status}" rc
  [ $# -gt 0 ] && shift
  banner "fleet"
  printf '\n'
  # "auto" is not on this list: turning it on runs a pull, which takes the lock.
  case "$sub" in init|join|push|pull|status|mcp|forget|leave) fleet_lock ;; esac
  case "$sub" in
    init)   fleet_init "$@" ;;
    join)   fleet_join "$@" ;;
    push)   fleet_push ;;
    pull)   fleet_pull "$@" ;;
    status) fleet_status ;;
    mcp)    fleet_mcp "$@" ;;
    auto)   fleet_auto "$@" ;;
    forget) fleet_forget "$@" ;;
    leave)  fleet_leave ;;
    help|-h|--help) fleet_help ;;
    *) bad "unknown fleet command: $sub"; printf '\n'; fleet_help; return 1 ;;
  esac
  rc=$?
  printf '\n'
  return "$rc"
}
