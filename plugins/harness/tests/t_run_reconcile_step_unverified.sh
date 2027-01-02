: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_reconcile_step_unverified.sh}"
# PR #230 review (P2): a reconcile step that a failed step started and that reports `pass`
# without the pinned tip in the lane is not trusted. The failed step and its commit come back,
# and the failure goes the usual way: an automatic corrective round from the execution step
# that returns to the failed step, with that step's findings.
RUN_STEPS='["plan","execute","code-review"]'
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 3}}'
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
failed_at=$(git -C "$wt" rev-parse HEAD)
printf 'fail: greeting.txt conflicts with the integration branch.\n' > "$run/orch/$t/code-review.result"
out=$(tick)
assert_contains "setup: the reconcile step starts" "$out" "launched $t reconcile"
pass reconcile; out=$(tick)
assert_eq "Night finding 8: a reconcile pass without the pinned tip does not resume the step" 0 "$(ledger_n orch-reconcile-resume)"
assert_contains "Night finding 8: an unverified reconcile pass goes to a corrective round" "$out" "corrective $t round 1 of 3"
assert_eq "Night finding 8: the round comes for the failed step and its commit" "code-review $failed_at" \
  "$(jq -r 'select(.kind == "orch-corrective") | "\(.failed_step) \(.sha)"' "$run/ledger.jsonl")"
assert_eq "Night finding 8: the round returns to the failed step" code-review "$(rec "$t" '.resume_step // ""')"
assert_contains "Night finding 8: the findings name the step's failure" "$(cat "$run/orch/$t/findings.md")" "greeting.txt conflicts with the integration branch."
assert_eq "Night finding 8: the resume fields are dropped" "" "$(rec "$t" '(.reconcile_resume // "") + (.reconcile_from // "")')"
