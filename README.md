# Agent Rules

One file of rules for every AI coding tool.

You write your engineering rules once. Claude Code, Codex, Gemini CLI,
Windsurf, opencode, crush, goose, Continue, and Mistral Vibe all read the same
file. Change it once and every tool follows.

Agents can propose changes. Only you can apply them.

```
  Agent Rules
  ────────────────────────────────────────────────────────────

  ✓ Everything is in order.

  ────────────────────────────────────────────────────────────
   rules       ~/AGENTS.md
   approved    163 lines · 13 sections · edited 2h ago
   tools       4/4 linked
   hooks       3 active
   proposals   none waiting
  ────────────────────────────────────────────────────────────

    e   edit the rules
    r   review proposals
    c   health check
    ?   all commands
    q   quit

  ›
```

---

## The problem

Every AI tool wants its own config file.

| Tool | File it reads |
|---|---|
| Claude Code | `~/.claude/CLAUDE.md` |
| Codex | `~/.codex/AGENTS.md` |
| Gemini CLI | `~/.gemini/GEMINI.md` |
| Windsurf | `~/.codeium/windsurf/memories/global_rules.md` |
| opencode | `~/.config/opencode/AGENTS.md` |
| crush | `~/.config/crush/CRUSH.md` |
| goose | `~/.config/goose/.goosehints` |
| Continue | `~/.continue/rules/global.md` |
| Mistral Vibe | `~/.vibe/AGENTS.md` |

Keep them in sync by hand and they drift within a week. `rules` points them all
at one file, so they cannot drift.

The second problem is quieter. An agent that finds your commit conventions
inconvenient will edit the file that defines them. `rules` makes that a two-step
process with a human in the middle.

## Install

```sh
git clone https://github.com/koryei/rules ~/.config/git-policy
~/.config/git-policy/install.sh
```

The installer links `rules` into `~/.local/bin` (usually already on your
`PATH`), creates `~/AGENTS.md` if you do not have one, and links it into every
supported AI tool it finds on your machine.

Already have rules in one of those tools? They are left alone. `rules import`
shows them to you and moves the ones you want into the shared file.

It never replaces your git setup. If git already has a global hooks path, or
`~/.git-hooks` holds hooks or a dispatcher of yours, the installer leaves them
alone and tells you which hooks are inactive. `rules hooks` shows the same.

To update, run `rules update`. It shows what changed and asks first.

To remove it again, run `rules uninstall`. It undoes the changes above and leaves
your rules, skills and MCP servers where they are.

## Use

```sh
rules
```

That is the whole interface. Press a key to do something.

## Let an AI agent set it up for you

Copy everything in the box below into any AI agent — Claude Code, Codex, Cursor,
Gemini, whatever you use.

```
Install the `rules` CLI on this machine.

1. git clone https://github.com/koryei/rules ~/.config/git-policy
2. ~/.config/git-policy/install.sh
3. rules

Show me the output of steps 2 and 3 and tell me what changed on this
machine. If `rules` is not found, run ~/.local/bin/rules.

If the folder in step 1 already exists, or the installer says it left any
git hooks alone, ask me before changing anything.

Do not edit ~/AGENTS.md directly. If you want to change the rules, run
`rules propose` and tell me a proposal is waiting for my review.
```

That is it. The agent installs it, and from then on it can only *propose* rule
changes — you approve them.

## Cursor

Cursor is not linked. Its global rules are stored in the app's settings, so the
installer has no file to point at yours. Two ways to use your rules there:

- Paste them into **Customize → Rules** as a User Rule, and paste again after
  you change them.
- Put an `AGENTS.md` in a project's root. Cursor reads it for that project.

