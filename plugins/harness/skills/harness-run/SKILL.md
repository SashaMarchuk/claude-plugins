---
name: harness-run
description: "Start a harness run in this project: preflight, the orchestrator session and the watch script, then every ready ticket unattended. With an unfinished last run, it resumes that run instead. Use when the person asks to start or run the harness."
user-invocable: false
disable-model-invocation: true
---

# Start a harness run

The Codex form of the Claude Code command `/harness:run`.

1. Read `<plugin-root>/codex/README.md` and follow its rules. The plugin root is two folders above this file, after following links.
2. Then follow `<plugin-root>/commands/run.md`. Its arguments are `[--workers N] [--standby on|off]`, from the person's request.
