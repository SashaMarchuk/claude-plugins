# /antropic-chat-migrate changelog

## 0.2.1 — gates call Ultra 2.0 (home#254)
- The three machine gates call the `ultra` skill with a 2.0 level flag and `--fresh --verdict`. Tiers small, medium, large, xl map to `--low`, `--medium`, `--high`, `--xhigh`. Note: Ultra 2.0's `--medium` is a lighter set than 1.5's.
- A gate reads the report path from the last line of Ultra's answer (`Report: <path>`), copies that report to `<run>/validation/gate<N>-<timestamp>.md` and reads its first line `Verdict: PASS` or `Verdict: FAIL`. Gate 2 takes its revise-list from the confirmed problems under the verdict line.
- Runs started before this version keep their stored old tier flag; Ultra 2.x maps it with a notice. Needs Ultra 2.x (2.0.0 or later): with Ultra 1.5 the gates do not get a verdict line and fail.

## 0.2.0 — renamed from claude-migrate; skills portable to every agent (home#234)
- **The plugin is now `antropic-chat-migrate`.** Claude Code reserves plugin names that start with `claude-`, so `claude plugin validate --strict` refused the old name. Commands are now `/antropic-chat-migrate:<command>`; each command and skill works as before.
- Skills name the plugin folder `<plugin-root>` (two folders above each `SKILL.md`) instead of the Claude-only plugin-root variable.
- Skill names are unique across the marketplace: `health`, `help`, `init`, `progress` and `run` are now `migrate-health`, `migrate-help`, `migrate-init`, `migrate-progress` and `migrate-run`. The commands front the renamed skills.
- Run folders stay where they were: `.planning/claude-migrate/<run>/`, and the `CLAUDE_MIGRATE_*` environment variables keep their names, so a run started under the old name resumes under the new one.
- Migration: an installed `claude-migrate` stops getting updates. Reinstall it under the new name: `/plugin marketplace update sashamarchuk-plugins`, `/plugin uninstall claude-migrate@sashamarchuk-plugins`, then `/plugin install antropic-chat-migrate@sashamarchuk-plugins` (Codex: `codex plugin marketplace upgrade`, then `codex plugin add antropic-chat-migrate@sashamarchuk-plugins`). Then use `/antropic-chat-migrate:resume <run>` for a run in progress.

## 0.1.0 - 2026-06-02

First beta release. Universal Claude-to-Claude account migrator.

### Added
- **State machine + resume-able pipeline.** `init -> pre-split-gate -> split -> preflight -> filter-gate -> distill -> synthesize -> build-page -> verify-gate -> ready -> [pre-apply-gate -> apply -> finalize] -> done`, driven by a locked, rename(2)-atomic `state.json` and a filesystem work-queue (a unit's directory IS its state). Kill at any point and run `/claude-migrate:resume <run>`.
- **Always-on byte-exact copy page (the reliable floor).** Every run produces and verifies a self-contained `out/index.html` you can use with zero tooling, even if you never enter the browser accelerator.
- **Confirmation-gated browser automation (optional).** When a pre-authenticated browser is reachable, `apply` runs in-session and serially creates projects, seeds each chat, awaits the first turn, renames, then swaps every project to its steady-state instructions. Login is never scripted.
- **Source/sink universality.** Four shipped connectors (`sources/export-file`, `sources/browser`, `sinks/copy-page`, `sinks/browser`) as `connector.md` contracts; the universal `source`/`sink` skills execute a fixed 7-op contract each. The pipeline never branches on mode.
- **Deterministic transform.** Unit IDs follow sorted-uuid order; token estimates and the cost estimate are computed in `bin/parse-export.cjs` (never by a model); two runs over the same export produce identical briefs, payloads, and per-project artifacts.
- **/ultra gates at three boundaries.** Pre-split, verify, and pre-apply machine-gates invoke `/ultra:run`; atomic steps run no swarm.
- **PII safety net.** `users.json` is read for a hash only and never copied; live extraction strips secrets before writing; `run.log` reasons and errors are pre-redacted; a `PostToolUse`/`Write` hook is the last-resort tripwire (warns only, never blocks). Run dirs ship a `.gitignore`.
- **9 slash commands** (`init`, `run`, `resume`, `confirm`, `progress`, `verify`, `health`, `config`, `help`) over 17 skills.
- Requires the [`ultra`](https://github.com/SashaMarchuk/claude-plugins/tree/main/plugins/ultra) plugin and a local Node + Playwright runtime for byte-exact verification.

### Migration

**No reinstall required** for future updates. To update this plugin once newer releases exist:

```
claude plugin update claude-migrate@sashamarchuk-plugins
```

On Claude Code v2.1.110+, the `dependencies: ["ultra"]` field auto-resolves the `ultra` dependency, so updating `claude-migrate` alone pulls both. On older Claude Code versions, also update `ultra` explicitly:

```
claude plugin update ultra@sashamarchuk-plugins
```

**Then restart your Claude Code session** so the plugin registry refreshes.

What does NOT change across updates:
- Slash commands `/claude-migrate:init`, `/claude-migrate:run`, `/claude-migrate:resume`, `/claude-migrate:confirm`, `/claude-migrate:progress`, `/claude-migrate:verify`, `/claude-migrate:health`, `/claude-migrate:config`, `/claude-migrate:help` - same names, same args.
- Per-run state in `.planning/claude-migrate/<run-name>/` - kept verbatim across the upgrade; in-progress runs resume normally.
- Shipped connector contracts, config/selectors templates, and the copy-page DOM contract - unchanged unless a release note says otherwise.
