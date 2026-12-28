: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_reconcile_step_filter_status.sh}"
# Codex security review of PR #230 (P2, third finding): git status runs the clean filter of a
# modified file, so the lane-clean check ran a filter command from the repository's own git
# config, which may run tracked lane code, before any validator judged the lane. A filter in
# the repository's config now fails the check before git status runs: no early reconcile, and
# the failure goes the usual way (a corrective round).
RUN_STEPS='["plan","execute","code-review"]'
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 3}}'
. "$HO_TESTS_DIR/run-setup.sh"
mark="$base/filter-ran"
git -C "$wt" config filter.projectfilter.clean "ps -o command= -p \$PPID >> '$mark'; cat"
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
# Same size, new time: git status must hash the file, through its clean filter.
printf 'HELLO\n' > "$wt/greeting.txt"; touch -t 203001010000 "$wt/greeting.txt"
printf 'fail: greeting.txt conflicts with the integration branch.\n' > "$run/orch/$t/code-review.result"
out=$(tick)
assert_eq "Codex security P2: the lane-clean check never runs the repository's clean filter" 0 "$(grep -c 'status' "$mark" 2>/dev/null || true)"
assert_eq "setup: the filter is live in the lane (it ran for the test's own commits)" yes "$([ -s "$mark" ] && echo yes || echo no)"
assert_eq "Codex security P2: no early reconcile with a filter in the repository's config" 0 "$(ledger_n orch-reconcile)"
assert_contains "Codex security P2: the failure goes to a corrective round" "$out" "corrective $t round 1 of 3"
