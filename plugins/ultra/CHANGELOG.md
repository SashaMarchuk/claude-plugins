# /ultra changelog

## 2.1.0 — saved flows and the ultra-flow skill (home#269)

- **Saved flows.** Save a flow under a name and run it with `--flow=<name>`, such as `ultra --flow=security-review review this branch`. A saved flow has the same form as a level: modules in order, each with a count and fast or strong, plus debate `auto` or `off`. Module switches still win: a module switched off in the settings is removed from a saved flow too.
- **New skill `ultra-flow`.** It lists, shows, creates and removes saved flows, such as "save an ultra flow called security-review with a devil's advocate first, then a council of 4". It never starts a run. Module switches and the fast model stay in the plain settings.
- **Where flows live.** In the `flows` setting of the marketplace settings layers: `user` (yours, in every project, the default), `project` (the committed project file, shared through git) or `project-local`. Each flow is stored whole, so two layers never mix its fields.
- **Names never clash.** A built-in level or module name (`high`, `council`, ...) is refused. A name that any layer already holds is refused too, and the answer names that layer. To change a flow, remove it and create it again.
- An unknown `--flow` name stops the run and lists the valid modules and the saved flow names.
- Checked live on 15.12.2026 in all five CLIs: Claude Code, Codex, OpenCode and Pi in the build runs (save a project flow, refuse `high`, refuse a name the project already holds, run the saved flow, list, show, remove), and Antigravity by the owner.

## 2.0.1 — run state fix (home#254)

- A run is marked closed only when every step's status is `done`. The release smoke test found a run marked closed while one step still read `running`.
- The Antigravity stop-and-resume check is still due after its quota resets.

## 2.0.0 — rewrite: analysis only, levels, modules, any CLI (home#254)

**Breaking.** Ultra is rebuilt from about 1,400 lines to about 370. It now only analyses and checks, runs with no setup, and works in several CLIs.

