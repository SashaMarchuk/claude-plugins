#!/usr/bin/env bash
# task-launch: open ONE new iTerm2 session in <folder> and start the coding tool
# seeded with a prompt file. A tab in the window that holds a named session (by
# default the session that runs this script), otherwise a single fresh window, and
# the output says which — never an extra empty tab, never the window in front.
# Usage: launch_terminal.sh <folder> <prompt_file> [tool] [session]
#   tool: CLI to run (default: claude). A single command name, no arguments;
#         it must accept the starter prompt as its first argument.
#   session: open next to it: an iTerm2 session ID ($ITERM_SESSION_ID, or its part after
#         the colon) or a tty (/dev/ttys003). Default: $ITERM_SESSION_ID.
# The starter prompt is read from a file (never passed on the command line) so
# multi-line content and quotes survive intact. Always starts a FRESH session.
set -euo pipefail

FOLDER="${1:?usage: launch_terminal.sh <folder> <prompt_file> [tool]}"
PROMPT_FILE="${2:?usage: launch_terminal.sh <folder> <prompt_file> [tool]}"
TOOL="${3:-claude}"
SESSION="${4:-${ITERM_SESSION_ID:-}}"
SESSION="${SESSION##*:}"   # w0t1p0:<unique ID> -> <unique ID>; the position part goes stale
case $SESSION in ttys[0-9]*) SESSION=/dev/$SESSION ;; esac

[ -d "$FOLDER" ]      || { echo "task-launch: folder not found: $FOLDER" >&2; exit 1; }
[ -f "$PROMPT_FILE" ] || { echo "task-launch: prompt file not found: $PROMPT_FILE" >&2; exit 1; }

# Build a tiny self-deleting runner with the paths baked in shell-quoted (%q),
# so folders containing spaces/quotes/$ survive. It reads the prompt from the
# file at runtime and execs the tool with it as the first message.
RUNNER="$(mktemp "${TMPDIR:-/tmp}/task-launch-runner.XXXXXX")"
{
  printf '#!/usr/bin/env bash\n'
  printf 'rm -f -- "$0"\n'
  printf 'cd %q || exit 1\n' "$FOLDER"
  printf 'PROMPT="$(cat %q)"\n' "$PROMPT_FILE"
  printf 'exec %q "$PROMPT"\n' "$TOOL"
} > "$RUNNER"
chmod +x "$RUNNER"

# Where the tab goes: the window that holds one named session (a unique ID or a tty), found by that
# identity. Never "the current window": that is whatever window is in front at that moment, and it
# belongs to somebody else's work. No such session: a new window, and the output says so. When the
# windows cannot be read, nothing opens. iTerm2 is not brought to the front.
rc=0
out=$(osascript - "$SESSION" "bash '$RUNNER'" <<'OSA'
-- {window id, or 0 when a complete read finds no such session}; an error when no read is complete.
-- A tab that closes during a read makes it fail, so the lists are read twice and must be equal.
on windowOf(want)
  repeat 25 times
    try
      tell application "iTerm2"
        set w1 to id of every window
        set s1 to unique ID of every session of every tab of every window
        set t1 to tty of every session of every tab of every window
        set s2 to unique ID of every session of every tab of every window
        set w2 to id of every window
      end tell
      if w1 = w2 and s1 = s2 and (count of w1) = (count of s1) then
        repeat with i from 1 to count of s1
          repeat with j from 1 to count of item i of s1
            repeat with k from 1 to count of item j of item i of s1
              if (item k of item j of item i of s1) is want then return item i of w1
              if (item k of item j of item i of t1) is want then return item i of w1
            end repeat
          end repeat
        end repeat
        return 0
      end if
    end try
    delay 0.2
  end repeat
  error "the tabs kept changing while they were read"
end windowOf

on flat(xs)
  set found to {}
  repeat with i from 1 to count of xs
    repeat with j from 1 to count of item i of xs
      set end of found to item j of item i of xs
    end repeat
  end repeat
  return found
end flat

on run argv
  set {want, cmd} to argv
  set wid to 0
  if want is not "" then
    try
      set wid to windowOf(want)
    on error
      return "unread"
    end try
  end if
  tell application "iTerm2"
    if wid is 0 then
      set w0 to id of every window
      create window with default profile
      set w1 to id of every window
      set fresh to {}
      repeat with i from 1 to count of w1
        if w0 does not contain (item i of w1) then set end of fresh to item i of w1
      end repeat
      if (count of fresh) is not 1 then return "lost"
      set wid to item 1 of fresh
      set how to "window"
      set old to {}
    else
      set how to "tab"
      set old to my flat(unique ID of every session of every tab of (first window whose id is wid))
      tell (first window whose id is wid) to create tab with default profile
    end if
    -- The new session is the one ID that was not there before; it is reached by that ID only.
    repeat 10 times
      try
        set now_ to unique ID of every session of every tab of (first window whose id is wid)
        set fresh to {}
        repeat with k from 1 to count of now_
          repeat with j from 1 to count of item k of now_
            set u to item j of item k of now_
            if old does not contain u then set end of fresh to {k, u}
          end repeat
        end repeat
        if (count of fresh) is 1 then
          set {k, u} to item 1 of fresh
          tell (first session of (tab k of (first window whose id is wid)) whose unique ID is u)
            write text cmd
          end tell
          return how & " " & u
        end if
      end try
      delay 0.2
    end repeat
  end tell
  return "lost"
end run
OSA
) || rc=$?
fail() { rm -f -- "$RUNNER"; echo "task-launch: $1" >&2; exit 1; }
[ "$rc" -eq 0 ] || fail "could not drive iTerm2 — check System Settings → Privacy & Security → Automation"
case $out in
  "tab "*) where="in a new tab of the window you launched it from" ;;
  "window "*)
    if [ -z "$SESSION" ]; then where="in a NEW iTerm2 window (no session was named to open it next to)"
    else where="in a NEW iTerm2 window (no open session is $SESSION)"; fi ;;
  unread) fail "the iTerm2 tabs could not be read, so nothing was opened; try again" ;;
  *) fail "iTerm2 opened something, but the new session could not be told apart from others; nothing was started in it" ;;
esac

echo "task-launch: launched a fresh $TOOL session in $FOLDER, $where"
