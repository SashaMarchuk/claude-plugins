## Context

Ultra 1.5.1 is about 1,400 lines in seven files: tiers with model names written in, an execution phase, multi-terminal coordination, numeric scores, Claude-only paths. The owner's interview of 13.12.2026 and the run notes of 125 past runs drive this change. The run notes are summarised below without project names.

What the run notes show:
- Blind validation, the devil's advocate and the evidence audit changed results most often.
- About one worker in four came back empty in some periods. "Write your file first" plus one restart fixed it.
- Debate helped only when agents really disagreed; otherwise it was skipped or merged.
- Claims checked by running something were the strongest evidence.
- An outside look at a whole result caught heavy, vendor-tied designs that per-item checks had passed (one run).
- Multi-terminal flags were never used; wrapped skills and pause levels appear only as "not used". The top tier was called overkill for simple tasks.

## Goals / Non-Goals

Goals: simple, reliable, agent-agnostic; zero setup; modules in any order; honest about independence; resumable from files.
Non-goals: see the proposal.

## Decisions

1. **Analysis only.** Execution leaves Ultra; work happens after it, from its report. (Owner.)
2. **Levels named by effort.** `low/medium/high/xhigh`, the common run of effort names in the main CLIs; no `max` (the top tier was overkill) and no `minimal` (below low nothing independent is left). Levels set checking depth, never the session's effort. A rename to scope words was considered and rejected: the owner leaned to effort names and ULTRA-003 states that a level never changes the session effort.
3. **Default = medium = council 3 (fast), blind validation 2, devil's advocate 1, auto debate (all strong).** The owner fixed this set; two validators is a design call, because one validator gives no "both found it" signal. Lighter than the 1.5 default (`--large`, 10–15 agents).
4. **Anti-slop in two layers.** A shared worker contract inside every module (order-proof), and a fixed closing check on the report, run by the parent at every level (catches the parent's own merge errors). No separate reorderable anti-slop module, no word lists, no scores.
5. **Anti-slop additions kept:** specificity, two problem classes, "fixes add no new facts" with one re-check. Clusters of wording folded into "nothing flagged for wording alone". Code-only checks dropped: Ultra is for any input.
6. **Outside view: optional, bounded, off unless asked.** Only with `--outside-view`; the evidence is one run, and the owner worried about its leverage. It sees only the request and the draft answer, returns at most three concerns, and cannot change any finding; a concern changes the result only after it is confirmed with evidence. This answers the owner's worry that one agent could undo everyone else's work.
7. **Models.** Strong = session model (no pick, no upkeep, no surprise billing). Fast = the user's saved choice for this CLI, else the CLI's own lighter tier, else a lighter model of the session's provider from the list the session can see, else the session model; the independence mode is chosen first. Ask once per CLI only where the choice is unclear (routers, OpenCode, Pi). Model catalogs carry no tier field and model names change within months, so no shipped table. A web catalog lookup was considered as the automatic first try and cut on purpose: the CLI's own tier and model list already cover it with no network.
8. **Independence fallback.** Sub-agents, then separate headless processes (the parent writes each process's output to its worker file, so workers stay read-only), then one context with a warning. The CLI is named from the agent's own knowledge plus a probe; the tips file for that CLI holds its headless command. Unknown CLI: no tips file, mode by available tools. In sub-agent mode a per-worker model works in Claude Code (alias) and Codex (`spawn_agent` takes a model); Antigravity and OpenCode run sub-agents on the session model, and Pi uses separate processes with `--model`. Where the fast level falls back to the session model, `low` differs mostly in counts; the plan line shows the model actually passed.
9. **No team mode.** Team modes are experimental, interactive-only or started only by a typed command, and workers that message each other break blind validation.
10. **State in files, one writer.** A unique folder per run, a state file written only by the parent, done proven by files. This replaces locks, receipts and multi-terminal registration and still lets any CLI resume.
11. **Earlier runs: ask once, no memory. No clock on resume:** a step marked running is taken over only after a yes, or with `--takeover` when no user is present. The "third run, don't ask" exception is dropped; `--fresh` and a request that asks for a rerun cover it statelessly.
12. **Dropped:** multi-terminal coordination, the long symlink and lock rules (one short rule stays: run writes stay inside the run folder, ULTRA-064), locks and signed receipts, numeric scores and similarity maths, the pause table and headless rules, the cost gate (replaced by the plan line), the global lessons store (replaced by run notes in each report), wrapped skills, `--agents/--focus/--mode/--terminal` (`--task` stays as the run name), the synthesizer and contrarian roles.
13. **Per-CLI tips** in `references/hosts/<cli>.md`, read on demand. No marketplace change needed.
14. **Version 2.0.0**, breaking; old tier flags mapped for the 2.x line; other removed options ignored with a notice; `--task` stays as the run name.
15. **Caller contract.** A gate request gets a first line `Verdict: PASS|FAIL` (confirmed problems only) and every answer ends with the report path. `ultra-analyzer` and `antropic-chat-migrate` move in the same release.
16. **Settings in 2.0.** Module switches and the per-CLI fast-model answer live in Ultra's settings in the marketplace settings layers (`config.defaults.json`). Saved flows and the configure-flow skill come in `add-ultra-saved-flows`, after the marketplace convention (owner: marketplace first).

## Risks / Trade-offs

- Dropping the global lessons store means process lessons no longer spread between runs by themselves → the run notes in each report are the record; the skill text carries the lessons that mattered.
- Level counts are starting values → confirmed or tuned in the live runs per CLI before release.
- Whether each CLI registers the skill and the old command names as expected → checked live per CLI before release.
- Separate-process mode needs one tested command per CLI → in each CLI's tips file, verified live.

## Open Questions

- Live checks in Antigravity, OpenCode and Pi need owner access (an Antigravity login, a router top-up, a Pi login with the Codex subscription). The release waits for them (ULTRA-093).
