# home#216 item 3: an automatic corrective round after a failed step (here verify, after the
# execution step). The tree guard compares the tree of the commit the step failed on. A failed
# step before the execution step (plan) never starts a round.
RUN_STEPS='["plan","execute","verify"]'
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 3}}'
. "$HO_TESTS_DIR/run-setup.sh"
assert_contains "setup: the first step runs" "$out" "launched $t plan"
pass plan; out=$(tick)
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
assert_contains "setup: the verify step runs" "$out" "verify"
failed_at=$(git -C "$wt" rev-parse HEAD)
printf 'fail: the regression tests are absent.\n' > "$run/orch/$t/verify.result"
out=$(tick)
assert_contains "item 3: a failed verify step starts an automatic round" "$out" "corrective $t round 1 of 3"
assert_contains "item 3: the execution step starts first" "$out" "launched $t execute"
assert_eq "item 3: the corrective line names the failed step and its commit" "execute verify $failed_at true" \
  "$(jq -r 'select(.kind == "orch-corrective") | "\(.step) \(.failed_step) \(.sha) \(.auto)"' "$run/ledger.jsonl")"
assert_contains "item 3: the worker gets the step's findings" "$(cat "$run/orch/$t/execute.prompt.md")" "regression tests are absent"
# The round changes no file: verify fails again on the same tree.
pass execute; out=$(tick)
assert_eq "item 3: the failed step runs again after the execution step" 1 "$(printf '%s\n' "$out" | grep -cE "^(launched|continued) $t verify" || true)"
printf 'fail: the regression tests are still absent.\n' > "$run/orch/$t/verify.result"
out=$(tick)
assert_contains "item 3: a round that changed no file blocks" "$out" "blocked $t"
assert_contains "item 3: the reason names the unchanged files" "$(rec "$t" .why)" "the last corrective round changed no file"
assert_eq "item 3: one automatic round in all" 1 "$(ledger_n orch-corrective)"
