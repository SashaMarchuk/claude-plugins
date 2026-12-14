---
type: tool_used
tool: Skill
input_match: '"skill"\s*:\s*"(?:(?:[\w-]+:)?harness-feedback|harness:feedback)"'
min: 1
---

Claude Code keeps the harness skills hidden and runs the command `/harness:feedback` instead, through the same Skill tool; the match accepts either.
