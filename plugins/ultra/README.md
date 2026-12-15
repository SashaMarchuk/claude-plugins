# ultra

Multi-agent analysis and review. Ultra answers one question with several independent agents and reports only what survives their checks. It only analyses: it never changes your project, and it runs only when you name it ("run ultra on this plan", `/ultra:run`).

## How a run works
1. A brief: the question, success criteria and checked base facts.
2. A flow of modules: a council investigates, blind validators answer from the question alone, a devil's advocate attacks the result. Debate starts only on real disagreement.
3. An optional outside view (`--outside-view`) that can only raise concerns.
4. A closing check of every key claim at its source, then the report in `.planning/ultra/<run>/report.md`.

## Flags
| Flag | Meaning |
|---|---|
| `--low`, `--medium` (default), `--high`, `--xhigh` | level: how many workers and which model level |
| `--flow=devil,council:3:fast,blind` | your own order of modules |
| `--flow=<name>` | a flow you saved with the `ultra-flow` skill |
| `--outside-view`, `--ask`, `--fresh` | outside view; show the plan first; skip the earlier-run check |
| `--verdict` | report starts with `Verdict: PASS` or `Verdict: FAIL` (for calling skills) |
| `--resume [name]`, `--takeover` | continue a stopped run, from any supported CLI |
| `--task=<name>` | name the run |

## Settings
Module switches (`modules.council`, `blind`, `devil`, `debate`, `outside-view`) and a saved fast model per CLI (`models.fast.<cli>`) live in the marketplace settings layers. Ultra works with none of them set.

## Saved flows
Ask the `ultra-flow` skill to save a flow under a name, for example "save an ultra flow called security-review with a devil's advocate first, then a council of 4". Run it with `ultra --flow=security-review <request>`. Flows are saved for you (the user layer, the default) or for the project (the committed project file, shared through git). Names of levels and modules are reserved, and a name that any layer already holds is refused.

## CLIs
Verified live in Claude Code, Codex, OpenCode, Antigravity and Pi (14.12.2026; saved flows 15.12.2026); the tips for each ship in `skills/ultra/references/hosts/`. See [CHANGELOG.md](CHANGELOG.md).
