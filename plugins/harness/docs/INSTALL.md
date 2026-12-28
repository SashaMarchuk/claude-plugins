# Installing the harness

Short guide for a new user. It takes about five minutes.

## 1. Requirements

- Claude Code, logged in. With only Codex, see [Codex only](#codex-only).
- `bash`, `git` and `jq` on your PATH. jq must be 1.7 or newer (the macOS system jq is 1.7.1); an older jq is refused.
- A terminal the harness can drive: iTerm2 on macOS, or `tmux`.
- The GitHub CLI `gh`, logged in, if your tickets are GitHub issues.
- The flow system you want to run, if any. The `gsd` flow needs GSD installed; the `basic` flow needs nothing more.

## 2. Install the plugin

In Claude Code:

```
/plugin marketplace add SashaMarchuk/claude-plugins
/plugin install harness@sashamarchuk-plugins
```

Restart Claude Code, then check the engine at the Claude Code prompt:

```
! harness version
! harness selftest
```

Claude Code puts the plugin's `bin` folder on `PATH`, so `harness` works from any folder. The first line prints the version; the second prints `ISOLATION OK` when no 0.6.0 engine is in the way. When a folder on `PATH` holds 0.6.0 scripts, it prints one `ISOLATION FAIL` line per script, exits 65 and adds one `ISOLATION HINT` line per folder with a command that takes that folder off `PATH` in the current shell. A common case is the `bin` folder of an old harness version in the Claude Code plugin cache: Claude Code puts it on `PATH` while that version is enabled, a project-scope install included, and a shell or a Codex session started from that session inherits it. Uninstall that version with `/plugin` to stop it for good.

## 3. Configure a project

Open Claude Code in the project and run `/harness:config`. If the project already has a committed harness config, one yes selects it. Otherwise choose the quick setup: it checks your machine and project with read-only commands (after your yes, because reading the results uses a little of your usage) and shows one plan to confirm. It recommends a flow you already use, or the default (the `gsd` flow with OpenSpec requirements), and the autonomy profile `safe`: nothing leaves your machine. The detailed setup asks about each setting instead. It writes `.harness/local.json`, which git ignores, so your choice stays on this machine.

Optional: run `/harness:ai-ready` to prepare the repository for AI development (CLAUDE.md review, AGENTS.md link, SECURITY.md, hooks). It sets up no flow system.

## 4. Add a ticket and start a run

```
/harness:add <what you want built>
bin/harness run new
```

`/harness:add` asks until the ticket is clear, then files it. `bin/harness run new` checks your confirmed config and creates a run. `/harness:run` starts the whole unattended run in terminals; `/harness:status`, `/harness:stop` and `/harness:resume` control it. To stop a run, create the file `.harness/STOP` in the project. To report a problem with the harness, use `/harness:feedback`.

## Codex only

A person with only a Codex subscription can run the whole harness. Every session, the orchestrator included, then runs in the Codex terminal UI.

1. **Requirements.** Codex, logged in (`codex login`; check with `codex login status`). Then the same tools as above: `bash`, `git`, `jq` 1.7 or newer, iTerm2 or `tmux`, and `gh` for GitHub tickets. Claude Code is not needed. For the `gsd` flow, install GSD for Codex; the harness finds Codex skills in `~/.codex/skills` and `~/.agents/skills`.
2. **Install the plugin** in a terminal:

   ```
   codex plugin marketplace add SashaMarchuk/claude-plugins
   codex plugin add harness@sashamarchuk-plugins
   ```

   Codex copies the plugin to `~/.codex/plugins/cache/sashamarchuk-plugins/harness/<version>/` and offers its skills in every new session: `harness-config`, `harness-run`, `harness-status`, `harness-stop`, `harness-resume`, `harness-doctor`, `harness-add`, `harness-ai-ready` and `harness-feedback`. Each one calls the same engine as the Claude Code command of the same name (`plugins/harness/codex/README.md`). Checked on Codex 0.171.0: the install and the skill list. A whole run started from these skills is not checked yet.
3. **The engine on your PATH (optional).** The skills find the engine themselves. To type `harness` in a terminal too, link it: `ln -s ~/.codex/plugins/cache/sashamarchuk-plugins/harness/<version>/bin/harness ~/.local/bin/harness` (any folder on your `PATH`).
4. **Configure a project.** Open Codex in the project and ask it to configure the harness, or pick the `harness-config` skill. It asks its questions in plain text, one at a time, with the recommended answer first, and sets `runtime.main` to `codex`. Your harness user folder is `~/.config/harness` (or `~/.claude/harness` when that folder already exists; `harness config path` prints it).
5. **Start a run** with the `harness-run` skill; `harness-status`, `harness-stop` and `harness-resume` control it.

Without plugin support in your Codex, link the skills instead: clone the repository and run `ln -s <clone>/plugins/harness/skills/harness-* ~/.agents/skills/`. A linked skill follows the link to find the engine.

What differs from Claude Code: see "Codex in a terminal" in the [plugin README](../README.md). In short, harness Codex sessions run with `--dangerously-bypass-hook-trust` by default (turn it off with `"session": {"bypass_hook_trust": false}` in your user config). A project's own Codex hooks (`.codex/hooks.json`, or hooks in `.codex/config.toml`) are never run without review: a session where they exist never gets the bypass, and Codex asks you to review them in that session (a hook can call any script in the repository, so no approval by file digest is offered). For Codex usage limits, see "Subscription limits" in the plugin README. To run with no terminal window at all, set `"session": {"mode": "headless"}` (README: Headless).

## Several workers at once

The worker cap is 1 by default. To run more lanes in parallel:

1. Give the run a cap: `bin/harness run new --workers 3`, or set `limits.workers` in the project config with `/harness:config`.
2. Keep heavy work (builds, test suites, browsers) to one at a time: `limits.heavy` and `limits.stages.browser` stay 1 unless your machine has room.
3. Each worker runs on its own branch in its own git worktree, and the run merges lanes one at a time through its integration branch. There is no container isolation; if two lanes collide on a shared resource (a port, a database), lower the cap and report it with `/harness:feedback`.
4. To change the cap while the run works, use `bin/harness run workers 2` in the project folder. No session is ended: a lower cap only holds back new workers until enough slots are free.

## Joining a project that already uses the harness

See "Joining a project that already uses the harness" in the [plugin README](../README.md#joining-a-project-that-already-uses-the-harness).
