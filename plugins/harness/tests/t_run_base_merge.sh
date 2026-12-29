: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_base_merge.sh}"
# claude-plugins#319: a pull request waits, and its base moves. In the Codex run ticket 198 held commits
# of ticket 201 in an older form; after 201 merged, GitHub reported a conflict and started no checks,
# although git merges the two cleanly into the tree that the gate had passed on the integration branch.
# The ticket then went through a whole round with no changed file. The engine now makes that merge
# itself, on proof. What it refuses is in t_loop_base_merge.sh.
RUN_STEPS='["execute"]'
RUN_CONFIG_EDIT='.limits.workers = 2'
. "$HO_TESTS_DIR/run-setup.sh"
pf() { printf '%s/prs/%s.json\n' "$HO_FAKE_GH_DIR" "$1"; }
set_pr() { jq "${@:3}" "$2" "$(pf "$1")" > "$base/pr.t" && mv "$base/pr.t" "$(pf "$1")"; }
rounds() { jq -s --arg t "$1" '[.[] | select(.kind == "orch-corrective" and .ticket == $t)] | length' "$run/ledger.jsonl"; }
verdicts() { find "$run/verdicts/t$1" -name '*.json' | wc -l | tr -d ' '; }
validators() { jq -r '.role' "$run"/sessions/*.json | grep -c '^validator$' || true; }
remote() { git -C "$base/remote.git" rev-parse "refs/heads/$1"; }
thread() { # <pr> <id> <path>: an open thread of a review bot on line 1
  set_pr "$1" '.threadNodes = ((.threadNodes // []) + [{id: $i, isResolved: false, path: $p, line: 1,
    comments: {nodes: [{url: "https://github.com/o/r/pull/1#d", body: "finding", originalCommit: null, author: {__typename: "Bot", login: "review-bot"}}]}}])' --arg i "$2" --arg p "$3"
}
# work <ticket> <file> <text>: the sessions' part until the ticket waits for its merge.
work() {
  local i v w
  for i in $(seq 1 20); do
    w=$(rec "$1" '.worktree // ""' 2>/dev/null) || w=""
    if [ -n "$w" ] && [ "$(rec "$1" .phase)" = step ] && [ -n "$(rec "$1" '.session // ""')" ] && [ ! -f "$run/orch/$1/execute.result" ]; then
      printf '%s\n' "$3" > "$w/$2"; git -C "$w" add "$2"; git -C "$w" commit -qm "work on $2"
      printf 'pass\ndone\n' > "$run/orch/$1/execute.result"
    fi
    v=$([ -z "$w" ] || rec "$1" '.validator // ""')
    if [ -n "$v" ] && [ ! -f "$run/verdicts/t$1/$(rec "$1" .sha).json" ]; then
      HO_SESSION_NAME=$v HO_SESSION_ID=$(sid_of "$v") "$h" verify "$run" tests "t$1" --total 1 --passed 1 --failed 0 --skipped 0 >/dev/null
      printf 'passed\nRisk: safe\nok\n' | HO_SESSION_NAME=$v HO_SESSION_ID=$(sid_of "$v") "$h" loop "$run" verdict "t$1" --sha "$(rec "$1" .sha)" >/dev/null
    fi
    out=$(tick)
    [ "$(rec "$1" .phase 2>/dev/null)" != wait-merge ] || return 0
  done
}
# The shape of the run: the second lane starts from the first form of the first ticket, the first one
# is corrected and merged, and the second pull request still holds the older form.
work "$t" greeting.txt one
u=$(cd "$proj" && "$h" tickets add "Another file" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
tick >/dev/null
lane="t$u" uw=$(rec "$u" .worktree)
thread 1 a1 greeting.txt
tick >/dev/null
work "$t" greeting.txt two
work "$u" other.txt mine
judged=$(rec "$u" .sha); branch=$(jq -r .branch "$run/ship/$lane.json")
gh pr merge 1 --merge >/dev/null
for i in 1 2 3; do [ "$(rec "$t" .phase)" != done ] || break; tick >/dev/null; done
tip=$(remote main)
assert_eq "setup: the first ticket is merged, the second waits with the older form" "done wait-merge one" \
  "$(rec "$t" .phase) $(rec "$u" .phase) $(git -C "$uw" show "$judged:greeting.txt")"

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
