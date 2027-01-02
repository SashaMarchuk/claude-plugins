# Tasks

Work after the `1.0.0-beta.1` release. Each item ships in a patch release `1.0.x` (D63). Every fix is red-first: a test that fails on the current code, then the fix. Each task cites its requirement IDs and decisions.

## 1. Re-validated items (agent decisions of 2026-11-30, open to the owner's veto)

- [ ] 1.1 Readiness check: the read-only engine command `harness doctor` on top of the start check; the missing layer-1 checks (minimum runtime version, terminal backend, remote access, limits account = launch account, config validity); each runtime's own `doctor` output as notes; a GSD version that differs between runtimes as a note; an optional thin `/harness:doctor` command (H-154; D68)
- [ ] 1.2 Every start runs `harness doctor`; a missing item stops the start; a version change that passes is one log line; no fingerprint and no `--recheck` (H-151; D73)
- [ ] 1.3 Rewrite `/harness:config` scan-first: `harness doctor` and read-only probes, one summary, at most five questions, nothing written before the final save; the final save carries the reviewer suggestion (H-152; D74)
- [x] 1.4 Reviewer wait (replaced 2026-12-16 by home D141 and D153): the merge waits for every code-review bot the repository's PR history shows, read from GitHub's own objects only (a review on the head commit, a thumbs-up after the head, unresolved threads); no setting, no data file, no vendor name; 3 minutes with no history; one owner action for findings or a bot with no result after 30 minutes; `external_review: ignore` turns it off (H-145, H-146, H-147; home#290, claude-plugins#196)
- [ ] 1.5 A review-comments step in the GSD and basic flows that runs `verify reviews` after the wait of 1.4; `ask`, and `react` when the run cannot act, go to needs-review; a fix push needs a fresh validator pass (H-061, H-062; D70)
- [ ] 1.6 Add `UserPromptSubmit`, `Notification` and `PermissionRequest` to the hook log and use them as exact proof; a second exact sample for screen reads; confirm the Codex hook payloads (H-148; D71)
- [ ] 1.7 With tmux installed, `terminal.app=auto` hosts every session in the harness tmux server, and iTerm2 only opens an attach tab; an app hung at start gives a hosted run with no view, one ledger line and one notice with the attach command; run the real-terminal acceptance check again (H-133, H-134, H-142; D72)

## 2. Owner decisions of 2026-11-29

- [ ] 2.1 Hard stop at a limit threshold: accept `hard_stop` as a threshold action and run the hard stop of H-087, by message unless a variant is named; the ledger names the window and the threshold; ship it in the first release after the beta that can carry it (H-110; D77)
- [ ] 2.2 Setup evaluation: machine-state fixtures with fake runtimes, the pass criteria of D51 checked by script, one mutant per criterion, three runs per state; run it before every release and put the result in the release PR (H-153; D76)

## 3. Carried items (not built in `1.0.0-beta.1`, not re-validated)

Before each one is planned, check it the same way as group 1: does a runtime, GSD or GitHub already cover it?
- [ ] 3.1 Trackers without labels: add, step, resume, answer, unblock, done, the change watch, the answer reader and trust by account (H-005, H-019, H-021, H-025, H-028, H-031, H-033, H-034, H-035)
- [ ] 3.2 The tracker set by config, with GitHub as the default, and forwarded to every session (H-027)
- [ ] 3.3 A bot that sets the ready label is judged by the access of the person it acts for (H-008)
- [ ] 3.4 A worker's several questions become separate numbered items; a session reads labels; a failed tracker read stops the launch; a non-writer's comment is passed as untrusted data; each flow says what it writes to the ticket (H-032, H-144, H-029)
- [ ] 3.5 Full autonomy without hidden locks: the remarks fix round, a repository with no CI; a PR opened at an earlier step; the classifier that merges when sure; a production deploy step with post-deploy checks; the smoke reaction "fix"; a person's merge after a refused engine merge moves the ticket to done (H-041, H-058, H-044, H-047, H-049, H-051, H-045)
- [ ] 3.6 The Verification block lists the flow's checks and the switched-off browser check; the setup offers the verify-and-prove skill (H-054, H-059, H-060)
- [ ] 3.7 The first `run start` in a project with no `.harness` folder offers the default or uses the saved one; an unattended start raises an attention notice (H-001, H-072)
- [ ] 3.8 The agent language reaches the orchestrator, the context watcher and the readiness judge (H-077)
- [ ] 3.9 A flow step names a model role; the start check covers every role (H-150)
- [ ] 3.10 Channels wired through a connector send and read; the run start runs the connections check (H-115, H-123)
- [ ] 3.11 Sessions: an allow-list launch environment with a check after launch; a resume reads the recorded account; the continue after sleep (D42i); a check before each terminal action and "not answering" within 6 seconds by default; a hard pause that stops a busy ticket; a hard stop by message that reads a known outage; a low-cost model reader and sub-session report; reopen in the existing terminal; one ticket with no run active; only the view closes once 1.7 is built (H-136, H-139, H-088, H-132, H-084, H-087, H-090, H-092, H-083, H-135)
- [ ] 3.12 A stopped container is reported in a run so the cap is lowered; flow steps and prompts take the stage and heavy-work slots (H-106, H-107)
- [ ] 3.13 Two iTerm2 force-send trials of a queued stop message, in the release checklist; the iTerm2 check by the message route once Claude Code has one (D37-LIFECYCLE-4, D42n; H-142)

## 4. Evaluations after the release (D64)

- [ ] 4.1 About 10 more typical scenarios across flows, trackers and profiles, with an observer terminal on every step's logs (R27.10, R27.12, R27.16)
- [ ] 4.2 Flow matrix: GSD under several profiles, superpowers variants, one third-party skill collection the owner named, `custom-eval` (R16.4)
- [ ] 4.3 Grilling cases: OpenSpec on and off, each with GSD grilling and the grilling skill of that collection, plus a present `openspec/` with the setting off (R30.4, D41)
- [ ] 4.4 Every notification flow, end to end, and each confirmed (H-124; R28.10)
- [ ] 4.5 Comparison runs across flows, including review steps on Codex (R29.8, D31)

## 5. Follow-up issues from the release reviews

- [ ] 5.1 Issue #154: a reboot recovery (`run resume`) reopens a step on its planned runtime and read-only flag, not on the main runtime
- [ ] 5.2 Issue #155: a limit notice that comes back after a finished wait is a new hit; scope the match to the current episode
- [ ] 5.3 Issue #158: `tickets show` prints the ticket text bound at pickup inside a run, or says it is the live text; the backend for trackers without labels binds the text at pickup where the tracker shows edit history
- [ ] 5.4 Issue #159: after a failed smoke test, a fixed ticket whose head moved pushes again, and a new shipment keeps the old PR only while it is still open

## 6. Releases and archive

- [ ] 6.1 Each release bumps the patch number, runs the release checklist in full (H-141) and carries a migration note when a setting changes (D63)
- [ ] 6.2 When every task here is done or moved, archive with `openspec archive harness-1-0-x --yes` after its last PR merges

## 7. A/B findings (agent decisions of 2026-12-01, open to the owner's veto)

- [ ] 7.1 The setting `run.on_only_review` (`end` or `wait`, default `end`): fixed in the run's lifecycle settings at start and written to the ledger; with `end`, a run whose remaining tickets all wait on review or on a person prints one summary, writes one run-end line, closes every session and ends the watch loop; with review and blocked tickets mixed, this setting decides; `/harness:config`, the README and a migration note in the changelog (H-082; D80)
- [ ] 7.2 Several steps in one worker session: consecutive steps of one ticket on the same runtime and model go to one session as new instructions, each with its own result line and proof; another runtime, model or read-only setting, or a validator step, starts its own session; the session closes after the group's last step or when a step blocks or fails; ledger lines stay per step (H-165, H-081; D81)
- [ ] 7.3 Closing the engine's own sessions at run end: with an unknown screen read, the orchestrator and the context watcher close on hook proof (newest event `Stop`, no open tool call); a draft, a dialog or a running turn still holds the close; workers and typed instructions unchanged (H-135; D82)
- [ ] 7.4 The A/B comparison is re-run before `1.0.1` with the workload and setup of 2026-11-30 and must not be worse than `0.6.0` on any measure; a worse measure blocks the release until it is fixed or the owner accepts it; the result goes into the release PR (D83)

## 8. home#216: release `1.0.5` (agent decisions under the owner's instruction home DECISIONS.md D90)

- [x] 8.1 The validator fails only for an acceptance gap or a regression; everything else under `Outside acceptance`; a person's comments as `PERSON_COMMENTS`, of the shared login only answers recorded with `tickets answer` (H-166, H-167; D84-1)
- [x] 8.2 Concrete triggers for `Risk: critical` (H-168; D84-2)
- [x] 8.3 `autonomy.corrective_rounds` with `.auto_rounds`, the file-tree guard and the block at the limit; the ranking kind `higher` and `absent` (H-170; D84-3)
- [x] 8.4 The ledger field `actor` (H-171; D84-4)
- [x] 8.5 No model fallback after a stop signal; no other harness build on a session's PATH; the role prompts call the engine by absolute path; the path voters run outside the project (H-172, H-173, H-174; D84-6)
Deferred to claude-plugins issues, not tasks of this change: #193 (events instead of polling), #194 (ticket dependencies), #195 (follow-up tickets from `Outside acceptance` notes) (D84-7); the reviewer wait of task 1.4, an issue still to be filed (D84-5).

## 9. home#261: the first setup, quick or detailed (D85)

- [x] 9.1 `harness config detect`: read-only, no model; the committed configs with their values, the selection, the user default, the runtimes on PATH, the flow systems in use (`system.project_signs`) and installed (`system.version_paths`), the requirements folder and CLI, the tracker, and tracker signs from the runtimes' MCP files (`mcp_configs`, `trackers.json`), names only (H-175)
- [x] 9.2 `/harness:config`: the `Setup` question first; a committed config taken with one yes (H-176); the quick setup with two questions, the detailed one with at most six, and a detailed setup without detection (H-152, H-175)

## 10. No model session on a clock (home#477)

- [x] 10.1 The watch script notices a hanging orchestrator, comes back after a signal, and the context watcher session is gone (H-098, H-080; D86)
- [x] 10.2 An orchestrator with a large context is replaced by a fresh one (H-177; D86)
