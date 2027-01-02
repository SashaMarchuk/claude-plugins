: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_corrective_auto_guard.sh}"
# home#216 item 3: only a recorded failure starts an automatic corrective round. A step on a
# runtime with no terminal session that ended by a stop signal (rc 143), that ended with no result
# line, or that ended at a hit usage limit has no recorded failure: the ticket blocks as before
# (a person's ready label takes it again), and no automatic round is spent. A step that printed
# its own "fail:" line is a recorded failure and does start one (the control). The shipped
# profile full allows 3 rounds.
RUN_STEPS='["plan","execute","code-review"]'
RUN_FLOW_EDIT='.steps |= map(if .id == "code-review" then . + {runtime: "codex", kind: "review"} else . end)'
RUN_CONFIG_EDIT='.session.boot_timeout_seconds = 5'
export HO_FAKE_CODEX_LOG="$PWD/codex.log"
mkdir -p "$PWD/bin"
real_codex=$(command -v codex)
# The review's end is read from the file mode: sig (exits 143, as a TERM end does), noresult (exit 0, no
# result line), fail (exit 0 with a fail line), limit (a fail line, but the usage limit notice on
# the error output: the session hit the limit, so its fail line is not the review's finding).
cat > "$PWD/bin/codex" <<SH
#!/bin/bash
"$real_codex" "\$@" || exit \$?
[ "\${1:-}" = exec ] || exit 0
case \$(cat "$PWD/mode") in
  sig) exit 143 ;;
  noresult) printf 'the review looks fine to me\n'; exit 0 ;;
  fail) printf 'fail: the review found no test for greeting.txt\n'; exit 0 ;;
  mimic) printf 'fail: step code-review on runtime codex ended (exit 1) with no result line\n'; exit 0 ;;
  limitend) printf 'ERROR: You have hit your usage limit. Try again later.\n' >&2; exit 1 ;;
  limit) printf 'ERROR: You have hit your usage limit. Try again later.\n' >&2; printf 'fail: the review could not finish\n'; exit 0 ;;
