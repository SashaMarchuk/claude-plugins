# Design

## Context

`1.0.0-beta.1` was released on 2026-11-30 from the change `harness-stable-beta`. The independent check before the release (the validator) listed what was not built: 8 requirements and 8 tasks with no deferral, plus smaller gaps inside requirements that were otherwise built. Five of its blockers were built before the release: the machine stays awake (H-138), a hit limit waits for the reset (H-114), each step launches on its planned runtime (H-075), the approval record covers the autonomy the run uses (H-036), and an accepted ticket change reaches the work (H-022, H-023).

The owner then decided (2026-11-30, verbatim): «З того що не збудовано, щось може бути не треба. Треба це перепровалідувати на найвищому рівні … де саме агент, тобто claude code cli / codex cli, мають на це вплив і це там налаштовується, або налаштовується в GSD … Роби вже реліз, роби доробки, верифікуй та продовжуй розробку».

In plain words: some unbuilt items may not be needed. Check each one again at the highest level: where Claude Code, Codex or GSD already act on it or let a person set it up. Release now, finish the rest, verify, and keep developing.

The re-validation looked at the 8 unbuilt items. For each, it read the local help of Claude Code 2.1.332, Codex 0.164.0 and GSD 1.21.0, and the official docs of those tools and of GitHub. It gave each item one verdict:
- DROP: take it out. Nothing is built.
- NARROW: keep the goal, build less, or use what a tool already gives.
- BUILD: no tool covers it. The text stays.

The result: DROP 2, NARROW 5, BUILD 1. The work left is about 5.5 to 6.5 agent-days, down from the full answers of 2026-11-26.

## Goals / Non-Goals

**Goals**
- Build what is left of the beta, in patch releases `1.0.x`.
- Keep every item the owner answered, unless a tool he already uses covers it.
- Make every DROP and NARROW visible, so the owner can veto it in one line.

**Non-goals**
- Moving sessions into Claude Code or Codex background sessions.
- A model that reads a terminal screen to decide an action.
- Per-pull-request detection of a review bot.
- A stored machine fingerprint.

## Decisions

### Groups

- D67 — Three groups in this change. Group 1: the re-validated items, written as the re-validation record's "spec change" says. Each is an agent decision under the owner's instruction of 2026-11-30 and open to his veto. Group 2: two owner decisions of 2026-11-29, the hard stop at a limit and the setup evaluation. Group 3: the rest of what was not built in `1.0.0-beta.1`, carried from `harness-stable-beta` with its text unchanged and not re-validated. Group 1 and 2 requirements name their item or owner decision in the Source or Decided line, and D68 to D77 below give the detail. Group 3 requirements keep their original text and lines; D78 lists them (agent decision, 2026-11-30).

### Group 1: re-validated items (agent decisions of 2026-11-30, open to the owner's veto)

