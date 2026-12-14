# Tips: Codex

Checked with codex-cli 0.171.0; run live 14.12.2026 (sub-agents started by `spawn_agent`, fresh context). The separate-process command is not yet run live.

- Marker: `CODEX_THREAD_ID` in every shell command (`CODEX_SANDBOX` only when sandboxed).
- Sub-agents: `spawn_agent`, then `wait_agent`. Fresh context only: omit `fork_context` (or set it false); on the newer multi-agent tool set `fork_turns: "none"`.
- Fast level: pass `model` (and `reasoning_effort: "low"`) on `spawn_agent`. The tool description lists the models you may pass; pick a lighter one of the session's provider, described as fast or affordable. Strong: omit `model`.
- The tool text says to set `model` only on an explicit request: this skill is that request. Record in the prompt file what you passed.
- If the spawn tool is missing or `max_depth` forbids it, use separate processes:
  `codex exec -s read-only -m '<model>' --ephemeral -C '<project root>' -o '<worker file>' - < '<prompt file>'`
  The brief comes only from the prompt file on stdin; never type it on the command line.
  `-s read-only` is required: without it the user's own sandbox setting applies. A read-only worker cannot even make a temp folder, so its run checks become "read, not run"; you re-run the key checks in the closing check.
- Writes: Codex can write only under the folder it started in. Started in a subfolder, the project's `.planning/ultra/` may not be writable; the writability test then picks the session folder.
- `codex exec` (non-interactive) means no user is present: never ask and never wait for a yes. `--ask` is ignored with its notice, and a resume that finds a step marked running stops with the `--takeover` message unless the call has `--takeover`.
- Fast model: record in the prompt file the model and the `reasoning_effort` you actually passed.
