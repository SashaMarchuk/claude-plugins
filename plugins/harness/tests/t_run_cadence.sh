: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_cadence.sh}"
# A step's next step begins within seconds of its result (A/B re-run of the 1.0.1 candidate:
# steps advanced about every 2 min 30 s, because one tick read the result and only the next tick,
# a full "run wait" later, began the next step). Now one tick moves a ticket on after a finished
# move (H-165 continued into the kept session, H-086 the step gate still runs), and "run wait"
# returns as soon as an in-flight step's result is there. A result is taken only after the
# worker's turn ended (its hook log), so the next step never meets a busy session (H-089).

RUN_STEPS='["plan","execute","verify"]'
. "$HO_TESTS_DIR/run-setup.sh"
assert_contains "setup: the first step launches its session" "$out" "launched $t plan w$t-plan"
epoch() { jq -rn --arg d "$1" '$d | fromdateiso8601'; }
mtime() { stat -f %m "$1" 2>/dev/null || stat -c %Y "$1"; }
begin_ts() { jq -r --arg t "$t" --arg s "$1" 'select(.kind == "step-begin" and (.ticket | tostring) == $t and .step == $s) | .ts' "$run/ledger.jsonl" | tail -n 1; }

# 1. One tick takes the result and begins the next step.
pass plan
out=$(tick)
assert_contains "the tick takes the step's result" "$out" "step-done $t plan"
assert_contains "the same tick begins the next step in the kept session" "$out" "continued $t execute w$t-plan"

# 1b. A step with no terminal session (D37-RUNTIME-2) is taken only once its process exited, so
# a result it wrote before the exit does not wake "run wait"; the launcher's exit marker does.
# The record is edited to that mode for this check only, and put back after it.
srec="$run/sessions/w$t-plan.json"
cp "$srec" "$base/srec.keep"
jq '.mode = "noninteractive"' "$base/srec.keep" > "$srec"
printf 'pass\n' > "$run/orch/$t/execute.result"
s0=$(date +%s); w=$("$h" run wait "$run" 3); el=$(( $(date +%s) - s0 ))
assert_eq "D37-RUNTIME-2 a result before the process exit does not wake run wait (took ${el} s)" yes "$([ "$el" -ge 3 ] && echo yes || echo no)"
: > "${srec%.json}.ended"
s0=$(date +%s); w=$("$h" run wait "$run" 3); el=$(( $(date +%s) - s0 ))
assert_eq "D37-RUNTIME-2 an end marker with no exit code recorded does not wake run wait (took ${el} s)" yes "$([ "$el" -ge 3 ] && echo yes || echo no)"
printf '0\n' > "${srec%.json}.exit"
s0=$(date +%s); w=$("$h" run wait "$run" 20); el=$(( $(date +%s) - s0 ))
assert_eq "D37-RUNTIME-2 the recorded exit wakes run wait" due "$w"
assert_eq "D37-RUNTIME-2 run wait returns well before its maximum after the exit (took ${el} s)" yes "$([ "$el" -le 8 ] && echo yes || echo no)"
rm -f "${srec%.json}.ended" "${srec%.json}.exit" "$run/orch/$t/execute.result"
cp "$base/srec.keep" "$srec"

# 2. "run wait" returns as soon as the running step's result is there, not after the interval.
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
( sleep 1; pass execute ) &
s0=$(date +%s)
w=$("$h" run wait "$run" 20)
el=$(( $(date +%s) - s0 ))
wait
assert_eq "run wait says the next tick is due" due "$w"
assert_eq "run wait returns within 4 s of the result, not after the interval (took ${el} s)" yes "$([ "$el" -le 4 ] && echo yes || echo no)"
out=$(tick)
assert_contains "the tick after the wait begins the next step" "$out" "continued $t verify w$t-plan"
gap=$(( $(epoch "$(begin_ts verify)") - $(mtime "$run/orch/$t/execute.result") ))
assert_eq "the next step began within 6 s of the result (took ${gap} s)" yes "$([ "$gap" -le 6 ] && echo yes || echo no)"
echo "result to next step-begin: ${gap} s (wait ${el} s)" >> "$HOME/step-cadence.txt"

# 3. A result written while the worker's turn still runs is taken once the turn ended.
sid=$(sid_of "w$t-plan")
now=$(date +%s)
jq -cn --arg s "$sid" --argjson t "$now" '{t: $t, ts: ($t | todate), event: "PreToolUse", session_id: $s, tool: "Bash", tool_use_id: "toolu_cadence"}' >> "$run/hooks.jsonl"
pass verify
out=$(tick)
assert_contains "H-089 a result written in a running turn waits for the turn's end" "$out" "working $t verify"
assert_eq "H-089 the step is not taken yet" "" "$(printf '%s\n' "$out" | grep "step-done $t verify" || true)"
# home#231: a worker wrote "pass", asked its advisor, and rewrote the file to "questions" 87 s
# later in the same turn; the engine had taken "pass" after 30 s and skipped the grill step. A
# result a minute old is still held while the turn runs.
perl -e '$t = time - 60; utime($t, $t, $ARGV[0]) or exit 1' "$run/orch/$t/verify.result"
out=$(tick)
assert_eq "home#231 a minute-old result is still held while the turn runs" "" "$(printf '%s\n' "$out" | grep "step-done $t verify" || true)"
jq -cn --arg s "$sid" --argjson t "$now" '{t: $t, ts: ($t | todate), event: "PostToolUse", session_id: $s, tool: "Bash", tool_use_id: "toolu_cadence"}' >> "$run/hooks.jsonl"
jq -cn --arg s "$sid" --argjson t "$now" '{t: $t, ts: ($t | todate), event: "Stop", session_id: $s}' >> "$run/hooks.jsonl"
w=$("$h" run wait "$run" 20)
assert_eq "run wait is due once the turn ended" due "$w"
out=$(tick)
assert_contains "H-089 after the turn's end the result is taken" "$out" "step-done $t verify"
assert_contains "the same tick moves on to the finalize commit (ready)" "$out" "ready $t"
