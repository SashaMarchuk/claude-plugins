# Tips: Claude Code

Checked with Claude Code 2.1.346; run live 14.12.2026 (sub-agents; fast = haiku, strong = session model). The separate-process command is not yet run live.

- Marker: `CLAUDECODE=1` in every shell; `AI_AGENT` starts with `claude-code`.
- Sub-agents: the Agent tool. Start every worker as `subagent_type: "general-purpose"`. Never `fork` (it inherits your whole context) and never a built-in type with its own model, such as Explore.
- Fast level: pass `model: "haiku"` on the Agent call. Strong: omit `model` (session model). A user setting for the sub-agent model may override both; say "session model (or your sub-agent model setting)" in the plan line.
- Many sub-agents run at once: start all workers of a step in one message.
- Separate processes (only when the Agent tool is missing):
  `claude -p --model '<alias>' --disallowedTools "Edit Write NotebookEdit" --output-format text < '<prompt file>' > '<worker file>'`
  The brief comes only from the prompt file on stdin; never type it on the command line.
  Run from the project root. The worker can read and run checks; it cannot edit.
- Asking the user: the ask-user tool, when it is in your tool list.
