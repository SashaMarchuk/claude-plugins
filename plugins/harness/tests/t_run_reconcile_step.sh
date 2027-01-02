: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_reconcile_step.sh}"
# Night finding 8 (Codex night run 19-20.12): two GSD lanes each complete their phase in the
# same planning files, so the second lane conflicts with the integration branch once the first
# has merged. Its worker failed a step on that conflict, and the ticket went into a corrective
# round from the execution step, which may not merge the base either: two rounds were lost and the
# ticket blocked. Now a recorded failure of a step from the execution step on, while the engine
# proves that the lane conflicts with the integration tip, starts the engine's reconcile step at
# once (no corrective round is counted), and the failed step runs again after it. One such
# reconcile per pass: a second failure goes the usual way. The merge-time reconcile stays.
RUN_STEPS='["plan","execute","code-review"]'
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 3}}'
. "$HO_TESTS_DIR/run-setup.sh"
assert_contains "setup: the first step runs" "$out" "launched $t plan"
pass plan; out=$(tick)
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
assert_contains "setup: the review step runs" "$out" "$t code-review"
iwt=$(jq -r .worktree "$run/integration.json")
# other <text>: another lane's work lands on the integration branch, on the same file.
other() {
  printf '%s\n' "$1" > "$iwt/greeting.txt"; git -C "$iwt" add greeting.txt && git -C "$iwt" commit -qm "other lane: $1"
  jq --arg s "$(git -C "$iwt" rev-parse HEAD)" '.tip = $s' "$run/integration.json" > "$run/integration.json.t" && mv "$run/integration.json.t" "$run/integration.json"
}
verdict() { # <validator> <text>
  local vs; vs=$(sid_of "$1")
  printf '%b' "$2" | HO_SESSION_NAME=$1 HO_SESSION_ID=$vs "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
}

other "hi from the other lane"
tip=$(jq -r .tip "$run/integration.json")
failed_at=$(git -C "$wt" rev-parse HEAD)
printf 'fail: greeting.txt conflicts with the integration branch; both sides must be kept.\n' > "$run/orch/$t/code-review.result"
out=$(tick)
assert_contains "Night finding 8: a failed step on a lane that conflicts with the base starts the reconcile step" "$out" "reconcile $t t$t step code-review"
assert_contains "Night finding 8: the reconcile step runs in a new worker session" "$out" "launched $t reconcile w$t-reconcile"
assert_eq "Night finding 8: no corrective round is counted" 0 "$(ledger_n orch-corrective)"
assert_eq "Night finding 8: the ticket is not blocked" 0 "$(ledger_n orch-ticket-left)"
assert_eq "Night finding 8: one reconcile line with the failed commit, the pinned tip and the step" "$failed_at $tip code-review" \
  "$(jq -r 'select(.kind == "orch-reconcile") | "\(.sha) \(.base) \(.failed_step)"' "$run/ledger.jsonl")"
assert_eq "Night finding 8: the integration branch is untouched" "$tip" "$(git -C "$iwt" rev-parse HEAD)"
p=$(cat "$run/orch/$t/reconcile.prompt.md")
assert_contains "Night finding 8: the worker merges the pinned tip" "$p" "git merge --no-ff $tip"
assert_contains "Night finding 8: the prompt names the failed step and its commit" "$p" "Step code-review of this ticket did not pass on commit $failed_at"
assert_contains "Night finding 8: the prompt names the conflicting file" "$p" "- greeting.txt"
assert_contains "Night finding 8: the prompt says the failed step runs again" "$p" "Step code-review then runs again on the new commit."
assert_eq "Night finding 8: the prompt does not claim a validator pass" "" "$(printf '%s\n' "$p" | grep -F 'the validator passed commit' || true)"

# The reconcile worker merges the pinned tip and keeps both sides; the failed step runs again.
git -C "$wt" merge -q --no-ff "$tip" >/dev/null 2>&1 || true
printf 'hello, and hi from the other lane\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "reconcile" --no-edit
pass reconcile; out=$(tick)
assert_eq "Night finding 8: after the reconcile step the failed step runs again" 1 "$(printf '%s\n' "$out" | grep -cE "^(launched|continued) $t code-review" || true)"
assert_eq "Night finding 8: one resume line names the failed step" "code-review" "$(jq -r 'select(.kind == "orch-reconcile-resume") | .step' "$run/ledger.jsonl")"
assert_eq "Night finding 8: the resume fields are dropped" "" "$(rec "$t" '(.reconcile_resume // "") + (.reconcile_from // "")')"

# A second failure on a new conflict in the same pass goes the usual way: a corrective round.
other "hi again from a third lane"
printf 'fail: greeting.txt conflicts again.\n' > "$run/orch/$t/code-review.result"
out=$(tick)
assert_contains "Night finding 8: a second failure in the pass starts a corrective round" "$out" "corrective $t round 1 of 3"
assert_eq "Night finding 8: no second early reconcile in the pass" 1 "$(ledger_n orch-reconcile)"

# The round's execution step resolves it; the lane then merges with no merge-time conflict.
tip=$(jq -r .tip "$run/integration.json")
git -C "$wt" merge -q --no-ff "$tip" >/dev/null 2>&1 || true
printf 'hello, hi and hi again\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "resolve again" --no-edit
pass execute; out=$(tick)
pass code-review; out=$(tick)
vn=$(printf '%s\n' "$out" | sed -n "s/^launched $t validator //p")
assert_eq "setup: a validator judges the commit" yes "$([ -n "$vn" ] && echo yes || echo no)"
verdict "$vn" 'passed\nfine\n'
out=$(tick)
assert_contains "Night finding 8: the reconciled lane merges" "$out" "merged $t t$t"
assert_eq "H-046: one confirmed merge" 1 "$(ledger_n merge-confirmed)"
