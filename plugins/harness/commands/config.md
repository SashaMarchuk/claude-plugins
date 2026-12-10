---
description: "Configure the harness for this project and for you: flow, requirements format, autonomy and every other harness setting, and which committed config this machine uses. To prepare a repository for AI development instead, use /harness:ai-ready."
argument-hint: "[what you want to change, optional]"
---

Fit the harness to this project (H-127, H-128). The first setup is short (H-152): study the machine first, then ask only what you cannot find out and what the person must choose. Write in the person's agent language (`"${CLAUDE_PLUGIN_ROOT}/bin/harness" config language`; English by default). The engine commands below all start with `"${CLAUDE_PLUGIN_ROOT}/bin/harness"`. Run them from the project's main checkout.

If `$ARGUMENTS` names one setting, change only that one: read its current value, ask about it with AskUserQuestion (recommended value first), write it only after a yes, then run step 5. Skip everything else.

## Rules of the first setup

- **At most five questions.** A question is any prompt that waits for an answer: every AskUserQuestion question counts, and so does a question asked in plain text. The only exception is what the person opens by choosing "Change something" in the Save question. Never ask a question in plain text; use AskUserQuestion, one question per call.
- **Fixed headers.** Each question has exactly one of these headers, in this order, and is about that topic only: `Runtime`, `Flow`, `Autonomy`, `Thresholds`, `Save`. Skip a question when the scan already gives its answer. The Save question is always the last one.
- **A recommendation for each question.** The first option is the recommended one, marked "(Recommended)", and its description says why.
- **Write nothing and install nothing before the person's yes to the Save question.** Until then, run only the read-only commands of step 1. No file is moved, written or deleted, and no install command runs, even one the person has agreed to in an earlier answer.
- **Never pick a flow for the person.** You recommend; the person's answer chooses.
- **Never ask what the machine shows.** With one account and one supported terminal app, ask neither about the account nor about the terminal.
- **Never asked in a first setup:** terminal, models, agent language (`agent.language`), permission mode, worker cap, stage limits, tracker labels, channels. They keep their defaults. The person changes them through "Change something" (step 4).

## 1. Scan (read-only, no question)

Run these read-only commands, in parallel where you can. None of them writes a file.

