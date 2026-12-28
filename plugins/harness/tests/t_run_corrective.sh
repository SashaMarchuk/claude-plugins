: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_corrective.sh}"
# home#186 (finding 4): a ticket set ready again after a failed verdict runs a corrective round:
# it returns to the execution step, whose worker gets the verdict's text, then the later steps,
# a new finalize commit and a fresh validator. Before, it resumed at "complete", read the same
# failed verdict again and went back to blocked with no session started.
RUN_STEPS='["plan","execute","code-review"]'
# home#216 item 3: this file covers the rounds a person starts; with corrective_rounds 0 (today's
# behaviour, every profile but full) a failure blocks. The automatic rounds: t_run_corrective_auto*.sh.
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 0}}'
. "$HO_TESTS_DIR/run-setup.sh"
assert_contains "setup: the first step runs" "$out" "launched $t plan"
pass plan; out=$(tick)
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
pass code-review; out=$(tick)
assert_contains "setup: the validator starts" "$out" "launched $t validator v$t"
judged=$(rec "$t" .sha)
verdict() { # <validator> <text>: that validator's verdict on the lane's current commit
  local vs; vs=$(sid_of "$1")
  printf '%b' "$2" | HO_SESSION_NAME=$1 HO_SESSION_ID=$vs "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
}
verdict "v$t" 'failed\n1. greeting.txt says hello in lower case; the ticket wants ```Hello```.\n'
out=$(tick)
assert_contains "setup: the failed verdict blocks the ticket" "$out" "the validator verdict is not a pass"

(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
out=$(tick)
assert_contains "finding 4: the ticket set ready again starts a corrective execution step" "$out" "launched $t execute"
assert_eq "finding 4: it does not go back to blocked on the old verdict" 0 "$(printf '%s\n' "$out" | grep -c "blocked $t" || true)"
assert_eq "finding 4: it does not go to ready on the judged commit" 0 "$(printf '%s\n' "$out" | grep -c "ready $t" || true)"
assert_eq "finding 4: one corrective line names the execution step and the judged commit" "execute $judged 1" \
  "$(jq -r 'select(.kind == "orch-corrective") | "\(.step) \(.sha) \(.round)"' "$run/ledger.jsonl")"
p=$(cat "$run/orch/$t/execute.prompt.md")
assert_contains "finding 4: the corrective worker gets the validator's findings" "$p" "says hello in lower case"
assert_contains "finding 4: the findings are fenced as data, longer than their own backticks" "$p" '````text'
assert_contains "finding 4: the prompt names the judged commit" "$p" "$judged"
assert_contains "night finding 14: the corrective worker fixes the rule, not only the example" "$p" "Fix the rule it breaks, not only that example"
assert_contains "night finding 14: code the ticket does not touch stays as it is" "$p" "code this ticket does not touch stays as it is"
assert_contains "night finding 14: it tests the rule with an input of its own" "$p" "add a test for the rule with an input other than the finding's own"

printf 'Hello\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "capital H"
pass execute; out=$(tick)
assert_contains "finding 4: the steps after execution run again" "$out" "launched $t code-review"
assert_eq "finding 4: a later step does not get the findings" "" "$(grep -F 'lower case' "$run/orch/$t/code-review.prompt.md" || true)"
pass code-review; out=$(tick)
assert_contains "finding 4: the lane is ready again" "$out" "ready $t t$t"
assert_eq "H-055: ready on a new commit" yes "$([ "$(rec "$t" .sha)" != "$judged" ] && echo yes || echo no)"
assert_contains "H-055: a fresh validator judges the new commit" "$out" "launched $t validator v$t-2"
assert_eq "finding 4: the findings are dropped once the lane is ready" "" "$(rec "$t" '.findings // ""')"
verdict "v$t-2" 'passed\nfine\n'
out=$(tick)
assert_contains "finding 4: the new verdict is read, not the old one" "$out" "verdict $t passed"
