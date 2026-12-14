# Using the skills

This page is for people who **use** the skills. To add skills, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Install

Add the marketplace once, then install the plugins you want (replace `<p>` with a plugin name from the catalog in [README.md](README.md)).

| Host | Add the marketplace | Install a plugin |
|---|---|---|
| Claude Code | `claude plugin marketplace add SashaMarchuk/claude-plugins` | `claude plugin install <p>@sashamarchuk-plugins` |
| Codex | `codex plugin marketplace add SashaMarchuk/claude-plugins` | `codex plugin add <p>@sashamarchuk-plugins` |
| Claude Code, from a local clone | `claude plugin marketplace add <path-to-clone>` | `claude plugin install <p>@sashamarchuk-plugins` |
| Codex, from a local clone | `codex plugin marketplace add <path-to-clone>` | `codex plugin add <p>@sashamarchuk-plugins` |
| GitHub Copilot CLI | `copilot plugin marketplace add SashaMarchuk/claude-plugins` | `copilot plugin install <p>@sashamarchuk-plugins` |
| Antigravity, Gemini CLI, Pi | - | the commands in the install block of [README.md](README.md) |
| Any agent that reads Agent Skills (OpenCode, Cursor, Amp, Goose, Kiro, ...) | - | `npx skills add SashaMarchuk/claude-plugins --skill <s>` |
| Plain skills folder | clone the repo | `./mb export skills ~/.agents/skills` (most agents) or `~/.claude/skills` (Claude Code) |

A marketplace added from a local clone is read live from that folder: editing, switching branches in, or deleting the clone changes or breaks what is installed. Use the `owner/repo` form for a stable install.

## Use a skill

Just ask. A skill fires when your request matches its description, for example "draft a changelog entry for this fix". You can also call it by name:

- Claude Code: `/<p>:<s>`, for example `/commit-message:commit-message`
- Codex: `$<s>`, for example `$commit-message`

## Update

| Host | Command |
|---|---|
| Claude Code | `claude plugin marketplace update sashamarchuk-plugins`, then `claude plugin update <p>@sashamarchuk-plugins` |
| Codex | `codex plugin marketplace upgrade` (Git marketplaces), then `codex plugin add <p>@sashamarchuk-plugins` again (not yet verified; see [docs/base/hosts.md](docs/base/hosts.md)) |
| Plain folder | `git pull`, then `./mb export skills <dir> --force` |

Org and team policy is shipped inside each plugin, so you receive a policy change only when you update the plugin.

## Configure

Some skills are **configurable** (marked in the catalog). They read settings from small JSON files, merged from low to high priority:

1. skill defaults (shipped with the plugin)
2. org policy and 3. team policy (shipped with the plugin; can lock values)
4. project: `.sashamarchuk-plugins/config.json` in your repo (commit it to share with your team)
5. user: your personal file (path below)
6. project-local: `.sashamarchuk-plugins/config.local.json` in your repo (gitignored, just for you, and only in this checkout: another clone of the same repo has its own)

Example user file, setting the meeting-notes sections and a shared language:

```json
{
  "settings": { "language": "en" },
  "plugins": { "meeting-notes": { "settings": { "sections": ["Context", "Decisions", "Next steps"] } } }
}
```

Exact file locations on each OS:

<!-- mb:config-locations:begin -->
| Layer | macOS / Linux | Windows |
|---|---|---|
| skill-defaults | `<skill-dir>/_mb/kit.json` (`defaults`) | `<skill-dir>\_mb\kit.json` (`defaults`) |
| org | `<skill-dir>/_mb/policy/org.json` (from `policy/org.json`) | `<skill-dir>\_mb\policy\org.json` |
| team | `<skill-dir>/_mb/policy/teams/<team>.json` | `<skill-dir>\_mb\policy\teams\<team>.json` |
| project | `<repo>/.sashamarchuk-plugins/config.json` | `<repo>\.sashamarchuk-plugins\config.json` |
| user | `$XDG_CONFIG_HOME/sashamarchuk-plugins/config.json` if `XDG_CONFIG_HOME` is absolute, else `~/.config/sashamarchuk-plugins/config.json` | `%APPDATA%\sashamarchuk-plugins\config.json` |
| project-local | `<repo>/.sashamarchuk-plugins/config.local.json` (gitignored) | `<repo>\.sashamarchuk-plugins\config.local.json` (gitignored) |
<!-- mb:config-locations:end -->

`<repo>` is the top of your git repo (or the current directory outside git). Files in subdirectories are never read.

You can also just tell the skill your preference ("always use German"). It saves it to your user file. If a value is locked by policy, the skill says so and keeps the locked value.

To set a value yourself, run the command the skill uses. From a clone of this marketplace (pointer and value are a JSON pointer and a JSON value):

```sh
./mb config set <p> --layer user /language '"de"'                          # your personal file
./mb config set <p> --layer project /sections '["Summary","Decisions"]' --cwd <your-repo>   # shared with the repo
./mb config resolve <p> --cwd <your-repo>                                 # show the merged result
```

Without a clone, call the resolver that ships inside the installed skill: `node "<skill-dir>/_mb/resolve.mjs" set --plugin <p> --layer user|project|project-local <pointer> '<json>'`. A refused write (for example a locked value) changes nothing. Details: [docs/base/config.md](docs/base/config.md#writing-settings).

Values like API keys never go in these files as text. Use a reference such as `"${env:MY_TOKEN}"`.

## Permissions

A configurable skill runs one command to read its settings: `node "<skill-dir>/_mb/resolve.mjs"` (Node.js 20 or later, or `bun`). Your host may ask before running it.

| Host | To allow it without a prompt |
|---|---|
| Claude Code | Add `"Bash(node:*)"` to `permissions.allow` in your settings. For headless runs, put the prompt **first**: `claude -p "<prompt>" --allowedTools "Bash(node:*)"` (or `--allowedTools=Bash(node:*)`). `--allowedTools` takes several values, so a prompt after it is swallowed ("Input must be provided") |
| Codex | Approve the `node …/_mb/resolve.mjs` command when asked. Reading settings works in the `workspace-write` sandbox; saving a preference to your user file (outside the workspace and temp dirs) needs approval, or the skill asks to use the project-local file instead |

Without Node.js or bun, the skill follows a slower fallback (it may generate and test a small helper program, once). See [docs/base/config.md](docs/base/config.md#tiers).

## Uninstall

| Host | Command |
|---|---|
| Claude Code | `claude plugin uninstall <p>@sashamarchuk-plugins`; remove the marketplace with `claude plugin marketplace remove sashamarchuk-plugins` |
| Codex | `codex plugin remove <p>@sashamarchuk-plugins`; remove the marketplace with `codex plugin marketplace remove sashamarchuk-plugins` |
| Plain folder | delete the skill directories you exported |

Your config files are not deleted. Remove them by hand if you want.
