# Tasks

## 1. The person's words, every turn, every request

- [x] 1.1 Collect reads the session record whenever one exists; the answers file is read with it (IH-078, IH-014)
- [x] 1.2 Record filters under `references/records/` for Codex rollouts and Claude Code sessions; counts checked against an independent extractor on three real rollouts (IH-079)
- [x] 1.3 Turns ledger with a stated count in `references/analysis.md` (IH-080)
- [x] 1.4 Requests filed with the person's words; requests list with states; do-now said out loud (IH-081)
- [x] 1.5 Optional coverage check `references/checks/gemini-decision-1.py`, `check.coverage` and `check.threshold` in config, off by default (IH-082)
- [x] 1.6 IH-058 amended; contract asserts and a filter fixture test, each verified to fail when its rule is removed

## Workflow follow-up

- Archive this change with `openspec archive interview-handoff-verbatim-turns --yes` after the PR is merged.
