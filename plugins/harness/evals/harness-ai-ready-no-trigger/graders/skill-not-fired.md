---
type: tool_used
tool: Skill
input_match: '"skill"\s*:\s*"(?:(?:[\w-]+:)?harness-ai-ready|harness:ai-ready)"'
min: 0
max: 0
arm: both
---

Claude Code keeps the harness skills hidden and runs the command `/harness:ai-ready` instead, through the same Skill tool; the match accepts either.
