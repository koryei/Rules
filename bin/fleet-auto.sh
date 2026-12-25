# rules fleet auto: pull in the background, on a timer.
#
# Loaded by bin/fleet.sh, never run on its own.
#
# A git repo cannot call a device to say something changed, so each device has
# to look. The system's own scheduler does that: systemd on Linux, launchd on a
# Mac. Nothing of ours keeps running in between.
#
# A background pull can do no more than "rules fleet pull" run by an agent: it
# applies approved changes, and leaves conflicts and unapproved changes for a
# person.

AUTO_EVERY="$STATE/fleet.auto"        # minutes between pulls; missing means off
AUTO_LOG="$STATE/fleet-auto.log"      # what the last background pull said
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
UNIT_NAME="rules-fleet"
AGENT_LABEL="agent-rules.fleet"
AGENT_FILE="$HOME/Library/LaunchAgents/$AGENT_LABEL.plist"

auto_scheduler() {
  if [ "$(uname -s)" = "Darwin" ]; then echo launchd
  elif systemctl --user show-environment >/dev/null 2>&1; then echo systemd
  else echo none; fi
}

# A scheduler starts programs with almost no settings. Without the PATH from
# this terminal, a background pull would not find claude, codex or git helpers.
auto_settings() {
  local name
  for name in PATH RULES_FILE RULES_HOME CODEX_HOME XDG_CONFIG_HOME; do
    if [ -n "${!name:-}" ]; then printf '%s=%s\n' "$name" "${!name}"; fi
  done
}

systemd_text() { sed 's/\\/\\\\/g; s/"/\\"/g; s/%/%%/g'; }
xml_text()     { sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }

auto_install_systemd() { # minutes
  local line
  mkdir -p "$UNIT_DIR" || return 1
  {
    printf '[Unit]\nDescription=Agent Rules: pull the fleet\n\n[Service]\nType=oneshot\n'
    printf 'ExecStart="%s" fleet auto run\n' "$(printf '%s' "$SELF_DIR/rules" | systemd_text)"
    printf 'StandardOutput=null\nTimeoutStartSec=10min\nNice=10\n'
    auto_settings | while IFS= read -r line; do
      printf 'Environment="%s"\n' "$(printf '%s' "$line" | systemd_text)"
    done
  } > "$UNIT_DIR/$UNIT_NAME.service"
  # The random delay keeps many devices from asking at the same second.
  printf '[Unit]\nDescription=Agent Rules: pull the fleet every %s minutes\n\n[Timer]\nOnBootSec=2min\nOnUnitActiveSec=%smin\nRandomizedDelaySec=1min\n\n[Install]\nWantedBy=timers.target\n' \
    "$1" "$1" > "$UNIT_DIR/$UNIT_NAME.timer"
  systemctl --user daemon-reload &&
    systemctl --user enable "$UNIT_NAME.timer" 2>/dev/null &&
    systemctl --user restart "$UNIT_NAME.timer" &&
    systemctl --user start "$UNIT_NAME.service"
}

auto_remove_systemd() {
  systemctl --user disable --now "$UNIT_NAME.timer" 2>/dev/null
  rm -f "${UNIT_DIR:?}/${UNIT_NAME:?}.timer" "${UNIT_DIR:?}/${UNIT_NAME:?}.service"
  systemctl --user daemon-reload
}

