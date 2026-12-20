# The readiness check does not wait for a worker slot (H-012 at every pickup, H-105 the worker
# cap; A/B re-run of the 1.0.1 candidate: a vague ticket waited 26 min for a slot before its
# 7 s check). The check is tool-less and short, so with no slot free intake still judges a ready
# ticket: a not-ready one goes to blocked with its questions at once; a ready one stays ready and
# unclaimed, and its pickup judges it again when a slot is free (H-012). An unchanged ticket is
# judged ahead only once.
. "$HO_TESTS_DIR/intake-setup.sh"
judge_calls() { cat "$HO_FAKE_CLAUDE_LOG" 2>/dev/null | grep -c "^-p	" || true; }
verdicts() { jq -c --arg t "$1" 'select(.kind == "readiness" and .ticket == $t) | .verdict' "$run/ledger.jsonl" | tr '\n' ' '; }

# A vague ticket with no free worker slot (the orchestrator passes --max 0).
t1=$(ticket "Vague" "" "make it better for power users")
label alice "$t1" ready
out=$(HO_FAKE_CLAUDE_STDOUT='{"ready": false, "questions": ["Who are the power users?", "What should change?"]}' tick --max 0)
assert_contains "H-012 H-105 with no free slot the not-ready ticket is judged at once and blocked" "$out" "blocked $t1"
assert_eq "H-012 its not-ready verdict is in the ledger" '"not-ready" ' "$(verdicts "$t1")"
assert_eq "H-012 H-030 the ticket carries only blocked" '["harness:blocked"]' "$(labels "$t1")"
assert_contains "H-032 its questions are on the ticket, numbered" "$(jq -r '.comments[-1].body' "$HO_FAKE_GH_DIR/issues/$t1.json")" "1. Who are the power users?"
assert_eq "H-012 the blocked ticket has its pickup line (claimed, then asked)" 1 \
  "$(jq -c --arg t "$t1" 'select(.kind == "pickup" and .ticket == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"

# A clear ticket with no free slot: judged ahead, not claimed, not started.
t2=$(ticket "Clear")
label alice "$t2" ready
n0=$(judge_calls)
out=$(tick --max 0)
assert_eq "H-012 a ready ticket is judged ahead while no slot is free" "$((n0 + 1))" "$(judge_calls)"
assert_contains "H-105 a ready ticket judged ahead waits for a slot" "$out" "ready-waiting $t2"
assert_eq "H-105 it does not start with no free slot" "" "$(printf '%s\n' "$out" | grep "^start $t2" || true)"
assert_eq "H-105 it is not claimed: it keeps only the ready label" '["harness:ready"]' "$(labels "$t2")"
assert_eq "H-012 the check ahead is not a pickup verdict" "" "$(verdicts "$t2")"
out=$(tick --max 0)
assert_eq "an unchanged ticket is judged ahead only once" "$((n0 + 1))" "$(judge_calls)"
assert_contains "it still waits for a slot" "$out" "ready-waiting $t2"

# A slot frees: the pickup judges it again (H-012: at every pickup) and starts it.
out=$(tick --max 1)
assert_contains "H-012 with a free slot the ticket starts" "$out" "start $t2"
assert_eq "H-012 the pickup ran its own check" "$((n0 + 2))" "$(judge_calls)"
assert_eq "H-012 the pickup verdict is in the ledger" '"ready" ' "$(verdicts "$t2")"

# A check ahead with no verdict (a timeout, an exit or unreadable output) is not kept as judged:
# it gets the pickup's one retry, and still unknown the ticket goes to blocked with its comment
# and owner action (item G), instead of waiting unjudged for a slot.
t3=$(ticket "Judge fails ahead")
label alice "$t3" ready
n0=$(judge_calls)
out=$(HO_FAKE_CLAUDE_STDOUT='no verdict here' tick --max 0)
assert_eq "G: an unknown verdict ahead is not ready-waiting" "" "$(printf '%s\n' "$out" | grep "ready-waiting $t3" || true)"
assert_eq "G: an unknown verdict ahead runs the judge once more (two runs)" "$((n0 + 2))" "$(judge_calls)"
assert_eq "G: the retry ahead is in the ledger once" 1 \
  "$(jq -c --arg t "$t3" 'select(.kind == "readiness-retry" and .ticket == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
assert_contains "G: unknown twice ahead prints blocked" "$out" "blocked $t3"
assert_eq "G: unknown twice ahead moves the ticket to blocked" '["harness:blocked"]' "$(labels "$t3")"
assert_eq "G: one owner-action line names the ticket" 1 \
  "$(jq -c --arg t "ticket $t3: the readiness check gave no answer twice" 'select(.kind == "owner-action" and .title == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
# A retry ahead that gives a ready verdict: the ticket still waits for a slot, unclaimed.
mkdir -p "$base/flaky"
real=$(command -v claude)
cat > "$base/flaky/claude" <<SH
#!/bin/bash
for a in "\$@"; do
  if [ "\$a" = -p ]; then
    if [ ! -f "$base/flaky/once" ]; then : > "$base/flaky/once"; export HO_FAKE_CLAUDE_STDOUT='no verdict here'
    else export HO_FAKE_CLAUDE_STDOUT='{"ready": true, "questions": []}'; fi
  fi
