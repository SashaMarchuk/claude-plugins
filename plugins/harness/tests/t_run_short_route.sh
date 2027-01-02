: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_short_route.sh}"
# issue #245: the short route. With flow.docs_paths set, a lane whose whole diff is plain files under
# these paths skips the review, the verification and the UI check; the validator stays. The diff
# alone decides, and it is read again before the lane is ready.
RUN_STEPS='["plan","execute","code-review","verify","ship"]'
RUN_CONFIG_EDIT='.flow.docs_paths = ["docs/", "NOTES.md"]'
. "$HO_TESTS_DIR/run-setup.sh"
put() { mkdir -p "$(dirname "$wt/$1")"; printf '%s\n' "${2:-text}" > "$wt/$1"; git -C "$wt" add "$1" && git -C "$wt" commit -qm "$1"; }
pass plan; out=$(tick)
put docs/plan.md; put NOTES.md
pass execute; out=$(tick)
assert_contains "#245: a lane with planning files only goes to shipping" "$out" "$t ship"
assert_eq "#245: the ledger names the steps left out" "code-review verify" "$(jq -r 'select(.kind == "orch-short-route") | .left_out' "$run/ledger.jsonl")"
assert_contains "#245: the ship step is told" "$(cat "$run/orch/$t/ship.prompt.md")" "these steps were left out by rule: code-review, verify"
# The ship step adds a file of the program: the left-out steps come back.
put src.txt code
pass ship; out=$(tick)
assert_contains "#245: another path brings the left-out steps back" "$out" "$t code-review"
assert_eq "#245: no validator before they ran" "" "$(printf '%s\n' "$out" | grep -F "launched $t validator" || true)"
assert_eq "#245: the ledger says so" code-review "$(jq -r 'select(.kind == "orch-full-route") | .step' "$run/ledger.jsonl")"
pass code-review; out=$(tick)
assert_contains "#245: each of them runs" "$out" "$t verify"
# Taken out again, the diff is planning only: the failed step's round ends on the short route.
git -C "$wt" rm -q src.txt && git -C "$wt" commit -qm "no code"
printf 'fail: a link is broken\n' > "$run/orch/$t/verify.result"; out=$(tick)
assert_contains "setup: a corrective round" "$out" "corrective $t round 1 of 3"
put docs/plan.md better
pass execute; out=$(tick)
assert_contains "#245: a round goes back to the step that failed, never past it" "$out" "$t verify"
# review of PR #273: verify fails again with no automatic round left, on a planning-only diff. A
# person's ready label does not go past the open failure: the execution step runs with its findings.
jq '.auto_rounds = 3' "$run/orch/$t.json" > "$base/r" && cp "$base/r" "$run/orch/$t.json"
printf 'fail: another link is broken\n' > "$run/orch/$t/verify.result"; out=$(tick)
assert_eq "setup: the ticket is blocked with that failure" "blocked verify" "$(rec "$t" '"\(.phase) \(.failed_step)"')"
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1); out=$(tick)
assert_contains "#245: a returned ticket works on the failure first" "$out" "launched $t execute"
put docs/plan.md best
pass execute; out=$(tick)
assert_contains "#245: then the failed step runs again" "$out" "$t verify"
pass verify; out=$(tick); pass ship; out=$(tick)
assert_contains "#245: the validator always judges" "$out" "launched $t validator"
