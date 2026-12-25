# Changelog

What changed in each version, newest first.

## 1.0.0

One setup for every AI tool, on every device, that only you can change.

There are no new commands since 0.9.0. This version means the ones there are will
keep working the way they do now. If something has to change in a way that breaks
your setup, the first number goes up, and the notes say what to do.

**What it does**

- One rules file for nine AI tools. Agents propose changes, you apply them, and
  `rules undo` takes them back.
- Git hooks that block common mistakes and leaked keys.
- `rules fleet` keeps rules, skills and MCP servers the same on every device, with
  signed approvals.
- `rules update` and `rules uninstall`, so it is easy to keep current and easy to
  leave.

**Also new**

- The website shows how to set up more than one device.
- `SECURITY.md` says how to report a problem, and what is not protected.

## 0.9.0

Start from the MCP servers you already have.

- **`rules fleet mcp import`** goes through the servers in Claude Code, Codex and
  opencode, and shares the ones you pick with every tool and device. Keys stay on
  the device they are on.

## 0.8.0

Write access to your fleet repo is no longer enough to change your devices.

- **Approvals are signed.** Each device has its own key, and only accepts changes
  approved by a device you trust. Forged, altered and replayed setups are refused.
- **`rules fleet trust <device>`** lets another device share changes, after you
  compare a code on both screens. A device that just joined can only get changes.
- `rules fleet forget` also takes away a device's right to approve, for one that
  was lost or stolen.
- `rules fleet` now needs `ssh-keygen`, which is part of OpenSSH.

An existing fleet keeps working. The first push from 0.8.0 starts signing it, and
each other device asks you once to confirm the codes. **Update every device
first:** 0.5.0 to 0.7.0 will ask for an update, and 0.2.0 to 0.4.0 will report
unapproved changes.

## 0.7.0

Git hooks that read every file name correctly.

- The 5 MB limit applies to files with spaces in their name.
- Key files are found in folders with accents in their name.
- A harmless file such as `notes about .env` is no longer blocked.
- `rules hooks` lists recent blocks wherever Agent Rules is installed.

## 0.6.0

A way back.

- **`rules undo`** goes back to an earlier version of your rules, whether the
  change came from an edit, a proposal, an import or the fleet.
- **`rules history`** lists the versions you can go back to.

## 0.5.0

Updating without surprises.

- **`rules update`** shows what changed and moves to the newest release.
- The fleet repo now says which format it uses. A device that is too old asks for
  an update, instead of misreading the setup. Update every device to 0.5.0 before
  moving any of them to a later version.

## 0.4.0

Leaving is as easy as joining.

- **`rules uninstall`** removes Agent Rules and undoes its changes to git and your
  AI tools. Your rules, skills and MCP servers stay.
- **`rules fleet leave`** disconnects one device and keeps its files.

## 0.3.0

Installing only touches what you use.

- Only AI tools found on your machine are linked. Before, folders were created
  for all nine, and links left that way are cleaned up by `rules sync`.
- **`rules import`** brings in rules you already wrote for a tool.
- `rules sync` respects `RULES_FILE`.

## 0.2.0

The same setup on every device. This is the first tagged release.

### New

- **`rules fleet`** keeps your rules, skills and MCP servers the same on every
  device, through a private git repo you own. It is off until you turn it on.
  - You approve a change once, when you push it. Other devices accept it, and
    refuse anything that was changed without approval.
  - If two devices change the same thing, nothing is touched until you pick a
    side.
  - A push stops if a file looks like it holds a password or key.
- **`rules fleet mcp`** adds an MCP server to Claude Code, Codex and opencode in
  one go. Secret values are asked for on each device and never shared.
- **`rules fleet auto on`** pulls in the background, using systemd on Linux or
  launchd on a Mac.
- **`rules fleet status`** shows which devices are up to date, behind, or waiting
  for you.

### Fixed

- The installer keeps git hooks you already have instead of replacing them.
- The git hooks work wherever Agent Rules is installed, and `rules check` reports
  hooks that git is not running.
- On Linux, the dashboard shows when your rules were last edited instead of an
  error.

### Good to know

- The fleet commands have been tested on Linux, and with the bash version macOS
  ships, but not yet on a real Mac.
- The approval record catches changes made around the CLI. It is not a signature:
  anyone who can write to your fleet repo could forge it, so guard that access.
- opencode has no command to remove a server. `rules` tells you what to delete.

### Updating

```sh
git -C ~/.config/git-policy pull && ~/.config/git-policy/install.sh
```

To set up a fleet, see [More than one device](README.md#more-than-one-device).

## 0.1.0

The first version, never tagged: one rules file for every AI tool, human approval
for changes, and git hooks that block common mistakes.
