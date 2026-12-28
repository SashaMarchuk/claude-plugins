: "${HO_TESTS_DIR:?start this file with tests/run.sh t_intake_gates.sh}"
# H-037 (every step can be autonomous or a human gate, including whether a ticket may start
# without a human; S8-08a the engine checks the gates), D12 gated (a human approves after the
# readiness point). The start point and the readiness point of the profile are checked per
# ticket at pickup, before the claim and before the readiness judge: a human gate leaves the
# ticket ready, runs no judge, writes one owner-action line, and the pickup goes on once a human
# approves with "autonomy approve".
. "$HO_TESTS_DIR/intake-setup.sh"
judge_calls() { grep -c '^-p	' "$HO_FAKE_CLAUDE_LOG" 2>/dev/null || true; }
owner_actions() { jq -c --arg t "$1" 'select(.kind == "owner-action" and .title == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
# profile <json>: the project's autonomy setting, confirmed, and a new run that reads it.
profile() {
  jq -n --argjson a "$1" '{schemaVersion: 2, runtime: {main: "claude-code"}, autonomy: $a}' > "$proj/.harness/config.json"
  select_config "$proj"
  run=$(cd "$proj" && "$h" run new)
}

# ---- the readiness gate of the gated profile -----------------------------------------------------
profile '{"profile": "gated"}'
t1=$(ticket "Gated readiness")
label alice "$t1" ready
n0=$(judge_calls)
out=$(tick)
assert_contains "H-037 D12: a human readiness gate stops the ticket at pickup" "$out" "wait-human $t1 readiness"
assert_eq "H-037: the readiness judge does not run before the approval" "$n0" "$(judge_calls)"
assert_eq "H-037: the ticket stays ready, not claimed" '["harness:ready"]' "$(labels "$t1")"
assert_eq "H-037: one owner-action line names the approval" 1 "$(owner_actions "approve readiness of ticket $t1")"
out=$(tick)
assert_contains "H-037: the next poll still waits" "$out" "wait-human $t1 readiness"
assert_eq "H-037: the waiting ticket gets no second owner-action line" 1 "$(owner_actions "approve readiness of ticket $t1")"
"$h" autonomy "$run" approve "$t1" readiness >/dev/null
out=$(tick)
assert_contains "H-037: after a human approves, the pickup goes on and the ticket starts" "$out" "start $t1"
assert_eq "H-037: the readiness judge runs after the approval" "$((n0 + 1))" "$(judge_calls)"

# ---- the start gate (a custom profile) -----------------------------------------------------------
custom='{"profile": "custom", "custom": {"gates": {"start": "human"}, "push": false, "pr": "none", "pr_open": "none", "merge": "never", "post_merge": false, "deploy_production": false, "remarks": "human", "allow_zero_tests": false}}'
profile "$custom"
t2=$(ticket "Gated start")
label alice "$t2" ready
n0=$(judge_calls)
out=$(tick)
assert_contains "H-037: a human start gate keeps a labelled ticket from starting" "$out" "wait-human $t2 start"
assert_eq "H-037: no judge runs before the start approval" "$n0" "$(judge_calls)"
assert_eq "H-037: the ticket stays ready" '["harness:ready"]' "$(labels "$t2")"
assert_eq "H-037: one owner-action line names the start approval" 1 "$(owner_actions "approve start of ticket $t2")"
rc=0; "$h" autonomy "$run" check start --for "$t2" >/dev/null 2>&1 || rc=$?
assert_eq "H-037: the start gate is checked with the ticket (--for) and waits for a human (76)" 76 "$rc"
"$h" autonomy "$run" approve "$t2" start >/dev/null
assert_exit "H-037: after the approval the start check for that ticket passes" 0 "$h" autonomy "$run" check start --for "$t2"
out=$(tick)
assert_contains "H-037: the approved ticket starts" "$out" "start $t2"
