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
begins() { jq -c --arg t "$t" --arg s "$1" 'select(.kind == "step-begin" and (.ticket | tostring) == $t and .step == $s)' "$run/ledger.jsonl" | wc -l | tr -d ' '; }

# 1. One tick takes the result and begins the next step.
pass plan
out=$(tick)
assert_contains "the tick takes the step's result" "$out" "step-done $t plan"
assert_contains "the same tick begins the next step in the kept session" "$out" "continued $t execute w$t-plan"

# 1b. A step with no terminal session (D37-RUNTIME-2) is taken only once its process exited, so
# a result it wrote before the exit does not wake "run wait"; the launcher's exit marker does.
# The record is edited to that mode for this check only, and put back after it.
# How long "run wait" waits is counted in its own passes (one sleep each), never in seconds: a busy
# machine makes a pass slow, not one more (#291).
sleep_marks "$base/marks"
passes() { grep -c . "$base/slept" 2>/dev/null || true; }
waits() { : > "$base/slept"; w=$(PATH="$base/marks:$PATH" T_SLEEP_MARK="$base/slept" "$h" run wait "$run" "$1"); }
srec="$run/sessions/w$t-plan.json"
cp "$srec" "$base/srec.keep"
jq '.mode = "noninteractive"' "$base/srec.keep" > "$srec"
printf 'pass\n' > "$run/orch/$t/execute.result"
waits 3
assert_eq "D37-RUNTIME-2 a result before the process exit does not wake run wait" 3 "$(passes)"
: > "${srec%.json}.ended"
waits 3
assert_eq "D37-RUNTIME-2 an end marker with no exit code recorded does not wake run wait" 3 "$(passes)"
printf '0\n' > "${srec%.json}.exit"
waits 20
assert_eq "D37-RUNTIME-2 the recorded exit wakes run wait at once" "due 0" "$w $(passes)"
rm -f "${srec%.json}.ended" "${srec%.json}.exit" "$run/orch/$t/execute.result"
cp "$base/srec.keep" "$srec"

# 2. "run wait" returns as soon as the running step's result is there, not after the interval.
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
( waits 20; printf '%s\n' "$w" > "$base/woke" ) &
wait_mark "$base/slept" 1 2 || true
pass execute; n=$(passes)
wait
assert_eq "run wait says the next tick is due" due "$(cat "$base/woke")"
assert_eq "run wait returns at its next look after the result, not after the interval (looks: $n, then $(passes))" yes "$([ "$n" -ge 2 ] && [ "$(passes)" -le $((n + 1)) ] && echo yes || echo no)"
# Counted in ticks, never in seconds: a busy machine makes a tick slow, not the cadence (#291).
b0=$(begins verify)
out=$(tick)
assert_contains "the tick after the wait begins the next step" "$out" "continued $t verify w$t-plan"
assert_eq "the next step begins in the first tick after its result, once" "0 1" "$b0 $(begins verify)"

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
