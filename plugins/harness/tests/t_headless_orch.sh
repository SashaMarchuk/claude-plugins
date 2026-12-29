# shellcheck shell=bash
: "${HO_TESTS_DIR:?start this file with tests/run.sh t_headless_orch.sh}"
# The orchestrator in session.mode headless: a codex exec orchestrator ends when its turn ends.
# The watch script continues it the restart way, by its thread ID with the continue prompt
# (codex exec resume), recorded with after "turn-end": outside the hourly restart cap, under
# its own cap (watch.continues_per_hour), past which a turn end counts as a restart. A turn that
# ends at a hit usage limit opens the account's wait: nothing restarts during it, and after the
# reset the orchestrator is resumed once (after "limit"), and a worker whose turn ended at the
# limit gets its continue instruction as its next turn. The fake codex
# (HO_FAKE_CODEX_EXEC_SESSION=1) acts as codex exec; no model runs.
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log" HO_FAKE_CODEX_EXEC_SESSION=1
mkdir -p "$CODEX_HOME"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "session": {"mode": "headless"}, "terminal": {"enter_delay_seconds": 0}, "delivery": {"wait_seconds": 3}}\n' > "$user/config.json"
pcfg="$proj/.harness/config.json"
jq '.limits.resume_margin_seconds = 0 | .limits.unknown_wait_seconds = 900
    | .watch = {limit_look_seconds: 0, service_url: "", internet_url: "", continues_per_hour: 2, restarts_per_hour: 0}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
ledger="$run/ledger.jsonl"
n() { jq -s --arg k "$1" --arg a "${2-}" '[.[] | select(.kind == $k and ($a == "" or .after == $a))] | length' "$ledger"; }
ended() { [ -e "$run/sessions/$1.ended" ] || [ -e "$run/sessions/$1.failed" ]; }
wait_for() { local i=0; while ! "$@" && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done; "$@"; }
newest() { jq -r 'select(.kind == "orchestrator-restart") | .name' "$ledger" | tail -n 1; }
resumes() { grep -c '^exec	resume' "$base/codex.log" 2>/dev/null || true; }
# Each fake turn counts as one that did a "run tick": without that mark the next start is a new session
# from the handoff (t_restart_fresh.sh).
cycle() {
  local f
  for f in "$run"/sessions/orchestrator*.json; do [ ! -f "$f" ] || : > "${f%.json}.ticked"; done
  "$h" watch "$run" cycle >/dev/null 2>&1 || true
}
printf 'you are the orchestrator\n' > "$run/handoff.md"

# ---- a turn that ended cleanly is continued, outside the restart cap -------------------------------
tid=44444444-aaaa-4bbb-8ccc-000000000001
HO_FAKE_CODEX_TID=$tid "$h" session "$run" launch --role orchestrator --name orchestrator --cwd "$proj" --prompt "$run/handoff.md" >/dev/null 2>&1 || true
wait_for ended orchestrator || true
cycle
assert_eq "Headless orchestrator: its ended turn is continued once (after turn-end)" 1 "$(n orchestrator-restart turn-end)"
assert_eq "Headless orchestrator: though the restart cap is 0, nothing is down" 0 "$(n orchestrator-down)"
assert_contains "Headless orchestrator: the continue is codex exec resume of its thread ID with the continue prompt" \
  "$(grep '^exec	resume' "$base/codex.log" | tail -n 1)" "$tid	Continue from where you stopped."
o1=$(newest)
assert_eq "Headless orchestrator: the continued orchestrator keeps the session ID" "$(rec orchestrator .session_id)" "$(rec "$o1" .session_id)"
wait_for ended "$o1" || true
cycle
assert_eq "Headless orchestrator: a second turn end is continued too" 2 "$(n orchestrator-restart turn-end)"
o2=$(newest)
wait_for ended "$o2" || true
cycle
assert_eq "Headless orchestrator: past watch.continues_per_hour a turn end counts as a restart (cap 0: down)" "2 1" \
  "$(n orchestrator-restart turn-end) $(n orchestrator-down)"

