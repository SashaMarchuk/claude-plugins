: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_overrule_blocked.sh}"
# claude-plugins#263: `run overrule` on a ticket that its failure blocked (no automatic rounds):
# the ticket is set ready, and its next pickup goes on after the check instead of into a round.
RUN_STEPS='["plan","execute","verify"]'
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 0}}'
. "$HO_TESTS_DIR/run-setup.sh"
over() { (cd "$proj" && "$h" run overrule "$run" "$@" 2>&1); }
verdict() { printf '%b' "$2" | HO_SESSION_NAME=$1 HO_SESSION_ID=$(sid_of "$1") "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null; }
pass plan; out=$(tick)
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
printf 'fail: a rule read too strictly\n' > "$run/orch/$t/verify.result"; out=$(tick)
assert_contains "setup: the failed step blocks" "$out" "blocked $t"
# A fail line the engine wrote is no judgement.
jq '.failed_recorded = false' "$run/orch/$t.json" > "$base/r" && cp "$run/orch/$t.json" "$base/kept" && cp "$base/r" "$run/orch/$t.json"
assert_contains "#263: a step with no result of its own is not overruled" "$(over "$t" --reason x || true)" "nothing was judged"
cp "$base/kept" "$run/orch/$t.json"
printf 'The rule does not cover this.\n' > "$base/why"
assert_contains "#263: a blocked step is overruled, with a reason file" "$(over "$t" --reason-file "$base/why")" "overruled $t verify"
out=$(tick)
assert_eq "#263: no corrective round starts" 0 "$(ledger_n orch-corrective)"
assert_contains "#263: the lane is ready for the validator" "$out" "ready $t t$t"
v=$(printf '%s\n' "$out" | sed -n "s/^launched $t validator //p")
verdict "$v" 'failed\n1. the same strict reading.\n'; out=$(tick)
assert_contains "setup: the failed verdict blocks" "$out" "blocked $t"
assert_contains "#263: a blocked verdict is overruled" "$(over "$t" --reason "As said before.")" "next: a fresh validator"
out=$(tick)
assert_eq "#263: again no corrective round" 0 "$(ledger_n orch-corrective)"
v2=$(printf '%s\n' "$out" | sed -n "s/^launched $t validator //p")
assert_eq "#263: a fresh validator judges a new commit" yes "$([ -n "$v2" ] && [ "$v2" != "$v" ] && echo yes || echo "no: $out")"
assert_eq "#263: nothing merged on the overruled verdict" 0 "$(ledger_n merge-confirmed)"