The git hooks still run on commits Cursor makes. See Cursor's
[rules documentation](https://cursor.com/docs/rules).

## What you get

**One rules file.** `~/AGENTS.md`, linked into every tool. Edit it once.

**A human approval gate.** `rules edit`, `rules review`, and `rules approve`
refuse to run when they detect an agent. There is no flag that unlocks them.

**Git hooks that hold.** Three global hooks fire on `git commit` and `git push`,
no matter which agent ran the command:

| Hook | Blocks |
|---|---|
| `pre-commit` | commits on `main`/`master`/`develop`/`release/*`, staged secrets, credentials in the diff, files over 5MB, conflict markers, build artifacts |
| `commit-msg` | non-Conventional-Commit subjects, subjects over 72 chars, content-free messages like `wip` or `fix stuff` |
| `pre-push` | direct pushes to protected branches, force-pushes to protected branches, deleting protected branches |

**Project overrides.** A repo can put its own `AGENTS.md` or `CLAUDE.md` at the
root. Closest file wins.

```
project/AGENTS.md   or   project/CLAUDE.md     <- wins
        ~/AGENTS.md                            <- default
```

## Commands

| Command | Who | What |
|---|---|---|
| `rules` | anyone | dashboard |
| `rules edit` | **human only** | edit sections in-terminal |
| `rules review` | **human only** | accept or reject proposals |
| `rules approve` | **human only** | mark current content approved |
| `rules undo` | **human only** | go back to an earlier version of the rules |
| `rules import` | **human only** | bring in rules a tool already has |
| `rules propose` | agents | write a change request, applies nothing |
| `rules show` | anyone | print the rules |
| `rules check` | anyone | health check |
| `rules project` | anyone | which rules file wins here |
| `rules hooks` | anyone | hook status and recent blocks |
| `rules log` | anyone | audit trail |
| `rules history` | anyone | earlier versions of the rules |
| `rules test` | anyone | run the hook test suite |
| `rules sync` | anyone | re-link after installing a new tool |
| `rules init` | anyone | create a starter rules file |
| `rules update` | **human only** | move to the newest release |
| `rules uninstall` | **human only** | remove Agent Rules, keep your rules |
| `rules fleet` | see below | same rules, skills and MCP servers on every device |

Full reference: [docs/commands.md](docs/commands.md)

## More than one device

`rules fleet` keeps your rules, skills and MCP servers the same on every device
you own, through a private git repo. It is off until you turn it on.

```sh
rules fleet init git@github.com:you/my-fleet.git   # the device with your setup
rules fleet join git@github.com:you/my-fleet.git   # every other device
```

After that, `rules fleet push` shares a change and `rules fleet pull` fetches it.
Run `rules fleet auto on` to pull in the background, and `rules fleet status` to
see which devices are behind.
You approve a change once, when you push it, and the other devices accept it.
It works the same with two devices or twenty.

Approvals are signed. A device only accepts changes that a device you trust has
approved, so someone who gets into the repo cannot change your machines. A new
device can get changes right away. To let it share changes too, run
`rules fleet trust <device>` on one that already can.

MCP servers are added once, for every tool and device:

```sh
rules fleet mcp add docs --url https://example.com/mcp
rules fleet mcp add search --env SEARCH_KEY -- npx -y some-search-server
```

This covers Claude Code, Codex and opencode. Already have servers in one of them?
`rules fleet mcp import` goes through them and shares the ones you pick. Keys are
never shared: each device asks for its own with `rules fleet mcp keys`.

Use a **private** repo: whoever can read it can read everything else in it. A
push stops if a file looks like it holds a password or key.

Details: [docs/commands.md](docs/commands.md#rules-fleet)

## Editing

`rules edit` is a section picker. Arrow keys to move, enter to select. You see
the current content, type the replacement, press Ctrl-D, and get a diff before
anything is written.

```
  Changes
  @@ -1 +1 @@
  -beta content
  +beta replaced

    s   save
    c   cancel
```

## Honest limits

The approval gate stops an agent that follows instructions. It does not stop one
that runs `echo >> ~/AGENTS.md` directly — nothing running as your user can.

What it does give you is **detection**. `rules check` compares the file against
the hash recorded at your last approval, so an edit made outside the CLI shows up
as `changed outside the CLI`. `rules log` records who did what.

For the layer that cannot be bypassed at all, use GitHub rulesets:

```sh
./scripts/apply-github-ruleset.sh --dry-run --all
./scripts/apply-github-ruleset.sh --all
```

Found a security problem? See [SECURITY.md](SECURITY.md).

## Requirements

- macOS or Linux
- `bash` 3.2 or newer (the version macOS ships)
- `git`
- `ssh-keygen` for `rules fleet` (part of OpenSSH, which macOS and most Linux
  systems have)
- No other dependencies

## Layout

```
bin/rules                    the CLI
bin/tools.sh                 the supported AI tools
bin/sync-agent-rules.sh      link the rules into each of them
bin/history.sh               rules history and rules undo
bin/import.sh                rules import
bin/update.sh                rules update
bin/uninstall.sh             rules uninstall
bin/fleet.sh                 rules fleet: share the setup between devices
bin/fleet-mcp.sh             rules fleet mcp: one list of MCP servers
bin/fleet-mcp-import.sh      rules fleet mcp import
bin/fleet-auto.sh            rules fleet auto: background pulls
bin/fleet-devices.sh         how every device is doing
bin/fleet-trust.sh           signed approvals
hooks/_dispatch              git hook dispatcher
hooks/pre-commit             policy hooks
hooks/commit-msg
hooks/pre-push
scripts/apply-github-ruleset.sh   GitHub-side enforcement
test/run.sh                  hook test suite
test/install.sh              installer tests
test/tools.sh                tool detection and import tests
test/update.sh               update tests
test/history.sh              history and undo tests
test/fleet.sh                fleet tests
test/fleet-trust.sh          signed approval tests
test/fleet-mcp.sh            MCP server tests
test/fleet-mcp-import.sh     MCP import tests
test/fleet-auto.sh           background pull and device list tests
examples/AGENTS.md           a starter rules file
docs/                        longer explanations
```

## License

MIT. Free for everyone, forever.
