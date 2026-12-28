: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_reconcile.sh}"
# home#186 (finding 5): a merge refused by a conflict with the integration branch gets one
# reconcile step per pass of the ticket: a worker merges the pinned integration tip into the
# lane and resolves the conflicts, then a new finalize commit, a fresh validator and the
# engine-checked merge with its gate follow. A later conflict in the pass is reconciled again when
# the integration branch moved, at most three times (home#401), then it blocks the ticket; a person's ready label starts a new pass with its own reconcile step.
RUN_STEPS='["plan","execute","code-review"]'
. "$HO_TESTS_DIR/run-setup.sh"
assert_contains "setup: the first step runs" "$out" "launched $t plan"
pass plan; out=$(tick)
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
pass code-review; out=$(tick)
assert_contains "setup: the validator starts" "$out" "launched $t validator v$t"
verdict() { # <validator> <text>
  local vs; vs=$(sid_of "$1")
  printf '%b' "$2" | HO_SESSION_NAME=$1 HO_SESSION_ID=$vs "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
}
iwt=$(jq -r .worktree "$run/integration.json")
# other <text>: another lane's work lands on the integration branch, on the same file.
other() {
  printf '%s\n' "$1" > "$iwt/greeting.txt"; git -C "$iwt" add greeting.txt && git -C "$iwt" commit -qm "other lane: $1"
  jq --arg s "$(git -C "$iwt" rev-parse HEAD)" '.tip = $s' "$run/integration.json" > "$run/integration.json.t" && mv "$run/integration.json.t" "$run/integration.json"
}
# resolve <text>: the reconcile worker merges the pinned tip and keeps both sides.
resolve() {
  git -C "$wt" merge -q --no-ff "$(rec "$t" .reconcile_base)" >/dev/null 2>&1 || true
  printf '%s\n' "$1" > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "reconcile" --no-edit
  pass reconcile
}

judged=$(rec "$t" .sha)
verdict "v$t" 'passed\nfine\n'
other "hi from the other lane"
tip=$(jq -r .tip "$run/integration.json")
out=$(tick)
assert_contains "finding 5: the conflict starts the reconcile step, not a block" "$out" "reconcile $t t$t"
assert_contains "finding 5: the reconcile step runs in a new worker session" "$out" "launched $t reconcile w$t-reconcile"
assert_eq "finding 5: no block" 0 "$(printf '%s\n' "$out" | grep -c "blocked $t" || true)"
assert_eq "finding 5: the integration branch was rolled back to its tip" "$tip" "$(git -C "$iwt" rev-parse HEAD)"
assert_eq "finding 5: one reconcile line with the refused commit and the pinned tip" "$judged $tip" \
  "$(jq -r 'select(.kind == "orch-reconcile") | "\(.sha) \(.base)"' "$run/ledger.jsonl")"
p=$(cat "$run/orch/$t/reconcile.prompt.md")
assert_contains "finding 5: the worker merges the pinned tip" "$p" "git merge --no-ff $tip"
assert_contains "finding 5: the prompt names the conflicting file" "$p" "- greeting.txt"
assert_contains "finding 5: the prompt says how to give up cleanly" "$p" "git merge --abort"
assert_contains "finding 5: the step section is the reconcile step" "$p" "## Your step: reconcile with the integration branch (reconcile)"
assert_eq "finding 5: the execution step's own task is not in the prompt" "" "$(printf '%s\n' "$p" | grep -F '(execute)' | grep -F '## Your step' || true)"
assert_contains "finding 5: the worker rules and the report are kept" "$p" "## Rules"
assert_contains "finding 5: the title names the reconcile step" "$(printf '%s\n' "$p" | head -n 1)" "step reconcile"

resolve "hello, and hi from the other lane"
out=$(tick)
assert_contains "finding 5: after the reconcile the lane is ready again" "$out" "ready $t t$t"
assert_contains "finding 5: a fresh validator judges the reconciled commit" "$out" "launched $t validator v$t-2"
assert_eq "finding 5: the new commit holds the pinned tip" 0 "$(git -C "$wt" merge-base --is-ancestor "$tip" "$(rec "$t" .sha)"; echo $?)"

# home#401: a second conflict, on a newer tip of the integration branch, is reconciled too.
verdict "v$t-2" 'passed\nfine\n'
other "hi again from a third lane"
out=$(tick)
assert_contains "home#401: a second conflict on a newer tip is reconciled again" "$out" "launched $t reconcile"
assert_eq "home#401: two reconciles in the pass" 2 "$(ledger_n orch-reconcile)"
# At the limit of the pass (three) the next conflict blocks the ticket.
jq '.reconciles = 3' "$run/orch/$t.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t.json"
resolve "hello, hi and hi again"
out=$(tick)
vn=$(printf '%s\n' "$out" | sed -n "s/^launched $t validator //p")
verdict "$vn" 'passed\nfine\n'
other "hi from a fourth lane"
out=$(tick)
assert_contains "finding 5: a conflict past the limit blocks the ticket" "$out" "refused the lane again after its reconcile step"
assert_eq "finding 5: no reconcile past the limit" 2 "$(ledger_n orch-reconcile)"
assert_eq "H-046: nothing merged yet" 0 "$(ledger_n merge-confirmed)"

# A person's ready label starts a new pass, with its own reconcile step.
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
out=$(tick)
assert_contains "finding 5: the new pass reconciles again" "$out" "launched $t reconcile"
resolve "hello, hi and hi again"
out=$(tick)
vn=$(printf '%s\n' "$out" | sed -n "s/^launched $t validator //p")
assert_eq "setup: a fresh validator for the new commit" yes "$([ -n "$vn" ] && echo yes || echo no)"
verdict "$vn" 'passed\nfine\n'
out=$(tick)
assert_contains "finding 5: the reconciled lane merges" "$out" "merged $t t$t"
assert_eq "H-046: one confirmed merge" 1 "$(ledger_n merge-confirmed)"
