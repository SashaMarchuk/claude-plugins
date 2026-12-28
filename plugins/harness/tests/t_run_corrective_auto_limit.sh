: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_corrective_auto_limit.sh}"
# home#216 item 3: a fail line recorded while a limit wait holds spends no automatic corrective
# round: it may be the limit's, not the step's finding. A session that got its continue
# instruction after the reset (the wait ended) and then recorded a fail line did fail: that
# starts a round. The shipped profile full allows 3 rounds. The limit lines are written as the
# limit check writes them: a hit opens the account's wait, the reset ends it.
RUN_STEPS='["plan","execute","verify"]'
. "$HO_TESTS_DIR/run-setup.sh"
lline() { # lline <kind> <session> [rc]: a limit line of the default account
  jq -cn --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg run "$(basename "$run")" --arg k "$1" --arg s "$2" --arg rc "${3-}" \
    '{ts: $ts, run: $run, kind: $k, session: $s, account: "default"} + (if $rc == "" then {digest: "d"} else {rc: $rc, outcome: "delivered"} end)' >> "$run/ledger.jsonl"
}
wline() { # wline <kind> [until|result]: the default account's limit wait opens or ends
  jq -cn --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg run "$(basename "$run")" --arg k "$1" --arg v "$2" \
    '{ts: $ts, run: $run, kind: $k, reason: "limit", account: "default"} + (if $k == "wait-begin" then {until: $v} else {result: $v} end)' >> "$run/ledger.jsonl"
}
vname() { printf "%s\n" "$1" | sed -nE "s/^(launched|continued) $t verify ([^ ]+).*/\2/p" | tail -n 1; }
pass plan; out=$(tick)
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
v=$(vname "$out")
assert_eq "setup: the verify step runs in its own session" yes "$([ -n "$v" ] && echo yes || echo no)"
# The session hit the limit and was continued after the reset; then it records its failure.
lline limit-hit "$v"; wline wait-begin "$(( $(date +%s) - 120 ))"; wline wait-end reset; lline limit-continue "$v" 0
printf 'fail: the regression tests are absent.\n' > "$run/orch/$t/verify.result"
out=$(tick)
assert_contains "item 3: a fail line after the limit continue starts an automatic round" "$out" "corrective $t round 1 of 3"

# The round changes a file; the next verify session hits the limit and is not continued.
printf 'Hello\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "capital H"
pass execute; out=$(tick)
v=$(vname "$out")
assert_eq "setup: the verify step runs again" yes "$([ -n "$v" ] && echo yes || echo no)"
lline limit-hit "$v"; wline wait-begin "$(( $(date +%s) + 3600 ))"
printf 'fail: the run stopped at a usage limit.\n' > "$run/orch/$t/verify.result"
out=$(tick)
assert_contains "item 3: a fail line of a session at a limit blocks the ticket" "$out" "blocked $t"
assert_eq "item 3: a usage limit spends no automatic round" 1 "$(rec "$t" .auto_rounds)"
