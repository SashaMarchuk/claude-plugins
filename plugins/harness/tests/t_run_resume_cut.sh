: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_resume_cut.sh}"
# #336: a step was sent, its tick died, and then the machine restarted. "run resume" opened the session again,
# but it read the step before as the last one, so nobody told the session to go on and it sat idle for ever.
RUN_STEPS='["plan","execute"]'
. "$HO_TESTS_DIR/run-setup.sh"
pass plan; out=$(tick)
assert_contains "setup: the step goes into the kept session" "$out" "continued $t execute w$t-plan"
id=$(jq -r 'select(.kind == "orch-step-start" and .step == "execute") | .id' "$run/ledger.jsonl")
# The state of a tick that died between the send and the record.
jq -c 'select((.kind == "orch-step-start" and .step == "execute") | not)' "$run/ledger.jsonl" > "$base/l.jsonl" && cp "$base/l.jsonl" "$run/ledger.jsonl"
jq --arg i "$id" '.keep = .session | .session = "" | .delivery = {id: $i, step: "execute", session: .keep}' "$run/orch/$t.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t.json"
p=$(jq -r .pid "$run/sessions/w$t-plan.json"); ho_test_kill -KILL "$p"
i=0; while ps -p "$p" >/dev/null 2>&1 && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
"$h" run resume "$run" > "$base/resume.out" 2>&1 || true
assert_eq "#336: after the restart the session is told to go on with the step" 1 "$(jq -c --arg n "w$t-plan" 'select(.kind == "worker-continue" and (.name | startswith($n)))' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
out=$(tick)
assert_eq "#336: and the run knows that the step runs there" "w$t-plan null" "$(rec "$t" .session) $(rec "$t" .delivery)"
assert_eq "#336: the step was sent once" 1 "$(jq -c 'select(.kind == "deliver-request") | .id | select(contains("-execute-"))' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
