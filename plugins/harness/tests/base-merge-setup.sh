: "${HO_TESTS_DIR:?start this file with tests/run.sh t_<name>.sh}"
# Shared setup of t_run_base_merge.sh and t_run_base_merge_person.sh (claude-plugins#319): a run where the
# pull request of ticket $u waits with an older form of the merged ticket $t. BM_RISK: the validator's risk.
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
      printf 'passed\nRisk: %s\nok\n' "${BM_RISK:-safe}" | HO_SESSION_NAME=$v HO_SESSION_ID=$(sid_of "$v") "$h" loop "$run" verdict "t$1" --sha "$(rec "$1" .sha)" >/dev/null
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
