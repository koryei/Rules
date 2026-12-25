# Command reference

Every command, what it does, and who is allowed to run it.

## Human only

These refuse to run when they detect an agent. There is no override flag.

### `rules edit`

Edit the rules section by section, in the terminal.

Arrow keys move, enter selects. You see the current content, type the
replacement, press Ctrl-D, and get a diff before anything is written.

```
  Changes
  @@ -1 +1 @@
  -beta content
  +beta replaced

    s   save
    c   cancel
```

`rules edit --full` opens the whole file in `$EDITOR` instead.

### `rules review`

Work through pending proposals. Each one shows a diff against the current
content, so you judge the change rather than the proposal text.

```
   section     Branch names
   from        non-interactive stdin
   when        2026-11-27T00:54:29Z

  Changes
  @@ -1 +1,2 @@
  -gamma content
  +gamma rewritten
  +second line

    a   accept
    r   reject
    s   skip
    q   quit
```

### `rules approve`

Mark the current content as approved without changing it. Use this after editing
the file by hand, so `rules check` stops reporting it as changed outside the CLI.

## Agent safe

### `rules propose`

Write a change request. Never changes the rules.

```sh
rules propose --section "Branch names" < new-content.txt
rules propose --append < addition.txt
rules propose --replace --file new-rules.md
```

Writes to `~/.config/git-policy/proposals/` and prints the path. A human must run
`rules review` to accept it.

## Read only

### `rules`

The dashboard. Leads with a verdict, then a single-key menu.

### `rules show`

Print the rules file to stdout.

### `rules check`

Health check. Verifies the file exists, matches the last approval, every tool is
linked, and every hook is executable. Exits non-zero if anything is wrong.

### `rules project`

Walk up from the current directory and report which rules file wins.

```
  Agent Rules · precedence in ~/code/myproject
  ────────────────────────────────────────────

  /Users/you/code/myproject/CLAUDE.md
  /Users/you/AGENTS.md

  closest file wins
```

### `rules hooks`

Hook status and the last few blocks.

### `rules history`

The last 20 approved versions of your rules, when each was saved, and what
happened. The newest 50 are kept, on this device only.

### `rules undo [number]`

**Human only.** Shows what would change, then goes back to the version before
this one, or to the number you pick from `rules history`. If something changed the
rules without approval, it goes back to the last version you approved.

An undo is saved as a new version, so you can undo it as well.

### `rules log`

The audit trail: who proposed, who accepted, who edited.

### `rules test`

Run the hook test suite. Creates a throwaway repo and checks that each hook
actually blocks what it claims to.

### `rules path`

Print the rules file path. Useful in scripts.

## Setup

### `rules init`

Create a starter `~/AGENTS.md` if you do not have one.

### `rules sync`

Link the rules file into every supported AI tool on this machine. Run it after
installing a new one. A tool counts as installed if its command is found, or if
its settings folder has files in it. Links for tools that are not installed are
removed.

A tool that has its own rules file is left alone. See `rules import`.

### `rules update`

**Human only.** Shows what changed since your version and, if you say yes, moves
to the newest release. Only releases are installed, never unfinished work. If you
changed the Agent Rules code yourself, it is left alone.

`rules update --check` only tells you whether there is something newer. Anyone
can run it.

If your fleet was last changed by a newer version, commands on this device stop
and ask you to update first, so nothing is misread.

### `rules uninstall`

**Human only.** Removes the `rules` command, the git hooks it installed, and this
device's place in the fleet. You choose whether your AI tools keep their links to
`~/AGENTS.md`, which works without Agent Rules.

Your rules, skills, MCP servers and fleet repo stay. So does the folder you
installed from, because it holds copies of files that were replaced. Delete it
when you no longer need them.

### `rules import`

**Human only.** If you already wrote rules for a tool, this shows them and asks
what to do:

- **Add** them to the shared rules, so every tool follows them. They get their
  own section, such as "From Gemini CLI".
- **Drop** them, and use only the shared rules.
- **Skip**, and leave that file as it is.

The original is copied to the `state/imported/` folder of your Agent Rules
install before anything changes.

## Several devices

### `rules fleet`

Keeps your rules (`~/AGENTS.md`), skills (`~/.agents/skills`) and MCP servers
(`~/.agents/mcp`) the same on every device, through a private git repo. Nothing is shared until you run `init`
or `join`.

| Command | Who | What |
|---|---|---|
| `rules fleet init <repo>` | **human only** | first device: put this setup in an empty repo |
| `rules fleet join <repo>` | **human only** | every other device: get the setup |
| `rules fleet push` | **human only** | share changes made on this device |
| `rules fleet pull` | anyone | get changes made on other devices |
| `rules fleet status` | anyone | what is waiting, and how every device is doing |
| `rules fleet auto on [minutes]` | **human only** | pull in the background, every 30 minutes unless you say otherwise |
| `rules fleet auto off` | **human only** | stop pulling in the background |
| `rules fleet trust <device>` | **human only** | let another device share changes |
| `rules fleet forget <device>` | **human only** | remove a retired, lost or stolen device |
| `rules fleet leave` | **human only** | disconnect this device, keep its files |
| `rules fleet mcp` | see below | add, remove and list MCP servers |

**Trust.** Every approval is signed by the device it was made on. When you join, you
see a code for each device that may approve. Compare it with the code that
`rules fleet status` shows on that device, to be sure it is your fleet.

A device that just joined can get changes but not share them. To allow that, run
this on a device that already can, and compare codes again:

```sh
rules fleet trust homeserver
```

**A lost or stolen device.** Run `rules fleet forget <device>` on a trusted one.
From then on, your other devices refuse what it signs once they have pulled that
change. Also take away its access to the repo.

