: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_blocked_pr.sh}"
# home#468: a person blocks a ticket while its pull request waits for its checks. The block was read before
# the merge into the integration branch only, so the pull request merged as soon as the checks were green.
RUN_STEPS='["execute"]'
. "$HO_TESTS_DIR/run-setup.sh"
merges() { grep -c '^pr	merge' "$HO_FAKE_GH_DIR/calls.log" || true; }
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; tick >/dev/null
v=$(rec "$t" .validator); vs=$(sid_of "$v")
HO_SESSION_NAME=$v HO_SESSION_ID=$vs "$h" verify "$run" tests "t$t" --total 1 --passed 1 --failed 0 --skipped 0 >/dev/null
printf 'passed\nRisk: safe\nok\n' | HO_SESSION_NAME=$v HO_SESSION_ID=$vs "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
export HO_FAKE_GH_FAIL_REVIEW=1 # the review state cannot be read: the merge waits
i=0; while [ "$(rec "$t" .phase)" != wait-merge ] && [ "$i" -lt 20 ]; do tick >/dev/null; i=$((i + 1)); done
assert_eq "setup: the pull request waits" "wait-merge 0" "$(rec "$t" .phase) $(merges)"
pf="$HO_FAKE_GH_DIR/prs/1.json"
jq '.statusCheckRollup = [{name: "ci", conclusion: "SUCCESS"}]' "$pf" > "$base/pr" && cp "$base/pr" "$pf"
printf 'Reason: a person holds it.\nNext: wait.\n' > "$base/why.md"
(cd "$proj" && "$h" tickets block "$t" "$base/why.md" >/dev/null 2>&1)
unset HO_FAKE_GH_FAIL_REVIEW
out=$(tick)
assert_contains "home#468: the blocked ticket leaves the run's work" "$out" "blocked $t the ticket was blocked on the tracker"
tick >/dev/null
assert_eq "home#468: its pull request is not merged" "blocked 0" "$(rec "$t" .phase) $(merges)"
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
i=0; while [ "$(rec "$t" .phase)" != "done" ] && [ "$i" -lt 20 ]; do tick >/dev/null; i=$((i + 1)); done
assert_eq "home#468: after the ready label the same commit merges, with no new validator" "done 1 $v" "$(rec "$t" .phase) $(merges) $(jq -r 'select(.kind == "session-launch" and .role == "validator") | .name' "$run/ledger.jsonl" | tail -n 1)"
