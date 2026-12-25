# How Agent Rules works

Three mechanisms, each doing one job.

## 1. One file, many symlinks

`~/AGENTS.md` is the only real file. Every tool's config is a symlink to it.

```
~/.codex/AGENTS.md                                    -> ~/AGENTS.md
~/.vibe/AGENTS.md                                     -> ~/AGENTS.md
~/.gemini/GEMINI.md                                   -> ~/AGENTS.md
~/.config/opencode/AGENTS.md                          -> ~/AGENTS.md
~/.config/crush/CRUSH.md                              -> ~/AGENTS.md
~/.config/goose/.goosehints                           -> ~/AGENTS.md
~/.continue/rules/global.md                           -> ~/AGENTS.md
~/.codeium/windsurf/memories/global_rules.md          -> ~/AGENTS.md
```

Claude Code is the exception. Its `CLAUDE.md` supports `@path` imports, so
`~/.claude/CLAUDE.md` gets one line:

```
@/Users/you/AGENTS.md
```

Symlinks mean there is no sync step and no drift. Edit the file, every tool sees
it immediately.

`rules sync` re-creates the links. Run it after installing a new AI tool.

## 2. A hook dispatcher

`core.hooksPath` points at `~/.git-hooks`, where every hook name is a symlink to
one dispatcher:

```
~/.git-hooks/pre-commit   -> _dispatch
~/.git-hooks/commit-msg   -> _dispatch
~/.git-hooks/pre-push     -> _dispatch
```

`_dispatch` does two things in order:

```sh
name=$(basename "$0")

# 1. the policy hook, from wherever the repo was cloned
here=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
policy_dir=$(cat "$here/_policy" 2>/dev/null)
[ -n "$policy_dir" ] || policy_dir="$HOME/.config/git-policy/hooks"
policy="$policy_dir/$name"
[ -x "$policy" ] && { "$policy" "$@" || exit $?; }

# 2. the repo's own hook, if it has one
local="$(git rev-parse --git-common-dir)/hooks/$name"
[ -x "$local" ] && exec "$local" "$@"
```

The installer writes the repo's hooks directory into `~/.git-hooks/_policy`,
so the repo can be cloned anywhere. Without that file the dispatcher falls back
to `~/.config/git-policy`, which is where the README tells you to clone.

Because this lives in git config rather than in any agent, it fires no matter
which tool ran `git commit`. Claude, Codex, Cursor, a human in a terminal — all
the same.

The installer only sets this up where nothing is in the way. An existing global
hooks path, a hook file of yours or your own dispatcher is never replaced. To
use both, add the policy call above to your own hooks. `rules check` counts a
hook as active only when git will run it.

The dispatcher is also where machine-local behaviour goes. If you already have a
hook that pings a counter or sends a notification, put it above the policy call.

## 3. The approval gate

`rules edit`, `rules review`, and `rules approve` call `require_human` first.
Three signals, any one of which refuses:

**Agent environment.** A list of variables agents set:

```sh
CLAUDECODE  CLAUDE_CODE_ENTRYPOINT  CURSOR_AGENT  CODEX_SANDBOX
CODEX_SESSION_ID  VIBE_SESSION  AIDER_MODEL  GEMINI_CLI
COPILOT_AGENT  OPENCODE_AGENT  WINDSURF_AGENT  AMP_AGENT
CONTINUE_AGENT  DEVIN_AGENT
```

An agent can also self-identify with `RULES_AGENT=1`.

**Non-interactive stdin.** No TTY means no human at the keyboard.

**Content hash.** `rules check` compares the file against the hash written at the
last approval. An edit made outside the CLI shows up as `changed outside the CLI`.

### What the gate cannot do

It cannot stop an agent that runs `echo >> ~/AGENTS.md`. Nothing running as your
user can. The gate stops an agent that follows instructions, and the hash catches
the ones that do not.

That is why the third layer exists.

## 4. GitHub rulesets

