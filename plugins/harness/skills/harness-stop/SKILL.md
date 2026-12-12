---
name: harness-stop
description: "Stop the current harness run, soft (finish the current step, the task or the ticket) or hard (a stop message, or close everything now), with an optional own message. Use when the person asks to stop or pause the harness."
user-invocable: false
disable-model-invocation: true
---

# Stop the harness run

The Codex form of the Claude Code command `/harness:stop`.

1. Read `<plugin-root>/codex/README.md` and follow its rules. The plugin root is two folders above this file, after following links.
2. Then follow `<plugin-root>/commands/stop.md`. Its arguments are `[soft:step|soft:task|soft:ticket|hard:message|hard:now] [--ticket ID]... [--message TEXT]`. When the person named no stop type, ask which one in plain text, `soft:step` first.
