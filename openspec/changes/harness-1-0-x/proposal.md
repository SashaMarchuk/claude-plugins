# Proposal

## Why

The harness plugin shipped as `1.0.0-beta.1` on 2026-11-30. An independent check before the release found that part of the change `harness-stable-beta` was not built. The owner chose to release anyway and to finish the rest at once. His words of 2026-11-30: «З того що не збудовано, щось може бути не треба. Треба це перепровалідувати на найвищому рівні … де саме агент, тобто claude code cli / codex cli, мають на це вплив і це там налаштовується, або налаштовується в GSD … Роби вже реліз, роби доробки, верифікуй та продовжуй розробку».

So the agent checked each unbuilt item again. For each one it asked: do Claude Code, Codex, GSD or GitHub already do this, or let a person set it up? Where they do, the harness item is dropped or made smaller. This change holds what is left. `harness-stable-beta` is trimmed in the same PR, so that its archive records only what `1.0.0-beta.1` really does.

Every release from now on bumps the third number: `1.0.1`, `1.0.2` and so on (owner decision 2026-11-29). The items here ship in those releases, in any order.

## What Changes

### 1. Re-validated items (agent decisions of 2026-11-30, open to the owner's veto)

Each of these changes an answer the owner gave on 2026-11-26. The agent made the change under his instruction of 2026-11-30. He can undo any of them in one line.

- **Readiness check (H-154).** It becomes the engine command `harness doctor`. It runs the existing start check under a public name, adds the few missing checks, and shows each runtime's own `doctor` output. No separate skill and no naming test. A thin command that runs it is optional.
- **Settings still fit this machine (H-151).** Every start runs `harness doctor`. A missing item stops the start. There is no machine fingerprint, no stored machine state and no `/harness:config --recheck`.
- **Short first setup (H-152).** Unchanged: the setup scans first, asks at most five questions and writes nothing before the last yes. It is prompt work in `/harness:config`.
- **Wait for the repository's automatic reviewer (H-145 to H-147).** The reviewer is one configured value, which the first setup suggests from the repository's recent pull requests. The harness no longer looks for a reviewer at every pull request. A reviewer that posts a check run is waited for by the rule the merge already uses: every check on the head commit has finished. The docs recommend two GitHub settings so a human merge is gated too.
- **Handle review comments (H-061, H-062).** Built as written. The engine check exists; a review-comments step in the shipped flows now calls it.
- **Check after each terminal action (H-148).** Exact checks only. Three more hook events give exact proof: a prompt was submitted, a dialog is waiting, the session is idle. The cheap model that reads the screen is dropped.
- **Sessions survive the terminal app (H-133, H-134).** When tmux is installed, it hosts every session; iTerm2 only shows it. If the app is hung at start, the run starts with no view and one notice names the attach command.
- **Dropped:** the confidence log by version (H-149), because with exact checks only there is no costly check left to skip. The terminal app CPU and socket count (task 16.3), because a hung app no longer stops a hosted session. Each returns if the owner vetoes the item it depends on.

### 2. Owner decisions of 2026-11-29

- **Hard stop at a limit (H-110).** A limit threshold may be set to a hard stop. The beta refused that setting; the first release after the beta runs it.
- **Setup evaluation (H-153).** An evaluation over a fixed set of machine states proves the first setup. It is built now, after the beta release, and it runs before every release.

### 3. Carried unchanged (not built in `1.0.0-beta.1`, not re-validated)

The check before the release also found smaller gaps in requirements that are otherwise built. Their text moves here unchanged, so the archive of `harness-stable-beta` does not claim them. The evaluations that D64 (what the beta release waits for) put after the release move here too, with H-124 (every notification flow checked). The agent did not re-check these against the runtimes or GitHub; that can happen when each is planned.

### 4. Follow-up issues from the release reviews

- #154: a reboot recovery resumes a step on its planned runtime, not on the main runtime.
- #155: a limit notice that comes back after a finished wait counts as a new hit.
- #158: `tickets show` and the tracker backend without labels use the ticket text that was approved at pickup.
- #159: a fix after a failed smoke test pushes again and opens a new pull request.

### 5. A/B findings (agent decisions of 2026-12-01, open to the owner's veto)

The owner asked on 2026-11-30: «провалідувати що новий плагін не працює гірше на попередній», that is, check that the new plugin does not work worse than the previous one. The agent ran the same six tickets through `0.6.0` and `1.0.0-beta.1`. The new version was slower (46 min against 8 min) and needed three human actions to end the run, against none. Three items change requirement text:
- **The run ends by itself (H-082).** A new setting `run.on_only_review`, `end` or `wait`, default `end`. When every remaining ticket waits on review or on a person, and nothing else can move, the run prints a summary, closes its sessions and ends its watch loop. `wait` keeps today's behaviour.
- **Several steps in one worker session (H-165).** Steps of one ticket that run on the same runtime and model share one session. Each step is a new instruction with its own result line and proof. A step on another runtime, model or read-only setting, and a validator step, get their own session. In the A/B run, one fresh session per step gave 22 to 26 min per ticket, against about 4 min.
- **Closing the engine's own sessions (H-135).** At run end, when the screen read of the orchestrator or the context watcher is unknown, the hook log alone can prove it idle (the hook-log part of the iTerm2 idle proof). A draft, a dialog or a running turn still holds the close.

