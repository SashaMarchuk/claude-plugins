: "${HO_TESTS_DIR:?start this file with tests/run.sh t_look_cost.sh}"
# issue #297: with two live runs one Mac started about 1,000 processes a second, and a large part
# came from the looks of "watch loop" and "run wait", which read every file again although nothing
# had changed. A look now starts a small, fixed number of processes, whatever the number of tickets
# and sessions, and it still notices everything it noticed before.
# shellcheck source=sessions-setup.sh
. "$HO_TESTS_DIR/sessions-setup.sh"
mkdir -p "$base/bin" "$base/count"
printf '#!/bin/bash\nprintf 200\n' > "$base/bin/curl"; chmod +x "$base/bin/curl"
export PATH="$base/bin:$PATH"
c="$proj/.harness/config.json"
jq '.watch = {service_url: "https://service.invalid/", internet_url: "https://net.invalid/", cycle_seconds: 1, limit_look_seconds: 3600, sample_seconds: 3600}
  | .keep_awake = {run: false, controlling_session: false} | .liveness = {permission_alert_minutes: 0}' "$c" > "$base/c.json" && mv "$base/c.json" "$c"

# Every tool the engine starts leaves one line in $T_PROCS.
for tool in jq date grep sed awk cat basename dirname tail head find ps stat wc tr cut mkdir mv rm mktemp env bash sleep git cksum sort touch curl; do
  real=$(command -v "$tool") || continue
  printf '#!/bin/sh\n[ -z "${T_PROCS:-}" ] || echo %s >> "$T_PROCS"\nexec %s "$@"\n' "$tool" "$real" > "$base/count/$tool"
  chmod +x "$base/count/$tool"
done
# each_look <cmd...>: processes of one quiet look: what the command started between its last four
# sleeps, for each of the three looks there, rounded up. By then every file is older than the last read
# of it. The sleep itself counts. "none" when the command did not sleep that often.
each_look() {
  : > "$base/procs"
  PATH="$base/count:$PATH" T_PROCS="$base/procs" "$@" > /dev/null 2>&1 || true
  awk '$0 == "sleep" { at[++n] = NR } END { if (n < 4) print "none"; else print int((at[n] - at[n - 3] + 2) / 3) }' "$base/procs"
}
each_wait() { each_look "$h" run wait "$run" 6; }
each_cycle() { each_look "$h" watch "$run" loop --cycles 7; }
at_most() { case $1 in '' | *[!0-9]*) echo "no number: $1" ;; *) [ "$1" -le "$2" ] && echo yes || echo no ;; esac; }

