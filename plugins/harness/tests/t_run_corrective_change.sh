: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_corrective_change.sh}"
# home#460: a person's change is accepted while a step runs that then fails. The corrective round takes
# the change with the findings, so the steps between run again on it (D37-INTAKE-6): before, the code
# review counted as passed and never saw the new scope.
RUN_STEPS='["plan","execute","code-review","verify"]'
. "$HO_TESTS_DIR/run-setup.sh"
pass plan; out=$(tick)
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
pass code-review; out=$(tick)
assert_contains "setup: the verify step runs" "$out" "launched $t verify"
mkdir -p "$run/notes/$t"
printf 'A change from alice (comment 3).\n\nAlso greet in Ukrainian.\n' > "$run/notes/$t/3.md"
printf 'fail: the greeting has no test\n' > "$run/orch/$t/verify.result"; out=$(tick)
assert_contains "setup: a corrective round starts" "$out" "launched $t execute"
p=$(cat "$run/orch/$t/execute.prompt.md")
assert_contains "the round gets the findings" "$p" "the greeting has no test"
assert_contains "and the change" "$p" "greet in Ukrainian"
printf 'hello both\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "both"
pass execute; out=$(tick)
assert_eq "the code review runs on the new scope" 1 "$(printf '%s\n' "$out" | grep -cE "^(launched|continued) $t code-review" || true)"
pass code-review; out=$(tick)
assert_eq "then the failed step" 1 "$(printf '%s\n' "$out" | grep -cE "^(launched|continued) $t verify" || true)"
