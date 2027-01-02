: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_review_points.sh}"
# #340: small points of a review: the lock of a dead tick has one taker, a prompt that cannot be made names
# the file, and a merge gate that does not end is told to a person once.
export HO_ORCH_MERGE_INLINE=1
RUN_STEPS='["execute"]'
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 0}}'
. "$HO_TESTS_DIR/run-setup.sh"

# ---- the lock of a dead tick ----
lock="$run/orch/.tick.lock"
mkdir "$lock"; echo "999999 gone" > "$lock/pid"
mkdir "$lock.take"
out=$(tick)
assert_contains "#340: while another caller takes the dead lock over, this one leaves it" "$out" "tick-busy"
assert_eq "#340: and the lock is still there" "999999 gone" "$(cat "$lock/pid" 2>/dev/null)"
touch -t 200001010000 "$lock.take"
out=$(tick)
assert_eq "#340: a taker that died holds nobody back" "" "$(printf '%s\n' "$out" | grep tick-busy || true)"
assert_eq "#340: the takeover is in the ledger once, and nothing is left behind" "1 no" "$(ledger_n orch-tick-lock-taken-over) $([ -e "$lock" ] || [ -e "$lock.take" ] && echo yes || echo no)"

# ---- run rules that break during a run ----
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
ln -s "$base/nowhere" "$user/run-rules.md"
pass execute
out=$(tick)
assert_eq "#340: the ticket blocks" blocked "$(rec "$t" .phase)"
assert_contains "#340: and the reason names the file" "$(rec "$t" .why)" "run-rules.md cannot be used"
assert_contains "#340: also on the ticket" "$(cd "$proj" && "$h" tickets show "$t")" "run-rules.md cannot be used"
rm -f "$user/run-rules.md"

# ---- a gate that does not end ----
jq --arg c "while [ ! -e '$base/go' ]; do sleep 0.1; done; test -f README.txt" '.gate.list.t.command = $c' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
for i in 1 2 3; do out=$(tick); [ "$(rec "$t" .validator)" = "" ] || break; done
v=$(ls -t "$run/sessions" | grep "^v$t.*\.json$" | head -n 1); v=${v%.json}
printf 'passed\nRisk: safe\n' | HO_SESSION_NAME=$v HO_SESSION_ID=$(sid_of "$v") "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
slow() { jq -c --arg t "the merge gate of ticket $t does not end" 'select(.title == $t) | .kind' "$run/ledger.jsonl" | tr '\n' ' '; }
out=$(tick)
assert_contains "setup: the gate runs" "$out" "merging $t t$t"
assert_eq "#340: a gate that runs for a short time is no news" "" "$(slow)"
jq '.merge_job = ((.merge_job | tonumber) - 3700 | tostring)' "$run/orch/$t.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t.json"
tick >/dev/null; out=$(tick)
assert_eq "#340: after an hour a person is told, once" '"owner-action" ' "$(slow)"
assert_contains "#340: and the gate runs on" "$out" "merging $t t$t"
: > "$base/go"
i=0; while [ ! -s "$run/orch/$t/merge.rc" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
out=$(tick)
assert_contains "#340: its end is taken as usual" "$out" "merged $t t$t"
assert_eq "#340: and the action is resolved" '"owner-action" "owner-action-resolved" ' "$(slow)"
