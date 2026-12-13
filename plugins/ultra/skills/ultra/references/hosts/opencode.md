# Tips: OpenCode

Checked with OpenCode 1.19.6 (flags read from `--help` and the binary; not yet run live).

- Marker: `OPENCODE=1` (also `AGENT=1`) in shell commands.
- Sub-agents: the sub-agent tool (`task` with `subagent_type` in 1.19.6, renamed `subagent` in newer builds). Child sessions start with a fresh context. 1.19.6 shows no per-call model, so sub-agent workers run on the session model or the agent's configured model.
- Fast level: the saved setting `models.fast.opencode` when set; with a router and no saved value, ask once (a user present) or use the session model.
- Separate processes (only without the sub-agent tool):
  `opencode run -m <provider/model> --agent <read-only agent> --pure "<brief>" > <worker file>`
  OpenCode has no read-only flag: use an agent whose permissions deny `edit` and shell, else mark run checks "read, not run". `opencode models` lists `provider/model` names.