esac
SH
chmod +x "$PWD/bin/codex"
mode() { printf '%s\n' "$1" > "$PWD/mode"; }
. "$HO_TESTS_DIR/run-setup.sh"
auto_n() { jq -s '[.[] | select(.kind == "orch-corrective" and .auto == "true")] | length' "$run/ledger.jsonl"; }
# until_blocked_or <pattern>: ticks until the ticket blocks or a tick prints the pattern.
until_blocked_or() {
  local i=0 o all=""
  while [ "$i" -lt 20 ]; do
    o=$(tick); all="$all
$o"
    case $o in *"blocked $t"* | *"$1"*) break ;; esac
    sleep 0.5; i=$((i + 1))
  done
  printf '%s\n' "$all"
}
change() { printf '%s\n' "$1" >> "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "$1"; }

pass plan; out=$(tick)
change hello
mode sig
pass execute; out=$(tick)
assert_contains "setup: the review step starts on the second runtime" "$out" "launched $t code-review"
out=$(until_blocked_or "corrective $t")
assert_eq "item 3: a review ended by a stop signal (rc 143) blocks the ticket" blocked "$(rec "$t" .phase)"
assert_contains "item 3: the reason names the signal's exit" "$(rec "$t" .why)" "exit 143"
assert_eq "item 3: a stop signal spends no automatic round" "0 0" "$(auto_n) $(rec "$t" '.auto_rounds // 0')"

# A person's ready label: the person's corrective round runs execute again, then the review.
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
mode noresult
out=$(tick)
assert_contains "setup: the person's round starts at the execution step" "$out" "launched $t execute"
change "hello again"
pass execute; out=$(until_blocked_or "corrective $t")
assert_eq "item 3: a review that ended with no result line blocks the ticket" blocked "$(rec "$t" .phase)"
assert_contains "item 3: the reason says no result line" "$(rec "$t" .why)" "no result line"
assert_eq "item 3: no result line spends no automatic round" 0 "$(auto_n)"

# The control: the review prints its own fail line, a recorded failure.
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
mode fail
out=$(tick)
change "hello a third time"
pass execute; out=$(until_blocked_or "corrective $t")
assert_contains "item 3: a recorded fail line starts an automatic round" "$out" "corrective $t round 1 of 3"
assert_eq "item 3: one automatic round" 1 "$(auto_n)"

# The session's own fail line counts even when its words look like the engine's: the engine marks
# the lines it writes itself, it does not read their text.
mode mimic
change "hello a fourth time"
pass execute; out=$(until_blocked_or "corrective $t round 2")
assert_contains "item 3: a session's fail line in the engine's words is still the session's" "$out" "corrective $t round 2 of 3"

# A usage limit ends the review: no third automatic round.
mode limit
change "hello a fifth time"
pass execute; out=$(until_blocked_or "corrective $t round 3")
assert_eq "item 3: a review ended by a usage limit blocks the ticket" blocked "$(rec "$t" .phase)"
assert_eq "item 3: a usage limit spends no automatic round" "2 2" "$(auto_n) $(rec "$t" '.auto_rounds // 0')"

# home#460: a review that ends at the usage limit with no result line is a wait (H-114): the step
# starts again after the reset. Before, the ticket blocked until a person set the ready label.
# The wait that the case above opened is over first.
jq -cs '[.[] | select(.kind == "wait-begin" and .reason == "limit")] | last | .kind = "wait-end" | .result = "reset" | del(.until)' "$run/ledger.jsonl" > "$base/end.json" && cat "$base/end.json" >> "$run/ledger.jsonl"
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
mode limitend
out=$(tick)
change "hello a sixth time"
b0=$(jq -s '[.[] | select(.kind == "orch-ticket-left")] | length' "$run/ledger.jsonl")
pass execute; out=$(until_blocked_or "wait $t limit code-review")
assert_contains "home#460: a step that ended at the usage limit waits" "$out" "wait $t limit code-review"
assert_eq "home#460: the ticket stays at that step" "step code-review" "$(rec "$t" .phase) $(rec "$t" .step)"
assert_eq "home#460: it is not blocked" "$b0" "$(jq -s '[.[] | select(.kind == "orch-ticket-left")] | length' "$run/ledger.jsonl")"
assert_eq "home#460: the account's wait is open" wait-begin "$(jq -rs '[.[] | select((.kind == "wait-begin" or .kind == "wait-end") and .reason == "limit")] | last | .kind' "$run/ledger.jsonl")"
out=$(tick)
assert_contains "home#460: the step does not start before the reset" "$out" "wait $t launch-refused 74"
# After the reset it starts again. A change that the step had been given comes back, also when a later
# turn of its session is the one that hit the limit (review of PR #331).
over() { jq -cs '[.[] | select(.kind == "wait-begin" and .reason == "limit")] | last | .kind = "wait-end" | .result = "reset" | del(.until)' "$run/ledger.jsonl" > "$base/end.json" && cat "$base/end.json" >> "$run/ledger.jsonl"; }
over; out=$(tick)
assert_contains "home#460: after the reset the step starts again" "$out" "launched $t code-review"
jq -cs --arg t "$t" '[.[] | select(.kind == "orch-step-start" and .ticket == $t)] | last | .kind = "change-to-worker" | .note = "9 alice" | del(.how)' "$run/ledger.jsonl" > "$base/note.json" && cat "$base/note.json" >> "$run/ledger.jsonl"
# The session went on in a later turn with its own name, and that turn hit the limit.
sn=$(jq -rs --arg t "$t" '[.[] | select(.kind == "orch-step-start" and .ticket == $t)] | last | .session' "$run/ledger.jsonl")
i=0; while [ ! -e "$run/sessions/$sn.ended" ] && [ ! -e "$run/sessions/$sn.failed" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
later="$(printf '%s' "$sn" | sed -E 's/-r[0-9]+$//')-r9999999999"
for x in "$run/sessions/$sn".*; do cp "$x" "$run/sessions/$later.${x#"$run/sessions/$sn."}"; done
jq --arg n "$later" '.name = $n | .created = "2099-01-01T00:00:00Z"' "$run/sessions/$sn.json" > "$run/sessions/$later.json"
out=$(until_blocked_or "wait $t limit code-review")
assert_eq "home#460: the change is pending again" "9 alice" "$(cat "$run/orch/$t/notes.pending" 2>/dev/null)"
: > "$run/orch/$t/notes.pending"
over; out=$(tick); out="$out
$(until_blocked_or "wait $t limit code-review")"
assert_contains "home#460: a third end at the limit waits" "$out" "wait $t limit code-review"
over; out=$(tick); out=$(until_blocked_or "wait $t limit code-review")
assert_eq "home#460: a fourth in a row blocks the ticket" blocked "$(rec "$t" .phase)"
