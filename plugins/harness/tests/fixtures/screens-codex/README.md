# Codex screens

Captures of a real Codex 0.171.0 terminal UI (`codex --no-alt-screen`) in tmux, taken with `tmux capture-pane -p -e` (colour codes kept), 2026-12-09, in a throwaway repository. `t_sessions_codex.sh` shows each one as a session's screen and checks what the delivery screen gate makes of it:

- `idle.txt`: an idle session after three turns, with the earlier prompts above the input line and the startup warnings badge on the shortcuts line. Reads empty; the hook log then decides.
- `busy.txt`: a turn in progress (`Working (... esc to interrupt)` above the input line). Reads busy.
- `draft.txt`: text on the input line. Reads as a draft.
- `quit-typed.txt`: `/quit` typed, with Codex's command menu above the input line. Reads as a draft that holds exactly `/quit`.
- `trust.txt`, `hooks-review.txt`, `update.txt`: the folder trust, hook review and update dialogs. Read as no idle input line.
- `draft-badge.txt`: a typed line that was not sent; while the input line holds text, Codex shows the warnings badge alone on the shortcuts line (captured from a harness session on Codex 0.171.0).
- `t_codex_queue_busy.sh` strips the colour codes from `idle.txt` and `draft.txt` to stand for the same screens on iTerm2, which gives no colour: the dim placeholder `Ask Codex to do anything` then looks like typed text and must still read empty (home#186).
- `idle-45.txt`, `idle-35.txt`: an idle session at 45 and 35 columns (Codex 0.171.0, 2026-12-09): the folder is cut with `…` and the shortcuts line has no `· ? for shortcuts`; at 35 the badge reads `⚠ 3 · f2`. Read empty, styled and plain (home#186).
- `busy-queued-45.txt`: a turn in progress at 45 columns with a message queued by `codex queue`: the screen shows nothing of the queued message. Reads busy.
- `quit-typed-200.txt`, `quit-typed-60.txt`, `quit-typed-44.txt`: `/quit` typed into an idle session at 200, 60 and 44 columns (Codex 0.171.0, 2026-12-10): the popup line `› /quit  exit Codex` above the input line, no shortcuts line, and at 60 and 44 the model line wrapped onto a second line. `t_codex_close_typed.sh` shows each as the screen after typing; each reads as exactly `/quit`, styled and plain.
