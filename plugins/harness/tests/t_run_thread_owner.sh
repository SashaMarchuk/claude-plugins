: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_thread_owner.sh}"
# claude-plugins#311: two pull requests are open and the later one holds the earlier one's commits, so
# a review bot reports the same line on both. Only the ticket the line comes from gets a round; the
# other one waits for it, and still gets its own round for a line of its own.
RUN_STEPS='["execute"]'
. "$HO_TESTS_DIR/run-setup.sh"
# thread <pr> <id> <path> <line|null>: one more open thread of a review bot.
thread() {
  local pf="$HO_FAKE_GH_DIR/prs/$1.json"
  jq --arg i "$2" --arg p "$3" --argjson l "$4" '.threadNodes = ((.threadNodes // []) + [{id: $i, isResolved: false, path: $p, line: $l,
    comments: {nodes: [{url: "https://github.com/o/r/pull/1#d\($i)", body: "finding \($i)", author: {__typename: "Bot", login: "review-bot"}}]}}])' "$pf" > "$pf.t" && mv "$pf.t" "$pf"
}
rounds() { jq -s --arg t "$1" '[.[] | select(.kind == "orch-corrective" and .ticket == $t)] | length' "$run/ledger.jsonl"; }
status() { "$h" run status "$run" 2>/dev/null; }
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
      printf 'passed\nRisk: critical - payment rules\nok\n' | HO_SESSION_NAME=$v HO_SESSION_ID=$(sid_of "$v") "$h" loop "$run" verdict "t$1" --sha "$(rec "$1" .sha)" >/dev/null
    fi
    out=$(tick)
    [ "$(rec "$1" .phase 2>/dev/null)" != wait-merge ] || return 0
  done
}
# The first ticket's file is large: a check that stops reading it early must not take a line for gone.
rows=$(seq 1 60000 | sed 's/^/row /')
work "$t" greeting.txt "one
$rows"
u=$(cd "$proj" && "$h" tickets add "Another file" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
work "$u" other.txt mine
assert_eq "setup: both wait, and the later one holds the first one's commit" "wait-merge wait-merge yes" \
  "$(rec "$t" .phase) $(rec "$u" .phase) $(git -C "$(rec "$u" .worktree)" merge-base --is-ancestor "$(rec "$t" .sha)" "$(rec "$u" .sha)" && echo yes || echo no)"

thread 1 a1 greeting.txt 1
thread 2 a2 greeting.txt 1
out=$(tick)
assert_eq "#311: only the ticket the line comes from starts a round" "1 0" "$(rounds "$t") $(rounds "$u")"
assert_contains "#311: the other one waits for it" "$out" "wait $u review thread: greeting.txt:1 is a line of ticket $t"
assert_contains "#311: run status says for whom" "$(status)" "is a line of ticket $t; this ticket waits for its PR #1"
tick >/dev/null
assert_eq "#311: it waits while the first one is corrected" "wait-merge 0" "$(rec "$u" .phase) $(rounds "$u")"

thread 2 b2 other.txt 1
out=$(tick)
assert_contains "#311: a finding on a line of its own starts its round" "$out" "corrective $u review round 1"
assert_eq "#311: with that finding only" "1 0" "$(grep -c 'finding b2' "$run/orch/$u/findings.md" || true) $(grep -c 'finding a2' "$run/orch/$u/findings.md" || true)"
assert_eq "#311: the other thread is not taken as seen" '["b2"]' "$(rec "$u" '.threads_seen | tojson')"

work "$t" greeting.txt "two
$rows"
work "$u" other.txt better
gh pr merge 1 --merge >/dev/null
for i in 1 2 3; do [ "$(rec "$t" .phase)" != done ] || break; tick >/dev/null; done
tick >/dev/null
assert_eq "#311: after the merge of the correction no second round starts" "done wait-merge 1" "$(rec "$t" .phase) $(rec "$u" .phase) $(rounds "$u")"
assert_contains "#311: a person is told to look at the thread" "$(status)" "was a line of ticket $t and the base no longer has it (PR #1)"

thread 2 d2 greeting.txt 2
out=$(tick)
assert_contains "#311: a line that the base still has after that merge starts the round" "$out" "corrective $u review round 2"
work "$u" other.txt best
thread 2 c2 greeting.txt null
out=$(tick)
assert_contains "#311: with no line to ask git about, the round starts as before" "$out" "corrective $u review round 3"