hook() { jq -cn --arg sid "$1" --arg e "$2" --argjson t "$(date +%s)" '{t: $t, ts: ($t | todate), event: $e, session_id: $sid}
  + (if $e == "Notification" then {notice: "permission_prompt"} elif $e == "PreToolUse" then {tool: "Bash", tool_use_id: "toolu_look"} else {} end)' >> "$run/hooks.jsonl"; }
# open_session <name> <role>: a record of a running session whose process lives and names its ID.
open_session() {
  local sid pid
  sid=$(printf '%08d-0000-4000-8000-%012d' "$RANDOM" "$RANDOM$RANDOM")
  bash -c 'exec -a "fake $1" sleep 600' _ "$sid" > /dev/null 2>&1 &
  pid=$!
  echo "$pid" >> "$base/extra.pids"
  jq -n --arg run "$(basename "$run")" --arg n "$1" --arg r "$2" --arg sid "$sid" --argjson pid "$pid" --arg cwd "$proj/src" \
    '{run: $run, name: $n, role: $r, session_id: $sid, pid: $pid, status: "running", created: "2026-12-28T10:00:00Z", runtime: "claude-code",
      backend: "tmux", handle: "none", cwd: $cwd, account: "default", hook_events: "PreToolUse PostToolUse PostToolUseFailure Stop Notification"}' > "$run/sessions/$1.json"
  hook "$sid" Stop
}
closed_session() { jq --arg n "$1" '.name = $n | .status = "closed" | .role = "worker"' "$run/sessions/orch.json" > "$run/sessions/$1.json"; }
ticket() {
  mkdir -p "$run/orch/$1"
  jq -n --arg t "$1" --arg s "$2" '{ticket: $t, lane: ("t" + $t), phase: "step", step: "execute", session: $s, sha: "", title: "x"}' > "$run/orch/$1.json"
}
sid_of() { jq -r .session_id "$run/sessions/$1.json"; }
pid_of() { jq -r .pid "$run/sessions/$1.json"; }
end_session() { local p; p=$(pid_of "$1"); ho_test_kill "$p"; wait_gone "$p" || true; }
events() { jq -c "select(.kind == \"$1\")" "$run/ledger.jsonl" | wc -l | tr -d ' '; }
until_event() { local i=0; while [ "$(events "$1")" -lt "$2" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done; events "$1"; }

mkdir -p "$run/sessions" "$run/orch" "$run/verdicts"
open_session orch orchestrator
for i in 1 2 3; do open_session "w$i-execute" worker; ticket "$i" "w$i-execute"; done
for i in 1 2 3 4 5; do closed_session "c$i"; done
w_small=$(each_wait); l_small=$(each_cycle)
for i in 4 5 6 7 8 9 10 11 12; do open_session "w$i-execute" worker; ticket "$i" "w$i-execute"; done
i=6; while [ "$i" -le 40 ]; do closed_session "c$i"; i=$((i + 1)); done
w_big=$(each_wait); l_big=$(each_cycle)
echo "processes for one look: run wait $w_small, with 12 tickets $w_big; watch loop $l_small, with 13 open and 40 closed sessions $l_big"
assert_eq "#297: a quiet look of run wait starts at most 3 processes ($w_big)" yes "$(at_most "$w_big" 3)"
assert_eq "#297: tickets and sessions add none to it" "$w_small" "$w_big"
assert_eq "#297: a quiet look of the watch loop starts at most 8 processes ($l_big)" yes "$(at_most "$l_big" 8)"
assert_eq "#297: tickets and sessions add none to it (watch loop)" "$l_small" "$l_big"

# ---- what "run wait" still notices, each in the middle of one wait ----
# during <what to do>: a wait starts; once it has looked twice, the change is made. Prints the
# answer of the wait, and "early" when it did not use its whole interval.
mkdir -p "$base/marks"; sleep_marks "$base/marks"
during() {
  local p
  : > "$base/slept"; : > "$base/wait.out"
  PATH="$base/marks:$PATH" T_SLEEP_MARK="$base/slept" "$h" run wait "$run" 60 > "$base/wait.out" 2>/dev/null &
  p=$!
  wait_mark "$base/slept" 1 2 || true
  "$@"
  wait "$p" || true
  echo "$(cat "$base/wait.out") $([ "$(grep -cx 1 "$base/slept")" -lt 55 ] && echo early || echo late)"
}
result() { printf 'pass\n' > "$run/orch/3/execute.result"; }
assert_eq "#297: run wait still sees a step's result" "due early" "$(during result)"
rm -f "$run/orch/3/execute.result"
# A turn that still runs holds the result; its end releases it.
busy_result() {
  hook "$(sid_of w3-execute)" PreToolUse
  result
  wait_mark "$base/slept" 1 6 || true
  [ -s "$base/wait.out" ] || echo held > "$base/held"
  hook "$(sid_of w3-execute)" Stop
}
assert_eq "#297: run wait still sees the end of the turn that wrote a result" "due early" "$(during busy_result)"
assert_eq "#297: until then the result is held" held "$(cat "$base/held" 2>/dev/null)"
rm -f "$run/orch/3/execute.result"
new_step() {
  jq '.step = "verify"' "$run/orch/5.json" > "$base/o.json"; mv "$base/o.json" "$run/orch/5.json"
  wait_mark "$base/slept" 1 5 || true
  printf 'pass\n' > "$run/orch/5/verify.result"
}
assert_eq "#297: run wait still sees a ticket that moved on during the wait" "due early" "$(during new_step)"
rm -f "$run/orch/5/verify.result"
jq '.phase = "validate" | .validator = "v6" | .sha = "abc"' "$run/orch/6.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/6.json"
verdict() { mkdir -p "$run/verdicts/t6"; echo '{}' > "$run/verdicts/t6/abc.json"; }
assert_eq "#297: run wait still sees a verdict" "due early" "$(during verdict)"
rm -rf "$run/verdicts/t6"
stop_file() { : > "$proj/.harness/STOP"; }
assert_eq "#297: run wait still sees the STOP file" "stopped early" "$(during stop_file)"
rm -f "$proj/.harness/STOP"; "$h" state "$run" resume > /dev/null 2>&1 || true
stop_line() { "$h" state "$run" stop > /dev/null 2>&1; }
assert_eq "#297: run wait still sees a recorded stop" "stopped early" "$(during stop_line)"
"$h" state "$run" resume > /dev/null 2>&1 || true

# ---- what one running watch loop still notices ----
"$h" watch "$run" loop --cycles 300 > /dev/null 2>&1 &
loop=$!; echo "$loop" >> "$base/extra.pids"
i=0; while [ ! -s "$run/watch/watch.pid" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
sleep 3
n=$(events session-dead)
end_session w1-execute
assert_eq "#297: the watch loop still sees a worker whose process ended" $((n + 1)) "$(until_event session-dead $((n + 1)))"
n=$(events owner-action)
hook "$(sid_of w2-execute)" Notification
assert_eq "#297: the watch loop still tells about a permission prompt" $((n + 1)) "$(until_event owner-action $((n + 1)))"
n=$(events session-dead)
end_session orch
assert_eq "#297: the watch loop still sees that the orchestrator ended" $((n + 1)) "$(until_event session-dead $((n + 1)))"
# The line alone: the stop itself would first close each session of the run.
jq -cn '{ts: (now | todate), kind: "stop", type: "hard:now", tickets: "all", stop_id: "stop-look"}' >> "$run/ledger.jsonl"
i=0; while alive "$loop" && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
assert_eq "#297: the watch loop still ends on a hard stop" ended "$(alive "$loop" && echo runs || echo ended)"
