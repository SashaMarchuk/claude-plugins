: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_reconcile_step_note.sh}"
# Adversarial (PR #230): a change the intake accepted while a step runs reaches the execution
# step's worker before the merge (D37-INTAKE-6, H-023). When that step then fails on a base
# conflict, the change must not be handed only to the engine's reconcile worker, whose prompt
# says "do only this": the lane must not merge with the change unapplied.
RUN_STEPS='["plan","execute","code-review"]'
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 3}}'
. "$HO_TESTS_DIR/run-setup.sh"
iwt=$(jq -r .worktree "$run/integration.json")
# other <text>: another lane's work lands on the integration branch, on the same file.
other() {
  printf '%s\n' "$1" > "$iwt/greeting.txt"; git -C "$iwt" add greeting.txt && git -C "$iwt" commit -qm "other lane: $1"
  jq --arg s "$(git -C "$iwt" rev-parse HEAD)" '.tip = $s' "$run/integration.json" > "$run/integration.json.t" && mv "$run/integration.json.t" "$run/integration.json"
}
# greet <text>: the lane's worker commits greeting.txt; resolve <text>: it merges the tip and keeps both sides.
greet() { printf '%s\n' "$1" > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "$1"; }
resolve() { git -C "$wt" merge -q --no-ff "$(jq -r .tip "$run/integration.json")" >/dev/null 2>&1 || true; greet "$1"; }
note() { mkdir -p "$run/notes/$t"; printf 'A change from alice (comment %s).\n\n%s\n' "$1" "$2" > "$run/notes/$t/$1.md"; }
verdict() { # <validator> <text>
  local vs; vs=$(sid_of "$1")
  printf '%b' "$2" | HO_SESSION_NAME=$1 HO_SESSION_ID=$vs "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
}
pass plan; out=$(tick)
greet hello
pass execute; out=$(tick)
assert_contains "setup: the review step runs" "$out" "$t code-review"
note 3 "Say hello in capitals."
out=$(tick)
assert_contains "setup: the running step is not interrupted" "$out" "working $t code-review"
other "hi from the other lane"
printf 'fail: greeting.txt conflicts with the integration branch.\n' > "$run/orch/$t/code-review.result"
out=$(tick)
assert_contains "setup: the reconcile step starts" "$out" "launched $t reconcile"
assert_eq "adv: the change is not handed to the reconcile worker" 0 \
  "$(jq -c 'select(.kind == "change-to-worker" and .step == "reconcile")' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
resolve "hello, and hi from the other lane"
pass reconcile; out=$(tick)
# Drive the lane on as far as it goes: every step passes, the validator passes.
for i in 1 2 3 4 5 6; do
  s=$(rec "$t" .step); ph=$(rec "$t" .phase)
  if [ "$ph" = step ] && [ -n "$(rec "$t" .session)" ] && [ ! -f "$run/orch/$t/$s.result" ]; then pass "$s"; fi
  vn=$(printf '%s\n' "$out" | sed -n "s/^launched $t validator //p")
  [ -z "$vn" ] || verdict "$vn" 'passed\nfine\n'
  out=$(tick)
done
assert_eq "adv: an execution step's worker got the change after the failure" 1 \
  "$(jq -c 'select(.kind == "change-to-worker" and .step == "execute")' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
assert_eq "adv: the lane merges only after an execution step's worker had the change" ok \
  "$(jq -rs '(map(.kind == "change-to-worker" and .step == "execute") | index(true)) as $c
    | (map(.kind == "merge-confirmed") | index(true)) as $m
    | if $m == null or ($c != null and $c < $m) then "ok" else "merged first" end' "$run/ledger.jsonl")"
