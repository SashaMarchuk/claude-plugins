---
name: harness-doctor
description: "Check whether the harness can run in this project on this machine: config, runtime logins, skills, versions, terminal and remote access. Reads only. Use when the person asks whether the harness is ready or why a run does not start."
user-invocable: false
disable-model-invocation: true
---

# Check the harness

1. Read `<plugin-root>/codex/README.md` and follow its rules. The plugin root is two folders above this file, after following links.
2. Run `<plugin-root>/bin/harness doctor` from the project's main checkout. It changes nothing.
3. Show its verdict line and every missing item with its install step, as printed. Put the missing items first.
4. When it offers `harness flow install <flow> --yes`, ask the person in plain text whether to run it. Run it only after a clear yes in this session, then run `doctor` again and show the new verdict.
