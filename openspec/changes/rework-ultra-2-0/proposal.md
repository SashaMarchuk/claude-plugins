## Why

Ultra 1.5 grew to about 1,400 lines of rules: four tiers with model names written in, an execution phase, multi-terminal locks, numeric scores and Claude-only paths. The owner's interview of 13.12.2026 asked for a simpler, modular, agent-agnostic version that only analyses and checks, works with no setup, and runs in every CLI the marketplace supports. The run notes of 125 past runs show which parts changed results (blind validation, the devil's advocate, file-first workers, debate on real disagreement) and which never fired.

## What Changes

- **BREAKING** Ultra only analyses and checks. The execution phase, `--mode` and task-type detection go.
- **BREAKING** Levels `low`, `medium` (default), `high`, `xhigh` replace `--small/--medium/--large/--xl`. Old tier flags are mapped throughout 2.x.
- **BREAKING** A run is a flow: an ordered list of modules (council, blind validation, devil's advocate) with counts and a model level. Debate starts by itself on real disagreement. An optional outside view can only raise concerns.
- **BREAKING** Removed: multi-terminal coordination (`--terminal`; `--task` stays as the run name), `--agents`, `--focus`, `--ask=critical|all`, wrapped skills, symlink and lock rules, numeric scores, the cost gate, the global lessons store.
- Every worker follows one contract: first a real tool call, findings to its own file, evidence on every claim. An empty worker is restarted once.
- Independence fallback: sub-agents, then separate processes, then one context with a warning.
- Two internal model levels, fast and strong, picked from what the CLI offers, with no model table to maintain.
- Run state lives in files, so any session in any supported CLI can resume a run.
- A fixed closing check verifies the report's key claims at their sources.
- Callers in this repo (`ultra-analyzer`, `antropic-chat-migrate`) move to the new flags in the same release.

## Capabilities

### New Capabilities
- `ultra/flows`: levels, modules, flows, debate and the outside view.
- `ultra/workers`: how workers are started, isolated, briefed and checked.
- `ultra/models`: the fast and strong model levels per CLI.
- `ultra/run-state`: the run folder, state, resume and earlier runs.
- `ultra/report`: evidence, the closing check and the report.
- `ultra/distribution`: skill shape, CLIs, version and callers.

### Modified Capabilities
None. Ultra had no spec before this change.

## Non-goals

- Saved custom flows and a configure-flow skill: change `add-ultra-saved-flows`, after the marketplace-base convention lands.
- Agent team or swarm modes of single CLIs.
- Resuming runs made by Ultra 1.x.
- Changing the project: Ultra writes only its run folder, temporary folders and its own settings.

## Impact

- `plugins/ultra/` rewritten (skill, references, tests, CHANGELOG); version 2.0.0.
- `plugins/ultra-analyzer/` and `plugins/antropic-chat-migrate/` (named `claude-migrate` until #201 renames it): new level flags and `--fresh`; patch versions.
- Depends on the marketplace-base move (PR #201) being merged first.
