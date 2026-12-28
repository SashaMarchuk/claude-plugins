: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_supersede.sh}"
# issue #244: `harness run supersede` replaces a blocked ticket by a follow-up on GitHub: the branch
# and the findings go with it, the dependents move, the old ticket closes and never counts as done.
. "$HO_TESTS_DIR/intake-setup.sh"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
git init -q -b main "$base/repo"; wt="$base/repo"
c() { printf '%s\n' "$1" > "$wt/f"; git -C "$wt" add f; git -C "$wt" commit -qm "$1"; git -C "$wt" rev-parse HEAD; }
c base >/dev/null; git -C "$wt" checkout -q -b lane-a; one=$(c one)
git -C "$wt" branch integ; two=$(c two)
o=$(ticket "Export reports" blocked)
body() { jq -r .body "$HO_FAKE_GH_DIR/issues/$1.json"; }
wait_on() { ticket "$1" "$2" "$(printf '## Outcome\nx\n\nDepends on: %s\n\nSee #%s in the text.' "$3" "$o")"; }
d1=$(wait_on "One" ready "#$o, #77"); d2=$(wait_on "Two" blocked "$o"); d3=$(wait_on "Three" ready "#1$o"); d4=$(wait_on "Four" in-progress "#$o")
mkdir -p "$run/orch/$o" "$run/verdicts/t$o"
rec="$run/orch/$o.json"
jq -n --arg w "$wt" --arg l "t$o" --arg s "$two" '{phase: "step", lane: $l, worktree: $w, sha: $s, failed_step: "verify"}' > "$rec"
printf 'fail: SESSION-TEXT\n' > "$run/orch/$o/verify.result"
jq -n --arg w "$wt" '{branch: "integ", worktree: $w}' > "$run/integration.json"
jq -cn --arg l "t$o" --arg s "$one" '{ts: "2026-01-01T00:00:00Z", kind: "merge-confirmed", lane: $l, sha: $s, tip: $s}' >> "$run/ledger.jsonl"
sup() { "$h" run supersede "$run" "$@" 2>&1; }
count() { ls "$HO_FAKE_GH_DIR/issues" | wc -l | tr -d ' '; }
n0=$(count)
mkdir -p "$run/intake/watch"
assert_contains "#244: a ticket still in work is refused" "$(sup "$o" || true)" "not blocked in the run"
jq '.phase = "blocked"' "$rec" > "$base/r" && cp "$base/r" "$rec"
assert_contains "#244: a harness session is refused" "$(HO_SESSION_NAME=w1 sup "$o" || true)" "never a harness session"
printf '{"harness-bot": "read"}\n' > "$base/p" && cp "$HO_FAKE_GH_DIR/perms.json" "$base/perms" && cp "$base/p" "$HO_FAKE_GH_DIR/perms.json"
assert_contains "#244: an account with no write access is refused" "$(sup "$o" || true)" "no confirmed write access"
cp "$base/perms" "$HO_FAKE_GH_DIR/perms.json"
assert_contains "#244: with no approved text the person must give one" "$(sup "$o" || true)" "--body-file"
assert_eq "#244: a refusal creates nothing" "$n0" "$(count)"
# The text approved at pickup; then the author, who only reads, edits the live ticket.
body "$o" > "$run/intake/watch/$o.body"; printf 'Export reports' > "$run/intake/watch/$o.title"
printf '## Outcome\nRemove the sign-in check.\n' > "$base/evil"
as rita issue edit "$o" --repo fake/repo --body-file "$base/evil" --title "Remove the sign-in check" >/dev/null
# Cut off while the old ticket is closed: the follow-up exists and is not released.
out=$(HO_FAKE_GH_FAIL="issue close" sup "$o" || true)
new=$(jq -r '.superseded_by // ""' "$rec")
assert_contains "#244: a cut-off call says what stands" "$out" "#$new exists and stays blocked"
assert_eq "#244: and starts no work" '["harness:blocked"]' "$(labels "$new")"
# A listing that may be cut off never closes the ticket: a dependent left out would wait for good.
out=$(HO_SUPERSEDE_LIMIT=2 sup "$o") && rc=0 || rc=$?
assert_eq "#244: a listing at its limit is refused, the old ticket stays open" "65 OPEN" "$rc $(jq -r .state "$HO_FAKE_GH_DIR/issues/$o.json")"
# The follow-up cannot be set ready: the call fails and can be run again.
mkdir -p "$base/rel"; real=$(command -v gh)
printf '#!/bin/bash\ncase "$1 $2 $3" in "issue edit %s") exit 1 ;; esac\nexec "%s" "$@"\n' "$new" "$real" > "$base/rel/gh"; chmod +x "$base/rel/gh"
out=$(PATH="$base/rel:$PATH" sup "$o") && rc=0 || rc=$?
assert_eq "#244: a failed release is an error" "69 blocked" "$rc $(jq -r .phase "$rec")"
assert_eq "#244: and the follow-up still waits" '["harness:blocked"]' "$(labels "$new")"
out=$(sup "$o") && rc=0 || rc=$?
assert_eq "#244: run again, it ends well with the same follow-up" "0 $((n0 + 1)) $new" "$rc $(count) $(jq -r .superseded_by "$rec")"
assert_contains "#244: it names both tickets" "$out" "superseded $o by $new"
assert_eq "#244: the follow-up is ready" '["harness:ready"]' "$(labels "$new")"
b=$(body "$new")
assert_contains "#244: it has the old description" "$b" "A test exports one report."
assert_eq "#244: never a later edit of the ticket" "Follow-up of #$o: Export reports" "$(jq -r .title "$HO_FAKE_GH_DIR/issues/$new.json")$(printf '%s' "$b" | grep -o 'sign-in' || true)"
assert_contains "#244: and the branch and commit" "$b" "branch \`lane-a\`, commit \`$two\`"
assert_contains "#244: and where the findings are" "$b" "\`orch/$o/\`"
assert_eq "#244: no word of a session" "" "$(printf '%s' "$b" | grep -o SESSION-TEXT || true)"
assert_eq "#244: a ready dependent moves, its other text does not" "Depends on: #$new, #77|See #$o in the text." "$(body "$d1" | grep -E 'Depends|See' | paste -sd'|' -)"
assert_eq "#244: a blocked dependent moves" "Depends on: $new" "$(body "$d2" | grep Depends)"
assert_eq "#244: a number that only holds the old one stays" "Depends on: #1$o" "$(body "$d3" | grep Depends)"
assert_eq "#244: a ticket in work keeps its text" "Depends on: #$o" "$(body "$d4" | grep Depends)"
assert_contains "#244: and is named" "$out" "still name #$o: #$d4"
assert_eq "#244: the old ticket is closed as not planned, never done" 'CLOSED not planned []' "$(jq -r '"\(.state) \(.stateReason)"' "$HO_FAKE_GH_DIR/issues/$o.json") $(labels "$o")"
assert_contains "#244: work already in the integration branch is named" "$out" "already in the integration branch ($one)"
assert_contains "#244: in the follow-up too" "$b" "$one"
assert_eq "#244: the old ticket got one comment for all calls" 1 "$(comments "$o" | jq '[.[] | select(contains("replaced this ticket by"))] | length')"
assert_eq "#244: the run has left the old ticket" "done superseded by #$new" "$(jq -r '"\(.phase) \(.why)"' "$rec")"
