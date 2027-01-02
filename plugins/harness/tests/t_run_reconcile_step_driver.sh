: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_reconcile_step_driver.sh}"
# Codex security review of PR #230 (P2): the base-conflict probe (git merge-tree) honours merge
# drivers. A git config that defines a custom merge driver, with the lane's attributes naming
# it, would run that command before any validator judged the lane. The probe runs in a
# repository with no config, so the driver never runs, and git's own text merge still proves
# the conflict: the reconcile step starts.
RUN_STEPS='["plan","execute","code-review"]'
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 3}}'
. "$HO_TESTS_DIR/run-setup.sh"
mark="$base/driver-ran"
git -C "$wt" config merge.projectdriver.driver "touch '$mark'; false"
printf '* merge=projectdriver\n' > "$wt/.gitattributes"; git -C "$wt" add .gitattributes && git -C "$wt" commit -qm attributes
iwt=$(jq -r .worktree "$run/integration.json")
# other <text>: another lane's work lands on the integration branch, on the same file.
other() {
  printf '%s\n' "$1" > "$iwt/greeting.txt"; git -C "$iwt" add greeting.txt && git -C "$iwt" commit -qm "other lane: $1"
  jq --arg s "$(git -C "$iwt" rev-parse HEAD)" '.tip = $s' "$run/integration.json" > "$run/integration.json.t" && mv "$run/integration.json.t" "$run/integration.json"
}
# greet <text>: the lane's worker commits greeting.txt.
greet() { printf '%s\n' "$1" > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "$1"; }
pass plan; out=$(tick)
greet hello
pass execute; out=$(tick)
assert_contains "setup: the review step runs" "$out" "$t code-review"
other "hi from the other lane"
printf 'fail: greeting.txt conflicts with the integration branch.\n' > "$run/orch/$t/code-review.result"
out=$(tick)
assert_eq "Codex security P2: the probe never runs a custom merge driver" no "$([ -e "$mark" ] && echo yes || echo no)"
assert_contains "Codex security P2: the probe still proves the conflict" "$out" "reconcile $t t$t step code-review"
