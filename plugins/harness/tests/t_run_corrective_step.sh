: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_corrective_step.sh}"
# home#186 (M6, ticket #73): a ticket set ready again after a failed step result (here GSD's
# verify step) runs one corrective round: the execution step first, with the failed step's
# findings, then the failed step again. The steps between them do not run again. Before, the
# ticket went straight back to the failed step on the same commit, and the same failures came
# back with no execution step in between.
RUN_STEPS='["plan","execute","code-review","verify"]'
# home#216 item 3: this file covers the rounds a person starts; with corrective_rounds 0 (today's
# behaviour, every profile but full) a failure blocks. The automatic rounds: t_run_corrective_auto*.sh.
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 0}}'
. "$HO_TESTS_DIR/run-setup.sh"
assert_contains "setup: the first step runs" "$out" "launched $t plan"
pass plan; out=$(tick)
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
pass code-review; out=$(tick)
assert_contains "setup: the verify step runs" "$out" "launched $t verify"
printf 'fail: first try\n' > "$run/orch/$t/verify.result"
out=$(tick)
assert_contains "setup: the failed verify step blocks the ticket" "$out" "blocked $t"
# A person fixes it by hand on the lane (the worktree moves on): the failed step runs again, as before.
printf 'Hello\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "fixed by hand"
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
out=$(tick)
assert_contains "M6: after a fix by hand the failed step runs again" "$out" "launched $t verify"
assert_eq "M6: no corrective round for a worktree that moved on" 0 "$(jq -s '[.[] | select(.kind == "orch-corrective")] | length' "$run/ledger.jsonl")"
failed_at=$(git -C "$wt" rev-parse HEAD)
printf 'fail: CFG-001 hides unknown keys with ```dots```.\nThe regression tests are absent.\n' > "$run/orch/$t/verify.result"
out=$(tick)
assert_contains "setup: the second failed verify step blocks the ticket" "$out" "blocked $t"

(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
out=$(tick)
assert_contains "M6: the ticket set ready again starts a corrective execution step" "$out" "launched $t execute"
assert_eq "M6: it does not start the failed step again first" 0 "$(printf '%s\n' "$out" | grep -c "launched $t verify" || true)"
assert_eq "M6: one corrective line names the execution step, the failed step and the commit" "execute verify $failed_at 1" \
  "$(jq -r 'select(.kind == "orch-corrective") | "\(.step) \(.failed_step) \(.sha) \(.round)"' "$run/ledger.jsonl")"
p=$(cat "$run/orch/$t/execute.prompt.md")
assert_contains "M6: the corrective worker gets the failed step's findings" "$p" "The regression tests are absent."
assert_contains "M6: the prompt names the failed step" "$p" "## Corrective round: step verify did not pass"
assert_contains "M6: the findings are fenced as data, longer than their own backticks" "$p" '````text'
assert_contains "night finding 14: a failed step's round also fixes the rule, not only the example" "$p" "Fix the rule it breaks, not only that example"

printf 'HELLO\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "fix the findings"
pass execute; out=$(tick)
# The failed step may start its own session or continue in the kept one (H-165).
assert_eq "M6: after the corrective step the failed step runs again" 1 "$(printf '%s\n' "$out" | grep -cE "^(launched|continued) $t verify" || true)"
assert_eq "M6: the steps between them do not run again" 0 "$(printf '%s\n' "$out" | grep -cE "^(launched|continued) $t code-review" || true)"
assert_eq "M6: one resume line names the failed step" "verify" "$(jq -r 'select(.kind == "orch-corrective-resume") | .step' "$run/ledger.jsonl")"
assert_eq "M6: the failed step does not get the findings" "" "$(grep -F 'regression tests are absent' "$run/orch/$t/verify.prompt.md" || true)"
pass verify; out=$(tick)
assert_contains "M6: the lane is ready after the failed step passes" "$out" "ready $t t$t"
assert_eq "M6: the corrective fields are dropped once the lane is ready" "" "$(rec "$t" '(.findings // "") + (.resume_step // "") + (.failed_step // "")')"

