: "${HO_TESTS_DIR:?start this file with tests/run.sh t_sessions_launch_orphan.sh}"
# home#186 (finding 14): an iTerm2 open that fails after the tab was made (here: another tab
# opens in the window at the same time, so no single new session is seen) left the launcher
# running in an untagged tab, with a record that said launch-failed and no handle. Now the
# launch finds the session its launcher started: it adopts the tab when the process's terminal
# names exactly one untagged session, and ends that exact process otherwise. No orphan stays.
. "$HO_TESTS_DIR/sessions-setup.sh"
jq '.terminal.app = "iterm2"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
ledger() { jq -c "select(.kind == \"$1\" and .name == \"$2\")" "$run/ledger.jsonl"; }

# ps that knows each fake tab's terminal: a process's tty is the tab whose command it descends
# from (fake tabs have no real terminal). Every other ps call is the real one.
mkdir -p "$base/psbin"
cat > "$base/psbin/ps" <<'SH'
#!/bin/bash
if [ "${1-} ${2-} ${3-}" = "-o tty= -p" ]; then
  p=$4
  for _ in 1 2 3 4 5 6 7 8; do
    for f in "$HO_FAKE_TERM_DIR"/*.pid; do
      [ -f "$f" ] && [ "$(cat "$f")" = "$p" ] && { echo "tty$(basename "$f" .pid)"; exit 0; }
    done
    p=$(/bin/ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
    [ -n "$p" ] && [ "$p" != 1 ] || break
  done
  echo '??'; exit 0
fi
exec /bin/ps "$@"
SH
chmod +x "$base/psbin/ps"

# ---- adopted: the tab is found by its terminal and tagged; the launch goes on --------------
rc=0; out=$(PATH="$base/psbin:$PATH" HO_FAKE_ITERM_INSERT=1 launch a1 2>"$base/a1.err") || rc=$?
assert_eq "finding 14: the launch whose open saw two new tabs succeeds by adoption" 0 "$rc"
assert_contains "finding 14: the open's own reason is kept" "$(ledger session-launch-adopted a1)" "not exactly one"
assert_eq "finding 14: the record is running with a handle" "running yes" "$(rec a1 '"\(.status) \(if (.handle // "") != "" then "yes" else "no" end)"')"
h1=$(rec a1 .handle)
assert_eq "finding 14: the adopted tab carries the run, owner and session tags" "$(rec a1 .session_id)" "$(cat "$HO_FAKE_TERM_DIR/$h1.var.user.ho_session_id")"
assert_eq "finding 14: the other new tab is not touched" "" "$(grep -E 'osascript (tag|close) ' "$HO_FAKE_TERM_DIR/calls.log" | grep -v " $h1 " || true)"
assert_eq "finding 14: no launch-failed line for the adopted session" "" "$(ledger session-launch-failed a1)"
assert_eq "finding 14: no close flag is left" no "$([ -e "$run/sessions/a1.closing" ] && echo yes || echo no)"
p1=$(rec a1 .pid)
assert_eq "finding 14: the adopted session runs" alive "$(alive "$p1" && echo alive || echo gone)"

# ---- not adoptable: the terminal of the process is unknown; that exact process ends ----------
rm -f "$HO_FAKE_TERM_DIR/windows" "$run/terminal/windows.json"
rc=0; HO_FAKE_ITERM_INSERT=1 launch a2 >/dev/null 2>"$base/a2.err" || rc=$?
assert_eq "finding 14: a launch that cannot adopt its tab fails" 70 "$rc"
assert_contains "finding 14: the failure line carries the open's reason" "$(ledger session-launch-failed a2)" "terminal did not open: iTerm2 open saw"
pid2=$(jq -r 'select(.kind == "session-launch-orphan-ended" and .name == "a2") | .pid' "$run/ledger.jsonl")
assert_eq "finding 14: the process its launcher started is ended, by its exact PID" "yes ended" \
  "$([ -n "$pid2" ] && echo yes || echo no) $(jq -r 'select(.kind == "session-launch-orphan-ended" and .name == "a2") | .result' "$run/ledger.jsonl")"
assert_eq "finding 14: that process is gone" gone "$(wait_gone "$pid2" && echo gone || echo alive)"
assert_eq "finding 14: the record stays launch-failed" launch-failed "$(rec a2 .status)"
assert_eq "finding 14: its worker slot is given back" no "$([ -f "$run/slots/worker/a2.json" ] && echo yes || echo no)"
