# Release checklist — Harness Orchestrator

Run this list in full before every release of the harness plugin (H-141). The requirement text is in `openspec/changes/harness-stable-beta/specs/harness/distribution-and-setup/spec.md` (H-141, H-142, H-143 and H-153) and in its `design.md` (D64); this file only says how to run each item and where to record it.

Rules:

- Every item passes, or the release is not published.
- A failed item is fixed at its cause, then run again from the start of that item.
- A skipped item counts as not passed. "Ran against a fake" counts as skipped for items 2 and 3.
- Record every result as you go, in the release record (see [Recording the results](#recording-the-results)). Never fill a result in advance.

Run everything from the repository root of a clean clone of the release head, unless an item says otherwise. Write down the head SHA first: `git rev-parse HEAD`.

## 1. Automated tests

| # | What | How to run | Passes when |
|---|---|---|---|
| 1.1 | Whole suite, all plugins | `bash tests/run-all.sh` | the last line shows `FAIL=0` |
| 1.2 | Harness suite on the oldest supported jq (1.7.1, the macOS system jq) | `HO_TEST_JQ=/usr/bin/jq bash plugins/harness/tests/run.sh` | `harness tests: ... FAIL=0` |
| 1.3 | Harness suite on the newest supported jq (1.8.x) | `HO_TEST_JQ=<absolute path of jq 1.8> bash plugins/harness/tests/run.sh` | `harness tests: ... FAIL=0` |
| 1.4 | Spec is valid | `openspec validate --all --strict` | no errors |
| 1.5 | Manifests load | `claude plugin validate plugins/harness` and `claude plugin validate .` | the first prints `Validation passed`; the report of the second has no line about the harness entry (`plugins[<n>]` where `.plugins[<n>].name` is `harness`) |

Run only one full suite at a time on the machine. Record the PASS and FAIL counts of 1.1 to 1.3, and the jq version each one used (`jq --version`).

## 2. Real terminals with the real runtime

H-142. Each backend runs on the real terminal app with the real, logged-in agent runtime. The test suite's fake terminal and fake runtime do not count: a backend that passed only against a fake is not passed.

Setup, once for both backends:

1. Make a throwaway repository outside any real project: `git init -b main <tmp>/rc-term`. Commit `.harness/config.json` with `{"schemaVersion": 2, "runtime": {"main": "claude-code"}}`; a launch needs `runtime.main`. Open Claude Code there once and trust the folder. Then run `/harness:config` there and select that config (profile `safe`).
2. Create a run: `bin/harness run new`. Note the run folder it prints as `<run>`.
3. Write a short prompt file, for example "Wait for instructions." Note its path as `<prompt>`.

The four steps for each backend:

- **launch**: `bin/harness session <run> launch --role worker --name rc-<backend> --cwd <tmp>/rc-term --prompt <prompt>`. Passes when it exits 0 and a real window, tab or pane of that app shows the runtime.
- **deliver**: send one instruction (see the backend below). Passes when `bin/harness session <run> proof rc-<backend> <id>` prints `delivered ...` and exits 0.
- **alive**: `bin/harness session <run> status rc-<backend>`. Passes when the line reads `working`.
- **close**: `bin/harness session <run> close rc-<backend>`. Passes when it exits 0, the process has ended, and `bin/harness session <run> list` shows the session `closed`. A close that times out or needs a hand is not passed.

### 2a. tmux

Set `"terminal": {"app": "tmux"}` in the user config (`~/.claude/harness/config.json`). Run the four steps.

- **deliver** on tmux: `bin/harness session <run> deliver rc-tmux --id rc-tmux-1 --text "Reply with the word ready."`. It prints `DELIVERED id=rc-tmux-1 ...`. Then run the proof with that id.
- Watch the pane while it runs: `tmux -L ho-harness attach -t ho-<run-id>`.

### 2b. iTerm2

Set `"terminal": {"app": "iterm2"}` in the user config. Run the four steps in the real iTerm2 app.

- **deliver** on iTerm2 follows the same order as on tmux (H-101, D37-SESSIONS-6): the message route first, and the typed fallback only after a proven message failure. The Claude Code runtime data has no message command (`message.argv` is null), so delivery goes straight to the typed fallback: `bin/harness session <run> deliver rc-iterm2 --id rc-iterm2-1 --text "Reply with the word ready."`.
- iTerm2's screen capture keeps no colours, so idle is proven in two parts before anything is typed: the screen text shows an empty input line with no busy mark, and the session's hook log (`<run>/hooks.jsonl`) shows `Stop` as its newest event with no tool call open. The hook log is read again before Enter.
- The instruction counts as delivered only when the session's transcript records it with its id (`session proof` prints `delivered ...`). Typed text with no transcript entry is not delivered and is not typed again.
- A draft on the input line (text a person typed), a hold, an unknown screen or a hook log that proves nothing gets nothing typed and one owner-action line. Check this once: type a few characters into the session's input line, run `deliver` again with a new id, and confirm nothing is typed, `deliver` reports not delivered, and the run ledger has one owner-action line. Then clear the line.
- A `deliver` that reports not delivered on an idle, empty session is not passed for this item, even when nothing else went wrong.

Record per backend: the app and its version (`tmux -V`, or iTerm2 > About), the runtime version (`claude --version`), the operating system version (`sw_vers -productVersion`), and pass or fail for each of the four steps.

## 3. Main success flow end to end

H-143. One ready ticket goes from pickup to a merge the engine checked itself, with the real runtime, and with no human action from pickup to merge.

1. Make a throwaway repository with a remote you own and may push to (a scratch repository, never a real project). Give it a test command that passes.
2. Commit a `.harness/config.json` that sets `runtime.main` and `"autonomy": {"profile": "full"}`, then run `/harness:config` there and select it. `full` is the only shipped profile that merges into the target branch without a human: `draft-pr` stops at a draft PR, and `gated` and `safe` never merge (`bin/harness autonomy list`). Configure the gate a merging profile needs (`gate.use` and its user-config command).
3. Add one small, clear ticket: `/harness:add <a one-file change>`. Check it reads `ready`: `bin/harness tickets list ready`.
4. Start: `/harness:run --workers 1`. From now on, do not type into any session and do not fix any step by hand.
5. Watch with `/harness:status` until the ticket is `done` or the run stops.
6. Check the merge with git, not with the run's report:
   `git fetch origin && git merge-base --is-ancestor <ticket commit> origin/<target branch> && echo merged`.
7. Read the run ledger (`<run>/ledger.jsonl`) for the ticket: a worker step, an independent validator verdict, and the engine's merge with its own checks.

Passes only when all of these hold:

- the ticket was picked up, worked, validated by an independent validator and merged;
- git shows the ticket's commit on the target branch (step 6 prints `merged`);
- no human action happened between pickup and merge: no typing into a session, no hand fix, no `/harness:resume` and no approval on the way. Any of these fails the item.

Record: the throwaway repository, the ticket id, the profile, the merge commit SHA, the output of step 6, and the ledger lines of step 7.

## 3a. Pre-release evaluation runs

D64 (tasks 21.2, 21.3). Of the evaluation programme, the beta release waits for these two runs only. Both run with the real runtime; a run against a fake counts as skipped. The rest of the programme runs after the release.

| # | Run | How to run | Passes when |
|---|---|---|---|
| 3a.1 | Clean install by the guide | Make a new, empty config folder for the runtime (for Claude Code: start it with `CLAUDE_CONFIG_DIR=<tmp>/rc-clean claude`). Follow [docs/INSTALL.md](docs/INSTALL.md) step by step in that separate config folder, then run `/harness:config` in a throwaway repository. | every step of the guide works as written, with no step added or changed by hand |
| 3a.2 | One typical scenario end to end | In a throwaway repository with a remote you may push to, add one typical ticket with `/harness:add`, then start with `/harness:run` and watch with `/harness:status` until the ticket is `done` or the run stops. | the ticket ends `done` under the configured profile, with no hand fix on the way |

Before these runs, the evaluation lane's isolation self-test passes (task 21.1): the installed 0.6.0 and its data are unchanged.

Record per run: the config folder or repository, the runtime version, the steps that did not work as written (none for a pass), and the result.

## 4. Setup evaluation

H-153 (task 21.12). The setup evaluation runs over every machine state, three times each, and its result goes into the release record. A machine state passes only when all three runs pass.

The beta release 1.0.0-beta.1 does not wait for it (D64): the evaluation is built right after that release. For 1.0.0-beta.1, record this item as "not required (D64)"; that row does not count as skipped. From then on it runs before every release after the beta, and there it passes or the release is not published.

How to run, on macOS, from the repository root, with a Claude Code token (`claude setup-token`):

```
CLAUDE_CODE_OAUTH_TOKEN=<token> SEVAL_CLAUDE=<absolute path of the real claude binary> bash plugins/harness/tests/setup-eval/run.sh --out <tmp>/setup-eval
```

`SEVAL_CLAUDE` must be the real `claude` binary itself, not a shell function or a wrapper that switches accounts. The session runs confined (macOS `sandbox-exec`): it and every command it runs can write only inside its run folder, so it has its own config folder there and signs in with the token (or `ANTHROPIC_API_KEY`), not with your account folder. The runner stops with exit 69 where it cannot confine the session. The runner builds every machine state in a throwaway folder, runs `/harness:config` three times on each in a real Claude Code session, and checks each run. The session loads only the plugin under test and the evaluation's hooks; every command it runs sees the throwaway machine, never your real home folder or tools. A hook answers each question with its recommended first option. [tests/setup-eval/README.md](tests/setup-eval/README.md) lists the machine states, the pass criteria and the limits of the method. It starts one short session per setup run, 45 in all; one run took under a minute in the first dry run.

Passes when the last line ends with `failed=0` and `release-result=yes`. A run with a fake driver, fewer than three runs or only some states prints `release-result=no` and counts as skipped.

Record: the table of `<tmp>/setup-eval/results.md` (each machine state, the three run results and the verdict), the head SHA, the `claude --version` and the model it ran with.

## 5. Version, rollback tag and release

Tasks 22.1 to 22.3. Items 1 to 3a pass first, and item 4 too for every release after the beta.

1. **Version.** `jq -r .version plugins/harness/.claude-plugin/plugin.json` prints the release version, and the newest heading of `plugins/harness/CHANGELOG.md` is that version. `bin/harness version` prints the same.
2. **Rollback tag (22.1)**, before the release PR. Find the commit of the released 0.6.0 and check it:
   ```
   c=$(git log -1 --format=%H origin/main -- plugins/harness)
   git show "$c:plugins/harness/.claude-plugin/plugin.json" | jq -r .version   # must print 0.6.0
   git tag harness--v0.6.0 "$c"
   git push origin refs/tags/harness--v0.6.0
   git ls-remote --tags origin refs/tags/harness--v0.6.0                        # must print one line
   ```
   There is no 0.6.1.
3. **Release PR (22.2).** Open `harness/next` → `main`. Its body carries the results of items 1 to 4 (item 4 as "not required (D64)" for the beta) and the migration note from the CHANGELOG. The build session merges it itself (D62), and only after every final gate passes: this checklist in full (items 1 to 3), the two runs of 3a, an independent validator pass, a green `bash tests/run-all.sh` and a clean external review. No 0.6.0 run may be live, and the backup must be in place. The rollback tag of step 2 is pushed first. After the merge, the build session sends the owner one message. This is the only merge into `main` that the build session makes; every other merge into `main` stays the owner's.
4. **Archive (22.3)**, after the merge: `openspec archive harness-stable-beta --yes`, in its own PR.

Rollback for users: the "Upgrading from 0.6.0" section of the plugin README says how to go back to the `harness--v0.6.0` tag.

## Recording the results

Write the results into the release PR body, under a heading "Release checklist results", one row per item:

| Item | Result (pass / fail / skipped / not required (D64), item 4 on the beta only) | Evidence (counts, versions, SHA, output lines) | Run at (date, head SHA) |
|---|---|---|---|

Rules for the record:

- Every item of sections 1 to 5, 3a included, has a row. A missing row counts as skipped.
- Evidence is what the command printed, not a summary of it.
- After a fix, the item is run again and the new row replaces the old one; the old result stays in the PR history.