done
exec "$real" "\$@"
SH
chmod +x "$base/flaky/claude"
t4=$(ticket "Judge answers ahead on the retry")
label alice "$t4" ready
out=$(PATH="$base/flaky:$PATH" tick --max 0)
assert_contains "G: a retry ahead with a ready verdict waits for a slot" "$out" "ready-waiting $t4"
assert_eq "H-105 it is not claimed" '["harness:ready"]' "$(labels "$t4")"

# More waiting tickets than one tick reads ahead (HO_IN_AHEAD_LOOK): the reads go on past the
# tickets already judged, so a vague ticket further down the list is still judged ahead. Five
# ticks judge the clear ones (two per tick); the vague one comes after them in the list.
for i in 1 2 3 4 5 6 7 8 9 10; do
  c=$(ticket "Clear $i"); label alice "$c" ready
done
for i in 1 2 3 4 5; do tick --max 0 >/dev/null; done
tv=$(ticket "Vague late" "" "make it better for power users")
label alice "$tv" ready
out=$(HO_FAKE_CLAUDE_STDOUT='{"ready": false, "questions": ["Who are the power users?"]}' tick --max 0)
out2=$(HO_FAKE_CLAUDE_STDOUT='{"ready": false, "questions": ["Who are the power users?"]}' tick --max 0)
assert_eq "H-012 H-105 a ticket past the first ten waiting is judged ahead and blocked" '["harness:blocked"]' "$(labels "$tv")"

# #171: the check ahead of a slot can take a while. A stop of the run, or a ready label removed,
# while it runs claims nothing: intake reads the stop and the ticket's state again after the
# judge, and a not-ready or twice-unknown verdict then leaves the ticket as it is, with one
# pickup-skipped ledger line. A fresh tracker and run, so no earlier ticket is read ahead.
(
  export HO_FAKE_GH_DIR="$base/gh171"
  mkdir -p "$HO_FAKE_GH_DIR"
  cp "$base/gh/perms.json" "$HO_FAKE_GH_DIR/perms.json"
  r171=$(cd "$proj" && "$h" run new)
  skips() { jq -c --arg t "$1" 'select(.kind == "pickup-skipped" and .ticket == $t)' "$r171/ledger.jsonl"; }
  pickups() { jq -c --arg t "$1" 'select(.kind == "pickup" and .ticket == $t)' "$r171/ledger.jsonl" | grep -c . || true; }
  # waiting-judge <dir> <action>: a judge that, while it runs, does the action once (the owner's
  # step), then answers as the fake claude does. Only a judge run (-p) does it.
  waiting_judge() {
    mkdir -p "$1"
    cat > "$1/claude" <<SH
#!/usr/bin/env bash
for a in "\$@"; do
  if [ "\$a" = -p ] && [ ! -e "$1/done" ]; then : > "$1/done"; $2; fi
done
exec "$HO_TESTS_DIR/fake-bin/claude" "\$@"
SH
    chmod +x "$1/claude"
  }

  # The ready label is removed while the judge runs; its verdict is no verdict, twice.
  tl=$(ticket "Label removed during the check ahead" "" "make it better for power users")
  label alice "$tl" ready
  waiting_judge "$base/j171-label" "HO_FAKE_GH_USER=alice gh issue edit $tl --repo fake/repo --remove-label harness:ready >/dev/null"
  n0=$(judge_calls)
  out=$(run=$r171 age_poll; PATH="$base/j171-label:$PATH" HO_FAKE_CLAUDE_STDOUT='no verdict here' "$h" intake "$r171" tick --max 0)
  assert_eq "#171 the check ahead ran (twice: no verdict)" "$((n0 + 2))" "$(judge_calls)"
  assert_eq "#171 a ready label removed during the check ahead: the ticket is not claimed" '[]' "$(labels "$tl")"
  assert_eq "#171 it is not blocked" "" "$(printf '%s\n' "$out" | grep "blocked $tl" || true)"
  assert_eq "#171 it gets no comment" "0" "$(ncomments "$tl")"
  assert_eq "#171 no pickup line" "0" "$(pickups "$tl")"
  assert_eq "#171 one pickup-skipped line: no ready label" 1 \
    "$(skips "$tl" | jq -c 'select(.reason == "no ready label")' | grep -c . || true)"

  # The owner stops the run while the judge runs; its verdict is not ready.
  ts=$(ticket "Stopped during the check ahead" "" "make it better for power users")
  label alice "$ts" ready
  waiting_judge "$base/j171-stop" "\"$h\" state \"$r171\" stop \"stop during the judge\" >/dev/null"
  n0=$(judge_calls)
  out=$(run=$r171 age_poll; PATH="$base/j171-stop:$PATH" HO_FAKE_CLAUDE_STDOUT='{"ready": false, "questions": ["Who are the power users?"]}' "$h" intake "$r171" tick --max 0) || true
  assert_eq "#171 the check ahead ran" "$((n0 + 1))" "$(judge_calls)"
  assert_eq "#171 a stop during the check ahead: the ticket keeps only the ready label" '["harness:ready"]' "$(labels "$ts")"
  assert_eq "#171 it gets no comment" "0" "$(ncomments "$ts")"
  assert_eq "#171 no pickup line" "0" "$(pickups "$ts")"
  assert_eq "#171 one pickup-skipped line: run stopped" 1 \
    "$(skips "$ts" | jq -c 'select(.reason == "run stopped" and .state == "ready")' | grep -c . || true)"
)
