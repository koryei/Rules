# Security

## Reporting a problem

Please do not open a public issue for a security problem. Use
[Report a vulnerability](https://github.com/koryei/Rules/security/advisories/new)
instead. Only the maintainer sees it.

Say what someone could do, and the steps that show it. Fixes go into a new
release, so please check first that you have the newest one: `rules update --check`.

## What Agent Rules protects

- **Git hooks** stop common mistakes: commits to protected branches, and files
  that look like they hold a key.
- **Fleet approvals are signed.** Someone who can write to your fleet repo, but has
  none of your devices, cannot change what is installed on them.
- **Keys for MCP servers stay on the device.** They are never pushed.

A way around any of these is a security problem. Please report it.

## What it does not protect against

These are known limits, not bugs.

- **An agent that ignores the rules.** Agents run as your user, so nothing on your
  machine can fully stop one from editing `~/AGENTS.md` or using your signing key.
  The approval step stops agents that follow instructions, and `rules check` shows
  edits made around it.
- **Skipped hooks.** `git commit --no-verify` skips them. For rules that cannot be
  skipped, use GitHub rulesets: `scripts/apply-github-ruleset.sh`.
- **A device someone else controls.** If it was trusted, it can approve changes until
  you run `rules fleet forget` for it on another device.
- **Keys in unusual formats.** The checks know common ones.
- **What you approve.** Skills and MCP servers are programs. Read them first.

[How it works](docs/how-it-works.md) explains the design.

## Supported versions

Only the newest release gets fixes.