The A/B comparison runs again before `1.0.1`, and `1.0.1` must not be worse than `0.6.0`.

### 6. home#216: release `1.0.5` (agent decisions under the owner's instruction home DECISIONS.md D90)

The owner asked the agent to validate the ten proposed harness fixes itself, decide, build them and ship them as one patch release. The spec now states what `1.0.5` does (design.md D84-1 to D84-7):
- **The validator fails only for the acceptance or a regression (H-166, H-167).** Other findings go under `Outside acceptance`. A person's scope decision on the ticket binds the validator; a comment of the login the harness shares with a solo user counts only when no session of the ticket was alive.
- **`Risk: critical` has concrete triggers (H-168).**
- **Corrective rounds without a person (H-170).** `autonomy.corrective_rounds`: `full` 3, the other shipped profiles 0.
- **Every ledger line names who wrote it (H-171).**
- **The merge waits for the reviewer's clean result on the PR head (H-169).** The minimal core of task 1.4; a reviewer that never starts holds the merge for a person, a deviation from H-146 until the review-comments step exists.
- **Session hardening (H-172 to H-174).** No model fallback after a stop signal, no other harness build on a session's PATH, path voters outside the project.

Deferred as claude-plugins issues: #193, #194, #195.

## For the owner to veto

These ten points are the agent's choices. Points 1 to 7 change an answer of 2026-11-26. Points 8 to 10 come from the A/B check (group 5); point 8 changes the answer R20.3 of 2026-11-24.

1. The check after each terminal action has no model level. So the confidence log goes too.
2. The reviewer is set once in setup, not looked for at every pull request. The fixed wait when there is no reviewer defaults to 0 seconds (see design.md D69).
3. A reviewer that posts a check run is waited for by the "all checks finished" rule. Only Codex keeps its own wait, because it posts no check run.
4. No machine fingerprint. A new runtime or account is not asked about, because the harness uses only what the selected config names.
5. tmux stays the session host. Claude Code and Codex background sessions are a later option.
6. The readiness check is the engine command plus an optional thin command, with no naming test.
7. These edits go in this spec PR to `main`, not in a code PR.
8. A run whose remaining tickets all wait on review or on a person ends by itself by default (`run.on_only_review: end`). With review and blocked tickets mixed, this setting decides, not `on_only_human_blocked`.
9. Consecutive steps on the same runtime and model share one worker session; a validator step never does.
10. At run end, the hook-log part of the iTerm2 idle proof alone can prove the orchestrator or the context watcher idle when the screen read is unknown.

## Capabilities

### New Capabilities
None. Every capability here is added by `harness-stable-beta`, which is archived first.

### Modified Capabilities
- `harness/verification`, `harness/sessions-and-liveness`, `harness/distribution-and-setup`, `harness/limits-and-resources`: the re-validated items and the owner decisions.
- `harness/intake-and-tickets`, `harness/tracker-comments`, `harness/autonomy-and-git`, `harness/flow-and-configuration`, `harness/orchestrator-workflow`, `harness/notifications`, `harness/run-lifecycle`: carried requirements, unchanged.
- `harness/run-lifecycle` (H-082) and `harness/sessions-and-liveness` (H-135, new H-165): the A/B findings of group 5.
- `harness/verification` (new H-166 to H-169, H-146), `harness/autonomy-and-git` (new H-170), `harness/run-lifecycle` (new H-171), `harness/sessions-and-liveness` (new H-172 to H-174): release `1.0.5`, group 6.

## Non-goals

- Moving sessions to Claude Code or Codex background sessions. They need a way to send a prompt from a script, and an answer to the idle stop after about an hour.
- A model reading the screen to decide anything about a terminal action.
- Detecting a review bot at every pull request.
- A stored machine fingerprint.

## Impact

- `plugins/harness/` gets the items above in patch releases `1.0.x`. Each release runs the release checklist in full (H-141).
- Archive order: `harness-stable-beta` first (task 22.3 there), then this change after its last item ships. `harness-codex-parity` stays planned after it.
- No user action is needed for this spec PR. Each code release carries its own migration note when a setting changes. The release with D80 carries one: a run now ends by itself when only review or blocked tickets remain; set `run.on_only_review: wait` to keep it open.
