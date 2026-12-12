---
name: harness-feedback
description: "Report a problem with the harness: shows the full issue text first and files it in the plugin's repository only after the person's yes. Use when the person wants to report a harness bug or problem."
user-invocable: false
disable-model-invocation: true
---

# Report a harness problem

The form of the Claude Code command `/harness:feedback` for agents without plugin commands.

1. Read `<plugin-root>/codex/README.md` and follow its rules. The plugin root is two folders above this file, after following links.
2. Then follow `<plugin-root>/commands/feedback.md`. Its argument is what went wrong, in the person's own words. Nothing is filed without a clear yes in this session.
