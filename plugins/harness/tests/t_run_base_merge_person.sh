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
# home#460: the base's history is rewritten, so the merge no longer proves itself: a fresh validator
# judges the commit (README). Before, the ticket went to the merge job, which refused it, and blocked.
keep=$(remote main)
odd=$(git -C "$proj" commit-tree "$(git -C "$proj" rev-parse "$judged^{tree}")" -m "another history")
git -C "$proj" push -q -f origin "$odd:refs/heads/main"
out=$(tick)
assert_eq "home#460: a lost proof asks a validator" "validate 1" "$(rec "$u" .phase) $(ledger_n base-proof-lost)"
git -C "$proj" push -q -f origin "$keep:refs/heads/main"
for i in 1 2 3 4; do
  [ "$(rec "$u" .phase)" != wait-merge ] || break
  v=$(rec "$u" '.validator // ""')
  if [ -n "$v" ] && [ ! -f "$run/verdicts/$lane/$(rec "$u" .sha).json" ]; then
    HO_SESSION_NAME=$v HO_SESSION_ID=$(sid_of "$v") "$h" verify "$run" tests "$lane" --total 1 --passed 1 --failed 0 --skipped 0 >/dev/null
    printf 'passed\nRisk: %s\nok\n' "$BM_RISK" | HO_SESSION_NAME=$v HO_SESSION_ID=$(sid_of "$v") "$h" loop "$run" verdict "$lane" --sha "$(rec "$u" .sha)" >/dev/null
  fi
  tick >/dev/null
done
assert_eq "home#460: after its verdict the ticket waits for the person again" wait-merge "$(rec "$u" .phase)"
gh pr merge 2 --merge >/dev/null
for i in 1 2 3; do [ "$(rec "$u" .phase)" != done ] || break; tick >/dev/null; done
assert_eq "#319: after the person's merge the ticket is done" done "$(rec "$u" .phase)"
