---
name: harness-add
description: "Create a harness ticket from a plain description. Asks questions first until the outcome, scope and acceptance criteria are clear; unclear answers make a blocked ticket instead of a guessed one. Use when the person asks to add a task or ticket for the harness."
user-invocable: false
disable-model-invocation: true
---

# Add a harness ticket

The form of the Claude Code command `/harness:add` for agents without plugin commands.

1. Read `<plugin-root>/codex/README.md` and follow its rules. The plugin root is two folders above this file, after following links.
2. Then follow `<plugin-root>/commands/add.md`. Its argument is what the person wants implemented, in their own words. Every question there is asked in plain text, one per message (rule 5 of the README).
