---
name: run
description: Advance the analyzer pipeline by one step based on state.json. Runs gates (/ultra) at critical boundaries, pauses for user action when blocked. Idempotent and resume-safe.
allowed-tools: Bash, Read, Write, Skill
---

# Role

> `<plugin-root>` in this file is the plugin's folder: two folders above the folder that holds this SKILL.md. Write it as that absolute path in every command and file path you use.

Pipeline controller. Reads state.json, determines next step, executes it, updates state. Stops at gates or on error. Never skips steps.

# Invocation
  /ultra-analyzer:run [run-name]

If `run-name` omitted, look for `.planning/ultra-analyzer/<single-run>/` — if exactly one exists, use it; if multiple, error with a list.

# Protocol

## Step 1: Locate run
- Parse run-name from `$ARGUMENTS`.
- If absent: `ls .planning/ultra-analyzer/` — if exactly one dir, use it; else print available runs and exit.
- RUN_PATH = `.planning/ultra-analyzer/<run-name>/`
- Abort if `$RUN_PATH/state.json` missing — tell user to call `/ultra-analyzer:init` first.

## Step 2: Read current state + profile
```bash
CURRENT_STEP=$(bash <plugin-root>/bin/state.sh get $RUN_PATH .current_step)
STATUS=$(bash <plugin-root>/bin/state.sh get $RUN_PATH .status)
ULTRA_TIER=$(bash <plugin-root>/bin/state.sh get $RUN_PATH .profile.ultra_gate_tier)   # e.g. "--high"
SYNTH_MODEL=$(bash <plugin-root>/bin/state.sh get $RUN_PATH .profile.synthesizer_model) # e.g. "opus"
```
The tier drives gate rigor. User can change mid-run with `/ultra-analyzer:set-profile`.

## Step 3: Dispatch by current_step

### current_step == "init"
- Verify user has edited config.yaml and seeds.md (both must exist AND not equal their templates).
  - Compare `sha256(config.yaml)` against `sha256(templates/config.yaml.template)` — if identical, block with "edit config first".
  - `seeds.md` must have at least one non-comment, non-template line under "## P1 seeds".
- If validation passes, advance `current_step = "pre-discover-gate"` and call this skill recursively (or return and let user re-invoke).

### current_step == "pre-discover-gate"
**This is GATE 1.** Invoke /ultra to validate config + seeds + connector.

**Preflight: verify /ultra is installed.** Before invoking, confirm the `ultra` skill is available. Follow the detection + halt-message rules in `<plugin-root>/references/ultra-dep-preflight.md` — that file is the single source of truth for the halt text; read it and print it verbatim to the user if the `ultra` skill is not available.

Gate 1 cannot be bypassed. Failing the preflight sets `status = blocked` and does NOT advance state.

Note: on Claude Code v2.1.110+ the dependency auto-installs via the plugin's `dependencies` field, so most users never see this halt. It exists as a belt-and-suspenders safety net for older Claude Code versions, `--plugin-dir` local dev loads, and users who manually uninstalled `ultra`.

Use the Skill tool to invoke `ultra` with the level read from `state.profile.ultra_gate_tier`, plus `--fresh --verdict`:
```
args: $ULTRA_TIER --fresh --verdict --task=analyzer-gate1-<run-name> Review analyzer run bootstrap for soundness. Read: <RUN_PATH>/config.yaml, <RUN_PATH>/seeds.md, <RUN_PATH>/connector.md. Criteria: (1) seeds have sufficient P1/P2/P3 count — not template placeholders; (2) connector.md implements all 6 contract operations with concrete, runnable instructions; (3) connector auth / env-vars are declared (not hardcoded); (4) budget tiers realistic for corpus scale; (5) forbidden_fields / forbidden_patterns are plausible for the source. Produce verdict PASS or FAIL with specific remediation.
```

Read the result (the same for both gates): the last line of Ultra's answer is `Report: <path>`. Copy that file to `<RUN_PATH>/validation/gate1-<timestamp>.md` and store the copy's path in `state.ultra_gates["pre-discover"].report`. The copy's first line is `Verdict: PASS` or `Verdict: FAIL`, followed by the confirmed problems. No `Report:` line, or no verdict line in the file: treat it as FAIL and say why. A FAIL with no confirmed problem under the verdict line (a missing voice, or Ultra fell back to one context) is not a finding against the run: requeue nothing, set `status = blocked`, and tell the user to re-run the gate.

