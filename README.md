# claude-config

A portable Claude Code setup: sub-agents, skills, a global `CLAUDE.md`, a few safe settings and
optional MCP servers. It merges into your existing `~/.claude`. It never replaces your own files,
settings or hooks. No secrets.

## What you get

| Piece | Goes to |
|---|---|
| `claude/CLAUDE.md` (delegation, plan, memory rules) | `~/.claude/CLAUDE.md` |
| `claude/agents/*.md` (implementer and research agents) | `~/.claude/agents/` |
| `claude/skills/*` | `~/.claude/skills/` |
| `agents-skills/*` (grilling, show-me, ...) | `~/.agents/skills/` |
| `claude/settings.json` (agent teams flag, effort level, auto memory) | merged into `~/.claude/settings.json` |
| `claude/hooks.optional.json` | merged as hooks, only for programs found on your machine |
| `mcp/mcp-servers.template.json` | user MCP servers, only with `--mcp` |

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/pavlo-petrychenko/claude-config/main/install.sh | bash
```

The script clones the repo to `~/.local/share/claude-config` (override with `CLAUDE_CONFIG_REPO_DIR`) and runs from there.
It needs `git` and `jq`. Run it again to update in place.

| Flag | Meaning |
|---|---|
| `--dry-run` | print every change, write nothing |
| `--yes` | no questions; a file of yours that differs is kept, and the script says so |
| `--ref <tag\|branch>` | install that version (default: newest `v*` tag, else `main`) |
| `--mcp` | also add the optional MCP servers (otherwise asked, default no) |
| `--uninstall` | remove what the script added |

How it treats your files:

- A file that does not exist is created. A file that exists and differs is not overwritten without asking
  (`--yes` keeps yours). If you accept, the old file is backed up first.
- `settings.json`: only keys you do not have are added; your values and all your hooks stay. The file is
  backed up to `settings.json.bak-claude-config-<time>` before every write. `~/.claude.json` is handled the same way.
- Paths in the templates use the placeholder `__HOME__`. The script replaces it with your home directory.
- Secrets in the MCP template stay as `${VAR}`; export them in your shell (names in `mcp/.env.example`).

### Optional by design

Some hooks and MCP servers need programs that only some machines have (`~/.local/bin/conveyor`,
local checkouts of `archflow-mcp`, `figma-cached-mcp`, `excalidash`, or `npx`). The script adds each one
only when its program exists, and prints a `!` line for each one it skips. Hooks of other tools
(cc-memory, agent-plan-review, Herdr) are installed by those tools, not here.

## With the rest of the Herdr stack

`claude-config` is an optional piece of `herdr-kit`:

```sh
npx herdr-kit
```

## Uninstall

```sh
~/.local/share/claude-config/install.sh --uninstall
```

It removes the files it installed (a file you changed afterwards is kept), its hooks, the settings keys it
added and the MCP servers it added. Your other settings stay. Backups remain next to the originals.
