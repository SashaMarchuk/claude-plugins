: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_changes.sh}"
# An accepted ticket change reaches the worker at the next step boundary, and before the merge
# it returns the ticket to the execution step from any later point (H-020, H-022, H-023;
# D9, D37-INTAKE-3, D37-INTAKE-6). The note file stands for a change the intake accepted
# (t_intake_changes.sh covers the acceptance). Agent decision (D37): the execution step is the
# flow step "execute"; a flow without one goes back to its first step.
RUN_STEPS='["plan","execute","code-review"]'
. "$HO_TESTS_DIR/run-setup.sh"
note() { # <n> <text>: a change the intake accepted for the ticket
  mkdir -p "$run/notes/$t"; printf 'A change from alice (comment %s).\n\n%s\n' "$1" "$2" > "$run/notes/$t/$1.md"
}
assert_contains "setup: the first step runs" "$out" "launched $t plan"

pass plan; out=$(tick)
assert_contains "setup: the execution step runs, in the plan step's session (H-165)" "$out" "continued $t execute w$t-plan"
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
assert_contains "setup: code review runs" "$out" "launched $t code-review w$t-code-review"

# A change accepted while the last step runs waits for the step boundary (D37-INTAKE-3). One tick
# moves the ticket on after each finished move (A/B re-run of 1.0.1), so the tick that takes a
# step's result also begins what comes next.
note 3 "Say hello in capitals."
out=$(tick)
assert_contains "D37-INTAKE-3: a running step is not interrupted by the change" "$out" "working $t code-review"
assert_eq "D37-INTAKE-3: nothing is handed over before the boundary" 0 "$(ledger_n change-delivered)"
pass code-review
out=$(tick)
assert_contains "setup: the last step is done" "$out" "step-done $t code-review"
assert_eq "D37-INTAKE-6 H-022: the change returns the ticket to execution, not to ready" "0 1" \
  "$(printf '%s\n' "$out" | grep -c "ready $t" || true) $(printf '%s\n' "$out" | grep -c "launched $t execute" || true)"
wname=$(printf '%s\n' "$out" | sed -n "s/^launched $t execute //p")
assert_contains "H-023: the worker of the execution step gets the change as a note" "$(cat "$run/orch/$t/execute.prompt.md")" "Say hello in capitals."
assert_eq "H-023: the note's delivery names the session that got it" 1 \
  "$(jq -c --arg s "$wname" 'select(.kind == "change-to-worker" and .session == $s)' "$run/ledger.jsonl" 2>/dev/null | wc -l | tr -d ' ')"

# Executed again; on the way to the merge a change arrives during validation.
printf 'HELLO\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "capitals"
pass execute; out=$(tick)
assert_contains "setup: code review runs again" "$out" "launched $t code-review"
assert_eq "H-023: a note is given to a worker once" "" "$(grep -F 'Say hello in capitals.' "$run/orch/$t/code-review.prompt.md" || true)"
pass code-review; out=$(tick)
assert_contains "setup: the lane is ready" "$out" "ready $t t$t"
assert_contains "setup: the validator starts" "$out" "launched $t validator v$t"
note 5 "Add a full stop."
vs=$(sid_of "v$t")
HO_SESSION_NAME=v$t HO_SESSION_ID=$vs "$h" verify "$run" tests "t$t" --total 1 --passed 1 --failed 0 --skipped 0 >/dev/null
printf 'passed\nfine\n' > "$run/orch/$t/verdict.md"
HO_SESSION_NAME=v$t HO_SESSION_ID=$vs "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" < "$run/orch/$t/verdict.md" >/dev/null
out=$(tick)
assert_eq "D37-INTAKE-6: a change accepted before the merge stops the merge path" 0 "$(printf '%s\n' "$out" | grep -c "verdict $t passed" || true)"
out="$out
$(tick)"
assert_contains "D37-INTAKE-6: the ticket returns to execution from validation" "$out" "launched $t execute"
assert_contains "H-023: that worker gets the new change" "$(cat "$run/orch/$t/execute.prompt.md")" "Add a full stop."
assert_eq "H-023: the earlier change is not given again" "" "$(grep -F 'Say hello in capitals.' "$run/orch/$t/execute.prompt.md" || true)"
assert_eq "H-046: nothing was merged with a change pending" 0 "$(ledger_n merge-confirmed)"

# After a change-return, every result after the execution step is stale (D37-INTAKE-6, H-055):
# a question during the re-run of execute (no new commit), then an unblock, re-runs execute,
# re-runs the later steps, and reaches ready only on a new commit with a new verdict.
oldsha=$(rec "$t" .sha)
printf 'blocked: which full stop?\n' > "$run/orch/$t/execute.result"
out=$(tick)
assert_contains "setup: the re-run of execute asks a question" "$out" "blocked $t step execute"
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
out=$(tick)
assert_contains "setup: after the unblock the ticket is taken again" "$out" "start $t"
assert_contains "D37-INTAKE-6: after the unblock the ticket re-runs execute" "$out" "launched $t execute"
assert_eq "D37-INTAKE-6: it does not go to ready on the old commit" 0 "$(printf '%s\n' "$out" | grep -c "ready $t" || true)"
pass execute; out=$(tick)
assert_contains "D37-INTAKE-6: the steps after execute run again, though they have older results" "$out" "launched $t code-review"
pass code-review; out=$(tick)
assert_contains "setup: the lane is ready again" "$out" "ready $t t$t"
assert_eq "H-055: ready only on a new commit" yes "$([ "$(rec "$t" .sha)" != "$oldsha" ] && echo yes || echo no)"
assert_contains "H-055: a new validator judges the new commit; the old verdict does not count" "$out" "launched $t validator"
assert_eq "H-046: still nothing merged" 0 "$(ledger_n merge-confirmed)"

# Each judged revision has its own retry budget for a validator that ends with no verdict
# (D37-VERIFICATION-6, H-055): validators that judged an earlier commit do not count, so the new
# commit's validator is replaced twice before the ticket blocks.
vdie() { # <name>: that validator session ends with no verdict
  local p; p=$(jq -r '.pid // empty' "$run/sessions/$1.json")
  [ -z "$p" ] || ho_test_kill "$p"
  "$h" lifecycle "$run" done "$1" >/dev/null 2>&1 || true
}
vn=$(printf '%s\n' "$out" | sed -n "s/^launched $t validator //p")
vdie "$vn"
out=$(tick)
assert_contains "D37-VERIFICATION-6: the new commit's first validator with no verdict is replaced" "$out" "validator replaced"
out=$(tick)
vn=$(printf '%s\n' "$out" | sed -n "s/^launched $t validator //p")
assert_eq "setup: a fresh validator judges the new commit" yes "$([ -n "$vn" ] && echo yes || echo no)"
vdie "$vn"
out=$(tick)
assert_contains "D37-VERIFICATION-6: validators of the old commit do not use up the new commit's retries" "$out" "validator replaced"
out=$(tick)
vn=$(printf '%s\n' "$out" | sed -n "s/^launched $t validator //p")
vdie "$vn"
out=$(tick)
assert_contains "D37-VERIFICATION-6: the third validator of the new commit with no verdict blocks" "$out" "three validator sessions ended with no verdict"
