# Tasks

## 1. Pace, confirmation, technical context

- [x] 1.1 Remove the "three to five questions, then stop and wait" rule from the prompt rules and the skeleton; keep one question per turn (IH-075)
- [x] 1.2 Add the yes-inside-the-answer rule to the prompt rules and skeleton, and count such an answer as `confirmed` in `references/analysis.md` (IH-076, IH-061)
- [x] 1.3 Require a researched plain-language explanation for technical items in the context row of `SKILL.md`, and an explain-from-context rule in the prompt (IH-077, IH-039)
- [x] 1.4 Add contract asserts and verify each one fails when its rule is removed

## Workflow follow-up

- Archive this change with `openspec archive interview-handoff-pace-and-confirmation --yes` after the PR is merged.
