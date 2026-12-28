# shellcheck shell=bash
: "${HO_TESTS_DIR:?start this file with tests/run.sh t_sessions_codex_attempts.sh}"
# The Codex session ID belongs to the launch attempt that runs (review of PR #192). A model
# that takes its prompt (its SessionStart hook runs) and then fails within the boot grace hands
# over to the next model under the same harness session ID; that new Codex process has its own
# Codex session ID. Transcript, delivery, the ID kept in the record and a resume must name the
# running attempt's ID, never the failed one's. The fake codex (tests/fake-bin/codex) stands for
# the terminal UI; no model runs.
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log" HO_FAKE_CODEX_HOLD_MAX=600
mkdir -p "$CODEX_HOME"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}, "delivery": {"wait_seconds": 3}}\n' > "$user/config.json"
# A model that fails within the grace hands over. On a slow machine the fake alone can take longer
# than the shared 5 s to start and fail, which then reads as a normal end.
jq '.session.boot_grace_seconds = 25' "$proj/.harness/config.json" > "$base/g.json" && mv "$base/g.json" "$proj/.harness/config.json"
select_config "$proj"
wait_for() { local i=0; while ! "$@" && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done; "$@"; }
starts() { grep -F "\"$1\"" "$run/hooks.jsonl" 2>/dev/null | jq -r 'select(.event == "SessionStart") | .runtime_session_id' | sort -u | tr '\n' ' '; }
has_two() { [ "$(starts "$1" | wc -w | tr -d ' ')" -ge 2 ]; }
rollout() { ls "$CODEX_HOME"/sessions/*/*/*/rollout-*-"$1".jsonl 2>/dev/null | head -n 1; }
# stop_session <name>: end its process (by its exact PID) and close it.
stop_session() {
  local p
  p=$(rec "$1" .pid)
  ho_test_kill "$p"
  wait_gone "$p" || true
  "$h" session "$run" close "$1" >/dev/null 2>&1 || true
}
bad1=22222222-aaaa-4bbb-8ccc-0000000000b1
good1=22222222-aaaa-4bbb-8ccc-0000000000c1

# ---- a failed first attempt, then delivery, close and resume -------------------------------------
rc=0; HO_FAKE_CODEX_FAIL_MODEL=m-bad HO_FAKE_CODEX_FAIL_TID=$bad1 HO_FAKE_CODEX_TID=$good1 \
  launch cxa1 --model 'm-bad|m-good' >/dev/null 2>&1 || rc=$?
assert_eq "PR #192: a chain whose first model fails at start launches on the next (exit 0)" "0" "$rc"
sid1=$(rec cxa1 .session_id)
wait_for has_two "$sid1" || true
assert_eq "PR #192: both attempts ran their SessionStart hook under one harness session ID" "$bad1 $good1 " "$(starts "$sid1")"
assert_eq "PR #192: each SessionStart line carries its attempt's process ID" "2" \
  "$(grep -F "\"$sid1\"" "$run/hooks.jsonl" | jq -r 'select(.event == "SessionStart") | .pid | numbers' | sort -u | wc -l | tr -d ' ')"
# The launch can return with the first attempt's process still in the record; the engine corrects the
# record when it next needs the process. Wait until the launcher has named the second one.
second_runs() { [ "$(awk '{ print $1; exit }' "$run/sessions/cxa1.pid" 2>/dev/null)" = "$(grep -F "\"$sid1\"" "$run/hooks.jsonl" | jq -r --arg g "$good1" 'select(.event == "SessionStart" and .runtime_session_id == $g) | .pid' | head -n 1)" ]; }
wait_for second_runs || true
"$h" session "$run" status cxa1 >/dev/null 2>&1 || true
assert_eq "PR #192: the running attempt's line names the recorded process" "$good1" \
  "$(grep -F "\"$sid1\"" "$run/hooks.jsonl" | jq -r --arg p "$(rec cxa1 .pid)" 'select(.event == "SessionStart" and (.pid | tostring) == $p) | .runtime_session_id')"
assert_contains "PR #192: the transcript is the running attempt's rollout" "$("$h" session "$run" read cxa1 transcript 2>&1)" "do the work"
rc=0; out=$("$h" session "$run" deliver cxa1 --id cxattempt-1 --text "say ready" 2>&1) || rc=$?
assert_contains "PR #192: delivery reaches the running attempt" "$out" "DELIVERED id=cxattempt-1"
assert_contains "PR #192: codex queue wrote into the running attempt's rollout" "$(cat "$(rollout "$good1")")" "say ready"
assert_eq "PR #192: nothing went into the failed attempt's rollout" "" "$(grep -F "say ready" "$(rollout "$bad1")" || true)"
assert_eq "PR #192: the record keeps the running attempt's Codex ID" "$good1" "$(rec cxa1 '.runtime_session_id // ""')"
assert_eq "PR #192: the kept ID names the attempt it belongs to" "$(rec cxa1 .pid)" "$(rec cxa1 '.runtime_session_pid // "" | tostring')"
stop_session cxa1
rc=0; out=$("$h" session "$run" launch --role worker --name cxa1r --cwd "$proj/src" --runtime codex --resume "$sid1" 2>&1) || rc=$?
assert_eq "PR #192: the session resumes (exit 0)" "0" "$rc"
assert_contains "PR #192: the resume names the running attempt's Codex ID" "$(grep -- '--no-alt-screen' "$base/codex.log" | tail -n 1)" "resume	$good1	"

# ---- the same, with no delivery between the launch and the resume -------------------------------
bad2=22222222-aaaa-4bbb-8ccc-0000000000b2
good2=22222222-aaaa-4bbb-8ccc-0000000000c2
rc=0; HO_FAKE_CODEX_FAIL_MODEL=m-bad HO_FAKE_CODEX_FAIL_TID=$bad2 HO_FAKE_CODEX_TID=$good2 \
  launch cxa2 --model 'm-bad|m-good' >/dev/null 2>&1 || rc=$?
assert_eq "PR #192: a second chain launches (exit 0)" "0" "$rc"
sid2=$(rec cxa2 .session_id)
wait_for has_two "$sid2" || true
stop_session cxa2
rc=0; out=$("$h" session "$run" launch --role worker --name cxa2r --cwd "$proj/src" --runtime codex --resume "$sid2" 2>&1) || rc=$?
assert_eq "PR #192: a session never delivered to resumes (exit 0)" "0" "$rc"
assert_contains "PR #192: its resume names the running attempt's Codex ID, not the failed one's" \
  "$(grep -- '--no-alt-screen' "$base/codex.log" | tail -n 1)" "resume	$good2	"
