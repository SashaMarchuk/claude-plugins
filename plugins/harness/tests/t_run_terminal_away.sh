: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_terminal_away.sh}"
# claude-plugins#291: a launch waits up to terminal.open_timeout_seconds for a terminal app that gives no
# answer (120 s). Each launch of a tick waited that long, one after the other. After the first such wait
# the tick tries no other launch now; the next tick does. Counted in calls, never in seconds.
RUN_STEPS='["plan","execute"]'
# Four places: the sessions of the first step stay open and keep theirs.
RUN_CONFIG_EDIT='.limits.workers = 4 | .terminal = {app: "iterm2", call_timeout_seconds: 5, open_timeout_seconds: 30}'
. "$HO_TESTS_DIR/run-setup.sh"
t2=$(cd "$proj" && "$h" tickets add "Add a farewell" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
out=$(tick)
assert_contains "setup: the second ticket works too" "$out" "launched $t2 plan"
real_osa=$(command -v osascript)
cat > "$base/bin/osascript" <<SH
#!/bin/bash
[ ! -e "$base/away" ] || exec sleep 600
exec "$real_osa" "\$@"
SH
chmod +x "$base/bin/osascript"
jq '.terminal.open_timeout_seconds = 1 | .terminal.call_timeout_seconds = 1' "$c" > "$c.t" && mv "$c.t" "$c"
for x in "$t" "$t2"; do
  jq 'del(.session_key, .session, .keep) | .step = "execute"' "$run/orch/$x.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$x.json"
done
: > "$base/away"
n=$(ledger_n session-launch-waits)
out=$(tick)
assert_eq "#291: one launch of the tick waits for the terminal, not each" 1 "$(( $(ledger_n session-launch-waits) - n ))"
assert_contains "#291: the other ticket says why it waits" "$out" "terminal-away execute"
assert_eq "#291: both tickets stay at their step" "step execute step execute" "$(rec "$t" '"\(.phase) \(.step)"') $(rec "$t2" '"\(.phase) \(.step)"')"
rm -f "$base/away"
jq '.terminal.open_timeout_seconds = 30 | .terminal.call_timeout_seconds = 5' "$c" > "$c.t" && mv "$c.t" "$c"
out=$(tick)
assert_eq "#291: when the terminal answers, both start in one tick" 2 "$(printf '%s\n' "$out" | grep -cE "^launched ($t|$t2) execute" || true)"
