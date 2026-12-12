---
name: harness-config
description: "Configure the harness for this project and for you: flow, requirements format, autonomy and every other harness setting, and which committed config this machine uses. Use when the person asks to set up or configure the harness."
user-invocable: false
disable-model-invocation: true
---

# Configure the harness

The Codex form of the Claude Code command `/harness:config`.

1. Read `<plugin-root>/codex/README.md` and follow its rules. The plugin root is two folders above this file, after following links.
2. Then follow `<plugin-root>/commands/config.md`. Its argument is an optional setting the person wants to change. Every question there is asked in plain text, one per message (rule 5 of the README), and the limit of five questions still holds.
