: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_corrective_auto_stop.sh}"
# home#216 item 3: a stop of the run spends no automatic corrective round. A step that records
# its failure while a stop is in force (here the STOP file, a soft step stop) blocks the ticket as
# before, under the shipped profile full (3 rounds); a person's ready label takes it again.
RUN_STEPS='["plan","execute","verify"]'
. "$HO_TESTS_DIR/run-setup.sh"
pass plan; out=$(tick)
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
assert_contains "setup: the verify step runs" "$out" "verify"
: > "$proj/.harness/STOP"
printf 'fail: the regression tests are absent.\n' > "$run/orch/$t/verify.result"
out=$(tick)
assert_contains "item 3: a failure recorded under a stop blocks the ticket" "$out" "blocked $t"
assert_eq "item 3: a stop spends no automatic round" "0 0" "$(ledger_n orch-corrective) $(rec "$t" '.auto_rounds // 0')"
