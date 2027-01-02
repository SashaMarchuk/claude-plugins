# shellcheck shell=bash
: "${HO_TESTS_DIR:?start this file with tests/run.sh t_codex_limits.sh}"
# Codex limits and the control plane at a hit limit (C1, C2, E2 of the 1.0.4 evaluation on
# Codex; H-109, H-111, H-114, D23, D28c). Codex gives no status line; it writes the account's
# usage into each rollout file. The reader takes the newest rollout files of the session's
# CODEX_HOME, skips other limit ids and readings whose reset has passed, and keeps the highest
# use. A session that hits the limit says so in its rollout (or, without a terminal, in its
# error output): that opens the account's wait. While the wait holds, no session starts and the
# dead orchestrator is not restarted; after the reset it is restarted once, outside the hourly
# cap. The rollout lines are fixtures built here in the shape a real Codex 0.171.0 writes; no
# model runs (tests/fake-bin/codex and a stub for codex exec).
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log" HO_FAKE_CODEX_HOLD_MAX=600
mkdir -p "$CODEX_HOME" "$base/bin"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"
pcfg="$proj/.harness/config.json"
jq '.limits.resume_margin_seconds = 0 | .limits.unknown_wait_seconds = 900
    | .watch = {limit_look_seconds: 0, service_url: "", internet_url: ""}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
# codex exec (a session without a terminal) answers from T_EXEC: "limit" prints the limit notice
# Codex prints (with T_NOTICE_AT as its reset time) and exits 1; "ok" exits 0. Each waits
# T_EXEC_SLEEP seconds first, past the start grace. Every other call goes to the fake codex.
real_codex="$HO_TESTS_DIR/fake-bin/codex"
cat > "$base/bin/codex" <<SH
#!/bin/bash
if [ "\${1:-}" = exec ]; then
  printf 'exec\n' >> "\$HO_FAKE_CODEX_LOG"
  sleep "\${T_EXEC_SLEEP:-0}"
  case \${T_EXEC:-ok} in
    limit) printf 'ERROR: You\xe2\x80\x99ve hit your usage limit. Visit https://chatgpt.com/settings/usage to purchase more credits or try again at %s.\n' "\$T_NOTICE_AT" >&2; exit 1 ;;
  esac
  exit 0
fi
exec "$real_codex" "\$@"
SH
chmod +x "$base/bin/codex"
export PATH="$base/bin:$PATH" HO_FAKE_TOOLS_PATH="$base/bin:$PATH"
ledger="$run/ledger.jsonl"
n() { jq -s --arg k "$1" --arg r "${2-}" '[.[] | select(.kind == $k and ($r == "" or .reason == $r or .after == $r))] | length' "${3:-$ledger}"; }
day="$CODEX_HOME/sessions/2026/12/08"
mkdir -p "$day"
# tc <file> <used|null> <resets_at> [limit_id]: one token_count line as Codex writes it.
tc() {
  jq -cn --argjson u "$2" --argjson r "$3" --arg id "${4:-codex}" '{timestamp: "2026-12-08T23:12:21.176Z", type: "event_msg",
    payload: {type: "token_count", info: {total_token_usage: {total_tokens: 1}},
      rate_limits: {limit_id: $id, limit_name: null,
        primary: (if $u == null then null else {used_percent: $u, window_minutes: 10080, resets_at: $r} end),
        secondary: null, credits: {has_credits: false, balance: "0"}, plan_type: "prolite", rate_limit_reached_type: null}}}' >> "$1"
}
# hit <file>: the event that ends a turn at the limit.
# The notice time is in the past (the day of the record), so the rate-limit reset decides; a
# notice dated today made H-114 read the notice time on 10.12.2026 (home#186, item F).
hit() {
  jq -cn --arg m "You$(printf '\xe2\x80\x99')ve hit your usage limit. Visit https://chatgpt.com/settings/usage to purchase more credits or try again at Dec 8th, 2026 6:18 PM." \
    '{timestamp: "2026-12-08T23:14:02.615Z", type: "event_msg", payload: {type: "task_complete", last_agent_message: null,
      error: {message: $m, codex_error_info: "usage_limit_exceeded"}}}' >> "$1"
}
status_row() { "$h" limits "$run" status 2>/dev/null | awk -F '\t' '$2 == "seven_day" { print $3 }'; }
now=$(date +%s)

