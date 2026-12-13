## Why

The owner wants users and projects to save their own flows under a code name and reuse them, and wants a separate "configure flow" command in the marketplace, different from plain configuration, added to the marketplace first and then used by Ultra.

## What Changes

- Saved flows at user or project level, under names that must not clash.
- A configure-flow skill for Ultra that lists, shows, creates and removes saved flows. Module switches stay in plain settings (2.0).
- Each saved flow is stored whole, so layers never mix its fields. Project flows live in the committed project settings.
- The skill is named `ultra-flow`. Each of the five CLIs is checked with a real local run before release, as in 2.0.
- The run-time clash check needs a per-layer read from the marketplace-base resolver, added in the base convention PR.
- Depends on a marketplace-base convention for optional per-plugin configure-flow skills.

## Capabilities

### New Capabilities
None.

### Modified Capabilities
- `ultra/flows`: saved custom flows (added requirements only).

## Non-goals

- Flows shared between plugins.
- Any change to the built-in levels.

## Impact

- `plugins/ultra/`: `config.defaults.json`, one more skill; minor version.
- Waits for `rework-ultra-2-0` and the marketplace-base convention.
