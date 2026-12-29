: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_base_merge_person.sh}"
# claude-plugins#319: the same for a pull request that a person merges: it takes its moved base too, the
# person is asked once for it, and the ticket is done after the person's merge.
BM_RISK="critical - payment rules"
. "$HO_TESTS_DIR/base-merge-setup.sh"
asked() { "$h" run status "$run" 2>/dev/null | grep -c "merge PR #2 of ticket $u" || true; }
assert_eq "setup: a person merges it" "true 1" "$(rec "$u" .human_merge) $(asked)"
set_pr 2 '.mergeable = "CONFLICTING" | .mergeStateStatus = "DIRTY"'
out=$(tick)
new=$(rec "$u" .sha)
assert_contains "#319: a person's pull request takes its base" "$out" "base-merged $u $lane"
assert_eq "#319: it still waits for the person, at the new commit" "wait-merge true $new" "$(rec "$u" .phase) $(rec "$u" .human_merge) $(remote "$branch")"
assert_eq "#319: the person is asked once" 1 "$(asked)"
gh pr merge 2 --merge >/dev/null
for i in 1 2 3; do [ "$(rec "$u" .phase)" != done ] || break; tick >/dev/null; done
assert_eq "#319: after the person's merge the ticket is done" done "$(rec "$u" .phase)"
