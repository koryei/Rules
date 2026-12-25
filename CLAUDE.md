# Agent Rules

Project context. This file adds context only and overrides none of the global
agent rules.

- One rules file for every AI coding tool, with human approval to change it.
  Bash CLI in `bin/rules`, git hooks in `hooks/`, installer in `install.sh`.
- GitHub: `koryei/Rules`. Website: https://koryei.github.io/Rules/
- Local checkout folder is named `Agent Rules`. The command stays `rules`.
- Website is static files in `site/`, deployed by
  `.github/workflows/pages.yml` when `site/` changes on `main`.
- The setup prompt exists in three places that must say the same thing:
  `site/index.html`, `README.md`, `docs/agent-setup.md`.
- The site is one screen: nav, hero, prompt card, painting behind. The page
  never scrolls; the card scrolls inside itself when the prompt does not fit.
  Check any layout change at phone, tablet, laptop and landscape sizes.
- The supported AI tools are listed once, in `bin/tools.sh`. Only tools found on
  the machine are linked. `bin/import.sh` brings in rules they already have
  and `bin/uninstall.sh` undoes the installer.
- Releases are git tags. `bin/update.sh` installs the newest one, so a release
  needs a matching `VERSION` in `bin/rules` and an entry in `CHANGELOG.md`.
- Every approval goes through `mark_approved` in `bin/history.sh`, which also
  saves the version that `rules undo` can go back to.
- `rules fleet` (`bin/fleet.sh`) shares rules, skills and MCP servers between
  devices through a private git repo. MCP servers (`bin/fleet-mcp.sh`) are
  written into Claude Code, Codex and opencode. `bin/fleet-auto.sh` pulls on a
  timer and `bin/fleet-devices.sh` lists how each device is doing. Approvals
  are signed and checked in `bin/fleet-trust.sh`; change that file with care. Decisions are
  in `PLAN.md`.
- Tests: `test/run.sh` (hooks), `test/install.sh` (installer),
  `test/tools.sh` (tools and import), `test/update.sh`,
  `test/history.sh` and `test/fleet*.sh` (fleet). Shared helpers
  are in `test/lib.sh`. Product and
  design notes: `PRODUCT.md`, `DESIGN.md`.
