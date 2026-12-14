# Tips: Pi

Checked with Pi 0.74.2 (flags read from `--help`; not yet run live).

- Marker: `PI_CODING_AGENT=true` (also `AI_AGENT=pi`). Shell commands also get `PI_MODEL` and `PI_PROVIDER`: the session model is known exactly.
- Sub-agents: none built in. Use separate processes, all of a step started at once in the background:
  `pi -p --no-session --no-extensions --no-skills --tools read,grep,find,ls --model '<provider/id>' "$(cat '<prompt file>')" > '<worker file>'`
  The brief comes only from the prompt file; never type it on the command line.
  The tool list has no shell, so workers cannot run checks: their run claims are "read, not run" and you re-run the key checks in the closing check.
- Fast level: the saved setting `models.fast.pi`; else a lighter model of the session's provider from `pi --list-models <provider>`; else ask once (a user present) or the session model. Strong: `--model "$PI_PROVIDER/$PI_MODEL"`.
