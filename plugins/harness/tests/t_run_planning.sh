: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_planning.sh}"
# claude-plugins#248: three lanes of a run each write the flow's shared planning files. Each merge
# made the next lanes conflict there, and every such conflict cost a reconcile session, a full test
# run and a new validation. The engine merges these files itself now; the verdict, the risk line and
# the test counts of the judged commit stay with the lane, and a critical ticket still holds the
# pull requests built on it.
RUN_STEPS='["execute"]'
RUN_CONFIG_EDIT='.limits.workers = 3'
RUN_FLOW_EDIT='.copied_from = "gsd"'
planning_base() {
  mkdir -p "$proj/.planning"
  printf '# Roadmap\n\n### Phase 1: First\n' > "$proj/.planning/ROADMAP.md"
  printf '# Project State\n\n## Current Position\n\nPhase: 1 of 1\nStatus: Ready\n\n## Log\n\n- Opened.\n' > "$proj/.planning/STATE.md"
  git -C "$proj" add .planning
}
RUN_BASE_FILES=planning_base
. "$HO_TESTS_DIR/run-setup.sh"
add() { (cd "$proj" && "$h" tickets add "$1" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p'); }
t2=$(add "Add a farewell"); t3=$(add "Add a question")
out=$(tick)
assert_contains "setup: the third lane works too" "$out" "launched $t3 execute"
work() { # <ticket> <phase>: what a lane of the flow writes
  local d; d=$(rec "$1" .worktree)
  printf '\n### Phase %s: Ticket %s\n' "$2" "$1" >> "$d/.planning/ROADMAP.md"
  sed "s/^Phase: .*/Phase: $2 of $2/; s/^Status: .*/Status: Executed $2/" "$d/.planning/STATE.md" > "$d/x" && mv "$d/x" "$d/.planning/STATE.md"
  printf -- '- Phase %s done.\n' "$2" >> "$d/.planning/STATE.md"
  printf 'ticket %s\n' "$1" > "$d/f$1.txt"
  git -C "$d" add .planning "f$1.txt" && git -C "$d" commit -qm "work $1"
  printf 'pass\ndone\n' > "$run/orch/$1/execute.result"
}
work "$t" 2; work "$t2" 3; work "$t3" 4
out=$(tick)
judge() { # <ticket> <risk line>
  local vs; vs=$(sid_of "v$1")
  HO_SESSION_NAME=v$1 HO_SESSION_ID=$vs "$h" verify "$run" tests "t$1" --total 3 --passed 3 --failed 0 --skipped 0 >/dev/null
  printf 'passed\n%s\n' "$2" | HO_SESSION_NAME=v$1 HO_SESSION_ID=$vs "$h" loop "$run" verdict "t$1" --sha "$(rec "$1" .sha)" >/dev/null
}
judge "$t" "Risk: safe"; judge "$t2" "Risk: critical - it adds a dependency"; judge "$t3" "Risk: safe"
j2=$(rec "$t2" .sha); j3=$(rec "$t3" .sha)
out=$(tick); out="$out
$(tick)"; out="$out
$(tick)"
assert_contains "#248: the first lane merges" "$out" "merged $t t$t"
for x in "$t2" "$t3"; do
  assert_contains "#248: the planning conflict of ticket $x is merged by the engine" "$out" "planning-merged $x t$x"
  assert_contains "#248: and the lane merges" "$out" "merged $x t$x"
done
assert_eq "#248: no reconcile session" 0 "$(ledger_n orch-reconcile)"
assert_eq "#248: one validator per ticket" "1 1 1" "$(rec "$t" .validator_runs) $(rec "$t2" .validator_runs) $(rec "$t3" .validator_runs)"
iwt=$(jq -r .worktree "$run/integration.json")
for p in 2 3 4; do
  assert_contains "#248: phase $p is in the roadmap" "$(cat "$iwt/.planning/ROADMAP.md")" "### Phase $p: Ticket"
  assert_contains "#248: phase $p is in the state log" "$(cat "$iwt/.planning/STATE.md")" "- Phase $p done."
done
new2=$(rec "$t2" .sha); new3=$(rec "$t3" .sha)
assert_eq "#248: the ticket is at the merged commit, one above the judged one" "$j2 $j3" \
  "$(git -C "$iwt" rev-parse "$new2^1") $(git -C "$iwt" rev-parse "$new3^1")"
assert_eq "#248: the pull request ships that commit" "$new2" "$(jq -r .sha "$run/ship/t$t2.json")"
assert_contains "#248: its text shows the validator's pass" "$(cat "$run/ship/t$t2.body.md")" "**Verdict: passed**"
assert_contains "#248: its text shows the tests" "$(cat "$run/ship/t$t2.body.md")" "3 passed, 0 failed"
assert_contains "home#173: the critical verdict of the judged commit still holds its pull request" "$out" "wait $t2 merge by a person (critical: it adds a dependency)"
assert_contains "home#173: a lane on top of a planning merge of a critical ticket is held too" "$out" "wait $t3 merge by a person (critical: it holds ticket $t2"
assert_eq "home#173: neither pull request was merged" "null null" "$(jq -r .merged "$run/ship/t$t2.json") $(jq -r .merged "$run/ship/t$t3.json")"

# A cut-off after the lane moved and before any record did (both still name the judged commit): the
# next pass takes the proven commit and does not block a ticket that is merged.
put() { jq "$2" "$1" > "$1.t" && mv "$1.t" "$1"; }
put "$run/orch/$t3.json" ".sha = \"$j3\" | .phase = \"merge\""; put "$run/lanes/t$t3.json" ".sha = \"$j3\""
prev=$(git -C "$iwt" rev-parse HEAD^1)
git -C "$iwt" reset -q --hard "$prev"; put "$run/integration.json" ".tip = \"$prev\""
jq -c --arg s "$new3" 'select((.kind == "merge-confirmed" and .sha == $s) | not)' "$run/ledger.jsonl" > "$base/l" && cat "$base/l" > "$run/ledger.jsonl"
out=$(tick)
assert_contains "#248: after a cut-off the merge goes on" "$out" "merged $t3 t$t3"
assert_eq "#248: and both records name the proven commit" "$new3 $new3" "$(rec "$t3" .sha) $(jq -r .sha "$run/lanes/t$t3.json")"

# The proof is gone while the pull requests wait (the flow lists no files any more): the commit is
# not taken on trust, and the ticket does not hang: a fresh validator judges the commit itself.
f="$proj/.harness/flows/mini/flow.json"
put "$f" 'del(.copied_from)'
out=$(tick)
assert_eq "#248: with no proof the ticket is judged again" "validate $new2" "$(rec "$t2" .phase) $(rec "$t2" .sha)"
assert_eq "#248: the ledger says why" 2 "$(ledger_n planning-proof-lost)"
out="$out
$(tick)"
assert_contains "#248: a fresh validator starts" "$out" "launched $t2 validator v$t2-2"
