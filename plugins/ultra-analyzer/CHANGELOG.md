# /ultra-analyzer changelog

## 0.2.3 — gates call Ultra 2.0 (home#254)
- Both gates call the `ultra` skill with a 2.0 level flag and `--fresh --verdict`. Profiles map small, medium, large, xl to `--low`, `--medium`, `--high`, `--xhigh`. Note: Ultra 2.0's `--medium` is a lighter set than 1.5's.
- A gate reads the report path from the last line of Ultra's answer (`Report: <path>`), copies that report to `<run>/validation/gate<N>-<timestamp>.md` and reads its first line `Verdict: PASS` or `Verdict: FAIL`. Gate 2 takes its revise-list from the confirmed problems under the verdict line.
- Runs started before this version keep their stored old tier flag; Ultra 2.x maps it with a notice. Needs Ultra 2.x (2.0.0 or later): with Ultra 1.5 the gates do not get a verdict line and fail.

## 0.2.2 — skills portable to every agent (home#234)
- Skills name the plugin folder `<plugin-root>` (two folders above each `SKILL.md`) instead of the Claude-only plugin-root variable, so they read the same in Codex and other agents.
- The `resume` skill folder is renamed `resume-run`, its documented name. `/ultra-analyzer:resume-run` is unchanged; `/ultra-analyzer:resume` keeps working through a new alias command.
- Migration: `/plugin marketplace update sashamarchuk-plugins`, then `/plugin update ultra-analyzer`. No data moves.

## 0.2.1 — 2026-05-03 (hotfix)

### Reverted
- Gate 1 (pre-discover) and Gate 2 (pre-synthesize) invocations reverted from
  `ultra:launcher` back to `ultra` (the working form). Companion `ultra` plugin
  1.4.1 reverted the failed skill rename — see ultra/CHANGELOG.md for details.
- Preflight detection in `references/ultra-dep-preflight.md` reverted to probe
  for the `ultra` skill (was: `ultra:launcher`).
- Minimum `ultra` floor relaxed back to any version (was: `>= 1.4.0`).

### Migration
**No reinstall required.** Update both plugins together:
```
claude plugin update ultra@sashamarchuk-plugins
claude plugin update ultra-analyzer@sashamarchuk-plugins
```
**Then restart your Claude Code session** so the plugin registry refreshes.

## 0.2.0 — 2026-05-03

### Changed
- **Updated to call `ultra:launcher` instead of bare `ultra`** at Gate 1 (pre-discover) and Gate 2 (pre-synthesize). The companion `ultra` plugin renamed its backing skill in 1.4.0 to eliminate the `ultra:ultra` doubled-name registry entry; this release tracks that rename.
- Bumped minimum `ultra` plugin version to **1.4.0**. Older `ultra` versions are no longer compatible with the Gate 1 / Gate 2 invocations because they registered the launcher as `ultra:ultra`.
- Updated preflight detection in `references/ultra-dep-preflight.md` to probe for the `ultra:launcher` skill (was: `ultra`).

### Migration

**No reinstall required.** Update both plugins together:

```
/plugin update sashamarchuk-plugins/ultra@sashamarchuk-plugins
/plugin update sashamarchuk-plugins/ultra-analyzer@sashamarchuk-plugins
```

On Claude Code v2.1.110+, the `dependencies: ["ultra"]` field auto-resolves the dependency, so updating ultra-analyzer alone should pull both. On older Claude Code versions, run both updates explicitly.

What does NOT change:
- Slash commands `/ultra-analyzer:run`, `/ultra-analyzer:resume`, `/ultra-analyzer:init`, etc. — same names, same args.
- State files in `.planning/ultra-analyzer/<run-name>/` — kept verbatim across the upgrade.
- Connector specs, seed templates, validator behavior — unchanged.

If you update ultra-analyzer 0.2.0 without updating ultra to 1.4.0, Gate 1 will halt with the standard "ultra plugin not found" message because the preflight probes for `ultra:launcher` which only exists in ultra 1.4.0+.
