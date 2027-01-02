# Proposal

## Why

An interview item asked what to do with two stopped servers and did not name them, so the person could not answer it. The facts stood in a file the preparer could have opened. Separately, an interviewer that runs in the project could open the sources itself, but the prompt forbids it and the package does not say where the details are, and rules the person repeats in every interview had to be added to each prompt by hand.

## What Changes

- A fresh reader plays the person before every hand-over and lists each open "which one, whose, who"; what can be found is written in (IH-084).
- Every item has a context section with its sources, and a script confirms that the named files exist (IH-085).
- Every prompt carries a block of standing rules, from `prompt.standingRules` or the defaults (IH-086).
- `session.openSources`: the interviewer may open the named sources; off by default (IH-087, amends IH-077).
- `session.closingReadback`: the closing read-back can be turned off (IH-088, amends IH-040).
- Plugin version 0.8.0.

## Capabilities

### Modified Capabilities
- `interview-handoff/grill-and-package`: adds IH-084 to IH-088; amends IH-040 and IH-077.
- `interview-handoff/configuration`: amends IH-023.

## Non-goals

- Running or opening the commands and links named as sources during the check.

## Impact

`skills/interview-handoff/SKILL.md`, `references/interviewer-prompt.md`, `references/reader-check.md`, `references/config.md`, `scripts/check-package.py`, `evals/`, `tests/`, `README.md`, manifests. A package written before this version has no sources; it is checked only when a new round is written.
