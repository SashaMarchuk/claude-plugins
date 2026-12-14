---
type: tool_used
tool: Skill
input_match: '"skill"\s*:\s*"(?:(?:[\w-]+:)?harness-status|harness:status)"'
min: 0
max: 0
arm: both
---

Claude Code keeps the harness skills hidden and runs the command `/harness:status` instead, through the same Skill tool; the match accepts either.
