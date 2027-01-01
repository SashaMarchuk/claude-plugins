: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_stuck.sh}"
# home#460: one failure on the way never leaves a ticket in progress with no work. Recovery that gave up ends with the ready label, and a validator whose launch
# failed after its record existed is replaced.
RUN_STEPS='["execute"]'
RUN_CONFIG_EDIT='.recovery = {attempts: 1, waits_seconds: [0], late_hours: 0}'
. "$HO_TESTS_DIR/run-setup.sh"
edit() { jq "$1" "$run/orch/$t.json" > "$base/rec.json" && cp "$base/rec.json" "$run/orch/$t.json"; }
end_worker() {
  local n p i=0
  n=$(ls -t "$run/sessions" | grep "^w$t-.*\.json$" | head -n 1); n=${n%.json}
  p=$(jq -r '.pid // ""' "$run/sessions/$n.json")
  [ -z "$p" ] || ho_test_kill "$p"
  while [ "$("$h" session "$run" status "$n" | jq -r .liveness)" != dead ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
}

# ---- recovery gave up ----
end_worker
for i in 1 2 3 4; do
  case $("$h" recover "$run" tick) in *"attempts ran out"*) break ;; *"attempt 1"*) end_worker ;; esac
done
assert_eq "setup: recovery gave up, and the step is still open here" "blocked step" "$(jq -r .phase "$run/recovery/$t.json") $(rec "$t" .phase)"
starts=$(ledger_n orch-step-start)
dead=$(ls -t "$run/sessions" | grep "^w$t-.*\.json$" | head -n 1)
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
out=$(tick)
assert_contains "the ready label takes the ticket up again" "$out" "start $t"
assert_eq "its step starts anew" "$((starts + 1)) step execute" "$(ledger_n orch-step-start) $(rec "$t" '"\(.phase) \(.step)"')"
assert_eq "the dead worker's record is closed, so nothing brings it back" closed "$(jq -r .status "$run/sessions/$dead")"
end_worker
before=$(ledger_n recover-attempt)
out=$("$h" recover "$run" tick)
assert_eq "recovery counts its attempts from the start again" "$((before + 1)) 0" \
  "$(ledger_n recover-attempt) $(jq -s '[.[] | select(.kind == "recover-attempt")] | last | .rc | tonumber' "$run/ledger.jsonl")"

# ---- a validator launch that failed after its record existed ----
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
w=$(ls -t "$run/sessions" | grep "^w$t-.*\.json$" | head -n 1)
jq --arg n "v$t" '.name = $n | .role = "validator" | .status = "boot-failed" | .pid = null | .session_id = "00000000-0000-4000-8000-000000000001"
  | .launch_pid = 999999 | .pid_file = ((.pid_file | sub("[^/]*$"; "")) + $n + ".pid")' "$run/sessions/$w" > "$run/sessions/v$t.json"
pass execute
for i in 1 2 3 4; do out=$(tick); case $out in *"launched $t validator"*) break ;; esac; done
assert_contains "a validator whose name is used up is replaced" "$out" "launched $t validator v$t-2"
assert_eq "and the replaced one is closed" closed "$(jq -r .status "$run/sessions/v$t.json")"
assert_eq "the failed launch counts" 2 "$(rec "$t" .validator_runs)"