Parse the verdict:
- **PASS** → set `state.ultra_gates["pre-discover"].verdict = "PASS"`, checkpoint, advance `current_step = "discover"`, return control to user with "Gate 1 PASS. Run /ultra-analyzer:run again to proceed to discover."
- **FAIL** → set verdict = FAIL, status = blocked, write remediation summary in output. DO NOT advance. User must edit config/seeds and re-run.

### current_step == "discover"
Invoke the discover-topics skill (delegates to the connector for schema sampling).
```
claude --print "/ultra-analyzer:discover-topics <RUN_PATH>"
```
Wait for completion. Verify `topics/pending/` is non-empty and `state.counters.topics_total > 0`. If not, mark status=failed and abort with diagnostic.

If successful, checkpoint, advance `current_step = "analyze"`, and tell user:
```
✓ Discover complete. N topics generated.
Next: open 1-5 terminals and run:
  bash <plugin-root>/bin/launch-terminal.sh <RUN_PATH>
Or run /ultra-analyzer:run to start a single-terminal worker inline.
```

### current_step == "analyze"
Two modes:
1. **Inline single-terminal**: invoke `launch-terminal.sh` as a blocking subprocess. User waits.
2. **Multi-terminal**: user already running launch-terminal.sh elsewhere. We poll state counters until all topics resolved.

Default to mode 2 (poll). If `counters.topics_pending + in-progress == 0`, all topics resolved.

When complete: verify `counters.findings_passed / counters.topics_total >= 0.5` as a sanity floor. If below 50%, mark status=blocked — something is systemically wrong, user must investigate.

If healthy, checkpoint, advance `current_step = "pre-synthesize-gate"`.

### current_step == "pre-synthesize-gate"
**This is GATE 2.** Invoke the `ultra` skill for findings review before synthesis. Level from `state.profile.ultra_gate_tier`, plus `--fresh --verdict`.

```
args: $ULTRA_TIER --fresh --verdict --task=analyzer-gate2-<run-name> Review findings corpus before synthesis. Seeds: <RUN_PATH>/seeds.md. Findings: <RUN_PATH>/findings/. Validator verdicts: <RUN_PATH>/validation/findings/. Criteria: (1) coverage vs seeds — did topics drift?; (2) denominator discipline — no bare "% of users" claims without subset qualifier; (3) divergent redundancy pairs flagged not averaged; (4) any PASS finding that should be FAIL. Produce verdict PASS or FAIL; name each topic to redo by its topic basename as a confirmed problem.
```

Read the result as in Gate 1; copy the report to `<RUN_PATH>/validation/gate2-<timestamp>.md` and store the copy's path in `state.ultra_gates["pre-synthesize"].report`.

- **PASS** → checkpoint, advance `current_step = "synthesize"`.
- **FAIL** → the revise-list is the confirmed problems under the verdict line. For each topic basename they name, call:
  ```bash
  bash <plugin-root>/bin/requeue.sh $RUN_PATH <topic-basename> <reason-slug>
  ```
  This moves the topic from `done/` back to `pending/` with a retry tag, archives the prior findings + verdict under `state/requeue-archive/`, and decrements `counters.topics_done` and `counters.findings_passed` to keep state consistent. Do NOT advance. Set status = blocked. User must re-run workers, then re-run Gate 2.

### current_step == "synthesize"
Invoke with the model declared by the active profile (usually Opus for large/xl, Sonnet for small/medium):
```
claude --plugin-dir <plugin-root> --model $SYNTH_MODEL --print "/ultra-analyzer:synthesize-report <RUN_PATH>"
```
Wait. Verify `synthesis/REPORT.md` exists and is non-trivial (>2KB). If ok, checkpoint, advance `current_step = "done"`, status = passed.

### current_step == "done"
Print final summary: path to REPORT.md, counters, timings. Exit cleanly.

### current_step == "failed"
Print last error from run.log. Exit non-zero.

## Step 4: Always checkpoint
After every state transition, run:
```bash
bash <plugin-root>/bin/state.sh checkpoint $RUN_PATH
```

# Hard rules
- Never skip Gate 1 or Gate 2. Both are mandatory before their respective steps.
- Never advance past a FAIL gate without explicit user action (edit + re-run).
- Never mutate state.json outside of bin/state.sh (or bin/requeue.sh for gate-2 done→pending moves). Concurrent workers write to counters — state.sh uses mkdir-based locking to serialize.
- If any subprocess exits non-zero, set status=failed and persist the error to run.log. Do NOT silently retry at this level (worker-level retries happen in launch-terminal.sh).