Local hooks can be bypassed with `--no-verify`, and they do not apply to edits
made in the GitHub web UI. A branch ruleset does not care how the commit was
made.

```sh
./scripts/apply-github-ruleset.sh --dry-run --all
./scripts/apply-github-ruleset.sh --all
```

Creates a `protect-default-branch` ruleset requiring a PR, blocking force pushes,
and blocking branch deletion.

Note: rulesets on **private** repos need a paid GitHub plan. Public repos are
free.

## 5. The fleet

`rules fleet` is optional. It shares the rules, skills and MCP servers between devices
through one private git repo. For the rules file, each skill and each server, it
compares three versions:

| Version | What it is |
|---|---|
| base | what this device and the fleet last agreed on |
| live | what is on this device now |
| fleet | what the repo holds now |

Changed only on this device: waiting to be pushed. Changed only in the fleet:
waiting to be pulled. Changed in both: a conflict, and you pick a side. Two
versions are never blended, because nobody would have approved the result.

**Approval travels with the content.** Each device has its own signing key, made by
`ssh-keygen` and kept in its `state/` folder. A push adds three files to the repo,
next to the setup:

| File | What it holds |
|---|---|
| `approved` | a number that only goes up, the device that approved, and git's id for everything in the setup |
| `approved.sig` | that device's signature |
| `signers` | the devices that may approve, which is part of what is signed |

Each device remembers the last list and number it accepted. On a pull, a version
counts only if a device on the remembered list signed it and its number is higher.
That is why writing to the repo is not enough to:

- change the setup, because the signature no longer fits
- join the list of signers, because the list before it has to sign that change
- bring back an older setup, because its number is too low

A version that fails the check is not applied. A person on a trusted device can
look at it and approve it, which signs it.

**What this cannot do.**

- It cannot protect against someone who controls a trusted device, because that
  device can sign. `rules fleet forget` stops trusting it.
- A device that has not pulled since a `forget` still trusts the old list.
- Someone who can write to the repo can hold back updates or delete the repo.
- The first time a device joins, it relies on you comparing the codes.

The signing key has no passphrase, so a program running as your user could use it.
To add one: `ssh-keygen -p -f state/fleet.signing` in your Agent Rules folder. You
are then asked for it on every push. Background pulls do not need it.

**Background pulls.** A git repo cannot tell a device that something changed, so
each device has to look. The system scheduler runs one short pull at a time;
nothing of ours stays running. It runs without a terminal, which is also how an
agent is recognised, so it can do exactly what an agent can: apply approved
changes and nothing else.

**The device list.** Each device leaves a one-line note in the repo, under
`refs/fleet-devices/`, away from the shared setup. Each writes only its own, so
they cannot conflict.

**MCP servers.** Tools store servers in different formats, so they cannot share
one file through links the way the rules do. Each server is described once, in
`~/.agents/mcp`, and written into each tool's own config. `rules` remembers which
servers it added and only changes or removes those. Codex is the odd one out: its
own `add` command starts a browser sign-in and waits, so the entry is written to
its config file, checked by asking Codex to read it, and undone if that fails.

## The proposal flow

```
agent                    CLI                      human
  |                       |                         |
  |-- rules propose ----->|                         |
  |                       |-- writes proposal ----->|
  |<-- "waiting for you" -|                         |
  |                       |<---- rules review ------|
  |                       |---- shows diff -------->|
  |                       |<---- accept/reject -----|
  |                       |-- applies, re-hashes -->|
```

A proposal is a file in `~/.config/git-policy/proposals/`:

```
kind: section
section: Branch names
created: 2026-11-27T00:54:29Z
author: non-interactive stdin
---
Use `main` as the default branch. Never `master`.
```

`rules review` diffs the proposed content against the current section, so you see
the change rather than the request.

## Precedence

Closest file wins.

```
project/AGENTS.md   or   project/CLAUDE.md     <- wins
        ~/AGENTS.md                            <- default
```

`rules project` walks up from `$PWD` and tells you which one is in effect.
