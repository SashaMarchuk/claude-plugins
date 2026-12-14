# Tips: Antigravity (agy)

Checked with agy 1.5.30; run live 14.12.2026 (sub-agents; `--medium` and `--low` passed; resume not run live: weekly quota).

- Marker: none documented. Name the CLI from your own instructions and tool names.
- Sub-agents: `invoke_subagent`; each starts with a fresh context. It takes a `Model` argument.
- Model: pass only a name that `agy models` lists, never a tier word such as `flash`. Fast: a lighter listed name of the session's model (such as its `-low` variant). Strong: omit `Model` (session model). Record the name you actually passed.
- Do not use `/swarm` or `/teamwork`: Ultra never relies on team modes.
- Separate processes (only when `invoke_subagent` is missing):
  `agy -p "$(cat '<prompt file>')" --model '<name>' --mode plan --output-format text > '<worker file>'`
  The brief comes only from the prompt file; never type it on the command line. `--mode plan` is the closest to read-only and may block run checks; mark those claims "read, not run".
- A refused approval or a quota error in print mode still exits 0: check the output, and treat it as an empty worker.