- `config list` (the committed configs: `.harness/config.json` and `.harness/config.<name>.json`), `config status` (this machine's local selection) and `config path` (where your harness user config is; it follows `HO_USER_DIR`). Read that user config file if it exists; a missing file is a normal case. Never read or write a user config at any other path.
- `doctor`: the readiness check of the selected plan. It prints one verdict and every missing item with its install step. It changes nothing.
- The plan check of the default plan: `doctor --flow gsd --runtime claude-code --profile safe`. It shows whether Claude Code is present and logged in, whether the GSD skills are installed, the terminal backend, and the remote access (`remote access: write`, `read-only` or `unknown`). Run it with `--runtime codex` as well when the `codex` command exists, to learn whether Codex is logged in and has the flow's skills. On a machine with Codex and no `claude` command, run only the `--runtime codex` check.
- `flow list` (the shipped flows; the plugin README lists which are tested), and look for a flow system the person already uses (a GSD install, its skills, a `.planning/` folder).
- `tickets source`: the ticket tracker in use, its repo and where it came from (the environment, the config, the project's GitHub remote or the local default).
- `config openspec` (read-only without `--yes`): whether the OpenSpec CLI is present, or the exact pinned install command from the plugin's own data. Note whether the project has an `openspec/` folder.
- `autonomy list` (the profiles and their push, PR and merge values).
- **A 0.6.0 config.** If a command stops because a config file has schemaVersion 1 (a 0.6.0 config), note the file and the exact `mv` command the message names, and run `autonomy migrate <that file>` (it only prints the autonomy profile the old file maps to). Do not move the file now: the move is part of the Save question. Never edit or delete the old file.

Then show one short summary in plain text, with no question: the runtimes and their logins, the flow systems found, the committed configs, the terminal backend, the remote access, and anything missing with its install step.

## 2. When to ask nothing

- **Already set up.** If the plain `doctor` says `verdict: ready` or `verdict: ready with notes`, and this machine has a selection (`config status`), tell the person the verdict and which config this machine uses, and stop. Ask nothing and write nothing.
- **No runtime.** Every session, the orchestrator included, runs on the main runtime: Claude Code or Codex (`runtime.main`). A machine where both are missing or logged out cannot run the harness. Say so in one plain message with the install and login steps from the doctor output, and stop. Ask nothing and write nothing. A machine with only one of them logged in uses that one: `runtime.main` is `claude-code` or `codex` without a question.

## 3. The questions (at most five)

1. **`Runtime`**: only when Claude Code and Codex are both present and logged in. Options: "Claude Code for every step (Recommended)" (the shipped flows run every step on the main runtime, `runtime.main` is `claude-code`), "Codex for every step" (`runtime.main` is `codex`: every session, the orchestrator included, runs in the Codex terminal UI), and "Codex for the code review step" (an own flow copied from the chosen one, with that step on `codex`; it is copied after the Save question). When this command runs inside Codex (the `harness-config` skill), recommend "Codex for every step" instead, with that reason. Never ask which account to use: the run uses the current login. Several accounts are set up later through "Change something" (`accounts.list`, `accounts.roles`).
2. **`Flow`**: the flow and the requirements format (`requirements.format`: `openspec` or `none`) in one question. Each option label names the flow, for example "gsd with OpenSpec requirements".
   - A committed config comes first, as "Use the committed config <file> (Recommended)". Its description shows that config's flow, requirements format, autonomy profile and its push, PR and merge values. Taking it selects that autonomy profile (H-036), so the `Autonomy` question is not asked.
   - Otherwise recommend a flow that runs now: the flow the person already uses, if it is installed, else `basic`. Say whether the README lists it as tested; an untested flow is still offered, with a plain note.
   - The shipped default, `gsd` with `openspec` requirements, is always offered. When GSD is not installed for the main runtime, mark it "not installed", give its install step from the doctor output, and name the flow that runs now.
   - With `openspec` chosen and no `openspec/` folder in the project, setting OpenSpec up is an offer in the Save question, done only after a yes.
3. **`Autonomy`**: `autonomy.profile`. The first option is `safe` "(Recommended)": nothing leaves the machine. After a 0.6.0 config, recommend the profile `autonomy migrate` printed, with that reason. Offer `gated`, `draft-pr` and `full` as well, with their push, PR and merge values. When the plan check shows `remote access: read-only` or `unknown`, mark the profiles that push as unavailable and say why. `custom` goes through "Change something".
4. **`Thresholds`**: the usage-limit thresholds (H-110). The first option is "Pause new workers at 90% of every usage window (Recommended)", which writes `"limits": {"thresholds": {"*": {"at": 90, "action": "pause_spawns"}}}`. The other option is "No thresholds". Thresholds are switched on only after this yes.
5. **`Save`**: always last. Before you ask it, run the plan check on the chosen plan: `doctor --flow <flow> --runtime <main runtime> --profile <profile>`. Show its verdict and every missing item in the question. A plan that is not ready can still be saved, but say that a run will not start until the items are set up. The description lists every file this yes writes and every command it runs. Each offer below is a choice in this question, shown with its recommended value, and none of them runs before this yes:
   - moving a 0.6.0 config aside, with the exact `mv` command from the message. Recommended: yes, and it is part of every Save option, because nothing can be saved while that file is in place;
   - setting OpenSpec up (`openspec` chosen and no `openspec/` folder): `openspec init`, and, when the CLI is missing, `config openspec --yes`, which runs only the exact pinned install command that `config openspec` printed. Recommended: yes, because the person chose the `openspec` format. The install needs a separate yes that quotes that exact command: put it in its own option whose label quotes the command, such as "Save and run `<the exact command>` (Recommended)". The yes to the `openspec` format in the `Flow` question is not a yes to installing anything. You never choose a package, a version or an install method yourself, and never install the CLI any other way (no `npm`, `npx`, `brew` or other installer of your own);
   - keeping the flow choice as your user default for projects with no config (`config save-default`). Recommended: no, because it changes the start of other projects;
   - a newcomer note: copying `${CLAUDE_PLUGIN_ROOT}/templates/harness-folder-README.md` to `.harness/README.md`. Recommended: yes when the project config will be committed and that file does not exist (design D19). Do not change the project's own README.

   Options, at most four: "Save (Recommended)" with the recommended offers (its label quotes the install command when it includes the install); "Save without installing or adding anything" (the 0.6.0 move stays; with `openspec` chosen and the CLI missing, the format becomes `none`); "Change something" (step 4); "Stop without saving" (nothing is written).

If the person leaves the setup before the Save question is answered, nothing is written.

## 4. Change something

Only when the person chooses it. These prompts do not count toward the five. Ask about each setting the person names; write nothing until the Save question is answered again. The settings:

- Autonomy: `autonomy.profile`, `custom` with every field in `autonomy.custom` (`autonomy list` describes the profiles); the "always a human" paths `autonomy.always_human_paths`.
- Permission mode: `session.permissions` (`bypass`, `auto`, `acceptEdits`, `dontAsk`), user config only. Permission prompts: `session.permission_prompts`, `off` (the default) or `analyse` (on Codex `analyse` never answers: with the default `bypass` mode Codex asks nothing, its screen data has no permission prompt shape, and a runtime with no no-tools mode is never analysed). Codex hook review: `session.bypass_hook_trust`, `true` (the default: harness Codex sessions run their hooks without Codex's review, the person's own enabled Codex hooks included) or `false` (Codex shows its hook review at every launch, and it waits for a person), user config only. Even with `true`, a session whose folders hold project Codex hooks (`.codex/hooks.json`, or a `.codex/config.toml` that names hooks) never gets the bypass: Codex shows its own hook review there, and it waits for a person. There is no approval list, because a hook can call any script in the repository.
- Limits: the worker cap `limits.workers` (default 1), `limits.heavy`, `limits.stages.<id>`, and the thresholds (90% for every window is the recommended value, H-110).
- Run end: `run.standby`, `run.on_only_human_blocked` (`wait` or `end`) and `run.on_only_review` (`end` or `wait`, default `end`).
- Runtime, accounts and terminal: `runtime.main`, `accounts.list`, `accounts.roles`, `terminal.app`. Terminal or none: `session.mode`, `terminal` (the default: every session in its own terminal tab or pane) or `headless` (no terminal window at all; every session runs through the runtime's non-interactive command and its output goes to files; only a runtime with headless data can, today Codex, not Claude Code).
- Ticket tracker (H-027): show what `tickets source` printed. `tickets.source` is `github` (the default when the project has a github.com `origin` remote), `local` (ticket files in `.harness/tickets`) or `adapter` (a tracker without labels; the adapter program is set only in the caller's environment, `HO_TICKETS_ADAPTER`, never in a config). For `github`, `tickets.repo` is `owner/name`; leave it out to use the `origin` remote's repo. Write it into the project config so every machine and session uses the same tracker. A tracker set in a committed config is used only after this machine selects that config (a fresh clone, and every committed tracker change, need a selection): run `config select <name>` for that config after the write. Run `tickets source` again to show the result.
- Agent language: `agent.language` (English by default).
- Where the config goes: the project config (`.harness/config.json`, or `.harness/config.<owner>.json` for a config named for its owner) or the user config (the file `config path` prints).
- Commands (account commands, gate commands, channels wired by a command) go in the user config only; a project config may only name their label (D37-FLOW-8).

## 5. After the yes

Do only what the Save answer chose, in this order:

1. The 0.6.0 move, with the exact `mv` command, if it was part of the yes.
2. A committed config taken: `config select <name>`. It writes `.harness/local.json`, which git ignores through the clone's local exclude file only, and records the approved autonomy profile (D37-FLOW-8). A saved user default never accepts a committed config; only the person's yes does.
3. A new config: write `.harness/config.json` (or the file chosen in step 4) with `"schemaVersion": 2`, `runtime.main`, `flow.use`, `requirements.format` and `autonomy.profile`. Write no home path, user name or e-mail address into a project file. After a yes to the thresholds, write `limits.thresholds` into the user config (the file `config path` prints), never into a committed config: the limits belong to the person's own account, also when a committed config was taken. Then `config select config` (or the config's name), so the record of the approved profile matches what the person saw. For the Codex review option, `flow copy <flow> <new>` and set `"runtime": "codex"` on its code review step, then use the new flow. To use the default without writing a project config: `config select --default` (add `--flow <name>` or `--format none`).
4. OpenSpec, if chosen: `config openspec --yes`, then `openspec init`. If the install fails or the CLI is still missing, show the printed command so the person can run it later, and use `config format none`. Ask whether grilling should use the requirements (`requirements.use_in_grilling`, default true) only through "Change something".
5. The user default, if chosen: `config save-default` with the same `--flow` and `--format`.
6. The newcomer note, if chosen.

Then run `config check` and `config gate` (it prints nothing on success), and end with the readiness check: run `doctor` and show its verdict and every missing item with its install step. Tell the person which config this machine uses now, and that committing the project config lets other machines reuse it after their own short `/harness:config`.
