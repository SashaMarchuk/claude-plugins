# Tasks

Order follows design.md, Decisions, Rebuild. Each ticket cites the requirement IDs it covers.

## 0. Before the build (attended)

- [x] 0.1 Back up the installed 0.6.0 with a diff against the repo, and verify the backup matches
- [x] 0.2 Open the requirements PR for this change, and verify `openspec validate --all --strict` passes
- [x] 0.3 Run the read-only connections check and list owner-only actions (D36, OPEN-14)
- [x] 0.4 Check that a separate config folder keeps its own plugin cache and that two marketplaces cannot share one name
- [x] 0.5 Build-time ground rules: the build session merges wave PRs into `harness/next` after an independent validator pass, a green `bash tests/run-all.sh` and a clean external review, and the only merge into `main` by the build session is the release PR (22.2; D62); the redacted field notes are on `harness/next`; `main` is protected (pull request only, admins included); a private sandbox repository exists for GitHub intake tests
  The empty leftover branch check is done: no such branch existed.
- [x] 0.6 Worker count: the plugin default and the value recommended to a new user is 1; the owner's own user configuration sets at least 5 (H-104)
- [x] 0.7 Owner item, with no agent decision: safety rules 3 to 6 stay with the owner or the project (nothing for the agent to build)

## 1. Build branch (after the owner merges the requirements PR)

- [x] 1.1 Cut and push `harness/next` from `origin/main`, in a clean clone with harness folders excluded locally
- [x] 1.2 Configure the frozen 0.6.0 as builder (lanes from `harness/next`, GSD, two workers, never push), and create labels
- [x] 1.3 Run `/gsd-new-milestone` from this change and open one issue per phase; verify `/harness:status` reads the queue
- [x] 1.4 Hold one wake assertion for the attended build session for as long as it lives, not only during builder runs (D42j)

## 2. Skeleton (attended)

- [x] 2.1 Remove the 0.6.0 engine files; add the manifest (`harness`, "Harness Orchestrator", pre-release version) and one entry script
- [x] 2.2 Add the test runner with the `PASS=<n> FAIL=<m>` line and a fake `claude`
- [x] 2.3 Add the isolation self-test; verify `bash tests/run-all.sh` and `claude plugin validate plugins/harness` pass

## 3. Config and run state (wave 1)

- [x] 3.1 Port config lookup and safe-file helpers with behaviour tests; `schemaVersion: 2`
- [x] 3.2 Add the append-only run ledger and run IDs in every marker; verify a 0.6.0 run is refused and left byte-identical
- [x] 3.3 Shipped default config (GSD flow, OpenSpec), the confirmed default in the user config, the one confirmation in the configuration skill or the start check of a project with a `.harness` folder, and the stop of an unattended start with no confirmation (H-001, H-068, H-072, H-076; D37-FLOW-4, D37-FLOW-7). Moved to harness-1-0-x: the offer at the first `run start` with no `.harness` folder, and the attention notice of an unattended start

## 4. Ticket queue (wave 1)

- [x] 4.1 Port both backends and the untrusted fence, with both hand patches and a single state label
- [x] 4.2 Verify 2, 20 and 50 parallel adds never share an ID and no report edits an older comment

## 5. Past-run mining (wave 1, no code)

- [x] 5.1 Sonnet agents mine past runs; the agent revalidates findings under D39 and proposes test scenarios by PR to `main`

## 6. Sessions (wave 2)

