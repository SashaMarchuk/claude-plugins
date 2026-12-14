# Tips: OpenCode

Checked with OpenCode 1.19.6; run live 14.12.2026 (sub-agents, session model).

- Marker: `OPENCODE=1` (also `AGENT=1`) in shell commands.
- Skill folder: OpenCode finds this skill in the project's `.agents/skills/`.
- Sub-agents: the `task` tool with `subagent_type: "general"`, `description` and `prompt` (renamed `subagent` in newer builds). Child sessions start with a fresh context. No per-call model in 1.19.6: sub-agent workers run on the session model.
- The `general` agent may edit files and run any shell command. The worker contract is the only read-only guard here, so repeat rules 5 and 6 of the contract at the top of each brief.
- Fast level: the saved setting `models.fast.opencode` when set; with a router and no saved value, ask once (a user present) or use the session model.
- Separate processes (only without the sub-agent tool):
  `opencode run -m '<provider/model>' --agent <read-only agent> --pure "$(cat '<prompt file>')" > '<worker file>'`
  The brief comes only from the prompt file; never type it on the command line.
  OpenCode has no read-only flag: use an agent whose permissions deny `edit` and shell, else mark run checks "read, not run". `opencode models` lists `provider/model` names.
- A model that answers "Model is unavailable" still exits 0: check the output, and treat that answer as an empty worker.