# ---- C1: the reader ---------------------------------------------------------------------------
tc "$day/rollout-a.jsonl" 61 "$((now + 3600))"
tc "$day/rollout-a.jsonl" 90 "$((now + 3600))"
touch -t 202612080001 "$day/rollout-a.jsonl"
tc "$day/rollout-b.jsonl" 95 "$((now + 3600))"
tc "$day/rollout-b.jsonl" null 0 premium
tc "$day/rollout-c.jsonl" 100 "$((now - 60))"
# A newest file with no usage line yet (a session that just started) costs nothing.
printf '{"type":"session_meta","payload":{}}\n' > "$day/rollout-f.jsonl"
assert_eq "C1: Codex limits are read from the newest rollout files (highest use, premium lines skipped, a passed reset ignored)" "95%" "$(status_row)"
# PR #192 review: a cached status-line reading whose reset has passed never wins the merge.
mkdir -p "$run/limits"
jq -cn --argjson now "$now" '{schemaVersion: 2, account: "default", ts: $now, windows: {seven_day: {used: 100, resets_at: ($now - 60)}}}' > "$run/limits/default@codex.json"
assert_eq "PR #192: an expired 100% cached reading does not hide the current 95% one" "95%" "$(status_row)"
rm -f "$run/limits/default@codex.json"
assert_eq "C1: the window is named by its length (10080 minutes: seven_day) with its reset time" "$((now + 3600))" \
  "$("$h" limits "$run" status | awk -F '\t' '$2 == "seven_day" { print $4 }' | xargs -I{} jq -rn --arg d {} '$d | fromdateiso8601')"
out=$("$h" limits "$run" check 2>&1)
assert_eq "H-109: limits check no longer records Codex as unknown" 0 "$(n limits-unknown)"
printf '{"schemaVersion": 2, "runtime": {"main": "claude-code"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"
r0=$("$h" run new)
assert_contains "C1: a run that uses no Codex reads no rollout file (unknown, as before)" "$("$h" limits "$r0" status)" "unknown"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"

# ---- C1, H-114: a live session that hits the limit opens the wait (its own rollout) ----------
tid=11111111-aaaa-4bbb-8ccc-0000000000a1
HO_FAKE_CODEX_TID=$tid "$h" session "$run" launch --role orchestrator --name lead --cwd "$proj/src" --prompt "$base/prompt.md" >/dev/null
tr="$CODEX_HOME/sessions/2026/01/01/rollout-2026-01-01T00-00-00-$tid.jsonl"
i=0; while ! grep -q SessionStart "$run/hooks.jsonl" 2>/dev/null && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
"$h" session "$run" status lead >/dev/null
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "C1: a session with no hit in its rollout opens no wait" 0 "$(n wait-begin limit)"
reset_in=60
reset_at=$(( $(date +%s) + reset_in ))
tc "$day/rollout-d.jsonl" 100 "$reset_at"
tc "$tr" 100 "$reset_at"
hit "$tr"
tui_launches=$(grep -c -- '--no-alt-screen' "$HO_FAKE_CODEX_LOG")
# The orchestrator ends at the limit (stopped here by its exact PID, as Codex exits).
p=$(rec lead .pid)
ho_test_kill "$p"
wait_gone "$p" || true
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "C1: the hit in the rollout is one limit-hit line for the session" 1 \
  "$(jq -s '[.[] | select(.kind == "limit-hit" and .session == "lead" and .source == "files")] | length' "$ledger")"
assert_eq "C1, H-114: it opens one wait for the account" 1 "$(n wait-begin limit)"
assert_eq "C1: the wait lasts until the reset time of the rollout reading" "$reset_at" \
  "$(jq -s -r '[.[] | select(.kind == "wait-begin" and .reason == "limit")] | last | .until | tostring' "$ledger")"
assert_eq "C2: the orchestrator's death is in the ledger" 1 \
  "$(jq -s '[.[] | select(.kind == "session-dead" and .name == "lead")] | length' "$ledger")"
assert_eq "C2: and its record no longer says running" dead "$(rec lead .status)"
assert_eq "C1: limits status shows the real use" "100%" "$(status_row)"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "C2: while the wait holds, the orchestrator is not restarted" 0 \
  "$(jq -s '[.[] | select(.kind == "orchestrator-restart" or .kind == "orchestrator-restart-deferred" or .kind == "orchestrator-down")] | length' "$ledger")"
