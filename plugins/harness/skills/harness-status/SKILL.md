---
name: harness-status
description: "Show the state of the current harness run: stop state, sessions and their liveness, each ticket's state and its lane's phase, merges, limits and what waits for a person. Reads only. Use when the person asks how the harness run is going."
user-invocable: false
disable-model-invocation: true
---

# Show the harness run

The Codex form of the Claude Code command `/harness:status`.

1. Read `<plugin-root>/codex/README.md` and follow its rules. The plugin root is two folders above this file, after following links.
2. Then follow `<plugin-root>/commands/status.md`. Its argument is an optional run folder.
