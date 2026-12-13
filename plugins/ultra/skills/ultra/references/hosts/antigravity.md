# Tips: Antigravity (agy)

Checked with agy 1.5.30 (flags read from `--help` and the docs; not yet run live).

- Marker: none documented. Name the CLI from your own instructions and tool names.
- Sub-agents: `invoke_subagent`; each starts with a fresh context. No per-call model: every sub-agent worker runs on the session model, so the fast level is "session model" in sub-agent mode.
- Do not use `/swarm` or `/teamwork`: Ultra never relies on team modes.
- Separate processes (only when `invoke_subagent` is missing):
  `agy -p "<brief>" --model <name> --mode plan --output-format text > <worker file>`
  `agy models` lists the names. `--mode plan` is the closest to read-only and may block run checks; mark those claims "read, not run".
- A refused approval in print mode still exits 0: treat an empty output as an empty worker.
