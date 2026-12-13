# Evidence, closing check and report

## Evidence

- Every claim carries one evidence mark (rule 3 of the worker contract): a command and its result, a file and line, an address, or "hypothesis". Another agent's statement is not evidence.
- A claim checked by running a command, test or query weighs more than a claim only read. When one worker read that a test passes and another ran it and saw it fail, the run result wins.
- A sourced claim that names no mechanism, number or example is made specific or removed.
- Every problem is one of two classes, each with its place and reason:
  - **confirmed**: someone ran the check or opened the source, and the problem is there;
    behaviour that the request's own docs (README, spec, comments) state as intended is not confirmed: when those docs and a test or another source disagree, list it under `## Open points` as a dispute that names both sources;
  - **judgment call**: an opinion with its reason. It is never reported as a defect and never decides a verdict.
- A flag needs a missing source, a failed check or an empty claim. Never flag wording alone.

## Closing check

Run it at every level, after the outside view and before the report is shown.

1. List every claim the answer depends on. Check each at its source: open the source or run the command again. Mark it "holds" or "does not hold".
2. A claim that does not hold is removed or weakened, or marked hypothesis.
3. Confirm that each worker file the report names exists and is not empty.
4. After the check, only remove, weaken or mark claims as hypothesis. A new fact needs its own evidence and one more check of that fact. One re-check, never a loop.
5. Your rechecks follow rules 5 and 6 of the worker contract. A claim you may not re-run stays "read, not run".

## The report

Write `report.md` in the run folder with these sections, in this order:

- With `--verdict`, the first line is the verdict (below).
- `## Answer`: the answer to the request.
- `## Evidence counts`: claims checked by running, sourced, and hypothesis; objections answered and open; who disagreed and on what. Counts only, never a score.
- `## Confirmed problems` and `## Judgment calls`: each with its place (file and line, or address) and reason.
- `## Open points`: disputes not settled, close debates, disputes left by the three-debate limit or with debate off.
- `## Objections and replies`.
- `## Outside view`: only when it ran; each concern with your one-line answer.
- `## Run mode`: each CLI used, the independence mode and the model passed per step, missing voices, "blind validation was not independent" in one-context mode, "the agreement was not challenged" when that applies, and the earlier run with what changed.
- `## Next steps`: what to do after the report. Ultra does none of it.
- `## Run notes`: two or three lines on how the run went.

## Verdict

With `--verdict`, the report's first line is exactly `Verdict: FAIL` when a confirmed problem breaks a success criterion of the request, a voice is missing, or the run fell back to one context; otherwise `Verdict: PASS`. Under it list the confirmed problems, each with its file and line, then any missing voice or the one-context mode.

## The answer

Show the answer in a few lines (with `--verdict`, start with the verdict line). The report stays in the run folder. The last line of the answer is exactly `Report: <absolute path of report.md>`, as plain text: never a markdown link or a code span. A refusal or an early stop that writes no report has no `Report:` line.
