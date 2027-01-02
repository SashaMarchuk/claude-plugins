: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_delivery_cut.sh}"
# #336: a tick that died between the send of a step into the kept session and its record made the next tick
# send the step again, and delete a result that was already there.
RUN_STEPS='["plan","execute","verify"]'
. "$HO_TESTS_DIR/run-setup.sh"
delivered() { jq -c --arg s "$1" 'select(.kind == "deliver-request") | .id | select(contains("-" + $s + "-"))' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
confirmed() { jq -c 'select(.kind == "deliver-confirmed")' "$run/ledger.jsonl" | wc -l | tr -d ' '; }

# ---- a real cut: the tick is killed while it sends; the send itself goes on ----
pass plan
"$h" run tick "$run" > "$base/cut.out" 2>&1 & cut=$!
i=0; while [ "$(rec "$t" '.delivery.step // ""')" != execute ] && [ "$i" -lt 1200 ]; do sleep 0.05; i=$((i + 1)); done
ho_test_kill -KILL "$cut"; wait "$cut" 2>/dev/null || true
i=0; while [ "$(confirmed)" -lt 1 ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
assert_eq "setup: the step was sent, and the record does not know it" "1  execute" "$(confirmed) $(rec "$t" '.session // ""') $(rec "$t" .delivery.step)"
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute
out=$(tick)
assert_contains "#336: the next tick takes the result of the step it finds sent" "$out" "step-done $t execute"
assert_eq "#336: the step was sent once" 1 "$(delivered execute)"
assert_eq "#336: and it has one start line, which names the session" "w$t-plan" \
  "$(jq -r 'select(.kind == "orch-step-start" and .step == "execute") | .session' "$run/ledger.jsonl")"
assert_eq "#336: the next step goes on in that session, with no delivery left over" "w$t-plan null" "$(rec "$t" .session) $(rec "$t" .delivery)"

# ---- queued in the runtime: the session takes it when its turn ends, however long that is ----
tr=$(find "$HOME" -name "$(sid_of "w$t-plan").jsonl" | head -n 1)
jq '.keep = .session | .session = "" | .delivery = {id: "s1-verify-queued-1", step: "verify", session: .keep, waits: 9}' "$run/orch/$t.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t.json"
jq -cn '{type: "queue-operation", operation: "enqueue", content: "s1-verify-queued-1: go"}' >> "$tr"
out=$(tick)
assert_eq "#336: a step found queued runs in its session, as after a send that was not cut off" "w$t-plan null null" "$(rec "$t" .session) $(rec "$t" .delivery) $(rec "$t" .keep)"

# ---- nothing arrived: a few ticks of grace, then a new session ----
jq '.keep = .session | .session = "" | .delivery = {id: "s1-verify-never-sent", step: "verify", session: .keep}' "$run/orch/$t.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t.json"
n=$(delivered verify)
out=$(tick)
assert_contains "#336: a send with no proof yet waits" "$out" "wait $t session-busy verify"
assert_eq "#336: and is not made again" "$n" "$(delivered verify)"
for i in 1 2 3 4 5 6; do out=$(tick); case $out in *"launched $t verify"*) break ;; esac; done
assert_contains "#336: with no proof the step starts in a new session" "$out" "launched $t verify w$t-verify"
assert_eq "#336: the old session is closed" closed "$(jq -r .status "$run/sessions/w$t-plan.json")"

# ---- a launch that outlived its tick and ended with a result ----
jq --arg l "verify w$t-verify-before-a-reopen" '.session = "" | .launching = $l' "$run/orch/$t.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t.json"
printf 'pass\nfound by the cut launch\n' > "$run/orch/$t/verify.result"
out=$(tick)
case $out in *"step-done $t verify"*) ;; *) out="$out
$(tick)" ;; esac
assert_contains "#336: the result of a launch that outlived its tick is taken" "$out" "step-done $t verify"
assert_eq "#336: and the step is not launched again" "1 null" "$(ls "$run/sessions" | grep -c "^w$t-verify.*\.json$") $(rec "$t" .launching)"
