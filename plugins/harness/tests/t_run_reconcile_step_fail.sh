# Adversarial (PR #230): the reconcile step that a failed step started writes `fail:` itself.
# The ticket blocks for a person (no corrective round from a step that is not a flow step), and a
# person's ready label then starts a new pass: the failed step runs again and, on the same
# conflict, gets a new reconcile step.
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
printf 'fail: cannot keep both sides safely; merge aborted.\n' > "$run/orch/$t/reconcile.result"
out=$(tick)
assert_contains "adv: a failed reconcile step blocks the ticket" "$out" "blocked $t"
assert_eq "adv: no corrective round from the reconcile step" 0 "$(ledger_n orch-corrective)"
assert_eq "adv: the ticket is blocked" blocked "$(rec "$t" .phase)"
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
out=$(tick)
assert_contains "adv: after the ready label the failed step runs again" "$out" "launched $t code-review"
assert_eq "adv: the new pass has no resume fields left" "" "$(rec "$t" '(.reconcile_resume // "") + (.reconcile_from // "") + ((.prereconciled // "") | tostring)')"
printf 'fail: greeting.txt still conflicts.\n' > "$run/orch/$t/code-review.result"
out=$(tick)
assert_contains "adv: the new pass gets its own early reconcile step" "$out" "reconcile $t t$t step code-review"
assert_contains "adv: the new reconcile prompt names the failed step" "$(cat "$run/orch/$t/reconcile.prompt.md")" "Step code-review then runs again on the new commit."
