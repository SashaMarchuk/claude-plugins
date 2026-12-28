: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_base_moved.sh}"
# claude-plugins#262: a step that passed its own checks and failed only because the base gained other
# work used up a corrective round (ticket 224 of the Codex run: the third and last one). Such a
# step now writes `fail: base moved: <what>`. When git proves that the lane does not hold the
# integration tip, the engine's reconcile step brings the lane up to date, no corrective round is
# counted, and the failed step runs again on the new commit: the words alone never pass a step.
RUN_STEPS='["plan","execute","verify"]'
. "$HO_TESTS_DIR/run-setup.sh"
iwt=$(jq -r .worktree "$run/integration.json")
# other <file> <text>: another lane's work lands on the integration branch.
other() {
  printf '%s\n' "$2" > "$iwt/$1"; git -C "$iwt" add "$1" && git -C "$iwt" commit -qm "other lane: $2"
  jq --arg s "$(git -C "$iwt" rev-parse HEAD)" '.tip = $s' "$run/integration.json" > "$run/integration.json.t" && mv "$run/integration.json.t" "$run/integration.json"
}
fail_verify() { printf 'fail: %s\n' "$1" > "$run/orch/$t/verify.result"; }
catch_up() { git -C "$wt" merge -q --no-ff --no-edit "$(jq -r .tip "$run/integration.json")" >/dev/null 2>&1; }
pass plan; out=$(tick)
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
assert_contains "setup: the verify step runs" "$out" "$t verify"
p=$(cat "$run/orch/$t/verify.prompt.md")
assert_contains "#262: the verify step reads the diff from the common ancestor" "$p" "$(rec "$t" .base)...$(rec "$t" .branch)"
assert_contains "#262: the verify step knows the line for a moved base" "$p" "fail: base moved:"

# The base moved, with no conflict: the reconcile step, not a corrective round.
other notes.txt "from the other lane"
tip=$(jq -r .tip "$run/integration.json"); at=$(git -C "$wt" rev-parse HEAD)
fail_verify "base moved: the gate needs notes.txt, which is on the base only"
out=$(tick)
assert_contains "#262: a moved base starts the reconcile step" "$out" "reconcile $t t$t step verify"
assert_eq "#262: no corrective round is counted" "0 0" "$(ledger_n orch-corrective) $(rec "$t" '.auto_rounds // 0')"
assert_eq "#262: the ledger names the commit, the tip, the step and the reason" "$at $tip verify base-moved" \
  "$(jq -r 'select(.kind == "orch-reconcile") | "\(.sha) \(.base) \(.failed_step) \(.reason)"' "$run/ledger.jsonl")"
p=$(cat "$run/orch/$t/reconcile.prompt.md")
assert_contains "#262: the worker merges the pinned tip" "$p" "git merge --no-ff $tip"
assert_eq "#262: the prompt claims no conflict" "" "$(printf '%s\n' "$p" | grep -F 'this lane conflicts with' || true)"

# A pass without the merge does not count.
pass reconcile; out=$(tick)
assert_contains "#262: a reconcile step that did not merge is no pass" "$out" "corrective $t round 1 of 3"
assert_contains "#262: the findings keep the reason" "$(cat "$run/orch/$t/findings.md")" "does not hold the pinned commit"

# The round runs; the base is still ahead. The step runs again after a real merge.
printf 'hello!\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "round 1"
pass execute; out=$(tick)
fail_verify "base moved: notes.txt is missing"
out=$(tick)
assert_contains "#262: the new pass has its own reconcile" "$out" "reconcile $t t$t step verify"
catch_up; pass reconcile; out=$(tick)
assert_eq "#262: the failed step runs again" 1 "$(printf '%s\n' "$out" | grep -cE "^(launched|continued) $t verify" || true)"
assert_eq "#262: still one corrective round" 1 "$(ledger_n orch-corrective)"

# The same words with the tip in the lane: nothing moved, so it is a failure like any other.
fail_verify "base moved: so it says"
out=$(tick)
assert_contains "#262: the words alone are a failure like any other" "$out" "corrective $t round 2 of 3"

# A failure of the ticket's own on a lane that is behind goes to its round at once.
other more.txt "more"
printf 'hello!!\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "round 2"
pass execute; out=$(tick)
n=$(ledger_n orch-reconcile)
fail_verify "the greeting is wrong; the base moved: not the cause"
out=$(tick)
assert_contains "#262: a failure of the ticket's own starts its round" "$out" "corrective $t round 3 of 3"
assert_eq "#262: and no reconcile" "$n" "$(ledger_n orch-reconcile)"

# The limit of its own: at most three in one pass, each for a newer tip.
printf 'hello!!!\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "round 3"
pass execute; out=$(tick)
for i in 1 2 3; do
  other "n$i.txt" "$i"
  fail_verify "base moved: n$i.txt"
  out=$(tick)
  assert_contains "#262: update $i of the pass" "$out" "reconcile $t t$t step verify"
  catch_up; pass reconcile; out=$(tick)
done
other n4.txt 4
fail_verify "base moved: n4.txt"
out=$(tick)
assert_contains "#262: after three updates the failure goes the usual way" "$out" "blocked $t"
assert_contains "#262: the reason names the round limit" "$(rec "$t" .why)" "the limit of 3 automatic corrective rounds is reached"
