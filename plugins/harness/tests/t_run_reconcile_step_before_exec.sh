: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_reconcile_step_before_exec.sh}"
# Adversarial (PR #230): a step before the execution step that fails while the lane conflicts
# with the base is not reconciled early; it goes the usual way (blocks: no round from before
# execution).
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
greet hello
other "hi from the other lane"
printf 'fail: plan cannot be made.\n' > "$run/orch/$t/plan.result"
out=$(tick)
assert_eq "adv: no reconcile before the execution step" 0 "$(ledger_n orch-reconcile)"
assert_contains "adv: the ticket blocks as before" "$out" "blocked $t"
