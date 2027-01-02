: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_reconcile_step_round.sh}"
# Adversarial (PR #230): inside an automatic corrective round (.resume_step set), the round's
# execution step fails on a base conflict. The reconcile step runs, then the execution step
# again with the round's findings, then the step the round came for (code-review), not the
# steps in between twice and not a skipped step.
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
printf 'fail: the greeting lacks a full stop.\n' > "$run/orch/$t/code-review.result"
out=$(tick)
assert_contains "setup: a corrective round starts (no conflict)" "$out" "corrective $t round 1 of 3"
assert_eq "setup: no reconcile without a conflict" 0 "$(ledger_n orch-reconcile)"
assert_eq "setup: the round returns to code-review" code-review "$(rec "$t" '.resume_step // ""')"
other "hi from the other lane"
greet "hello."
printf 'fail: greeting.txt conflicts with the integration branch.\n' > "$run/orch/$t/execute.result"
out=$(tick)
assert_contains "adv: the round's execution step on a conflict starts the reconcile step" "$out" "reconcile $t t$t step execute"
assert_eq "adv: no second corrective round counted" 1 "$(ledger_n orch-corrective)"
resolve "hello., and hi from the other lane"
pass reconcile; out=$(tick)
assert_contains "adv: the execution step runs again after the reconcile" "$out" "$t execute"
assert_contains "adv: it still has the round's findings" "$(cat "$run/orch/$t/execute.prompt.md")" "the greeting lacks a full stop."
pass execute; out=$(tick)
assert_contains "adv: then the step the round came for" "$out" "$t code-review"
assert_eq "adv: the round's resume is spent" "" "$(rec "$t" '.resume_step // ""')"
pass code-review; out=$(tick)
assert_contains "adv: the lane is ready" "$out" "ready $t t$t"
