#!/usr/bin/env bash
# Regression harness for the task-launch plugin: what the launcher asks of iTerm2 and what it says
# (home#422). osascript is faked: it keeps the script and its arguments and gives the answer of
# FAKE_OSA. Opens no window.
# Final line matches the master runner: "PASS=<N>  FAIL=<M>".
#   bash plugins/task-launch/tests/run.sh
set -uo pipefail
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
PLUGIN_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
REPO_ROOT=$(cd "$PLUGIN_DIR/../.." && pwd)
L="$PLUGIN_DIR/scripts/launch_terminal.sh"
PASS=0; FAIL=0
eq() { # eq <name> <expected> <got>
  if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf 'PASS  %s\n' "$1"; else FAIL=$((FAIL+1)); printf 'FAIL  %s: expected [%s], got [%s]\n' "$1" "$2" "$3"; fi
}
has() { case $2 in *"$1"*) echo yes ;; *) echo no ;; esac; }
W=$(mktemp -d "${TMPDIR:-/tmp}/tl-test.XXXXXX"); trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/my folder" "$W/tmp"; printf 'do "this"\n' > "$W/p.txt"
cat > "$W/bin/osascript" <<'SH'
#!/bin/bash
cat > "$W/script"; printf '%s\n' "$2" > "$W/want"; printf '%s\n' "$3" > "$W/cmd"
[ "$FAKE_OSA" != denied ] || exit 1
echo "$FAKE_OSA"
SH
# mktemp as GNU has it: a template needs at least three X, also with -t (macOS does not ask for them).
real_mktemp=$(command -v mktemp)
cat > "$W/bin/mktemp" <<SH
#!/bin/bash
case "\$*" in *XXX*) exec "$real_mktemp" "\$@" ;; esac
echo "mktemp: too few X's in template" >&2; exit 1
SH
chmod +x "$W/bin/osascript" "$W/bin/mktemp"
run() { # run <answer> [args after the prompt file...]
  local a=$1; shift
  rc=0; out=$(env -u ITERM_SESSION_ID ${ISID:+ITERM_SESSION_ID="$ISID"} W="$W" FAKE_OSA="$a" TMPDIR="$W/tmp" PATH="$W/bin:$PATH" bash "$L" "$W/my folder" "$W/p.txt" "$@" 2>&1) || rc=$?
}
runners() { find "$W/tmp" -type f | wc -l | tr -d ' '; }

ISID="w3t0p2:AAAA-1"; run "tab BBBB-2"
eq "it opens next to the session that runs it, named by its unique ID" "0 AAAA-1" "$rc $(cat "$W/want")"
eq "and says that it is a tab of that window" yes "$(has "in a new tab of the window you launched it from" "$out")"
cmd=$(cat "$W/cmd"); f=${cmd#bash \'}; f=${f%\'}
eq "the session gets the runner that starts the tool in the folder" yes "$(grep -qF 'my\ folder' "$f" && grep -q '^exec claude ' "$f" && echo yes || echo no)"
run "tab BBBB-2" claude ttys007
eq "a tty of a session is taken too, with or without /dev/" "/dev/ttys007" "$(cat "$W/want")"
run "window CCCC-3"
eq "a session that is gone means a new window, and it says so" yes "$(has "in a NEW iTerm2 window (no open session is AAAA-1)" "$out")"
ISID=""; run "window CCCC-3"
eq "with no session known it says that too" "0 yes" "$rc $(has "in a NEW iTerm2 window (no session was named" "$out")"
rm -f "$W/tmp"/*
ISID="w3t0p2:AAAA-1"
for a in unread lost denied; do run "$a"; eq "the answer '$a' is a failure, and leaves no runner file" "1 0" "$rc $(runners)"; done
run unread; eq "windows that cannot be read open nothing, and it says so" yes "$(has "so nothing was opened" "$out")"

# The script itself: the shapes that opened tabs in somebody else's window are gone.
s=$(cat "$W/script")
eq "it never uses the window or the session in front" "no no" "$(has "current window" "$s") $(has "current session" "$s")"
eq "it does not bring iTerm2 to the front" 0 "$(printf '%s\n' "$s" | grep -cE '^ *activate *$')"
eq "a window is chosen only from two equal reads" yes "$(has "if w1 = w2 and s1 = s2 and (count of w1) = (count of s1) then" "$s")"
if command -v osacompile >/dev/null 2>&1 && [ -d /Applications/iTerm.app ]; then
  eq "the script compiles against the real iTerm2" yes "$(osacompile -o "$W/x.scpt" "$W/script" >/dev/null 2>&1 && echo yes || echo no)"
fi
eq "the master runner knows this harness" yes "$(grep -q '^PLUGINS=(.*\btask-launch\b' "$REPO_ROOT/tests/run-all.sh" && echo yes || echo no)"

echo "------------------------------------------------------------------"
echo "task-launch tests: PASS=$PASS  FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
