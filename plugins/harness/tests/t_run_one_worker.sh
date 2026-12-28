: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_one_worker.sh}"
# home#186 (M6, ticket #74): one lane never has two live step workers. Two ticks that ran at the
# same moment each moved the ticket and launched an execution worker on the same worktree. Now a
# tick holds the run's tick lock (a second tick changes nothing), and a step launch first looks
# for a worker of the same step that is still at work.
RUN_STEPS='["plan","execute"]'
. "$HO_TESTS_DIR/run-setup.sh"
assert_contains "setup: the first step runs" "$out" "launched $t plan"
launches() { jq -s --arg n "w$t-$1" '[.[] | select(.kind == "session-launch" and (.name | startswith($n)))] | length' "$run/ledger.jsonl"; }

# The ticket's record lost track of its running worker (as in the race): the next tick finds the
# worker still at work and launches no second one.
jq '.session = ""' "$run/orch/$t.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t.json"
out=$(tick)
assert_eq "M6: a step whose worker is still at work gets no second worker" 1 "$(launches plan)"
assert_contains "M6: the tick reports the step as at work" "$out" "working $t plan"
assert_eq "M6: one ledger line names the running worker" "w$t-plan" \
  "$(jq -r 'select(.kind == "orch-step-running") | .session' "$run/ledger.jsonl")"

# A live tick holds the lock: a second tick prints tick-busy and changes nothing.
lock="$run/orch/.tick.lock"
sleep 30 & holder=$!
echo "$holder" >> "$base/extra.pids"
mkdir "$lock" && printf '%s %s\n' "$holder" "$(LC_ALL=C TZ=UTC ps -o lstart= -p "$holder" | sed 's/^ *//; s/ *$//')" > "$lock/pid"
pass plan
out=$(tick)
assert_contains "M6: a tick while another tick runs changes nothing" "$out" "tick-busy $holder"
assert_eq "M6: the busy tick does not read the step result" 0 "$(printf '%s\n' "$out" | grep -c "step-done $t plan" || true)"
# Its holder is gone: the next tick takes the lock over and moves the ticket.
ho_test_kill "$holder"
wait "$holder" 2>/dev/null || true
out=$(tick)
assert_contains "M6: a lock whose holder is gone is taken over; the ticket moves on" "$out" "step-done $t plan"
assert_eq "M6: one ledger line for the take-over" 1 "$(ledger_n orch-tick-lock-taken-over)"
assert_eq "M6: the tick removes its lock at the end" no "$([ -e "$lock" ] && echo yes || echo no)"
