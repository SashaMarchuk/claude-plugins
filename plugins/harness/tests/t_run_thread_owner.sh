: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_thread_owner.sh}"
# claude-plugins#311: two pull requests are open and the later one holds the earlier one's commits, so
# a review bot reports the same line on both. Only the ticket the line comes from gets a round; the
# other one waits for it, and still gets its own round for a line of its own.
RUN_STEPS='["execute"]'
. "$HO_TESTS_DIR/run-setup.sh"
# thread <pr> <id> <path> <line|null> [line of an outdated thread] [its commit]: one more open thread of a review bot.
thread() {
  local pf="$HO_FAKE_GH_DIR/prs/$1.json"
  jq --arg i "$2" --arg p "$3" --argjson l "$4" --argjson ol "${5:-null}" --arg oc "${6-}" '.threadNodes = ((.threadNodes // []) + [{id: $i, isResolved: false, path: $p, line: $l, originalLine: $ol,
    comments: {nodes: [{url: "https://github.com/o/r/pull/1#d\($i)", body: "finding \($i)", originalCommit: (if $oc == "" then null else {oid: $oc} end), author: {__typename: "Bot", login: "review-bot"}}]}}])' "$pf" > "$pf.t" && mv "$pf.t" "$pf"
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

# Each of two tickets may hold a line of the other after their corrections. A circle of tickets that
# wait for each other would never end, so the last one to look does not wait.
cp -R "$run" "$base/copy"
owner() { # <the ticket the first one waits for, or ""> [path lines commit]: whose lines the later ticket sees
  jq --arg x "$1" 'if $x == "" then . else .threads_wait = $x end' "$run/orch/$t.json" > "$base/copy/orch/$t.json"
  shift
  own_of "$@"
}
own_of() {
  [ $# -gt 0 ] || set -- greeting.txt 1,1
  (HO_ROOT=$HO_PLUGIN_ROOT HO_RUN_DIR="$base/copy"
    for l in common isolation tickets files config select run term sessions deliver liveness slots flow loop autonomy runtime screen permission intake ship verify stop lifecycle feedback limits recover resources watch orch; do . "$HO_ROOT/lib/$l.sh"; done
    rc=0; ho_orch_line_owner "$u" "$@" || rc=$?
    case $rc in 0) ;; 1) echo own ;; *) echo later ;; esac)
}
assert_eq "#311: the line is the first ticket's to correct" "$t 1 wait" "$(owner "")"
assert_eq "#311: but nobody waits for a ticket that waits for it" own "$(owner "$u")"
jq -n --arg u "$u" '{ticket: "98", phase: "wait-merge", threads_wait: $u}' > "$base/copy/orch/98.json"
assert_eq "#311: also not through a third ticket" own "$(owner 98)"
jq '.phase = "step"' "$base/copy/orch/98.json" > "$base/r" && cp "$base/r" "$base/copy/orch/98.json"
assert_eq "#311: a ticket at work again waits for nobody" "$t 1 wait" "$(owner 98)"

assert_eq "#311: a pull request that cannot be read is looked at again later, with no round" later "$(HO_FAKE_GH_FAIL="pr view" owner "")"
uw=$(rec "$u" .worktree)
first=$(rec "$t" .sha)
b=$({ echo above; git -C "$uw" show "$first:greeting.txt"; } | git -C "$uw" hash-object -w --stdin)
m=$(git -C "$uw" commit-tree -p "$(rec "$u" .sha)" -m above "$(printf '100644 blob %s\tgreeting.txt\n' "$b" | git -C "$uw" mktree)")
assert_eq "#311: a finding on lines of both tickets is this one's; on the other's lines only it is not" "own $t 1 wait" \
  "$(owner "" greeting.txt 1,2 "$m") $(owner "" greeting.txt 2,3 "$m")"
owner "" >/dev/null
jq '.phase = "blocked"' "$run/orch/$t.json" > "$base/copy/orch/$t.json"
assert_eq "#311: a finding with no line is this ticket's" own "$(own_of greeting.txt)"
assert_eq "#311: a blocked ticket is not waited for" own "$(own_of)"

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

thread 2 e2 greeting.txt null 1 "$first"
tick >/dev/null
assert_eq "#311: an outdated thread is judged by the line it was made on" "wait-merge 1" "$(rec "$u" .phase) $(rounds "$u")"
thread 2 d2 greeting.txt 2
out=$(tick)
assert_contains "#311: a line that the base still has after that merge starts the round" "$out" "corrective $u review round 2"
work "$u" other.txt best
thread 2 c2 greeting.txt null 1 # an outdated thread whose commit is not known
out=$(tick)
assert_contains "#311: with no line to ask git about, the round starts as before" "$out" "corrective $u review round 3"