auto_install_launchd() { # minutes
  local line
  mkdir -p "$(dirname "$AGENT_FILE")" || return 1
  {
    printf '<?xml version="1.0" encoding="UTF-8"?>\n'
    printf '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
    printf '<plist version="1.0"><dict>\n'
    printf '  <key>Label</key><string>%s</string>\n' "$AGENT_LABEL"
    printf '  <key>ProgramArguments</key><array>\n'
    printf '    <string>%s</string><string>fleet</string><string>auto</string><string>run</string>\n' \
      "$(printf '%s' "$SELF_DIR/rules" | xml_text)"
    printf '  </array>\n  <key>EnvironmentVariables</key><dict>\n'
    auto_settings | while IFS= read -r line; do
      printf '    <key>%s</key><string>%s</string>\n' "${line%%=*}" "$(printf '%s' "${line#*=}" | xml_text)"
    done
    printf '  </dict>\n  <key>StartInterval</key><integer>%s</integer>\n' "$(($1 * 60))"
    printf '  <key>RunAtLoad</key><true/>\n</dict></plist>\n'
  } > "$AGENT_FILE"
  launchctl bootout "$(auto_mac_session)/$AGENT_LABEL" 2>/dev/null
  launchctl bootstrap "$(auto_mac_session)" "$AGENT_FILE"
}

auto_remove_launchd() {
  launchctl bootout "$(auto_mac_session)/$AGENT_LABEL" 2>/dev/null
  rm -f "${AGENT_FILE:?}"
}

# A Mac someone is logged in to has a desktop session. One only reached over SSH
# does not, and uses the background session instead.
auto_mac_session() {
  if launchctl print "gui/$(id -u)" >/dev/null 2>&1; then echo "gui/$(id -u)"
  else echo "user/$(id -u)"; fi
}

auto_on() {
  local minutes="${1:-30}" scheduler
  require_fleet_human "auto on"
  require_joined
  case "$minutes" in *[!0-9]*|0*|?????*) bad "how many minutes? for example: rules fleet auto on 30"; return 1 ;; esac
  [ "$minutes" -ge 5 ] || { bad "5 minutes is the shortest"; return 1; }

  scheduler=$(auto_scheduler)
  if [ "$scheduler" = "none" ]; then
    bad "this system has no scheduler that rules knows how to use"
    dim "with cron, add this line using: crontab -e"
    dim "  */30 * * * * PATH=\"$PATH\" \"$SELF_DIR/rules\" fleet auto run >/dev/null"
    return 1
  fi
  rm -f "${FLEET_LAST:?}"
  if ! "auto_install_$scheduler" "$minutes"; then
    "auto_remove_$scheduler"; rm -f "${AUTO_EVERY:?}"
    bad "$scheduler did not accept the timer, so it was removed again"
    return 1
  fi
  printf '%s\n' "$minutes" > "$AUTO_EVERY"
  audit "fleet: background pull every $minutes minutes"
  ok "this device now pulls every $minutes minutes"

  if [ "$scheduler" = "systemd" ]; then
    auto_first_pull
    if [ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" = "no" ]; then
      dim "it runs while you are logged in. for a server, also run: loginctl enable-linger"
    fi
  else
    dim "the first pull is running now. see how it went: rules fleet status"
  fi
}

# The timer has just run once. Without a terminal, git may lack a password or an
# unlocked SSH key, and this is the moment to find out.
auto_first_pull() {
  local state
  state=$(cut -f1 "$FLEET_LAST" 2>/dev/null)
  if [ "$state" = "ok" ]; then ok "the first background pull worked"; return; fi
  warn "the first background pull: $(fleet_state_text "$state")"
  sed '/^ *$/d; s/^/  /' "$AUTO_LOG" 2>/dev/null
  if [ "$state" = "offline" ]; then
    dim "if it works in this terminal, the background has no access to your SSH key or password"
  fi
}

auto_off() {
  local scheduler
  require_fleet_human "auto off"
  [ -f "$AUTO_EVERY" ] || { ok "background pulls are already off"; return 0; }
  scheduler=$(auto_scheduler)
  [ "$scheduler" = "none" ] || "auto_remove_$scheduler"
  rm -f "${AUTO_EVERY:?}"
  audit "fleet: background pull off"
  ok "background pulls are off"
}

# What the scheduler runs. It must never wait for someone to type something.
auto_run() {
  export GIT_TERMINAL_PROMPT=0 RULES_ACTOR=auto
  export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-$(git config --get core.sshCommand || echo ssh) -o BatchMode=yes}"
  ( fleet_lock && fleet_pull ) </dev/null > "$AUTO_LOG" 2>&1
  # How it went is recorded for the dashboard. A conflict is not a crash, so the
  # scheduler is not told that the job failed.
  return 0
}

auto_text() {
  if [ -f "$AUTO_EVERY" ]; then echo "every $(cat "$AUTO_EVERY") minutes"
  else echo "off · to turn it on: rules fleet auto on"; fi
}

fleet_auto() {
  case "${1:-status}" in
    on)     auto_on "${2:-}" ;;
    off)    auto_off ;;
    run)    auto_run ;;
    status) row "auto" "$(auto_text)"
            if [ -f "$FLEET_LAST" ]; then row "last" "$(fleet_summary)"; fi ;;
    *) bad "unknown option: $1. use: on [minutes], off or status"; return 1 ;;
  esac
}
