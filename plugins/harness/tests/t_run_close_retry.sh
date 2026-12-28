: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_close_retry.sh}"
# home#186: the close of a finished step's session (H-081) that was held is tried again by a later
# tick while the run works, with no person needed. A held close used to stay held until the run
# ended. The retry reads the screen as every close does: a person's draft still holds it.
RUN_STEPS='["plan"]'
. "$HO_TESTS_DIR/run-setup.sh"
assert_contains "setup: the step launches its session" "$out" "launched $t plan w$t-plan"
w="w$t-plan"
tick_until() { # <pattern>: tick until a tick prints it (at most 20 ticks)
  local i=0 o
  while [ "$i" -lt 20 ]; do
    o=$(tick)
    case $o in *"$1"*) printf '%s\n' "$o"; return 0 ;; esac
    sleep 0.3; i=$((i + 1))
  done
  printf '%s\n' "$o"
}
fout() { printf '%s/%s.out' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(jq -r .handle "$run/sessions/$1.json")" | tr -c 'A-Za-z0-9-' '_')"; }
rule="────────────────────"
held() { jq -c --arg n "$w" 'select(.kind == "session-close-held" and .name == $n)' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
status() { jq -r .status "$run/sessions/$w.json"; }

# The step ends while its input line holds text: the close is held.
printf '%s\n> half a sentence\n%s\n' "$rule" "$rule" > "$(fout "$w")"
pass plan
out=$(tick_until "step-done $t plan")
assert_eq "home#186: the close at the step's end is held on a draft" "1 running" "$(held) $(status)"

# A tick inside the gap does not try again.
out=$(tick)
assert_eq "home#186: no retry within a minute of the hold" "1" "$(held)"

# Retried at once (gap 0): the draft still holds it.
out=$(HO_ORCH_CLOSE_RETRY_SECONDS=0 tick)
assert_eq "home#186: the retry reads the screen again and a draft still holds the close" "2 running" "$(held) $(status)"

# The input line is empty now: the next retry closes it with no person.
printf '%s\n\033[39m> \n%s\n' "$rule" "$rule" > "$(fout "$w")"
out=$(HO_ORCH_CLOSE_RETRY_SECONDS=0 tick)
assert_contains "home#186: the tick closes the finished session" "$out" "closed-ended $w"
assert_eq "home#186: its record reads closed" "closed" "$(status)"
