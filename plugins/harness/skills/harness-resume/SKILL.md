---
name: harness-resume
description: "Resume the last harness run of this project after a stop, a crash, a reboot or a quit terminal app: lift the stop, reopen sessions by their ID and restart the orchestrator and the watch script. Use when the person asks to resume or continue the harness."
user-invocable: false
disable-model-invocation: true
---

# Resume the harness run

The Codex form of the Claude Code command `/harness:resume`.

1. Read `<plugin-root>/codex/README.md` and follow its rules. The plugin root is two folders above this file, after following links.
2. Then follow `<plugin-root>/commands/resume.md`. Its argument is an optional run folder.
