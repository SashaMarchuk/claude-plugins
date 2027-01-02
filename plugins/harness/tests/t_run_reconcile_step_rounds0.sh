: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_reconcile_step_rounds0.sh}"
# PR #230 review (P2): the reconcile step before a corrective round is an automatic recovery of
# a failed step. With corrective_rounds 0 (no automatic rounds) the failed step blocks the ticket
# as before: no reconcile worker and no second run of the step.
RUN_STEPS='["plan","execute","code-review"]'
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 0}}'
. "$HO_TESTS_DIR/run-setup.sh"
iwt=$(jq -r .worktree "$run/integration.json")
# other <text>: another lane's work lands on the integration branch, on the same file.
other() {
  printf '%s\n' "$1" > "$iwt/greeting.txt"; git -C "$iwt" add greeting.txt && git -C "$iwt" commit -qm "other lane: $1"
  jq --arg s "$(git -C "$iwt" rev-parse HEAD)" '.tip = $s' "$run/integration.json" > "$run/integration.json.t" && mv "$run/integration.json.t" "$run/integration.json"
}
# greet <text>: the lane's worker commits greeting.txt.
greet() { printf '%s\n' "$1" > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "$1"; }
pass plan; out=$(tick)
greet hello
pass execute; out=$(tick)
assert_contains "setup: the review step runs" "$out" "$t code-review"
other "hi from the other lane"
printf 'fail: greeting.txt conflicts with the integration branch.\n' > "$run/orch/$t/code-review.result"
out=$(tick)
assert_eq "Night finding 8: no reconcile step with corrective_rounds 0" 0 "$(ledger_n orch-reconcile)"
assert_contains "Night finding 8: with corrective_rounds 0 the ticket blocks as before" "$out" "blocked $t"
