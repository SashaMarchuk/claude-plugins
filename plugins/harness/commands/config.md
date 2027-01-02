---
description: "Configure the harness for this project and for you: flow, requirements format, autonomy and every other harness setting, and which committed config this machine uses. To prepare a repository for AI development instead, use /harness:ai-ready."
argument-hint: "[what you want to change, optional]"
---

Fit the harness to this project (H-127, H-128). The first setup is short and works almost out of the box (H-152, H-175): it offers a quick setup and a detailed one, both with detection, and the person approves the detection before it runs, because reading its results uses their tokens. A profile the project already has comes first (H-176). Write in the person's agent language (`"${CLAUDE_PLUGIN_ROOT}/bin/harness" config language`; English by default). The engine commands below all start with `"${CLAUDE_PLUGIN_ROOT}/bin/harness"`. Run them from the project's main checkout.

If `$ARGUMENTS` names one setting, change only that one: read its current value, ask about it with AskUserQuestion (recommended value first), write it only after a yes, then run step 6. Skip everything else.

## Rules of the first setup

- **The fewest questions.** A question is any prompt that waits for an answer: every AskUserQuestion question counts, and so does a question asked in plain text. A committed profile takes one question; the quick setup takes two (`Setup` and `Save`); the detailed setup takes at most six (`Setup` and five more). The only exception is what the person opens by choosing "Change something" in the Save question. Never ask a question in plain text; use AskUserQuestion, one question per call.
- **Fixed headers.** Each question has exactly one of these headers, in this order, and is about that topic only: `Setup`, `Runtime`, `Flow`, `Autonomy`, `Thresholds`, `Save`. Skip a question when the detection already gives its answer. `Setup` is always the first question. `Save` is always the last, except when the person takes a committed config in `Setup`: that path has no `Save`.
- **A recommendation for each question.** The first option is the recommended one, marked "(Recommended)", and its description says why.
- **Detection only after a yes.** Before the `Setup` answer, run only the small reads of step 1 (with a selection on this machine, also the readiness check `doctor`, which runs no model). Detection (step 3) runs only after the person chose a setup that includes it.
- **Low cost.** The detection is one engine command, `config detect`, and the readiness check `doctor`: shell commands with no model. Do not read the project's files, docs or history to guess more. If something must be read by a model, give it to a helper on the low-cost model role (`checker` in the plugin's `models.json`; name the role, never a model) when your runtime can start one, and bring back only the answer.
- **Write nothing and install nothing before the person's yes** to the `Save` question, or to "Use the committed config" in the `Setup` question. No file is moved, written or deleted, and no install command runs, even one the person has agreed to in an earlier answer.
- **Never replace a committed config.** A new config never overwrites a committed file (`.harness/config.json` or `.harness/config.<name>.json`). When `.harness/config.json` exists, the new config goes to `.harness/config.<name>.json`: propose a `<name>` of lowercase letters, digits and hyphens (for example from the person's git user name), show it in the `Save` question, and let the person change it through "Change something".
- **Never pick a flow for the person.** You recommend; the person's answer chooses.
- **Never ask what the machine shows.** With one account and one supported terminal app, ask neither about the account nor about the terminal.
- **A tracker sign is never a setting.** `config detect` names trackers it sees among the runtimes' MCP servers. Name them in the summary with what they mean; never write `tickets.source` or `tickets.repo` from a sign.
- **Never asked in a first setup:** terminal, models, agent language (`agent.language`), permission mode, worker cap, stage limits, ticket tracker, tracker labels, channels. They keep their defaults. The person changes them through "Change something" (step 5).

## 1. Before the first question (small reads)

Run `config status` (this machine's selection) and `config list` (the committed configs: `.harness/config.json` and `.harness/config.<name>.json`). When the project has a committed config, read each committed config file and run `autonomy list`, so the `Setup` question can show its values. These only read small files. Nothing else runs yet.

- **Already set up.** When `config status` shows a selection, run the plain `doctor`. If it says `verdict: ready` or `verdict: ready with notes`, tell the person the verdict and which config this machine uses, and stop. Ask nothing and write nothing. Otherwise go on.
- **A 0.6.0 config.** If a command stops because a config file has schemaVersion 1 (a 0.6.0 config), note the file and the exact `mv` command the message names, and run `autonomy migrate <that file>` (it only prints the autonomy profile the old file maps to). Do not move the file now: the move is part of the Save question. Still ask the `Setup` question, with "Detailed setup" recommended. Never edit or delete the old file.

## 2. The `Setup` question

- **The project has a committed config (H-176).** Options, at most four:
  - "Use the committed config <name> (Recommended)": the project's own profile; nothing else is asked. Its description shows the config's flow, requirements format, autonomy profile with its push, PR and merge values, and the ticket tracker it sets (`tickets.source`, `tickets.repo`; none set: GitHub issues of the `origin` remote when it is on github.com, else local tickets). A value the file leaves out comes from your user config or the shipped default (`gsd`, `openspec`, `safe`). The description says that taking it selects that config on this machine with that autonomy profile (H-036) and that tracker, and that the readiness check runs after. With several committed configs, offer the one named `config` here; the others are offered in the `Flow` question of the detailed setup.
  - "Quick setup": as below; its plan starts from the committed config's values.
  - "Detailed setup": as below.
  - "Detailed setup without detection": as below.
- **No committed config.** Options:
  - "Quick setup (Recommended)": "I check this machine and project with read-only commands (no model of their own; reading the results uses a little of your usage), then show one plan to confirm."
  - "Detailed setup": the same check, then one question per setting.
  - "Detailed setup without detection": no detection runs; each question offers the shipped default (the `gsd` flow with `openspec` requirements, autonomy `safe`), and the `Runtime` question offers Claude Code and Codex with the one this setup runs in recommended. The readiness check of the chosen plan still runs before the `Save` question, and a runtime that is missing or logged out shows there.
  - "Stop": nothing is read or written.

On "Use the committed config <name>": go to step 6 and do only item 2 (`config select <name>`, which records the approved autonomy profile, D37-FLOW-8) and the checks at its end. A saved user default never accepts a committed config; only this yes does. Do not ask about thresholds: say in the final message that `/harness:config thresholds` turns on the recommended pause at 90%.

## 3. Detection (only after the yes)

Run these read-only commands, in parallel where you can. None of them writes a file or runs a model.

- `config detect`: the committed configs with their flow, format and autonomy, this machine's selection, the user default, the runtimes on `PATH`, the flow systems in use in the project and installed for each runtime, the `openspec/` folder and CLI, the tracker the harness would use, and tracker signs among the runtimes' MCP servers.
- `config path`: where your harness user config is (it follows `HO_USER_DIR`). Read that file if it exists; a missing file is a normal case. Never read or write a user config at any other path.
- The plan check of the plan you will recommend: `doctor --flow <flow> --runtime <runtime> --profile safe`. It shows whether the runtime is logged in, whether the flow's skills are installed, the terminal backend and the remote access (`remote access: write`, `read-only` or `unknown`). When both runtimes are on `PATH`, run it for each, to learn which is logged in.
- `autonomy list` (the profiles and their push, PR and merge values), only for the detailed setup or when a profile other than `safe` is recommended.

The recommended plan (with a committed config, start from its values and change only what cannot run here):
- **Runtime:** the one this setup runs in when it is logged in (inside Codex, the `harness-config` skill, that is `codex`); else the one that is logged in. No runtime logged in: say so in one plain message with the install and login steps from the doctor output, and stop. Ask nothing and write nothing.
- **Flow:** the flow system the project already uses ("flow systems in use") when it is installed for the runtime; else the shipped `gsd` when it is installed; else `basic`, the flow that runs now. Say whether the README lists it as tested.
- **Requirements format:** `openspec` when the project has an `openspec/` folder, or with `gsd` as the shipped default; else `none`.
- **Autonomy:** `safe`: nothing leaves the machine. After a 0.6.0 config, the profile `autonomy migrate` printed.
- **Thresholds:** pause new workers at 90% of every usage window.

Then show one short summary in plain text, with no question: the runtimes and their logins, the flow systems found, the committed configs, the tracker and any tracker sign (a sign the harness cannot read needs an adapter program, README "Trackers without labels"; until then the harness uses GitHub issues or local tickets), the terminal backend, the remote access, and anything missing with its install step.

## 4. The questions

**Quick setup:** ask only the `Save` question (item 5 below), with the recommended plan in its description. "Change something" there leads to the detailed questions 1 to 4 for what the person names.

**Detailed setup:** ask questions 1 to 5, skipping any the detection answers. Without detection, recommend the shipped defaults.

1. **`Runtime`**: only when Claude Code and Codex are both present and logged in. Options: "Claude Code for every step (Recommended)" (the shipped flows run every step on the main runtime, `runtime.main` is `claude-code`), "Codex for every step" (`runtime.main` is `codex`: every session, the orchestrator included, runs in the Codex terminal UI), and "Codex for the code review step" (an own flow copied from the chosen one, with that step on `codex`; it is copied after the Save question). When this command runs inside Codex (the `harness-config` skill), recommend "Codex for every step" instead, with that reason. Never ask which account to use: the run uses the current login. Several accounts are set up later through "Change something" (`accounts.list`, `accounts.roles`).
2. **`Flow`**: the flow and the requirements format (`requirements.format`: `openspec` or `none`) in one question. Each option label names the flow, for example "gsd with OpenSpec requirements".
   - A committed config comes first, as "Use the committed config <file> (Recommended)". Its description shows that config's flow, requirements format, autonomy profile and its push, PR and merge values. Taking it selects that autonomy profile (H-036), so the `Autonomy` question is not asked.
   - Otherwise recommend the flow of the recommended plan. An untested flow is still offered, with a plain note.
   - The shipped default, `gsd` with `openspec` requirements, is always offered. When GSD is not installed for the main runtime, mark it "not installed", give its install step from the doctor output, and name the flow that runs now.
   - With `openspec` chosen and no `openspec/` folder in the project, setting OpenSpec up is an offer in the Save question, done only after a yes.
3. **`Autonomy`**: `autonomy.profile`. The first option is `safe` "(Recommended)": nothing leaves the machine. After a 0.6.0 config, recommend the profile `autonomy migrate` printed, with that reason. Offer `gated`, `draft-pr` and `full` as well, with their push, PR and merge values. The description of `full` says that its merge waits for the PR's CI checks and for a clean result from every code-review bot the repository's PR history shows; `draft-pr` leaves the merge to a person. When the plan check shows `remote access: read-only` or `unknown`, mark the profiles that push as unavailable and say why. `custom` goes through "Change something".
4. **`Thresholds`**: the usage-limit thresholds (H-110). The first option is "Pause new workers at 90% of every usage window (Recommended)", which writes `"limits": {"thresholds": {"*": {"at": 90, "action": "pause_spawns"}}}`. The other option is "No thresholds". Thresholds are switched on only after this yes.
5. **`Save`**: always last. Before you ask it, run the plan check on the chosen plan: `doctor --flow <flow> --runtime <main runtime> --profile <profile>`. Show its verdict and every missing item in the question. A plan that is not ready can still be saved, but say that a run will not start until the items are set up. The description lists the plan (runtime, flow, requirements format, autonomy profile with its push, PR and merge values, thresholds), every file this yes writes and every command it runs. In the quick setup the thresholds of the plan are part of "Save (Recommended)". Each offer below is a choice in this question, shown with its recommended value, and none of them runs before this yes:
   - moving a 0.6.0 config aside, with the exact `mv` command from the message. Recommended: yes, and it is part of every Save option, because nothing can be saved while that file is in place;
   - setting OpenSpec up (`openspec` chosen and no `openspec/` folder): `openspec init`, and, when the CLI is missing, `config openspec --yes`, which runs only the exact pinned install command that `config openspec` printed. Recommended: yes, because the person chose the `openspec` format. The install needs a separate yes that quotes that exact command: put it in its own option whose label quotes the command, such as "Save and run `<the exact command>` (Recommended)". The yes to the `openspec` format in the `Flow` question is not a yes to installing anything. You never choose a package, a version or an install method yourself, and never install the CLI any other way (no `npm`, `npx`, `brew` or other installer of your own);
   - keeping the flow choice as your user default for projects with no config (`config save-default`). Recommended: no, because it changes the start of other projects;
   - a newcomer note: copying `${CLAUDE_PLUGIN_ROOT}/templates/harness-folder-README.md` to `.harness/README.md`. Recommended: yes when the project config will be committed and that file does not exist (design D19). Do not change the project's own README.

   Options, at most four: "Save (Recommended)" with the recommended offers (its label quotes the install command when it includes the install); "Save without installing or adding anything" (the settings of the plan, thresholds included, are saved; no install runs, `openspec init` does not run and no newcomer note is added; the 0.6.0 move stays; with `openspec` chosen and the CLI missing, the format becomes `none`); "Change something" (step 5); "Stop without saving" (nothing is written).

If the person leaves the setup before the last yes, nothing is written.

## 5. Change something

Only when the person chooses it. These prompts do not count toward the question limits. Ask about each setting the person names; write nothing until the Save question is answered again. The settings:

- Autonomy: `autonomy.profile`, `custom` with every field in `autonomy.custom` (`autonomy list` describes the profiles); the "always a human" paths `autonomy.always_human_paths`.
- Permission mode: `session.permissions` (`bypass`, `auto`, `acceptEdits`, `dontAsk`), user config only. Permission prompts: `session.permission_prompts`, `off` (the default) or `analyse` (on Codex `analyse` never answers: with the default `bypass` mode Codex asks nothing, its screen data has no permission prompt shape, and a runtime with no no-tools mode is never analysed). Codex hook review: `session.bypass_hook_trust`, `true` (the default: harness Codex sessions run their hooks without Codex's review, the person's own enabled Codex hooks included) or `false` (Codex shows its hook review at every launch, and it waits for a person), user config only. Even with `true`, a session whose folders hold project Codex hooks (`.codex/hooks.json`, or a `.codex/config.toml` that names hooks) never gets the bypass: Codex shows its own hook review there, and it waits for a person. There is no approval list, because a hook can call any script in the repository.
- Limits: the worker cap `limits.workers` (default 1), `limits.heavy`, `limits.stages.<id>`, and the thresholds (90% for every window is the recommended value, H-110).
- Run end: `run.standby`, `run.on_only_human_blocked` (`wait` or `end`) and `run.on_only_review` (`end` or `wait`, default `end`).
- Runtime, accounts and terminal: `runtime.main`, `accounts.list`, `accounts.roles`, `terminal.app`, `terminal.sessions_per_tab` (iTerm2: sessions that share a tab as panes, 1 to 8, default 3). Terminal or none: `session.mode`, `terminal` (the default: every session in its own terminal tab or pane) or `headless` (no terminal window at all; every session runs through the runtime's non-interactive command and its output goes to files; only a runtime with headless data can, today Codex, not Claude Code).
- Ticket tracker (H-027): show what `tickets source` printed. `tickets.source` is `github` (the default when the project has a github.com `origin` remote), `local` (ticket files in `.harness/tickets`) or `adapter` (a tracker without labels; the adapter program is set only in the caller's environment, `HO_TICKETS_ADAPTER`, never in a config). For `github`, `tickets.repo` is `owner/name`; leave it out to use the `origin` remote's repo. Write it into the project config so every machine and session uses the same tracker. A tracker set in a committed config is used only after this machine selects that config (a fresh clone, and every committed tracker change, need a selection): run `config select <name>` for that config after the write. Run `tickets source` again to show the result.
- Agent language: `agent.language` (English by default).
- Where the config goes: the project config (`.harness/config.json`, or `.harness/config.<owner>.json` for a config named for its owner) or the user config (the file `config path` prints).
- Commands (account commands, gate commands, channels wired by a command) go in the user config only; a project config may only name their label (D37-FLOW-8).

## 6. After the yes

Do only what the Save answer chose, in this order:

1. The 0.6.0 move, with the exact `mv` command, if it was part of the yes.
2. A committed config taken: `config select <name>`. It writes `.harness/local.json`, which git ignores through the clone's local exclude file only, and records the approved autonomy profile (D37-FLOW-8). A saved user default never accepts a committed config; only the person's yes does.
3. A new config: write `.harness/config.json`, or `.harness/config.<name>.json` when `.harness/config.json` exists (never over a committed file) with `"schemaVersion": 2`, `runtime.main`, `flow.use`, `requirements.format` and `autonomy.profile`. Write no home path, user name or e-mail address into a project file. After a yes to the thresholds, write `limits.thresholds` into the user config (the file `config path` prints), never into a committed config: the limits belong to the person's own account, also when a committed config was taken. Then `config select config` (or the config's name), so the record of the approved profile matches what the person saw. For the Codex review option, `flow copy <flow> <new>` and set `"runtime": "codex"` on its code review step, then use the new flow. To use the default without writing a project config: `config select --default` (add `--flow <name>` or `--format none`).
4. OpenSpec, if chosen: `config openspec --yes`, then `openspec init`. If the install fails or the CLI is still missing, show the printed command so the person can run it later, and use `config format none`. Ask whether grilling should use the requirements (`requirements.use_in_grilling`, default true) only through "Change something".
5. The user default, if chosen: `config save-default` with the same `--flow` and `--format`.
6. The newcomer note, if chosen.

Then run `config check` and `config gate` (it prints nothing on success), and end with the readiness check: run `doctor` and show its verdict and every missing item with its install step. Tell the person which config this machine uses now, and that committing the project config lets other machines reuse it after their own short `/harness:config`.