**Joining.** Where this device and the fleet differ, the fleet's version
replaces yours. You see the list and confirm first, and your files are copied to
the `state/fleet-backup/` folder of your Agent Rules install. Skills that only
this device has stay where they are.

**Removing.** If you delete a skill and push, the next pull deletes it on the
other devices too. It stays in the repo's history.

**Conflicts.** If the same skill, or the rules, changed both here and in the
fleet, `pull` changes nothing and asks you to choose:

```sh
rules fleet pull --take-fleet   # use the fleet's version, keep a copy of yours
rules fleet pull --keep-mine    # keep yours, then share it with: rules fleet push
```

**Leaving things out.** List them in `~/.agents/skills/.gitignore`. That file is
shared too, so every device leaves out the same things. Leaving out something
you already shared removes it from the other devices on their next pull.

Always left out:

- skills that are links, or git repos of their own
- `.env` files, `node_modules`, `.venv`, `__pycache__` and system clutter
- skills that exist only in `~/.claude/skills`

**Secrets.** A push stops if a file is named like a secret or contains something
shaped like a key. The check knows common formats, not every possible one.

**Other tools.** Skills that arrive are linked into `~/.claude/skills` for Claude
Code. Other tools see them if they read `~/.agents/skills`.

### `rules fleet auto`

Pulls on a timer, so a change you push reaches your other devices on its own.
Turn it on once per device. It uses the system's own scheduler: systemd on Linux,
launchd on a Mac. The shortest interval is 5 minutes.

A background pull only applies approved changes. A conflict, or a change nobody
approved, is left for you, and shows on the `rules` dashboard. Changes you make
are never pushed on their own.

- **Always-on Linux servers.** The timer normally runs only while you are logged
  in. To keep it running, run `loginctl enable-linger` once.
- **Repo access.** Nobody is there to type a password, so git has to work without
  one. On Linux, the first pull runs right away and tells you if it does not
  work. On a Mac, check `rules fleet status` after a minute.
- **After installing a new AI tool** somewhere unusual, or moving the Agent Rules
  folder, run `rules fleet auto on` again. The timer remembers where programs
  were when you turned it on.

### The device list

`rules fleet status` ends with every device in the fleet:

```
  ✓ macbook (this one)       up to date                 seen just now
  ! homeserver               2 behind                   seen 3h ago
  ! studio                   a conflict needs a choice  seen 1d ago
```

A device reports after each pull and push. "Seen" is refreshed every six hours at
most, so a few hours is normal. A device's name and the version it has are stored
in the fleet repo.

### `rules fleet mcp`

An MCP server gives your agents extra tools. Each AI tool keeps its own list of
them. This keeps one list and adds every server to Claude Code, Codex and
opencode, wherever they are installed.

| Command | Who | What |
|---|---|---|
| `rules fleet mcp` | anyone | list the servers and what they still need |
| `rules fleet mcp add <name> ...` | anyone | add a server on this device |
| `rules fleet mcp remove <name>` | anyone | remove a server from this device |
| `rules fleet mcp import` | **human only** | share servers a tool already has |
| `rules fleet mcp keys [NAME]` | **human only** | type in secret values, or change one |

```sh
rules fleet mcp add docs --url https://example.com/mcp
rules fleet mcp add tracker --url https://example.com/mcp \
  --header 'Authorization: Bearer ${TRACKER_TOKEN}'
rules fleet mcp add search --env SEARCH_KEY -- npx -y some-search-server
```

Adding and removing changes this device right away. `rules fleet push` shares it,
and other devices get it on their next `rules fleet pull`.

**Secrets.** Write a secret as `${NAME}`, or as `--env NAME` with no value. Only
the name is shared. Each device asks for the value once, with
`rules fleet mcp keys`, and keeps it in `state/fleet.keys` in your Agent Rules
install, which only your user can read. The tools need the real value to connect,
so it is also written to their own config files. A secret typed out in full is
refused, going by names such as `API_KEY` or `--token`.

**Differences between devices.** `${HOME}` becomes each device's home folder. To
limit a server, add `--only mac`, `--only linux` or `--only <device name>`. Repeat
it for more than one. `rules fleet status` shows the device name.

**Servers you already have.** `rules fleet mcp import` reads the servers in Claude
Code, Codex and opencode, and asks about each one. The ones you pick are added to
your other tools too. They keep working as they are in the tool they came from.

Values such as keys stay on this device, and only a name for them is shared.
Anything that is not plainly harmless is treated as a key, so your other devices
may ask for a value that is not a secret. A server is skipped, with the reason, if
its key is part of its address or command.

Servers you do not import are left alone, also if a shared one has the same name.

**Signing in.** Servers that use a browser sign-in need one in each tool, on each
device. The command to run is shown when the server is added.

**Editing.** Each server is a text file in `~/.agents/mcp`. Edit it, then run
`rules fleet mcp keys` or `rules fleet pull` to apply it.

**opencode** has no command to remove a server. When one goes away, `rules` tells
you what to delete from its config file.

## Environment variables

| Variable | Effect |
|---|---|
| `RULES_FILE` | Use a different rules file |
| `RULES_HOME` | Use a different install directory |
| `RULES_AGENT=1` | Self-identify as an agent, triggering the gate |
| `NO_COLOR=1` | Disable colour |
| `GIT_POLICY_ALLOW_MAIN=1` | Allow one commit on a protected branch |
| `GIT_POLICY_ALLOW_PUSH_MAIN=1` | Allow one push to a protected branch |
| `GIT_POLICY_SKIP_SECRET_SCAN=1` | Skip the secret scan for one commit or `rules fleet push` |

Force-pushing a protected branch has no override.
