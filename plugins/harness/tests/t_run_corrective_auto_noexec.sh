: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_corrective_auto_noexec.sh}"
# home#216 item 3: an automatic corrective round goes back to the execution step. A flow with no
# execution step has none to go back to: a failed first step blocks the ticket as before, under
# the shipped profile full (3 rounds), and spends no automatic round.
RUN_STEPS='["plan","ui-check"]'
. "$HO_TESTS_DIR/run-setup.sh"
printf 'fail: the plan cannot name the files\n' > "$run/orch/$t/plan.result"
out=$(tick)
assert_contains "item 3: a failed first step in a flow with no execution step blocks" "$out" "blocked $t"
assert_contains "item 3: the reason names the step" "$(rec "$t" '.why // ""')" "step plan did not pass"
assert_eq "item 3: no automatic round" 0 "$(ledger_n orch-corrective)"
