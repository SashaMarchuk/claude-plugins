# Tips: Claude Code

Checked with Claude Code 2.1.346 (flags read from `--help`; not yet run live with Ultra 2.0).

- Marker: `CLAUDECODE=1` in every shell; `AI_AGENT` starts with `claude-code`.
- Sub-agents: the Agent tool. Start every worker as `subagent_type: "general-purpose"`. Never `fork` (it inherits your whole context) and never a built-in type with its own model, such as Explore.
- Fast level: pass `model: "haiku"` on the Agent call. Strong: omit `model` (session model). A user setting for the sub-agent model may override both; say "session model (or your sub-agent model setting)" in the plan line.
- Many sub-agents run at once: start all workers of a step in one message.
- Separate processes (only when the Agent tool is missing):
  `claude -p "<brief>" --model <alias> --disallowedTools "Edit Write NotebookEdit" --output-format text > <worker file>`
  Run from the project root. The worker can read and run checks; it cannot edit.
- Asking the user: the ask-user tool, when it is in your tool list.
