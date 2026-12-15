# Proposal

## Why

After 0.6.0 the person asked to use a decision API (a model that answers yes/no or a choice and writes no text) to help the language model see which turns go where. Many such APIs exist, so any of them should fit, and the plugin must work without one. Measured on a real round: Gemini Decision 1 matched 26 of 29 turns to the same item as a full collect, Jev 27 of 29; at confidence 0.7 Gemini assigned 25 turns with 2 errors, Jev 22 with none. A filter for "turns with content" saved only about 1% of the text, so it is not added.

## What Changes

- `check.match`: an optional helper drafts the turns ledger (turn to item, `off`, or `none`, with a confidence); collect checks every drafted row and matches low-confidence and `off` rows by hand (IH-083).
- One contract for every helper, shipped or the person's own command (`references/checks/README.md`); `decision_api.py` holds the shared code and names no provider; thin wrappers for Gemini Decision 1 and TypeSafe Jev.
- `check.coverage` follows the same contract, now with a mode argument (IH-082 amended).
- Plugin version 0.7.0.

## Capabilities

### Modified Capabilities
- `interview-handoff/collect-analysis`: adds IH-083; amends IH-082.

## Non-goals

- Making any outside model required, or letting it decide a match or a coverage by itself.

## Impact

`references/checks/` (README, decision_api.py, two wrappers), `references/analysis.md`, `references/config.md`, `skills/interview-handoff/SKILL.md`, `README.md`, `tests/run.sh`, manifests.