# ---- a turn that ends at a hit limit: no restart during the wait, one after the reset -----------------
r2=$("$h" run new)
run=$r2 ledger="$r2/ledger.jsonl"
printf 'you are the orchestrator\n' > "$run/handoff.md"
tid2=44444444-aaaa-4bbb-8ccc-000000000002
reset_at=$(( $(date +%s) + 25 ))
before=$(resumes)
HO_FAKE_CODEX_TID=$tid2 HO_FAKE_CODEX_EXEC_LIMIT=1 HO_FAKE_CODEX_EXEC_RESET=$reset_at \
  "$h" session "$run" launch --role orchestrator --name orchestrator --cwd "$proj" --prompt "$run/handoff.md" >/dev/null 2>&1 || true
tid3=44444444-aaaa-4bbb-8ccc-000000000003
HO_FAKE_CODEX_TID=$tid3 HO_FAKE_CODEX_EXEC_LIMIT=1 HO_FAKE_CODEX_EXEC_RESET=$reset_at launch hwl >/dev/null 2>&1 || true
wait_for ended orchestrator || true
wait_for ended hwl || true
cycle
assert_eq "Headless orchestrator: a turn that ends at the limit is one limit-hit line" 1 \
  "$(jq -s '[.[] | select(.kind == "limit-hit" and .session == "orchestrator")] | length' "$ledger")"
assert_eq "Headless orchestrator: it opens the account's wait until the reading's reset" "$reset_at" \
  "$(jq -s -r '[.[] | select(.kind == "wait-begin" and .reason == "limit")] | last | .until | tostring' "$ledger")"
cycle
assert_eq "Headless orchestrator: while the wait holds, it is neither continued nor restarted" "0 $before" \
  "$(jq -s '[.[] | select(.kind == "orchestrator-restart")] | length' "$ledger") $(resumes)"
assert_eq "setup: the checks above ran before the reset" yes "$([ "$(date +%s)" -lt "$reset_at" ] && echo yes || echo no)"
i=0; while [ "$(date +%s)" -le "$reset_at" ] && [ "$i" -lt 400 ]; do sleep 0.1; i=$((i + 1)); done
# The resumed turn runs a while, so the next cycle finds it working.
export HO_FAKE_CODEX_EXEC_HOLD=60 HO_FAKE_CODEX_EXEC_UNTIL="$base/end-after-limit"
cycle
assert_eq "Headless orchestrator: after the reset it is resumed once (after limit)" 1 "$(n orchestrator-restart limit)"
assert_contains "Headless orchestrator: by codex exec resume of its thread ID" "$(grep '^exec	resume' "$base/codex.log" | tail -n 1)" "$tid2	Continue from where you stopped."
assert_eq "Headless worker: after the reset its continue instruction is its next turn (exit 0)" 0 \
  "$(jq -r 'select(.kind == "limit-continue" and .session == "hwl") | .rc' "$ledger" | tail -n 1)"
assert_contains "Headless worker: that turn is codex exec resume of its thread ID" "$(grep "^exec	resume.*$tid3" "$base/codex.log" | tail -n 1)" "$tid3	New instructions for this session"
cycle
assert_eq "Headless orchestrator: a later cycle makes no second restart while it runs" 1 \
  "$(jq -s '[.[] | select(.kind == "orchestrator-restart")] | length' "$ledger")"

# PR #192 review 4867593373: the rollout of the resumed orchestrator still holds the old limit
# event. Only what this launch added counts (transcript_offset), so its clean turn end is a
# continue under watch.continues_per_hour, not a restart (cap 0 here: that would be down).
o3=$(newest)
assert_eq "Headless orchestrator: the resumed launch records where its part of the rollout starts" yes \
  "$([ "$(rec "$o3" '.transcript_offset // 0')" -gt 0 ] && echo yes || echo no)"
touch "$base/end-after-limit"
wait_for ended "$o3" || true
cycle
assert_eq "Headless orchestrator: a clean turn after the limit is a continue, not a restart (old limit line not counted)" "1 0" \
  "$(n orchestrator-restart turn-end) $(n orchestrator-down)"
assert_eq "Headless orchestrator: and no second limit-hit line for it" 1 \
  "$(jq -s '[.[] | select(.kind == "limit-hit" and .session == "orchestrator")] | length' "$ledger")"
