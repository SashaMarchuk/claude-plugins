: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_reconcile_step_filter.sh}"
# Codex security review of PR #230 (P2, second round): with merge.renormalize, git merge-tree
# runs the clean filter that the lane's attributes name, so a filter command from the lane's
# git config ran before any validator judged the lane. The probe runs in a repository with no
# config: the filter never runs under merge-tree, and the conflict is still proven. The filter
# here is in the user's global config, which the lane-clean check allows (a filter of the
# repository's own config is refused before git status: t_run_reconcile_step_filter_status.sh).
RUN_STEPS='["plan","execute","code-review"]'
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 3}}'
. "$HO_TESTS_DIR/run-setup.sh"
mark="$base/filter-ran"
git config --global merge.renormalize true
git config --global filter.projectfilter.clean "ps -o command= -p \$PPID >> '$mark'; cat"
printf '* filter=projectfilter\n' > "$wt/.gitattributes"; git -C "$wt" add .gitattributes && git -C "$wt" commit -qm attributes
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
assert_eq "Codex security P2: the probe never runs the lane's clean filter" 0 "$(grep -c 'merge-tree' "$mark" 2>/dev/null || true)"
assert_eq "setup: the filter is live in the lane (it ran for the test's own commits)" yes "$([ -s "$mark" ] && echo yes || echo no)"
assert_contains "Codex security P2: the probe still proves the conflict" "$out" "reconcile $t t$t step code-review"
