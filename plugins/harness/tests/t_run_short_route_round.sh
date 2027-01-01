: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_short_route_round.sh}"
# home#460: a lane leaves the short route in a round: the steps that were left out run once, not twice.
RUN_STEPS='["plan","execute","code-review","verify"]'
RUN_CONFIG_EDIT='.flow.docs_paths = ["docs/"]'
. "$HO_TESTS_DIR/run-setup.sh"
put() { mkdir -p "$(dirname "$wt/$1")"; printf 'text\n' > "$wt/$1"; git -C "$wt" add "$1" && git -C "$wt" commit -qm "$1"; }
pass plan; out=$(tick)
put docs/plan.md
pass execute; out=$(tick)
assert_contains "setup: planning files only: the validator judges" "$out" "launched $t validator"
printf 'failed\nRisk: safe\n- the program file is missing\n' | HO_SESSION_NAME=v$t HO_SESSION_ID=$(sid_of "v$t") "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
out=$(tick)
assert_contains "setup: a corrective round" "$out" "$t execute"
put src.txt
pass execute; out=$(tick)
assert_contains "the full route runs the review" "$out" "$t code-review"
pass code-review; out=$(tick)
assert_contains "and the verification" "$out" "$t verify"
pass verify; out=$(tick)
assert_contains "then the lane is ready" "$out" "ready $t"
assert_eq "no step runs a second time" 0 "$(ledger_n orch-full-route)"
