: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_reconcile_step_fail.sh}"
# Adversarial (PR #230): the reconcile step that a failed step started writes `fail:` itself.
# PR #230 review (P2): the ticket then goes the way the failed step would have gone without the
# reconcile step: the failed step and its commit come back, and an automatic corrective round
# starts from the execution step and returns to the failed step, with that step's findings and
# the reconcile step's reason.
RUN_STEPS='["plan","execute","code-review"]'
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 3}}'
. "$HO_TESTS_DIR/run-setup.sh"
iwt=$(jq -r .worktree "$run/integration.json")
# other <text>: another lane's work lands on the integration branch, on the same file.
other() {
  printf '%s\n' "$1" > "$iwt/greeting.txt"; git -C "$iwt" add greeting.txt && git -C "$iwt" commit -qm "other lane: $1"
  jq --arg s "$(git -C "$iwt" rev-parse HEAD)" '.tip = $s' "$run/integration.json" > "$run/integration.json.t" && mv "$run/integration.json.t" "$run/integration.json"
}
# greet <text>: the lane's worker commits greeting.txt; resolve <text>: it merges the tip and keeps both sides.
greet() { printf '%s\n' "$1" > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "$1"; }
resolve() { git -C "$wt" merge -q --no-ff "$(jq -r .tip "$run/integration.json")" >/dev/null 2>&1 || true; greet "$1"; }
pass plan; out=$(tick)
greet hello
pass execute; out=$(tick)
other "hi from the other lane"
printf 'fail: greeting.txt conflicts with the integration branch.\n' > "$run/orch/$t/code-review.result"
out=$(tick)
assert_contains "setup: the reconcile step starts" "$out" "launched $t reconcile"
failed_at=$(git -C "$wt" rev-parse HEAD)
printf 'fail: cannot keep both sides safely; merge aborted.\n' > "$run/orch/$t/reconcile.result"
out=$(tick)
assert_contains "Night finding 8: a failed reconcile step goes to a corrective round" "$out" "corrective $t round 1 of 3"
assert_eq "Night finding 8: the round comes for the failed step and its commit" "code-review $failed_at" \
  "$(jq -r 'select(.kind == "orch-corrective") | "\(.failed_step) \(.sha)"' "$run/ledger.jsonl")"
assert_eq "Night finding 8: the round returns to the failed step" code-review "$(rec "$t" '.resume_step // ""')"
assert_contains "Night finding 8: the findings keep the step's failure" "$(cat "$run/orch/$t/findings.md")" "greeting.txt conflicts with the integration branch."
assert_contains "Night finding 8: the findings name the reconcile step's reason" "$(cat "$run/orch/$t/findings.md")" "cannot keep both sides safely"
assert_eq "Night finding 8: the resume fields are dropped" "" "$(rec "$t" '(.reconcile_resume // "") + (.reconcile_from // "") + ((.prereconciled // "") | tostring)')"
assert_contains "Night finding 8: the round's execution step runs" "$(tick)" "$t execute"
