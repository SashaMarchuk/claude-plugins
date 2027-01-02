: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_base_merge.sh}"
# claude-plugins#319: a pull request waits, and its base moves. In the Codex run ticket 198 held commits
# of ticket 201 in an older form; after 201 merged, GitHub reported a conflict and started no checks,
# although git merges the two cleanly into the tree that the gate had passed on the integration branch.
# The ticket then went through a whole round with no changed file. The engine now makes that merge
# itself, on proof. What it refuses is in t_loop_base_merge.sh.
. "$HO_TESTS_DIR/base-merge-setup.sh"

# GitHub can merge it: nothing to do, whatever moved.
set_pr 2 '.mergeable = "MERGEABLE" | .mergeStateStatus = "UNSTABLE"'
tick >/dev/null
assert_eq "#319: a pull request that GitHub can merge is left alone" "$judged $judged" "$(rec "$u" .sha) $(remote "$branch")"
set_pr 2 '.mergeable = "CONFLICTING" | .mergeStateStatus = "DIRTY"'
HO_FAKE_GH_STALE_HEAD=$tip tick >/dev/null
assert_eq "#319: a pull request whose head somebody moved is left alone" "$judged $judged" "$(rec "$u" .sha) $(remote "$branch")"

n=$(verdicts "$u") r=$(rounds "$u") vs=$(validators)
out=$(tick)
new=$(rec "$u" .sha)
assert_contains "#319: the pull request takes its base in one tick" "$out" "base-merged $u $lane"
assert_contains "#319: and is pushed in the same tick" "$out" "pushed $u"
assert_eq "#319: the new commit merges the judged one and the base's tip" "$judged $tip" "$(git -C "$proj" log -1 --format=%P "$new")"
assert_eq "#319: the pull request, the lane and the ship record have it" "$new $new $new" \
  "$(remote "$branch") $(jq -r .sha "$run/lanes/$lane.json") $(jq -r .sha "$run/ship/$lane.json")"
assert_eq "#319: its files are those the gate passed" "two mine" "$(git -C "$proj" show "$new:greeting.txt") $(git -C "$proj" show "$new:other.txt")"
out=$(tick)
assert_eq "#319: no round, no new validator and no new verdict" "$r $vs $n wait-merge" "$(rounds "$u") $(validators) $(verdicts "$u") $(rec "$u" .phase)"
assert_eq "#319: it happens once" "$new 1" "$(rec "$u" .sha) $(ledger_n base-merged)"
assert_eq "#319: the merged commit under it stays known, for the risk of later lanes" "[\"$judged\"]" "$(rec "$u" '.judged | tojson')"
b=$(jq -r .body "$(pf 2)")
assert_contains "#319: the pull request names the commit the validator judged" "$b" "judged commit: $judged. The base of this pull request moved"

# A finding after it: the round builds on the new commit and reaches the same pull request.
set_pr 2 '.mergeable = "MERGEABLE" | .mergeStateStatus = "BLOCKED"'
thread 2 b2 other.txt
out=$(tick)
assert_contains "#319: a later finding still starts its round" "$out" "corrective $u review round"
work "$u" other.txt better
fixed=$(rec "$u" .sha)
assert_eq "#319: and its commit reaches the same pull request" "$fixed yes" \
  "$(remote "$branch") $(git -C "$proj" merge-base --is-ancestor "$new" "$fixed" && echo yes || echo no)"

# The end: checks are green, the bot has read the head, and the engine merges with no person.
set_pr 2 '.mergeable = "MERGEABLE" | .statusCheckRollup = [{name: "ci", conclusion: "SUCCESS"}] | .threadNodes[].isResolved = true
  | .reviewNodes = [{author: {__typename: "Bot", login: "review-bot"}, state: "COMMENTED", commit: {oid: $s}}]' --arg s "$fixed"
for i in 1 2 3; do [ "$(rec "$u" .phase)" != done ] || break; tick >/dev/null; done
assert_eq "#319: the ticket ends merged" "done 2" "$(rec "$u" .phase) $(ledger_n ship-ticket-done)"
