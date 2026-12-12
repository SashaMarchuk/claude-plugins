---
name: harness-ai-ready
description: "Prepare this repository for AI development: review the agent instructions file, add an AGENTS.md link, SECURITY.md and hooks where they fit. Use when the person asks to make a repository ready for AI agents. To configure the harness itself, use harness-config."
user-invocable: false
disable-model-invocation: true
---

# Make a repository AI-ready

The form of the Claude Code command `/harness:ai-ready` for agents without plugin commands.

1. Read `<plugin-root>/codex/README.md` and follow its rules. The plugin root is two folders above this file, after following links.
2. Then follow `<plugin-root>/commands/ai-ready.md`. Its argument is an optional focus the person named. Every question there is asked in plain text, one per message (rule 5 of the README).
