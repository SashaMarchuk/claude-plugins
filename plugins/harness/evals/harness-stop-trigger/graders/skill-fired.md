---
type: tool_used
tool: Skill
input_match: '"skill"\s*:\s*"(?:(?:[\w-]+:)?harness-stop|harness:stop)"'
min: 1
---

Claude Code keeps the harness skills hidden and runs the command `/harness:stop` instead, through the same Skill tool; the match accepts either.
