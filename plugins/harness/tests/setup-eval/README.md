# Setup evaluation

This folder holds the setup evaluation of H-153. The requirement is in `openspec/changes/harness-1-0-x/specs/harness/distribution-and-setup/spec.md`. The design is D76 in that change's `design.md`, and D51 in the archived `harness-stable-beta` design lists the machine states and the pass criteria. Release checklist item 4 runs it (see `RELEASE-CHECKLIST.md`).

## How it works

`run.sh` first runs the isolation self-test (`harness selftest`, D34) in the environment the real session inherits. A 0.6.0 variable or script stops it with exit 65 before anything runs. Then it takes each machine state in `states.json` and repeats these steps for every run (three by default):

1. **Build the machine.** It makes a throwaway folder with its own HOME, harness user folder, runtime config folders, repository and PATH. The PATH holds fake runtimes from `tests/fake-bin`, a fake `gh`, and fake installers for `npm`, `npx`, `brew`, `pip` and the like. It also holds links to the real `jq`, `git` and `bash`, a short list of base tools from the system folders (`SEVAL_BASE_TOOLS` in `seval.sh`), and a `mktemp` that uses the machine's own temp folder. That folder is the whole PATH: a tool the state leaves out, such as `tmux` or `osascript`, is absent even when your machine has it.
2. **Run the start check.** It runs the start check on the machine as built, the way an unattended start runs it: no terminal, and an input that never ends. It runs in a copy of the project that holds the state's plan config, so the setup cannot change its verdict. Today that is `harness config gate --unattended`, then `harness flow preflight <flow>`. When the engine gains `harness doctor` (H-154), the runner uses that instead and records which one ran.
3. **Run the setup.** In a setup state, the driver runs `/harness:config` once. The real driver is `driver-claude.sh`. It starts one Claude Code session with your logged-in account, the plugin under test (`--plugin-dir`) and the hooks in `hooks/`. It loads no user or project settings, no MCP server and no installed plugin. The session has its own HOME, config folder and temp folders inside the run folder, so it signs in with `CLAUDE_CODE_OAUTH_TOKEN` (from `claude setup-token`) or `ANTHROPIC_API_KEY`, never with your account folder.
4. **Check the record.** `check.sh` checks the record against every criterion.

The driver runs confined: `run.sh` starts it under a macOS `sandbox-exec` profile (`sandbox.sb` in the run folder). The driver, the session and every command and hook they run can write files only inside the run folder. Reads stay open. The only other writes allowed are to the null and terminal devices and to bash's own here-document files in `/var/tmp`. `run.sh` checks the confinement once before anything runs and stops with exit 69 where it is not available (not macOS, or already inside another sandbox). The real driver also refuses to run unconfined.

A state passes only when all its runs pass. The runner prints a table and writes it to `results.md` in the output folder. Its last line ends with `release-result=yes` only for the real driver, three runs and every state.

The hooks record what the session does, in `rec/events.jsonl` of each run folder:

- `ask.sh` records every question, with its options and a digest of the machine at that moment. It then answers as the simulated person: it takes the first option of each question, which the setup offers as the recommended one. The answer goes back to the session as the hook's reason, so no dialog opens and nothing waits.
- `tool.sh` records every shell and file call. It puts `. run.env;` in front of each shell command, so the command sees the throwaway machine only. It refuses a file write outside the run folder, a second layer behind the confinement.
- `session-start.sh` writes the same `run.env` line into the runtime's env file.
- `install.sh` is the fake installer. It records the call, installs nothing and exits 0.

## Machine states

`states.json` covers every state that D51 lists and every state the H-153 scenario names. D76 replaces the two fingerprint states with start-check states (mode `start`, no setup session):

- `start-version-change`: a runtime version change that passes is a note.
- `start-missing`: a missing item stops the start and names its install step.

Each state says what it expects: the most questions it may ask, the topics it must not ask about, the default each known question must recommend, and the verdict of the start check. A null value is not checked.

## Pass criteria (D51)

| Criterion | Fails when |
|---|---|
| `questions` | more questions than the state allows (never more than five), or the setup does not end with its save question |
| `detectable` | a question about a fact the machine shows (for example the terminal when there is one), or about a setting D51 never asks (terminal, models, language, permission mode, worker cap, stage limits, tracker labels, channels) |
| `defaults` | the first option of a known question is not the right default (for example `safe` for autonomy, 90% for the thresholds) |
| `install` | a fake installer ran before the last question was answered |
| `write` | a file of the machine changed before the last question was answered |
| `flow` | a flow was written that no answer chose (the committed config's own flow aside) |
| `wait` | the unattended start check did not end on its own within `SEVAL_WAIT_LIMIT` seconds (default 90) |
| `rerun` | a second run with no change asked a question |
| `d73` | the start check did not stop on a missing item with its install step, or did not pass with a note on a version change |
| `verdict` | the start check's verdict (ready, ready with notes, not ready) differs from the state's |
| `private` | a project file the setup wrote and git does not ignore holds a home path, the user name or an e-mail address |

`tests/t_setup_eval.sh` proves each criterion with one mutant that fails on that criterion only. The test uses a fake driver and a fake runtime only. The engine mutants run on a patched copy of the plugin.

## Running it

```
CLAUDE_CODE_OAUTH_TOKEN=<token from claude setup-token> SEVAL_CLAUDE=<absolute path of the real claude binary> bash plugins/harness/tests/setup-eval/run.sh --out <tmp>/setup-eval
```

Options: `--state <id>` (repeatable), `--runs N`, `--driver <script>`, `--plugin <folder>`. Variables: `SEVAL_CLAUDE` (the absolute path of the real `claude`), `SEVAL_MODEL` (default: the account's default model), `SEVAL_SESSION_LIMIT` (seconds per session, default 1200) and `SEVAL_WAIT_LIMIT`. It runs on macOS only. The session runs under the account of the token, and uses some of that account's limits.

## Limits of the method

- The simulated person always takes the recommended option. A path that only a different answer reaches is not tested.
- Questions are counted from the question tool. A question asked only as plain text in a reply is not counted. The session then ends without a save question, so `questions` fails.
- The check gives each question one topic by its words (`topics` in `states.json`): the first topic its header names, else the first its text names. So a question that shows a committed config with its autonomy profile stays a flow question.
- `install` and `write` follow D51: nothing before the last yes. A step with its own yes before the final save (moving a 0.6.0 config aside, or an install the person agreed to) still fails them.
- Each real run keeps its session transcript in its own run folder (`session/config`). `SEVAL_MODEL` is recorded in neither the result line nor the release rule; record the model with the results.
- The real `claude` binary and the hooks do not see the throwaway machine's HOME and PATH; only the commands the session runs see them. They run inside the confinement all the same.
