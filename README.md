# claude-plugins

Opinionated Claude Code plugins by [Sasha Marchuk](https://github.com/SashaMarchuk) — tooling for ticket management, automation, multi-agent rigor, data analysis, and account migration. Free, MIT-licensed, and open to contributions.

## Quick install — get all seven plugins

In Claude Code:

```
/plugin marketplace add SashaMarchuk/claude-plugins
/plugin install clickup@sashamarchuk-plugins
/plugin install g-event@sashamarchuk-plugins
/plugin install ultra@sashamarchuk-plugins
/plugin install ultra-analyzer@sashamarchuk-plugins
/plugin install antropic-chat-migrate@sashamarchuk-plugins
/plugin install find-call@sashamarchuk-plugins
/plugin install log-time@sashamarchuk-plugins
/reload-plugins
```

> **Marketplace name vs. GitHub source**: `SashaMarchuk/claude-plugins` (GitHub `owner/repo`) is what you pass to `marketplace add` to fetch the manifest. `sashamarchuk-plugins` is the marketplace's declared name inside `marketplace.json` — that's the suffix you use on `plugin install`. Anthropic's plugin-manifest validator rejects marketplace names that start with `claude-` or `anthropic-` (reserved for official), hence the rename.

`ultra-analyzer` and `antropic-chat-migrate` both declare `ultra` as a dependency, so they pull `ultra` in automatically on Claude Code `v2.1.110+`; on older versions the explicit install lines above fetch it. `antropic-chat-migrate` (beta) additionally uses a local Node + Playwright runtime, but only for its byte-exact copy-page verification step. `clickup` and `g-event` are independent but share `~/.claude/shared/identity.json` for user + teammate data — onboard either one first and the other inherits the roster. `find-call` (beta) is a **read-only consumer** of that same file: it never writes it, so it has no onboarding of its own — onboard `clickup` or `g-event` once and `find-call` inherits your profile + roster automatically (and works with limited name-resolution even if you skip onboarding). `log-time` (beta) is also a read-only consumer of the identity file, has its own onboarding (`/log-time:onboard`), and pairs especially well with `find-call` plus a connected calendar — call evidence is the strongest time signal it can gather.

## Install in any agent

Every plugin installs in Claude Code, Codex, GitHub Copilot CLI, Antigravity, Gemini CLI, Pi and any agent that reads Agent Skills. Commands (`/plugin:command`) work in Claude Code; in the other agents ask for the task in plain words and the matching skill fires. Plugins that keep scripts or templates outside their skill folders (antropic-chat-migrate, find-call, g-event, harness, ig-dm-export-analyzer, task-launch, ultra-analyzer) need a whole-plugin install (the Claude Code, Codex, Copilot CLI or Antigravity lines), not a single-skill copy.

<!-- mb:install:begin -->
**Claude Code**

```sh
claude plugin marketplace add SashaMarchuk/claude-plugins
claude plugin install antropic-chat-migrate@sashamarchuk-plugins
```

**Codex**

```sh
codex plugin marketplace add SashaMarchuk/claude-plugins
codex plugin add antropic-chat-migrate@sashamarchuk-plugins
```

**GitHub Copilot CLI (reads the Claude Code marketplace)**

```sh
copilot plugin marketplace add SashaMarchuk/claude-plugins
copilot plugin install antropic-chat-migrate@sashamarchuk-plugins
```

**Antigravity**

```sh
agy plugin install https://github.com/SashaMarchuk/claude-plugins/tree/main/plugins/antropic-chat-migrate
```

**Gemini CLI**

```sh
gemini skills install https://github.com/SashaMarchuk/claude-plugins --path plugins/antropic-chat-migrate/skills/apply-unit
# or, from a clone, the whole plugin as an extension: gemini extensions install ./plugins/antropic-chat-migrate
```

**Pi (every skill of the marketplace)**

```sh
pi install git:github.com/SashaMarchuk/claude-plugins
```

**Any other agent that reads Agent Skills (OpenCode, Cursor, Amp, Goose, ...)**

```sh
npx skills add SashaMarchuk/claude-plugins --skill apply-unit
# or, from a clone: ./mb export skills ~/.agents/skills   (~/.claude/skills for Claude Code)
```
<!-- mb:install:end -->

## Plugins

| Plugin | What it does |
|---|---|
| [clickup](plugins/clickup) | `/clickup:create` / `:onboard` / `:connect` / `:status` / `:workspace` / `:memory` — create and manage ClickUp tickets with enforced Connextra user stories, fuzzy list aliases, teammate auto-resolution, duplicate detection, and a two-step onboarding wizard (identity + workspace). Works over **any ClickUp transport** — the ClickUp MCP, the `clickup-cli` binary, or the raw REST API — through one configurable connection layer: first use investigates what's available, asks which transport to use, and remembers the choice (`/clickup:connect`); nothing about the transport is hardcoded. |
| [g-event](plugins/g-event) | `/g-event:schedule` / `:onboard` / `:status` / `:calendar` — create/update/cancel Google Calendar events with Google Meet. Always attaches a configurable notes bot, conflict + past-time guards, two-step onboarding (identity + calendar defaults). Shares the teammate roster with `clickup`. |
| [ultra](plugins/ultra) | `/ultra:run` / `:resume` — multi-agent analysis and review: independent workers, blind validation, a devil's advocate, debate only on real disagreement, and a closing check of the report at its sources. Levels `--low` / `--medium` (default) / `--high` / `--xhigh`; modules in any order with `--flow`, saved flows by name (`--flow=<name>`, managed by the `ultra-flow` skill); `--verdict` for calling skills. Only analyses, never changes the project. Runs only when named ("run ultra on this plan"). Verified live in Claude Code, Codex, OpenCode, Antigravity and Pi. |
| [ultra-analyzer](plugins/ultra-analyzer) *(beta)* | `/ultra-analyzer` skill set — rigorous data/corpus pipeline (discover → analyze → validate → synthesize) with resume-able state and `/ultra` gates at critical boundaries. Source-agnostic: MongoDB, filesystem, PDF, web scrapes, JSON/CSV, SQLite. **Requires the `ultra` plugin.** |
| [antropic-chat-migrate](plugins/antropic-chat-migrate) *(beta)* | `/antropic-chat-migrate:init` / `:run` / `:resume` / `:progress` / `:verify` — move your chats and projects from one Claude.ai account to another. Parse a data export (or extract live in a browser) → cheap-model value scan → you confirm what migrates → distill each kept chat into one paste-ready first message → re-create projects and seed chats. Always builds a byte-exact, self-contained copy page (the zero-tooling floor); when a pre-authenticated browser is reachable it also runs confirmation-gated automation (seed → await OK → rename → strip). Resume-able state machine with `/ultra` gates. **Requires the `ultra` plugin + local Node/Playwright.** |
| [find-call](plugins/find-call) *(beta)* | `/find-call <call>` / `:config` / `:status` — pull deep, cited context from a past Google Calendar meeting. Searches Calendar + optional transcripts (Sembly or any connected notetaker) in parallel, reads the notes-bot "Meeting Resources" block (Transcription, Meeting Notes, Video, Parent Folder), disambiguates matches, and spawns sonnet sub-agents per call for transcript-depth. Uses whatever tools are available by default; set a preferred provider per source with `:config` (always with fallback — data is retrieved by any working method), inspect with `:status`. Resolves teammate names against the shared roster. **Investigation is read-only** — never modifies Calendar, Drive, or transcripts; the only thing it writes is its own source-prefs file. |
| [log-time](plugins/log-time) *(beta)* | `/log-time [range]` / `:onboard` / `:config` / `:status` — reconstruct what you actually worked on and emit a paste-ready time-log for Redmine (or any tracker your config describes). Cross-checks whatever evidence sources you configure — calendar, task tracker, Claude Code session history, meeting transcripts, spreadsheets, any custom source you can describe in plain text — via parallel sonnet sub-agents. Behavior lives in a **free-form markdown config** (`~/.claude/log-time/config.md`): your sources, target tickets, day rules, and output style, written by a four-step skippable wizard (forced on first run — it never builds a log unconfigured) and edited any time in natural language via `:config`. **Evidence-only by default** — no fabricated hours, no assumed daily target (set an optional steady target if you always log a fixed number). Pairs well with `find-call` for transcript-depth call context. **Read-only against every source** — writes only its own config and per-run artifacts. |
| [ig-dm-export-analyzer](plugins/ig-dm-export-analyzer) *(beta)* | `/ig-dm-export-analyzer:run` — turn an Instagram "Download Your Information" export into a clean, analysable chat corpus: one JSON file per conversation plus a filterable `index.json` rollup. Repairs Meta's UTF-8-as-Latin-1 mojibake, merges `message_N.json` pagination, filters strictly by date range and excluded threads, resolves media across split text/media archives, and transcribes voice notes and video audio tracks through a configurable STT provider (Soniox cloud, local whisper.cpp, or none). Every machine transcription is labeled **four independent ways** so it can never be mistaken for typed text, and a self-consistency verifier reconciles the output against the raw export. Fully config-driven — a new export is a new config file, not a code change. **Never writes into the export**; results go to the `output.dir` you choose. |
| [harness](plugins/harness) *(beta)* | `/harness:run` / `:onboard` / `:init` / `:add` / `:status` / `:stop` / `:resume` — autonomous orchestration harness: executes your ticket queue (GitHub issues or local files) end-to-end in real terminal sessions, unattended. Deterministic bash engine; model OR-chains (`fable\|mythos\|opus`); mandatory readiness **grill gate** before any ticket runs; rate-limit **pause-not-stop** with API-timed auto-resume; graceful terminal lifecycle (never force-closes, never touches sessions it didn't start). One account by default — any switcher pluggable via one config key. GSD-flavored workers out of the box. |
| [home-todo](plugins/home-todo) *(beta)* | Say "add to home repo ..." and a TODO is saved at once as a GitHub issue in your home repo (label `todo`, optional `Due: YYYY-MM-DD` line); you get the link, questions only after the save. Chat assistants (ChatGPT, Claude apps) can write the same record from a paste-ready block. |

### Install a single plugin

Assuming `/plugin marketplace add SashaMarchuk/claude-plugins` was already run:

```
/plugin install clickup@sashamarchuk-plugins
/plugin install g-event@sashamarchuk-plugins
/plugin install ultra@sashamarchuk-plugins
/plugin install ultra-analyzer@sashamarchuk-plugins   # requires ultra
/plugin install antropic-chat-migrate@sashamarchuk-plugins   # requires ultra + Node/Playwright
/plugin install find-call@sashamarchuk-plugins        # reads (never writes) the shared identity file
/plugin install log-time@sashamarchuk-plugins         # evidence-only time-logs; pairs well with find-call
/plugin install ig-dm-export-analyzer@sashamarchuk-plugins   # Instagram DYI export to clean chat JSON
/plugin install home-todo@sashamarchuk-plugins        # quick TODO capture into your home repo
/reload-plugins
```

## Your data is preserved across updates

All user state lives **outside** the plugin directory by design, so `/plugin update` never wipes what you've collected:

| Location | Contents | Used by |
|---|---|---|
| `~/.claude/shared/identity.json` | User profile + teammate roster (name, email, `external_ids`, `active`, `last_validated_at`) — single source of truth for "who is on the team" | `clickup`, `g-event` (read+write) · `find-call` (read-only) |
| `~/.claude/clickup/{config.json, memory.md, drafts/}` | Workspace + lists + aliases + learned memory rules + idempotency drafts + the `connection` block (chosen transport — MCP / clickup-cli / REST — fallback order, and a REST token **pointer only**, never the token value) | `clickup` |
| `~/.claude/g-event/config.json` | Calendar defaults + always-include attendees (notes bot) + behavior flags | `g-event` |
| `~/.claude/find-call/config.json` *(optional)* | Per-source provider *preference* (`calendar`/`docs`/`transcripts` → `auto`/`cli`/`mcp`/`off`) — preference + fallback, not a hard pin. Absent = universal auto-detect. Written by `/find-call:config` (guarded atomic write) or hand-edited | `find-call` |
| `~/.claude/harness/config.json` + `<project>/.harness/` | User-level harness defaults (terminal, layout, accounts hook, limit policy, model chains) · project config, ticket queue, and per-run state/reports | `harness` |
| `~/.claude/log-time/{config.md, runs/}` | Free-form markdown config (evidence sources, tracker targets, day rules, output style) + per-run evidence/audit artifacts. Written by `/log-time:onboard` / `:config` (confirm-before-write) or hand-edited — it's just text | `log-time` |
| `<your-project>/.planning/ultra/<run>/` | Brief, state, worker findings, position and report per run (resume from any CLI) | `ultra` |
| `<your-project>/.planning/ultra-analyzer/<run-name>/` | Config, seeds, findings, state per analyzer run | `ultra-analyzer` |
| `<your-project>/.planning/claude-migrate/<run-name>/` | Per-run migration state, parsed chat units, value scores, distilled briefs, and the generated copy page | `antropic-chat-migrate` |

All JSON writes are atomic (`tmp + fsync + os.replace`) under `fcntl.flock` on a sentinel file, and readers preserve unknown keys — so `clickup` and `g-event` can evolve independently without stepping on each other's fields in `identity.json`.

This preservation guarantee was verified empirically — a sandboxed `rm -rf + recopy` of the plugin dir (simulating a worst-case update) left every pre-seeded user file intact.

### Migrating from the legacy user-level `create-call` skill (now published as `g-event`)

**Important**: the calendar plugin was renamed from `create-call` to `g-event` in this marketplace. If you previously installed `create-call` as a **user-level skill** at `~/.claude/skills/create-call/`, that legacy skill still **wins over the plugin** by Claude Code precedence. The rename to `g-event` doesn't change that — the legacy user-level skill is keyed on the directory name on disk, not the plugin name.

Migration steps:

1. Back up your legacy contacts (optional): `cp ~/.claude/skills/create-call/contacts.json /tmp/create-call-contacts.bak.json`
2. Remove the legacy user-level skill: `rm -rf ~/.claude/skills/create-call`
3. Install the plugin under its new name: `/plugin install g-event@sashamarchuk-plugins` (after `marketplace add SashaMarchuk/claude-plugins`)
4. Run onboarding: `/g-event:onboard`
5. The identity wizard offers (as a one-time prompt on first run if it detects a leftover legacy contacts file anywhere in common backup locations) to import your `contacts.json` entries as a thin seed into `~/.claude/shared/identity.json`.

The plugin will emit a loud banner on every invocation as long as `~/.claude/skills/create-call/` still exists, so it's hard to miss. (The banner path still points at the legacy directory — that's the shadow source, not the new plugin name.)

### Migrating from `gevent` (the calendar plugin's previous name)

**The calendar plugin was renamed `gevent` → `g-event`** (the old name collided with the well-known Python `gevent` library). A plugin rename changes the registry name, so `/plugin update` treats `g-event` as a new plugin rather than updating `gevent` in place — existing `gevent` users should reinstall:

1. Remove the old plugin: `/plugin uninstall gevent`
2. Install the new one: `/plugin install g-event@sashamarchuk-plugins`
3. `/reload-plugins`

What changes for you:

- **Commands move** `/gevent:*` → `/g-event:*` (e.g. `/gevent:schedule` → `/g-event:schedule`).
- **Your calendar config migrates automatically.** On the first `/g-event` run, the plugin's pre-flight deterministically copies a pre-existing `~/.claude/gevent/config.json` to `~/.claude/g-event/config.json` — only when the old file exists and the new one doesn't; otherwise it's a silent no-op. The old file is left in place so you can roll back; delete it once everything works.
- **Your teammate roster is untouched** — `~/.claude/shared/identity.json` is shared and does not move.
- `find-call` keeps working throughout: it reads the new config path and falls back to the legacy one when the new path is absent.

### Platform support

All plugins are tested on **macOS** and **Linux**. Windows is not currently supported — the shared-identity helper uses `fcntl.flock` for cross-process locking, which is POSIX-only, and the `ultra-analyzer` / `antropic-chat-migrate` runners use POSIX shell. `antropic-chat-migrate` additionally needs **Node 18+** and **Playwright (Chromium)** for its `verify` step (the migration itself runs without them; only byte-exact copy-page verification requires them). A Windows fallback (`msvcrt.locking`) would be a welcome PR.

### Troubleshooting install

**"Plugin `<name>` not found in any marketplace"** — the marketplace was added but you're using the wrong identifier after `@`. Inside `marketplace.json` the declared name is `sashamarchuk-plugins`. Use that:
```
/plugin install g-event@sashamarchuk-plugins
```
Not `@SashaMarchuk/claude-plugins` (that's the GitHub source, which `marketplace add` takes).

**"Failed to parse marketplace file... impersonates an official Anthropic/Claude marketplace"** — you're on an older clone from before 2026-04-23. Pull latest: the marketplace `name` field has been renamed from `claude-plugins` to `sashamarchuk-plugins`. Re-add: `/plugin marketplace remove SashaMarchuk-claude-plugins` then `/plugin marketplace add SashaMarchuk/claude-plugins`.

**After install, plugins don't show up** — run `/reload-plugins`. Claude Code caches the skill list until reload.

## Contributing / feedback

Contributions are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md) for how to file an issue, propose a plugin, or open a PR. The quickest way to help: open an [issue](https://github.com/SashaMarchuk/claude-plugins/issues) with a concrete example of what broke or what's missing.

Requirements live in [`openspec/`](openspec/) (one capability folder per plugin under `openspec/specs/<plugin>/`). The OpenSpec CLI is pinned at **1.16.0**: `npx -y @fission-ai/openspec@1.16.0 validate --all --strict`.

## Catalog

Generated by `./mb gen` from each plugin's `plugin.src.json`.

<!-- mb:catalog:begin -->
| Plugin | Skills | Description | Configurable | Host | Org policy |
|---|---|---|---|---|---|
| [antropic-chat-migrate](docs/catalog.md#antropic-chat-migrate) | `apply-unit`, `build-copy-page`, `config`, `confirm`, `distill-brief`, `extract`, `migrate-health`, `migrate-help`, `migrate-init`, `migrate-progress`, `migrate-run`, `preflight-value`, `resume`, `sink`, `source`, `synthesize-project`, `verify` | (beta) Migrate Claude.ai chats and projects to a new Claude account. | no | host-specific | - |
| [clickup](docs/catalog.md#clickup) | `clickup` | Universal /clickup skill for creating and managing ClickUp tickets with enforced quality standards — Connextra user stories, evidence-only descriptions, fuzzy list aliases, first-name teammate resolution, duplicate detection, idempotent create, and a two-step onboarding wizard. | no | host-specific | - |
| [find-call](docs/catalog.md#find-call) | `find-call` | (beta) Universal /find-call skill — pull deep, cited context from your past Google Calendar meetings. | no | host-specific | - |
| [g-event](docs/catalog.md#g-event) | `g-event` | Universal /g-event skill for scheduling, updating, and cancelling Google Calendar events with Google Meet. | no | host-specific | - |
| [harness](docs/catalog.md#harness) | `harness-add`, `harness-ai-ready`, `harness-config`, `harness-doctor`, `harness-feedback`, `harness-resume`, `harness-run`, `harness-status`, `harness-stop` | (beta) Harness Orchestrator runs agent sessions in real terminals (tmux or iTerm2) to work through your ticket queue unattended, end to end: GitHub-issue or local-file tickets with a readiness grill, configurable flows (GSD by default), an independent validator, and an engine-checked merge under an autonomy profile. | no | host-specific | - |
| [home-todo](docs/catalog.md#home-todo) | `home-todo` | (beta) Say "add to home repo ..." and the TODO is saved at once as a GitHub issue in your home repo (label todo, optional Due: YYYY-MM-DD line), then you get the link. | no | - | - |
| [ig-dm-export-analyzer](docs/catalog.md#ig-dm-export-analyzer) | `ig-dm-export-analyzer` | (beta) Turn an Instagram "Download Your Information" export into a clean, analysable chat corpus — one JSON file per conversation plus a filterable index.json rollup. | no | host-specific | - |
| [interview-handoff](docs/catalog.md#interview-handoff) | `interview-handoff` | (beta) Prepares an interview you take somewhere else, then collects the result back. | no | host-specific | - |
| [log-time](docs/catalog.md#log-time) | `log-time` | (beta) Universal /log-time skill — reconstruct what you actually worked on and produce a paste-ready time-log for Redmine (or any tracker your config describes) by cross-checking the evidence sources you configure: calendar, task tracker, Claude Code session history, meeting transcripts, spreadsheets, or any custom source you can describe in plain text. | no | host-specific | - |
| [task-launch](docs/catalog.md#task-launch) | `task-launch` | Open ONE fresh coding session for ONE in-progress task (default: Claude Code in a new iTerm2 tab — launcher and coding tool configurable), in the right folder, seeded with the task's context + related call transcripts (loaded fresh via the configured transcript loader inside that session) + any pass-through material + a rule to report back to the tracker when done. | no | host-specific | - |
| [ultra](docs/catalog.md#ultra) | `ultra`, `ultra-flow` | Multi-agent analysis and review: independent workers, blind validation, a devil's advocate, debate on real disagreement and a closing check at the sources. | yes | host-specific | - |
| [ultra-analyzer](docs/catalog.md#ultra-analyzer) | `analyze-unit`, `connector`, `connector-init`, `discover-topics`, `explore`, `health`, `help`, `init`, `list-runs`, `next`, `pause`, `progress`, `resume-run`, `run`, `scan`, `set-profile`, `synthesize-report`, `validate-finding` | Rigorous pipeline analyzer. | no | host-specific | - |
<!-- mb:catalog:end -->

## Built on open-marketplace

This repo uses [open-marketplace](https://github.com/SashaMarchuk/open-marketplace): manifests and marketplace files are generated from `plugins/<p>/plugin.src.json` by `./mb gen`, and `./mb check` validates every plugin. Base docs are in [docs/base/](docs/base/); contributor notes for this repo are in [docs/contributing.md](docs/contributing.md).

## License

MIT — see [LICENSE](LICENSE). Use it, fork it, ship your own marketplace from it.