- D68 — Readiness check (H-154; replaces D52 of `harness-stable-beta`). The engine command `harness doctor` is read-only. It runs the existing start check (`flow preflight`) and prints one verdict with every missing item and its install step. It adds the layer-1 checks the start check lacks: the minimum runtime version, the terminal backend, remote access enough for the profile, "the account whose limits are read is the account the role launches under", and config validity. Most of these call code that already exists. For each runtime a step uses, it adds that runtime's own `doctor` output as notes (`claude doctor`, `codex doctor`), instead of checking the install again. It notes a GSD version that differs between runtimes. Not built: a separate readiness skill, its blind naming test, and layer 2 (the call form of each step on each runtime, the paid deep probe, prompt text written for the other runtime). A thin `/harness:doctor` command that runs the verb is optional. Why: the runtimes already check their own install and login (`claude auth status`, `codex login status`); nothing outside the harness checks "this flow's steps, on these runtimes, under these accounts" (re-validation item B2).
- D69 — Reviewer wait (H-145 to H-147; replaces the detection part of D44 and D45). The reviewer is one config value, `external_review.reviewer`: `none` or one bot label. The first setup suggests it once from the repository's recent pull requests, and the person confirms it in the final save (H-152). The harness does not look for a reviewer at every pull request. The wait runs before the review-comments step, and only when that step can act (`react` or `ask`, and the profile allows a push). A small data file `review-bots.json` keeps three entries (Codex, CodeRabbit, the Claude review app), each with its start sign and done sign, because Codex posts no check run and its "no findings" result is not documented. A reviewer that posts a check run (Claude Code Review, any CI reviewer) has no entry: the wait is "every check on the head commit has finished", the rule the merge already uses. The first-sign limit, the total limit, the poll interval and the round limit of D44 stay. The docs and the setup recommend two GitHub settings, so a human merge is gated too: make the reviewer's check required, and turn on "require conversation resolution". H-147 (the short wait with no reviewer) stays as a setting with default 0, so it costs nothing unless a person turns it on. `external_review.reviewer` has no `auto` value any more, so the D37-FLOW-8 raise "from `auto` to `none` or a bot label" becomes "any change of the reviewer", and the shipped ranking file (`raises.json`) is updated to match. The engine also reads `external_review` in the form the ranking file ranks, so a committed switch to `ignore` counts as a raise (a gap the validator found). Why: GitHub and the check-run reviewers already give a gate; only Codex needs the harness to wait on its sign (re-validation item B3).
- D70 — Review comments are handled in a run (H-061, H-062). Built as `harness-stable-beta` D37-VERIFICATION-5 says. The engine check `verify reviews` already holds the trust rule. The shipped flows (GSD and basic) get a review-comments step that calls it after the wait of D69. `ask`, and `react` when the run cannot act, move the ticket to needs-review. A fix push needs a fresh validator pass. GitHub's "require conversation resolution" is the recommended backstop, not the handling (re-validation item B4).
- D71 — Check after each terminal action (H-148; replaces D46). Level 1, exact: the transcript entry with the instruction ID, a hook line, the process ID, the session ID path, a screen pattern from the screen data. Level 2: a second exact sample, for screen reads only. Three more hook events go into the hook log, in `hooks/hooks.json` and the run settings: `UserPromptSubmit` (a prompt was submitted), `Notification` (a dialog waits, or the session is idle) and `PermissionRequest` (a permission dialog, at once). They are exact proof of delivery, of a waiting dialog and of an idle prompt. There is no model level. No exact proof counts as a failed check. Launch readiness keeps the rule of today: the first delivery waits for the idle screen (tmux, by colour) or the screen plus the `Stop` hook (iTerm2), and refuses otherwise. The Codex hook payloads are confirmed in the build, because the Codex event list is known only from a summary. The `checker` model role of H-150 stays, because the intake readiness judge uses it (re-validation item B5).
- D72 — Sessions survive the terminal app (H-133, H-134; D42b of `harness-stable-beta` stays, D42c narrowed). With tmux installed, `terminal.app=auto` hosts every session in the harness tmux server. The iTerm2 backend only opens a tab that runs the attach command for that run. Typing and screen reads go through tmux, which keeps colours, so the idle proof is stronger on a Mac too. When every session is hosted, a hung app touches no session. The case left is an app that is hung at start: the run starts hosted with no view, writes one ledger line and raises one notice with the attach command. The 5-minute re-check and the automatic re-open of the view are not built; the person runs the attach command. Claude Code and Codex background sessions are a later option: they would remove tmux and typing, but they need a way to send a prompt from a script and an answer to the idle stop after about an hour. The real-terminal acceptance check (H-142) runs again, because the Mac default changes (re-validation item B7).
- D73 — Start check against this machine (H-151; replaces D50). Every start runs `harness doctor` (D68). A missing item stops the start. That is the "block" class of D50. No fingerprint, no `machine.json`, no digest in `.harness/local.json`, no `/harness:config --recheck`. A runtime or flow minor version change is a note when `harness doctor` passes. The autonomy compare of D37-FLOW-8 stays as it is. A new runtime or account is not asked about, because the harness uses only what the selected config names (re-validation item B6).
- D74 — Short first setup (H-152; D51 of `harness-stable-beta` stays). `/harness:config` is rewritten scan-first: run `harness doctor` and a few read-only probes, show one summary, ask at most five questions, write nothing before the final save. The final save carries the reviewer suggestion of D69. The five-question cap is prompt text; no tool enforces it, so the setup evaluation (D76) checks it (re-validation item B6).
- D75 — Dropped items. The confidence log by version (H-149, D47, task 20a.3 of `harness-stable-beta`): with every check exact, all checks are cheap and always run, so a depth setting saves nothing. It returns if the owner keeps the model level of H-148. The terminal app CPU and socket count (task 16.3, D42m, and that scenario of H-108): with every session hosted, a hung app stops no work, so the warning has no action. It returns if D72 is not built (re-validation items B1 and task 16.3).

### Group 2: owner decisions of 2026-11-29

- D76 — Setup evaluation (H-153; D51 and D64 of `harness-stable-beta`). Built right after the beta release, with fake runtimes and machine-state fixtures in the evaluation lane (D34). It runs before every release from then on, and its result goes into the release PR. The machine states, the pass criteria, one mutant per criterion and three runs per state are as D51 lists them. States that tested the dropped fingerprint (an unattended restart with a stale fingerprint, a re-check that asks only about what changed) test instead that `harness doctor` stops or notes as D73 says (owner decision 2026-11-29).
- D77 — Hard stop at a limit (H-110; D28 of `harness-stable-beta`). The threshold action `hard_stop` is no longer refused. A threshold set to it runs the hard stop of H-087 (the hard-stop variants). With no variant named, it uses "hard stop by message", so each session can stop cleanly before any force-close. The run ledger names the window and the threshold that started it. The default variant is an agent decision. The first release after the beta carries it, `1.0.1` or the next one if `1.0.1` ships first for a fix (owner decision 2026-11-29: «hard stop comes right after the release»; release numbering D63).

### Group 3: carried unchanged