assert_eq "C2: and a second cycle opens no second wait" 1 "$(n wait-begin limit)"
rc=0; launch w1 >/dev/null 2>&1 || rc=$?
assert_eq "C2: no session starts while the wait holds (exit 74)" 74 "$rc"
assert_eq "C2: no model session was launched during the wait" "$tui_launches" "$(grep -c -- '--no-alt-screen' "$HO_FAKE_CODEX_LOG")"
assert_eq "setup: the checks above ran before the reset time" yes "$([ "$(date +%s)" -lt "$reset_at" ] && echo yes || echo no)"

# ---- C2: after the reset, one restart, outside the hourly cap ------------------------------------
jq '.watch.restarts_per_hour = 0' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
i=0; while [ "$(date +%s)" -le "$reset_at" ] && [ "$i" -lt $(( (reset_in + 5) * 10 )) ]; do sleep 0.1; i=$((i + 1)); done
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "D28c: the wait ends at the reset with result reset" 1 \
  "$(jq -s '[.[] | select(.kind == "wait-end" and .reason == "limit" and .result == "reset")] | length' "$ledger")"
assert_eq "C2: the dead orchestrator is restarted once after the reset, though the hourly cap is 0" 1 "$(n orchestrator-restart limit)"
assert_contains "C2: it is resumed by its Codex session ID" "$(grep -- '--no-alt-screen' "$HO_FAKE_CODEX_LOG" | tail -n 1)" "resume	$tid"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "C2: a later cycle makes no second restart" 1 "$(jq -s '[.[] | select(.kind == "orchestrator-restart")] | length' "$ledger")"
assert_eq "C1: the resumed orchestrator reads the same rollout; its old hit opens no new wait" "1 1" \
  "$(n wait-begin limit) $(n limit-hit)"
assert_eq "C2: no owner action was needed" 0 "$(n owner-action)"