- [x] 6.1 Launcher, registry and graceful close against a fake `claude`; identity is process ID plus session ID
- [x] 6.2 Verify a mismatched launcher cannot be produced and close refuses another run's session
- [x] 6.3 Terminal adapter: a time limit on every call to the terminal app, no quit and no close under a busy session, and a check that a stopped process is gone (H-132, H-135, H-103; D42a, D42d; issue #40, follow-ups in issue #89). Moved to harness-1-0-x: sessions in a session host and a run that starts without the app (re-validated), and the check before each action within 6 seconds
- [x] 6.4 Account and credential variables removed at launch; the registry record with account label, folder and status; the account compared at every resume (H-136, H-139, H-090; D42e, D42h, D42k). Moved to harness-1-0-x: the allow-list environment, the check after launch, and a resume that reads the recorded account
- [x] 6.5 Verify the time limit against a stub terminal app that sleeps. Moved to harness-1-0-x: the host start within 15 seconds and a busy worker that keeps its process ID through a force-quit (re-validated), and "not answering" within 6 seconds at the default limit

## 7. Flow profiles (wave 2)

- [x] 7.1 Flow profile contract and thin role prompts; ship `gsd` and `basic`; no vendor name in engine code
- [x] 7.2 Verify both profiles render with no leftover placeholder

## 8. Minimal run loop (wave 3)

- [x] 8.1 Run loop as engine verbs; merge requires the verdict file, a clean tree and tip checks before and after
- [x] 8.2 Verify a merge without a verdict fails and a no-op merge is reported as a failure

## 9. First end-to-end slice (attended)

- [x] 9.1 One ticket to a verified merge in a throwaway repo with `--plugin-dir`; record the proof

## 10. Liveness (wave 4)

- [x] 10.1 Liveness from hooks, transcript activity and process ID, with no typing
- [x] 10.2 Verify a long silent job reads as working and a dead process as dead
- [x] 10.3 Hook time bounds, and the start check that names other hooks with no time limit (H-089; D42l; issue #46)

## 11. Screen-text handling (attended, outside the builder)

- [x] 11.1 Limit-banner recognition against saved fixtures, plus trust-dialog and password handling
- [x] 11.2 Verify a session's own prose quoting a banner does not match
- [x] 11.3 If no account reaches a limit during the final product check, leave a prepared deferred limit-banner test task; the build session may start it itself when the build account comes close to a real limit (H-113, D35)

## 12. Intake and tickets

- [x] 12.1 GitHub intake by label with the write-access check, polling script, readiness check and working brief; a note on the ticket when the readiness check ran without the tool limit (H-012; D65). Moved to harness-1-0-x: a bot that sets the label for a writer (H-008)
- [x] 12.2 Urgent ticket out of turn (GitHub), and ticket changes through comments
- [x] 12.3 Fallback trigger for trackers without labels, and the e-mail identity map. Moved to harness-1-0-x: the full backend for trackers without labels: add, step, resume, answer, unblock, done, the change watch and trust by account

## 13. Tracker comments

- [x] 13.1 Comment format with the hidden machine line, questions to humans, and answer attribution; every session reads the ticket's current comments before it starts work (H-144). Moved to harness-1-0-x: a worker's several questions as numbered items (H-032), labels and a fail-closed read in H-144, and flows that describe what they write (H-029)
- [x] 13.2 Unblock command and label cleanup, with careful dedicated tests (R10.3)

## 14. Autonomy and git

- [x] 14.1 Autonomy profiles checked by the engine at every step boundary and before push, PR, merge and deploy — including the approval record of D37-FLOW-8: the recorded fields, the compare at run start, the ranking file and the stop on a raise (H-036)
- [x] 14.2 Push to the ticket branch, draft PR after verification, merge confirmation by git, close on merge; a PR whose head moved after the validator's check goes to needs-review (H-055; D66). Moved to harness-1-0-x: a ticket reaches done when a person merges after the engine's merge was refused

## 15. Verification

- [x] 15.1 Verdict gate, test-count rule and Verification block in the PR, built from recorded results: verdict visible at once, each recorded check with its result, exceptions stated, and the same results in the ticket comment (H-053, H-054). Moved to harness-1-0-x: recording the flow's checks and the switched-off browser note (H-054, H-059)
- [x] 15.2 The engine checks for remarks (`verify remarks`) and for external review comments (`verify reviews`). Moved to harness-1-0-x: the remarks fix round, the review-comments step in the shipped flows (re-validated) and the verify-and-prove setup offer

## 16. Limits and resources

- [x] 16.1 Limits per account from status line data, in every window present, with optional per-window thresholds and actions; setup offers 90% for every window; the `hard_stop` action is not in the beta and comes in the first patch release after it (H-109, H-110, H-112; D28, D28a, D29)
- [x] 16.2 Enforced worker cap, and the engine commands for out-of-memory lowering and the heavy-work and stage slots. Moved to harness-1-0-x: a stopped container reported in a run, and flow steps and prompts that take the slots

## 17. Run lifecycle and recovery

- [x] 17.1 Soft and hard stops, and the STOP file
- [x] 17.2 Force-send of a queued stop message tested from a script before relying on `hard:message` (D37-LIFECYCLE-4); tmux proven (issue #62). Moved to harness-1-0-x: the two iTerm2 force-send trials
- [x] 17.3 Standby, end of run, automatic recovery after a crash or a reboot. Moved to harness-1-0-x: the continue after sleep (D42i)
- [x] 17.4 Outage monitor and dead-orchestrator restart in the watch script
- [x] 17.5 Typed text: the byte limit, longer text through a file, the check after a launch line, the conditions for the typed fallback, and the typed fallback on iTerm2 with the hook-log idle proof and proof of delivery (H-137, H-099, H-101; D42f, D42g, D37-SESSIONS-6; issue #64)
- [x] 17.6 Reopen from the registry after the terminal app was quit or restarted (H-088; D42h; issue #69). Moved to harness-1-0-x: the continue instruction after sleep, and the reopen under the recorded account
- [x] 17.7 One wake assertion for the whole run, bound to the watch process, and one for an attended controlling session (H-138; D42j; issue #70)

## 18. Notifications

- [x] 18.1 Channel contract with Telegram, Slack and Gmail presets, priority and fallback, for channels wired by command. Moved to harness-1-0-x: channels wired through a connector, and the connections check at run start
- [x] 18.2 Answers written back to the tracker with their author

## 19. Codex runtime

- [x] 19.1 Runtime profiles for Claude Code and Codex; review steps on Codex; start check for logins and skills

## 20. Distribution and setup

- [x] 20.1 `/harness:config` and `/harness:ai-ready`; `onboard` and `init` are one-release aliases for `/harness:config`, and `/harness:ai-ready` has no alias (D33a)
- [x] 20.2 Blind naming test for the two skill names (D33; result in D33a)
- [x] 20.3 Short install guide, "tested with" list, newcomer section and config-folder README
- [x] 20.4 `/harness:feedback`: an issue without labels in the plugin's own repository, with technical context and no private data, shown in full and sent only after a yes; verify a no sends nothing (H-140; D43)
- [x] 20.5 Release checklist file in the plugin repository: automated tests, real terminals and the main success flow (H-141, H-142, H-143)

## 20a. Owner review-page answers (2026-11-26)

- [x] 20a.4 `models.json` with the four roles for each runtime; a check or a chain names a role (H-150; D48). Moved to harness-1-0-x: a flow step that names a role, and the start check for every role
- [x] 20a.5 Offer to run printed install steps after a yes, only while the person is present; only steps from the plugin's own data or the user config; never in an unattended start; steps from repository files never offered (H-073; D49)

## 21. Evaluation programme

Before the beta release, only 21.1, 21.2 and one typical scenario of 21.3 were required, with fixes for their failures (21.8). The release checklist items 21.9 to 21.11 ran in full. The rest runs after the release (D64), in the change `harness-1-0-x`.

- [x] 21.1 Isolation self-test of the eval lane; verify the installed 0.6.0 and its data are unchanged (R27.14, R27.15)
- [x] 21.2 Clean install by the guide in a separate config folder
- [x] 21.3 One typical scenario end to end before the release; it passes when the ticket reaches the final state of the configured profile with no hand fix: done under a merge profile, needs-review on its local branch under safe (D37-DISTRIBUTION-4). Moved to harness-1-0-x: about 10 more scenarios across flows, trackers and profiles (D64)
- [x] 21.8 Fix failures at once without over-engineering, escalate big changes, and re-test shorter, up to 4 cycles (R27.11)
- [x] 21.9 Verify the main success flow works end to end, as the release checklist states it (H-143; R30.5, R27.17)
- [x] 21.10 Real-terminal acceptance before release: the iTerm2 and tmux backends run on the real app from launch to close, with the result logged (H-142; D42n; issue #78). Moved to harness-1-0-x: the two iTerm2 force-send trials of 17.2
- [x] 21.11 Run the release checklist in full and record the results for the release PR (H-141)

## 22. Release

- [x] 22.1 The build session first pushes the rollback tag `harness--v0.6.0` on the 0.6.0 commit, before the release PR; there is no 0.6.1 (D62)
- [x] 22.2 Release PR `harness/next` → `main` with version `1.0.0-beta.1`, display name, "Upgrading from 0.6.0" and the migration note; the build session merges it after every final gate passes and sends the owner one message (D62)
- [ ] 22.3 Archive with openspec archive harness-stable-beta --yes after the release PR merges
- [x] 22.4 After the release, releases go on from tickets and bugs, and each bumps the patch number (D63)

## Moved to harness-1-0-x

Not built in `1.0.0-beta.1`. Each item now lives in the change `harness-1-0-x` (decision of 2026-11-30).
- 16.3 (terminal app CPU and socket count): dropped; it returns if the session host is not built.
- 20a.1 (reviewer detection and wait): re-validated, narrowed to one configured reviewer.
- 20a.2 (check after each terminal action): re-validated, exact checks and three more hook events, no model level.
- 20a.3 (confidence log): dropped; it returns if the owner keeps the model level.
- 20a.6 (machine fingerprint and `--recheck`): re-validated, narrowed to "every start runs `harness doctor`".
- 20a.7 (scan-first setup with at most five questions): re-validated, kept.
- 20a.8 (readiness check): re-validated, narrowed to the engine command `harness doctor`.
- 20a.9 and 21.12 (setup evaluation): owner decision of 2026-11-29, built after the release.
- 21.4 to 21.7 (flow matrix, grilling cases, every notification flow, comparison runs): the evaluation that D64 put after the release.