- D78 — Carried requirements. Where the validator found a gap that is still open in the released code, the requirement in `harness-stable-beta` keeps only its built part, and this change holds its full text unchanged. The evaluation programme that D64 put after the release (tasks 21.4 to 21.7, 21.12 of `harness-stable-beta`) and H-124 (every notification flow checked) move here too. None of these were re-validated against the runtimes or GitHub. When one is planned, the planner checks it the same way as group 1 (agent decision, 2026-11-30).

The carried requirements, each with the part that is not built:
- Intake and tickets: H-005 (adding a ticket from the terminal on a tracker without labels), H-008 (a bot's trigger judged by the access of the person it acts for), H-019 (watching changes outside GitHub), H-021 (a non-writer's change as a new ticket outside GitHub).
- Tracker comments: H-025 (telling the harness's own comments by account on a tracker without labels), H-027 (GitHub as the default tracker, set by config; a full tracker without labels), H-028 (step records on a tracker without labels), H-029 (each flow describes what it writes to the ticket), H-031 (unblock on a tracker without labels), H-032 (a worker's several questions as separate numbered items), H-033, H-034 and H-035 (reading and writing answers outside GitHub), H-144 (labels in what a session reads; a non-writer's comment passed as untrusted data).
- Autonomy and git: H-041 (no hidden lock under full autonomy: a remarks verdict and a repository with no CI still stop it), H-044 (a PR opening point before the validator), H-047 (the merge classifier that merges when sure), H-049 (a production deploy step and its post-deploy checks), H-051 (the smoke-test reaction "fix").
- Verification: H-054 (the block lists the flow's checks and the ones not done), H-058 (the remarks fix round), H-059 (the block notes a browser check that is switched off), H-060 (the setup offers the verify-and-prove skill).
- Flow and configuration: H-001 and H-072 (the offer at the first `run start` in a project with no `.harness` folder; the attention notice of an unattended start), H-077 (the agent language for the orchestrator, the context watcher and the readiness judge), H-150 (a flow step names a model role; the start check covers every role).
- Notifications: H-115 (channels wired through a connector send and read), H-123 (the run start runs the connections check), H-124 (every notification flow checked; deferred by D64).
- Sessions and run lifecycle: H-083 (one ticket with no run active), H-084 (a hard pause that stops a busy ticket; the soft pause of the whole ticket), H-087 (a hard stop by message that reads a known outage by itself), H-088 (the continue after sleep of D42i; the recorded account at reopen), H-090 (a low-cost model reads a session; sub-sessions reported), H-092 (reopen in the session's existing terminal), H-132 (a check before each action; "not answering" within 6 seconds by default), H-135 (only the view closes; needs D72), H-136 (an allow-list environment and a check after launch), H-139 (a resume reads the recorded account).
- Limits and setup: H-106 (a stopped container is reported in a run, so the cap is lowered), H-107 (flow steps take the stage and heavy-work slots), H-142 (the iTerm2 check by the message route, once Claude Code has one).

### Follow-up issues

- D79 — The four issues from the release reviews are tasks here, each red-first: #154, #155, #158 and #159. None changes a requirement: each fixes a case where the code does not yet meet requirement text that stands (agent decision, 2026-11-30).

### Scenarios the agent added in group 1

The record names which scenarios to keep or remove. To state the narrowed behaviour, the agent added these, each taken from the record's own "keep" or "change" text:
- H-145: "The setup suggests the reviewer", "No history study at each pull request", "A reviewer that posts a check run", "GitHub settings are recommended".
- H-148: "A launch is proven by its process", "A dialog is proven by a hook event", "An idle prompt is proven by a hook event", "A screen read is sampled twice".
- H-151: "A new runtime or account appears" (veto point 4).
- H-154: "What the check covers" (the layer-1 list of D68).
- H-110: "A hard stop with no variant named", "An immediate hard stop at a threshold".

### Either/or choices in the re-validation

The record left three choices open. The agent took the option that changes the owner's answer of 2026-11-26 the least.
- H-147 (wait with no reviewer): kept, with the default `no_reviewer_seconds` 0 instead of 30. A person can still turn the wait on. The other option: remove H-147.
- H-134, scenario "The app answers again": reworded, not removed. The harness opens no view by itself, and the person may attach. The other option: remove the scenario.
- H-151, scenario "A flow system version changed": kept, as one note line when `harness doctor` passes, instead of removing it. The other option: remove the scenario. A scenario was also added: a new runtime or account that the config does not use is not asked about (veto point 4).

## Risks / Trade-offs

- Every group-1 item overturns part of an owner answer. Mitigation: the proposal lists the seven points for his veto.
- The Codex hook payloads and the Codex "no findings" review sign are known only from summaries. Mitigation: D69 keeps a per-bot entry for Codex, and D71 confirms the hooks in the build.
- tmux as the default host on a Mac changes what users see. Mitigation: the real-terminal acceptance check runs again before that release.
- Group 3 was not re-validated. Some of it may turn out not to be needed.

## Open Questions

- None blocks the build. The owner may veto any point of the proposal's list.