### What changed
- **Analysis only.** The execution phase is gone, and so are `--mode` and task-type detection. Ultra writes only its run folder `.planning/ultra/<run>/`. When the answer implies work, the report ends with next steps; do that work yourself, or with another skill, after reading the report.
- **Levels replace tiers.** `--low`, `--medium` (the default), `--high`, `--xhigh` (also `--extra-high`). The default is now `medium`, not `--large`. `--medium` is a lighter set than in 1.5: a council of 3, 2 blind validators and 1 devil's advocate.
- **A run is a flow of modules:** council, blind validation and devil's advocate, in any order (`--flow=devil,council:3:fast,blind`). Debate starts only on real disagreement. The outside view (`--outside-view`) can only raise concerns. A fixed closing check verifies the report's key claims at their sources.
- **Two model levels.** Strong is the session model. Fast is the CLI's own lighter tier or a lighter model of the same provider, or a saved choice (`models.fast.<cli>`). No model table.
- **Settings:** module switches and the saved fast model live in the marketplace settings layers. Without a runtime for the resolver, Ultra uses the shipped defaults and says so.
- **For callers:** `--verdict` starts the report with `Verdict: PASS` or `Verdict: FAIL`, and every answer that wrote a report ends with `Report: <absolute path>`.
- **Resume from any CLI:** the state lives in files. `/ultra:resume [name]`, plus `--takeover` for a step that another session left running.
- **To review hostile code** (someone else's branch, pull request or download), run the whole session inside your CLI's sandbox. Without a sandbox and without your yes, Ultra does not run that code's own commands, and it starts no headless worker in that checkout.

### Removed flags and their replacements
| 1.5 | 2.0 |
|---|---|
| `--small` | `--low` (mapped with a notice in 2.x) |
| `--medium` | `--medium` (now a lighter set) |
| `--large` | `--high` (mapped with a notice in 2.x) |
| `--xl`, `--extralarge` | `--xhigh` (mapped with a notice in 2.x) |
| `--mode=...` | none: Ultra only analyses; ignored with a notice |
| `--terminal=N` | none: one session runs a run; resume from any CLI instead; ignored with a notice |
| `--agents=N` | `--flow=module:count,...`; ignored with a notice |
| `--focus=X` | write the focus into the request; ignored with a notice |
| `--ask=critical`, `--ask=all` | `--ask` (show the plan, wait for a yes); ignored with a notice |
| `--i-know-the-cost` | none: the plan line shows the agent count before any worker starts; ignored with a notice |
| wrapped skill `/name` prefix | none: a leading `/name` is now part of the request; run the other skill yourself |
| `--task=<name>` | kept, as the run name |
| global lessons file `~/.claude/skills/ultra/global-lessons.md` | run notes inside each report |

- **1.x runs cannot be resumed.** Finish or drop them before you update.

### CLIs
| CLI | Status | Independence mode | Models seen |
|---|---|---|---|
| Claude Code 2.1.346 | verified live 14.12.2026 | sub-agents (Agent tool, general-purpose) | strong = session model (Opus); fast = Haiku |
| Codex 0.171.0 | verified live 14.12.2026 | sub-agents (`spawn_agent`, fresh context) | strong = session model (gpt-6.2-sol); fast varied by run: gpt-6-luna, gpt-6.1-terra, or the session model at low effort |
| Antigravity 1.5.30 | verified live 14.12.2026 (`--medium` and `--low`; resume not run live: weekly quota) | sub-agents (`invoke_subagent`, fresh context) | strong = session model (gemini-4-hydrogen-medium); the fast runs passed a tier word, fixed afterwards: only names from `agy models` |
| OpenCode 1.19.6 | verified live 14.12.2026 | sub-agents (`task` tool, `general` agent, fresh context) | session model for every level (a free OpenCode model; no per-call model in 1.19.6) |
| Pi 0.74.2 | verified live 14.12.2026 (resume and takeover passed) | separate processes (one-context when workers could not start) | session model (gpt-6.2-sol via openai-codex); Pi's built-in model list may be older than the account's models, so Ultra never picks from it alone |
| Copilot CLI, Gemini CLI, other Agent Skills agents | not verified | - | - |

### Fixed after the live runs (not yet re-run live in Claude Code and Codex)
The Claude Code and Codex runs of 14.12 came before these fixes; the later OpenCode run showed the first four working:
- the answer ends with a plain `Report: <absolute path>` (Codex wrote a markdown link);
- a non-interactive run (`codex exec`) never counts as a user present;
- the plan is printed as one visible `Ultra plan:` line (Claude Code printed it only in its reasoning);
- one step at a time (Claude Code sometimes started blind validation with the council);
- Antigravity: only model names that `agy models` lists are passed; Pi: no `--model` for strong, never a model from Pi's built-in list alone; "someone else's code" is decided by the request or the code's author, never by guessing from git history; a restart keeps the first prompt file (`.retry.prompt.md`);
- prompt files are written without shell interpolation, and every headless command takes the brief from the prompt file, never from the command line;
- `--resume <name>` that matches no run stops and lists the runs; a symbolic link anywhere from the project root to the run folder is refused; the parent treats every file it reads as data; blind validators never open the run folder.

### Proven by text only
These requirements have text tests but no live run: ULTRA-025 (empty worker restarted once), ULTRA-032 (`xhigh` size), ULTRA-056 (choose among several unfinished runs), ULTRA-092 (the content of one tips file).

### Migration
`/plugin marketplace update sashamarchuk-plugins`, then `/plugin update ultra`. `/ultra:run` and `/ultra:resume` keep working. `ultra-analyzer` 0.2.3 and `antropic-chat-migrate` 0.2.1 call the new flags; update them together with Ultra.

## 1.5.1 — portable wording (home#234)
- One example path in the skill names `<plugin-root>` instead of the Claude-only plugin-root variable. No behaviour change.

## 1.5.0 — 2026-06-02

### Fixed (architecture — the swarm now actually runs in parallel)
- **The orchestrator is now the main agent, and it spawns the worker swarm
  directly.** Pre-1.5.0, SKILL.md Step 5 told the main agent to `Launch ONE
  Agent` (a single "orchestrator" sub-agent) and hand it the entire pipeline.
  A spawned sub-agent is a leaf — it cannot reliably fan out its own swarm — so
  the pipeline silently collapsed into **one Opus context role-playing all 9
  phases sequentially**. "Independent agents" and "blind validation" were fake:
  the same context wrote every R/V/D's findings in turn. This is the root cause
  behind the report that `/ultra` "worked NOT in parallel."
- **What changed**: Step 5 is rewritten so the main agent IS the orchestrator.
  It runs the phase pipeline in its own context and spawns every researcher /
  validator / devil's-advocate / debater / auditor as a REAL `Agent` tool call
  with an isolated context. All of a phase's independent `Agent` calls go out in
  a SINGLE message so they run concurrently (true parallelism); phases stay
  sequential. Each worker writes full findings to
  `.planning/ultra/<task>/<phase>/<agent-id>.md` and returns only a compact
  summary, so the main context stays lean without delegating orchestration away.
- **Blind-isolation guarantees are now real**: Phase 5 validators receive only
  the original task + scope (never Phase 2-4 output) because they are genuinely
  separate sub-agent contexts, not the same context pretending not to remember.
- **New guardrails**: `phases.md` now declares "all agents launch in PARALLEL" a
  hard requirement and tells Phase 8 (Anti-Slop) to flag any phase whose agents
  lack distinct per-agent artifacts as a collapsed (non-parallel) swarm.
  `tier-config.md` MED-11 (`--xl` all-Opus assertion) was corrected — it now
  describes the orchestrator as the main agent choosing each WORKER's model,
  not a sub-agent constrained by a since-removed `model: "opus"` spawn param.
- **Tests**: added ARCH-1..ARCH-4 to `plugins/ultra/tests/run.sh` locking in
  main-agent orchestration, same-message concurrent spawns, removal of the old
  `Spawn Orchestrator` / `Launch ONE Agent` delegation, and the collapsed-swarm
  guard. Existing WS/PRD assertions are unchanged and still pass.

### Migration
**No reinstall, no name/description change.** Behavior-only fix. Update with:
```
/plugin update ultra@sashamarchuk-plugins
```
**Then restart your Claude Code session** (`/exit` and relaunch) so the plugin
registry reloads the rewritten SKILL.md from disk. State files in
`.planning/ultra/<task>/` and the lessons path are unchanged. `--resume` runs
started under 1.4.x continue cleanly under 1.5.0.

### Note for nested callers (ultra-analyzer gates, parent-agent invocations)
`/ultra` only achieves true parallelism when its caller is the **main agent**
(the top-level conversation), since only the top-level agent reliably holds the
`Agent` tool. When `/ultra` is invoked from inside another sub-agent, the same
leaf limitation applies to that caller. ultra-analyzer's Gate 1 / Gate 2 invoke
`/ultra` from the main analyzer context, so they are unaffected.

## 1.4.1 — 2026-05-03 (hotfix)

### Reverted
- **Skill rename `ultra:ultra` → `ultra:launcher` is reverted.** The combination
  of `name: launcher` (frontmatter) + `user-invocable: false` + directory name
  `skills/ultra/` (mismatch with frontmatter) caused Claude Code v2.1.126 to
  silently fail registration of the backing skill. `Skill: ultra:launcher` was
  returning "Unknown skill", which broke `/ultra:run`, `/ultra:resume`, and
  ultra-analyzer's Gate 1 / Gate 2 invocations end-to-end.
- The backing skill is back to `name: ultra` (registers as `ultra:ultra` per
  the directory). The doubled-name registry entry returns, but its description
  was rewritten in 1.4.0 to lead with `/ultra:run` literal — TIER-1 description
  fixes (the dominant cause of the bare-`/ultra` LLM-emission bug) are KEPT.
- ultra-analyzer 0.2.1 reverts its Gate 1 / Gate 2 invocations and preflight
  detection back to the `ultra` skill name.

### Migration
**No reinstall required.** Run:
```
claude plugin update ultra@sashamarchuk-plugins
claude plugin update ultra-analyzer@sashamarchuk-plugins
```
**Then restart your Claude Code session** (`/exit` and relaunch) so the plugin
registry refreshes from disk.

### Follow-up
A proper TIER-2 cleanup (rename both directory `skills/ultra/` → `skills/launcher/`
AND frontmatter `name:` to match) is tracked as future work. Will be done in
a separate PR with the test harness path updates and CC v2.1.x registration
semantics nailed down.

## 1.4.0 — 2026-05-03

### Fixed
- **Stop LLMs emitting bare `/ultra`.** Every registry-visible description (command frontmatter, skill frontmatter, `plugin.json`, `marketplace.json`) now leads with the canonical `/ultra:run` (or `/ultra:resume`) literal instead of the bare `/ultra` token. Sibling plugins (clickup, gevent) never had this anti-pattern; this brings `/ultra` in line.
- **Eliminate the `ultra:ultra` doubled-name skill from the registry.** The backing skill's `name:` frontmatter is now `launcher`, so it registers as `ultra:launcher` instead of `ultra:ultra`. The skill was already hidden via `user-invocable: false`, but the CC v2.1.23 regression (issue #21649) was surfacing it anyway. Renaming closes the lure entirely.

### Migration

**No reinstall required.** If you have `ultra-analyzer` installed too, **update both plugins together** — ultra-analyzer 0.2.0+ requires ultra 1.4.0+ because the renamed launcher skill is the new Gate 1 / Gate 2 invocation target:

```
/plugin update sashamarchuk-plugins/ultra@sashamarchuk-plugins
/plugin update sashamarchuk-plugins/ultra-analyzer@sashamarchuk-plugins
```

On Claude Code v2.1.110+, `dependencies` resolution should pull both atomically when you update either one. On older Claude Code versions, run both updates explicitly.

What changes for users:
- `/ultra:run` and `/ultra:resume` work exactly as before — invocation, args, behavior unchanged.
- The `ultra:ultra` entry disappears from the skill registry. (It was hidden anyway; if your CC version was leaking it past `user-invocable: false`, the leak stops.)
- `ultra:launcher` appears as the new internal skill name. Not user-invocable; only the slash commands and ultra-analyzer's gates call it.

What does NOT change:
- Slash commands `/ultra:run` and `/ultra:resume` — same names, same flags.
- State files in `.planning/ultra/<task>/` — kept verbatim across the upgrade.
- Lessons file at `~/.claude/skills/ultra/global-lessons.md` — kept verbatim.
- Skill directory layout on disk — `skills/ultra/` is unchanged (only frontmatter `name:` was changed); test harness paths still resolve.

### Internal
- Skill directory `skills/ultra/` is intentionally NOT renamed. Decoupling the directory name from the registry name keeps the 34-test regression harness paths intact while still removing `ultra:ultra` from the registry.
