# Plan: version 1.0

Goal: a stranger can install Agent Rules, trust it with their setup, update it
and remove it.

One pull request per version. Each runs on Linux and a Mac before it merges.

- [x] **0.2** Fleet sync, and every test suite on a Mac
- [x] **0.3** Installing: only link tools that are used, import rules they have
- [x] **0.4** Leaving: `rules uninstall`, `rules fleet leave`
- [x] **0.5** Updating: `rules update`, and a format version in the fleet repo, so
      an older device says "update Agent Rules" instead of reporting unapproved
      changes
- [x] **0.6** `rules undo`: go back to the previous approved rules
- [x] **0.7** Git hooks: file names with spaces, and block history from any
      install folder
- [x] **0.8** Signed approvals, so write access to the fleet repo is not enough to
      fake one
- [x] **0.9** Import MCP servers a tool already has
- [x] **1.0**, first part: website, `SECURITY.md`, a protected `main`
- [x] **1.0** released. The owner chose to release before the real-use test
- [ ] Real use on a Mac and a homeserver, through a real GitHub repo, for one to
      two weeks. Problems found become 1.0.x releases

## After 1.0

- MCP servers for Gemini CLI, goose and other tools
- Skills that exist only in `~/.claude/skills`
- Linking Cursor
- Fleets shared by a team
- Windows

---

# Done: fleet sync (0.2.0)

Goal: rules, skills and MCP servers are the same on every device a person owns,
whether that is a Mac and a homeserver or twelve machines. A change is approved
once, on one device, and the others can pull it.

## How it works

One private git repo holds the setup. Every device pushes to it and pulls from
it. Devices never talk to each other, so the number of devices does not matter.
Any git remote works: a private GitHub repo, or a bare repo on a homeserver.

```
rules fleet init <private-repo>    first device: share this setup
rules fleet join <private-repo>    every other device
rules fleet push                   share changes made here
rules fleet pull                   get changes made elsewhere
rules fleet status                 what is waiting, in each direction
```

## Decisions

- **Name:** `rules fleet`. `rules sync` already means "re-link the tools on this
  machine".
- **Opt-in:** nothing leaves a machine until a person runs `init` or `join`.
- **The unit is a whole skill.** Two devices editing different skills never
  conflict. Two devices editing the same skill, or the rules, do, and the person
  picks a side. Nothing is merged line by line, because a merged result is
  something nobody approved.
- **Approval travels.** `push` records a fingerprint of the approved content
  next to it. A device that pulls accepts matching content without asking again.
  Content without a matching fingerprint is only applied after a person reviews
  it.
- **Who can run what:** sharing, joining and picking a side in a conflict need a
  person. Pulling approved content and `status` do not.
- **Approvals are signed since 0.8.0**, with a key per device. Each device
  remembers who may approve, and only a remembered device can change that list. A
  number that only goes up stops old setups from being brought back.
- **Secrets:** a push stops if a file is named like a secret or contains
  something shaped like one. MCP entries will name the keys they need, never
  hold the values.
- **Leaving things out:** a `.gitignore` in `~/.agents/skills`. It is shared with
  the fleet, so every device leaves out the same files.
- **MCP servers are one text file each**, in `~/.agents/mcp`, so comparing,
  conflicts and approval work the same as for skills, with no JSON parser needed.
- **Values are filled in by `rules`**, not by each tool. Codex and opencode do not
  read `${NAME}` the way Claude Code does, and tools started from an app icon do
  not see variables set in a shell.
- **Codex's config file is edited directly.** `codex mcp add --url` starts a
  browser sign-in and waits for it, which would hang a pull.
- **Three tools for now.** Gemini CLI, goose, crush and the rest were not
  available to test against.
- **Background pulls use the system scheduler**, not a program that stays
  running. A repo cannot notify a device, so checking on a timer is the only way.
- **Nothing is pushed in the background.** Sharing is an approval, and an approval
  needs a person.
- **Device notes live in their own place** in the repo (`refs/fleet-devices/`), one
  per device, so they never conflict or count as a change to the setup.
- **Not shared:** a skill that is a link or its own git repo, and skills that
  live only in `~/.claude/skills`.

## Steps

- [x] PR 1: rules and skills, with manual push and pull
- [x] PR 2: MCP servers: one shared list for Claude Code, Codex and opencode,
      keys entered once per device, entries that apply to some devices only
- [x] PR 3: a background pull on a timer, and which devices are behind in
      `rules fleet status`

---

# Done: one-page website

Goal: the visitor copies the setup prompt and their agent installs Agent Rules.

## Decisions

- Hero art: pixel-art canal lock, drawn in code (no image generator was
  connected).
- The prompt checks for an existing global hooks path or install and stops to
  ask, because the installer replaces the hooks path.
- Hosting: GitHub Pages through GitHub Actions, no build step.
- Page order: prompt, approval, blocked commits, limits, closing action.

## Status

- [x] Page, painting, copy behaviour
- [x] Prompt synced into README and setup guide
- [x] Merged (PR #1) and live at https://koryei.github.io/Rules/
- [x] Installer keeps existing git hooks; prompt and docs updated (PR #3)
- [x] Docs say Cursor is not linked (PR #4)
- [x] Lock visible on laptop screens (PR #5)
- [x] Site cut to one screen: hero and prompt card only, painting behind

## Decisions on open items

- Cursor is documented, not linked: its global rules live in app settings. A
  local Cursor plugin could be added later if wanted.
- The page is one screen with no page scroll. The prompt card scrolls inside
  itself when the prompt does not fit, which is the case on phones.
