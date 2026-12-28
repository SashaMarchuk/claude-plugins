: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_corrective_auto.sh}"
# home#216 item 3: autonomy.corrective_rounds. A failed verdict, or a failed step from the
# execution step on, starts a corrective round by itself while the ticket's own count of automatic
# rounds (.auto_rounds) is below the profile's limit. No round starts when the last round changed
# no file (the trees are compared: every round gets a new, possibly empty finalize commit). A
# person's ready label resets the count. At the limit the ticket blocks as before, and the reason
# names the limit. With 0 (safe, draft-pr, gated) nothing changes: see t_run_corrective.sh.
RUN_STEPS='["plan","execute","code-review"]'
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 3}}'
. "$HO_TESTS_DIR/run-setup.sh"
assert_contains "setup: the first step runs" "$out" "launched $t plan"
pass plan; out=$(tick)
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
pass code-review; out=$(tick)
assert_contains "setup: the validator starts" "$out" "launched $t validator v$t"
verdict() { # <validator> <text>: that validator's verdict on the lane's current commit
  local vs; vs=$(sid_of "$1")
  printf '%b' "$2" | HO_SESSION_NAME=$1 HO_SESSION_ID=$vs "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
}
judged=$(rec "$t" .sha)
verdict "v$t" 'failed\n1. greeting.txt says hello in lower case; the ticket wants Hello.\n'
out=$(tick)
assert_contains "item 3: a failed verdict starts an automatic corrective round" "$out" "corrective $t round 1 of 3"
assert_contains "item 3: the round's execution step starts in the same tick" "$out" "launched $t execute"
assert_eq "item 3: the ticket is not blocked" 0 "$(printf '%s\n' "$out" | grep -c "^blocked $t" || true)"
assert_eq "item 3: no ticket-left line" 0 "$(ledger_n orch-ticket-left)"
assert_eq "item 3: the corrective line says it was automatic" "execute $judged 1 true" \
  "$(jq -r 'select(.kind == "orch-corrective") | "\(.step) \(.sha) \(.round) \(.auto)"' "$run/ledger.jsonl")"
assert_eq "item 3: the ticket counts one automatic round" 1 "$(rec "$t" .auto_rounds)"
assert_contains "item 3: the corrective worker gets the findings" "$(cat "$run/orch/$t/execute.prompt.md")" "says hello in lower case"

# Round 1 changes a file; its verdict fails again: round 2 starts.
printf 'Hello\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "capital H"
pass execute; out=$(tick)
pass code-review; out=$(tick)
assert_contains "item 3: a fresh validator judges the round's commit" "$out" "launched $t validator v$t-2"
verdict "v$t-2" 'failed\n1. the file needs a trailing exclamation mark.\n'
out=$(tick)
assert_contains "item 3: a second failed verdict starts round 2" "$out" "corrective $t round 2 of 3"

# Round 2 changes no file: the finalize commit is new but its tree is the same. The ticket blocks
# below the limit, and the reason says why.
pass execute; out=$(tick)
pass code-review; out=$(tick)
assert_contains "item 3: the empty round still gets a validator" "$out" "launched $t validator v$t-3"
verdict "v$t-3" 'failed\n1. still no exclamation mark.\n'
out=$(tick)
assert_contains "item 3: a round that changed no file starts no automatic round" "$out" "blocked $t"
assert_contains "item 3: the block reason keeps the verdict" "$out" "the validator verdict is not a pass"
assert_contains "item 3: the block reason names the unchanged files" "$(rec "$t" .why)" "the last corrective round changed no file"
assert_eq "item 3: two automatic rounds in all" 2 "$(jq -s '[.[] | select(.kind == "orch-corrective" and .auto == "true")] | length' "$run/ledger.jsonl")"

# A person's ready label starts a round of its own and resets the count.
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
out=$(tick)
assert_contains "item 3: the ready label starts a corrective round" "$out" "launched $t execute"
assert_eq "item 3: the ready label resets the automatic count" 0 "$(rec "$t" '.auto_rounds // 0')"
assert_eq "item 3: the person's round is not marked automatic" "false" \
  "$(jq -rs '[.[] | select(.kind == "orch-corrective")] | last | .auto' "$run/ledger.jsonl")"
assert_eq "night finding 12: a person's round is round 0 of the automatic budget, with no limit" "0 null" \
  "$(jq -rs '[.[] | select(.kind == "orch-corrective")] | last | "\(.auto_round) \(.auto_limit)"' "$run/ledger.jsonl")"
printf 'Hello!\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "exclamation"
pass execute; out=$(tick)
pass code-review; out=$(tick)
verdict "v$t-4" 'failed\n1. the ticket wants a second line.\n'
out=$(tick)
assert_contains "item 3: after the reset a failed verdict starts round 1 again" "$out" "corrective $t round 1 of 3"
printf 'Hello!\nBye\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "second line"
pass execute; out=$(tick)
pass code-review; out=$(tick)
verdict "v$t-5" 'failed\n1. the second line must say Goodbye.\n'
out=$(tick)
assert_contains "item 3: round 2 after the reset" "$out" "corrective $t round 2 of 3"
printf 'Hello!\nGoodbye\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "goodbye"
pass execute; out=$(tick)
pass code-review; out=$(tick)
verdict "v$t-6" 'failed\n1. a third line is missing.\n'
out=$(tick)
assert_contains "item 3: round 3 after the reset" "$out" "corrective $t round 3 of 3"
assert_eq "night finding 12: the ledger names the round within the budget, not only the ticket's count" "6 3 3" \
  "$(jq -rs '[.[] | select(.kind == "orch-corrective")] | last | "\(.round) \(.auto_round) \(.auto_limit)"' "$run/ledger.jsonl")"
printf 'Hello!\nGoodbye\nEnd\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "third line"
pass execute; out=$(tick)
pass code-review; out=$(tick)
verdict "v$t-7" 'failed\n1. the third line must say Fin.\n'
out=$(tick)
assert_contains "item 3: at the limit the ticket blocks" "$out" "blocked $t"
assert_contains "item 3: the block reason names the limit" "$(rec "$t" .why)" "the limit of 3 automatic corrective rounds is reached"

# Only an exact `failed` first line starts an automatic round. A verdict whose first line is
# none of the three (here `FAILED:`) blocks the ticket for a person, as before.
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
out=$(tick)
printf 'Hello!\nGoodbye\nFin\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "fin"
pass execute; out=$(tick)
pass code-review; out=$(tick)
n=$(jq -s '[.[] | select(.kind == "orch-corrective" and .auto == "true")] | length' "$run/ledger.jsonl")
verdict "v$t-8" 'FAILED: the ending is wrong.\n'
out=$(tick)
assert_contains "item 3: a malformed verdict line blocks the ticket" "$out" "blocked $t"
assert_eq "item 3: a malformed verdict line starts no automatic round" "$n" \
  "$(jq -s '[.[] | select(.kind == "orch-corrective" and .auto == "true")] | length' "$run/ledger.jsonl")"
