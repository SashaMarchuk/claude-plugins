# Proposal

## Why

Three real voice interviews (2026-12-14 and 2026-12-15, 156 statements of the person, losses labelled by hand against the session records) showed where the person's words get lost:

- The interviewer's answers file kept nearly everything (3 of 156 statements dropped or changed).
- `collect` read only that file, as the skill told it to ("that file is the resource; do not go looking for anything else"). Its analysis dropped or thinned 27 of 156 statements (17%), and nothing showed them as missing. 13 were lost end to end: no task carried them.
- Requests were filed with a pointer ("full words in the notes") instead of the words, so the task lost the detail.
- 30 filed requests had not started a day later. Three were to be done now and were marked "worker launched"; none had started.

## What Changes

- `collect` always reads the session record when one exists; an answers file is read with it, never instead of it (IH-078; IH-014 amended).
- The person's turns are pulled out verbatim into a turns file by a filter under `references/records/` (one per record format: Codex rollout, Claude Code session) (IH-079).
- The analysis carries a turns ledger: every turn of the person has a row; the count is stated and a gap is fixed before writing (IH-080).
- A request is filed with the person's own words; the analysis ends with a requests list and each request's state (started with evidence, queued, not filed); a do-now request that has not started is said out loud (IH-081).
- An optional coverage check by an outside decision model, off by default and never asked about: `check.coverage` names a file under `references/checks/` (first: Gemini Decision 1, free tier) (IH-082).
- IH-058 amended: a record format is named only in its own file under `references/records/`, a check only in its own file under `references/checks/`.
- Plugin version 0.6.0.

## Capabilities

### Modified Capabilities
- `interview-handoff/collect-analysis`: adds IH-078..IH-082.
- `interview-handoff/grill-and-package`: amends IH-014.
- `interview-handoff/plugin-shape`: amends IH-058.

## Non-goals

- Starting the filed tasks. Launching work is the caller's job; the plugin only makes the state of every request visible.
- Letting the outside model decide anything. It only points at turns to re-read.

## Impact

`skills/interview-handoff/SKILL.md` (collect steps), `references/analysis.md`, `references/config.md`, new `references/records/*.jq`, new `references/checks/gemini-decision-1.py`, `tests/run.sh`, manifests.
