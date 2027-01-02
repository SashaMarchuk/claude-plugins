: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_unstable.sh}"
# issue #246: a test that failed once and then passed alone and in a second full run is named in
# the result of the passed check; the engine keeps the name, and run status lists it.
RUN_STEPS='["plan","execute","verify"]'
. "$HO_TESTS_DIR/run-setup.sh"
names() { jq -r 'select(.kind == "unstable-test") | "\(.ticket) \(.check) \(.test)"' "$run/ledger.jsonl"; }
pass plan; out=$(tick)
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
assert_contains "#246: the worker's rules name the way to rerun" "$(cat "$run/orch/$t/execute.prompt.md")" "Run it alone three times"
pass execute; out=$(tick)
assert_eq "#246: nothing is named when no test was unstable" "" "$(names)"
printf 'pass\nUnstable test: tests/t_acl.sh::lists [mac]\n- Unstable test: tests/`x`$(id).py\nNo Unstable test: here\n' > "$run/orch/$t/verify.result"
out=$(tick)
assert_eq "#246: each test of a passed step is in the ledger, in plain characters" "$t verify tests/t_acl.sh::lists [mac]
$t verify tests/xid.py" "$(names)"
v=$(printf '%s\n' "$out" | sed -n "s/^launched $t validator //p")
printf 'passed\nRisk: safe\nUnstable test: tests/t_acl.sh::lists [mac]\n' | HO_SESSION_NAME=$v HO_SESSION_ID=$(sid_of "$v") "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
out=$(tick)
assert_contains "#246: the verdict passes" "$out" "verdict $t passed"
assert_contains "#246: run status counts it over the checks" "$("$h" run status "$run")" "unstable test: tests/t_acl.sh::lists [mac] (2 time(s), ticket $t)"
