---
type: tool_used
tool: Skill
input_match: '"skill"\s*:\s*"(?:(?:[\w-]+:)?harness-run|harness:run)"'
min: 1
---

Claude Code keeps the harness skills hidden and runs the command `/harness:run` instead, through the same Skill tool; the match accepts either.
