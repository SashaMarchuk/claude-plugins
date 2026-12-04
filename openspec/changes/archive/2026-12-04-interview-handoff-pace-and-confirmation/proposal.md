# Proposal

## Why

A real interview on 2026-12-04 showed three failures of the generated prompt. The interviewer paused after a set number of questions because the prompt told it to ("three to five questions, then stop and wait"). It asked for a yes again after the person's answer already said yes ("I already confirmed, how many times do I have to confirm?"). And it had no prepared explanation for questions about CI and GitHub, so it could only explain them by researching live.

## What Changes

- The interviewer asks one question per turn and goes straight to the next item after each recorded answer. No pause after any number of questions (IH-075).
- An answer that already says yes or clearly picks an option is the confirmation. The interviewer states the restatement and moves on, and never asks for that item's yes again (IH-076). `collect` counts such an answer as `confirmed` (IH-061 amended).
- Every item that touches a technical system gets a plain-language explanation in the context document, researched before the round; the interviewer explains from it and never researches live (IH-077, IH-039 amended).
- Plugin version 0.5.1.

## Capabilities

### New Capabilities

### Modified Capabilities
- `interview-handoff/grill-and-package`: adds IH-075, IH-076, IH-077; amends IH-039.
- `interview-handoff/collect-analysis`: amends IH-061.

## Non-goals

- Changing the grill inside `run`, which still asks in rounds and waits for the answers.
- Dropping the per-item restatement: it stays the record.

## Impact

`references/interviewer-prompt.md` (rules and skeleton), `skills/interview-handoff/SKILL.md` (context row), `references/analysis.md` (confirmed), `tests/run.sh`, `plugin.json`.
