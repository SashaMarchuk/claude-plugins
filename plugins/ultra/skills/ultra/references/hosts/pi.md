# Tips: Pi

Checked with Pi 0.74.2; run live 14.12.2026 (separate processes and one-context seen; resume and takeover passed).

- Marker: `PI_CODING_AGENT=true` (also `AI_AGENT=pi`). `PI_MODEL` and `PI_PROVIDER` are empty in 0.74.2: you cannot read your session model from the shell.
- Sub-agents: none built in. Use separate processes, all of a step started at once in the background:
  `pi -p --no-session --no-extensions --no-skills --tools read,grep,find,ls "$(cat '<prompt file>')" < /dev/null > '<worker file>'`
  Add `--model '<provider/id>'` only for a saved fast model. The brief comes only from the prompt file; never type it on the command line. `< /dev/null` keeps the process from waiting on input.
  The tool list has no shell, so workers cannot run checks: their run claims are "read, not run" and you re-run the key checks in the closing check.
- Strong: no `--model`; the worker runs on Pi's configured default model, which is the session model here.
- Fast: the saved setting `models.fast.pi`; else no `--model` (session model). Never pick a model from `pi --list-models` alone: its built-in list may be older than the account's models and lists models the account cannot use.