# ---- C1: a session without a terminal that ends at the limit (its error output) ---------------
jq '.limits.unknown_wait_seconds = 5' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
r2=$("$h" run new)
at=$(( $(date +%s) + 2 * 86400 ))
at=$(( at - at % 60 ))
notice=$(date -r "$at" '+%b %d %Y %I %M %p' 2>/dev/null || date -d "@$at" '+%b %d %Y %I %M %p')
notice=$(printf '%s\n' "$notice" | awk '{ printf "%s %dth, %s %d:%s %s", $1, $2, $3, $4, $5, $6 }')
T_EXEC=limit T_EXEC_SLEEP=7 T_NOTICE_AT="$notice" "$h" session "$r2" launch --role worker --name rv1 --cwd "$proj/src" --prompt "$base/prompt.md" --read-only >/dev/null 2>&1 || true
i=0; while [ ! -e "$r2/sessions/rv1.ended" ] && [ ! -e "$r2/sessions/rv1.failed" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
"$h" session "$r2" status rv1 >/dev/null 2>&1 || true
assert_eq "C1: a session without a terminal says the limit in its error output: one limit-hit line" 1 \
  "$(jq -s '[.[] | select(.kind == "limit-hit" and .session == "rv1")] | length' "$r2/ledger.jsonl")"
assert_eq "C1: with no reading at 100%, the wait lasts until the reset time the notice gives" "$at" \
  "$(jq -s -r '[.[] | select(.kind == "wait-begin" and .reason == "limit")] | last | .until | tostring' "$r2/ledger.jsonl")"

# ---- E2: recovery leaves a session without a terminal that ended 0 with its step result ----------
r3=$("$h" run new)
export HO_TICKETS_DIR="$proj/.harness/tickets"
printf '## Outcome\nWork.\n## Scope\nAll.\n## Acceptance criteria\nDone.\n' > "$base/body.md"
t=$("$h" tickets add "Verify me" "$base/body.md" | sed -n "s/.*created ticket \([0-9]*\).*/\1/p")
"$h" tickets claim "$t" >/dev/null
jq '.recovery = {waits_seconds: [0, 0, 0], late_hours: 0}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
mkdir -p "$r3/orch/$t"
printf 'pass\nold\n' > "$r3/orch/$t/verify.result"
touch -t 202001010000 "$r3/orch/$t/verify.result"
T_EXEC=ok T_EXEC_SLEEP=1 "$h" session "$r3" launch --role worker --name v1 --cwd "$proj/src" --prompt "$base/prompt.md" --read-only --ticket "$t" >/dev/null 2>&1 || true
i=0; while [ ! -e "$r3/sessions/v1.ended" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
"$h" session "$r3" status v1 >/dev/null 2>&1 || true
out=$("$h" recover "$r3" tick 2>&1)
assert_contains "E2: a result older than the launch does not count; the session is recovered" "$out" "attempt 1"
T_EXEC=ok T_EXEC_SLEEP=1 "$h" session "$r3" launch --role worker --name v2 --cwd "$proj/src" --prompt "$base/prompt.md" --read-only --ticket "$t" >/dev/null 2>&1 || true
i=0; while [ ! -e "$r3/sessions/v2.ended" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
sleep 1
printf 'pass\nverified\n' > "$r3/orch/$t/verify.result"
"$h" session "$r3" status v2 >/dev/null 2>&1 || true
attempts=$(n recover-attempt "" "$r3/ledger.jsonl")
out=$("$h" recover "$r3" tick 2>&1)
assert_contains "E2: a session that ended 0 with a newer step result is not relaunched" "$out" "not relaunched"
"$h" recover "$r3" tick >/dev/null 2>&1
assert_eq "E2: no attempt is made for it" "$attempts" "$(n recover-attempt "" "$r3/ledger.jsonl")"
assert_eq "E2: one recover-skipped line, not one per tick" 1 "$(n recover-skipped "" "$r3/ledger.jsonl")"

# ---- C1, H-114: a live Codex session at the limit continues after the reset (codex queue) -------
r4=$("$h" run new)
tid4=11111111-aaaa-4bbb-8ccc-0000000000a4
HO_FAKE_CODEX_TID=$tid4 "$h" session "$r4" launch --role worker --name cx4 --cwd "$proj/src" --prompt "$base/prompt.md" >/dev/null
tr4="$CODEX_HOME/sessions/2026/01/01/rollout-2026-01-01T00-00-00-$tid4.jsonl"
i=0; while ! grep -q SessionStart "$r4/hooks.jsonl" 2>/dev/null && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
"$h" session "$r4" status cx4 >/dev/null
r4_at=$(( $(date +%s) + 4 ))
tc "$day/rollout-e.jsonl" 100 "$r4_at"
hit "$tr4"
"$h" watch "$r4" cycle >/dev/null 2>&1 || true
assert_eq "H-114: a live session whose rollout shows the hit opens the wait" "1 $r4_at" \
  "$(jq -s -r '[.[] | select(.kind == "wait-begin" and .reason == "limit")] | "\(length) \(last.until // "")"' "$r4/ledger.jsonl")"
i=0; while [ "$(date +%s)" -le "$r4_at" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
"$h" watch "$r4" cycle >/dev/null 2>&1 || true
assert_eq "H-114: after the reset the live session gets one continue instruction (rc 0)" "1 0" \
  "$(jq -s -r '[.[] | select(.kind == "limit-continue" and .session == "cx4")] | "\(length) \(last.rc // "")"' "$r4/ledger.jsonl")"
assert_contains "H-114: it went through codex queue into the session's rollout" "$(cat "$tr4")" "Continue your task"
"$h" watch "$r4" cycle >/dev/null 2>&1 || true
assert_eq "H-114: the same hit in the rollout opens no second wait" 1 \
  "$(jq -s '[.[] | select(.kind == "wait-begin" and .reason == "limit")] | length' "$r4/ledger.jsonl")"

# home#186: while a limit wait holds, the tick takes no ticket, so the readiness judge and the
# path vote (which call the model without "session launch") do not run either.
r5=$("$h" run new)
jq -cn --arg u "$(( $(date +%s) + 600 ))" '{ts: "2026-01-01T00:00:00Z", kind: "wait-begin", reason: "limit", account: "default", until: ($u | tonumber)}' >> "$r5/ledger.jsonl"
out5=$("$h" run tick "$r5" 2>/dev/null || true)
assert_contains "C2: while a limit wait holds, the tick takes no ticket" "$out5" "intake limit-wait"
