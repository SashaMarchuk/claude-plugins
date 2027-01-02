: "${HO_TESTS_DIR:?start this file with tests/run.sh t_watch_orchestrator.sh}"
# home#477: no model session watches the orchestrator. The watch script sees one that hangs, replaces one
# whose context is too large, and comes back by itself after a signal. A dead one: t_watch.sh.
export HO_FAKE_CLAUDE_TRANSCRIPT=1
# shellcheck source=sessions-setup.sh
. "$HO_TESTS_DIR/sessions-setup.sh"
mkdir -p "$base/bin"; printf '#!/bin/bash\nprintf 200\n' > "$base/bin/curl"; chmod +x "$base/bin/curl"
export PATH="$base/bin:$PATH"
pcfg="$proj/.harness/config.json"
jq '.watch = {service_url: "https://service.invalid/", internet_url: "https://net.invalid/", back_wait_seconds: 0, cycle_seconds: 1}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
jq '.delivery = {wait_seconds: 2, message_timeout_seconds: 1}' "$user/config.json" > "$base/c.json" && mv "$base/c.json" "$user/config.json"
events() { jq -c "select(.kind == \"$1\")" "$r/ledger.jsonl" | wc -l | tr -d ' '; }
field() { jq -r "select(.kind == \"$1\") | $2" "$r/ledger.jsonl" | tail -n 1; }
phase() { jq -r '.back.phase // "none"' "$r/watch/state.json"; }
cycle() { "$h" watch "$r" cycle > /dev/null 2>&1 || true; }
# hook <event> <seconds ago> [more]: the only hook lines of the orchestrator from here on.
hook() { jq -cn --arg sid "$(rec orch .session_id "$r")" --arg e "$1" --argjson t "$(( $(date +%s) - $2 ))" --argjson m "${3:-{\}}" \
  '{t: $t, ts: "x", event: $e, session_id: $sid} + $m' >> "$r/hooks.jsonl"; }
# old <event> [more]: the orchestrator's last tick, its record and its last hook event are 20 minutes old.
old() {
  local i=0
  # The fake writes its own Stop a moment after the launch.
  while ! grep -q '"Stop"' "$r/hooks.jsonl" 2>/dev/null && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  : > "$r/hooks.jsonl"; hook "$1" 1200 "${2:-}"
  touch -t 202601010000 "$r/sessions/orch.json" "$r/sessions/orch.ticked"
}
new_run() {
  r=$("$h" run new)
  printf 'the handoff: %s\n' "$h" > "$r/handoff.md"
  "$h" session "$r" launch --role orchestrator --name orch --cwd "$proj/src" --prompt "$base/prompt.md" > /dev/null
}

# ---- false alarms: each of these leaves the orchestrator alone ----
new_run
old Stop; hook PostToolUse 5; cycle
assert_eq "a hook event a moment ago is no alarm" "0 none" "$(events orchestrator-quiet) $(phase)"
old Stop; touch "$r/sessions/orch.ticked"; cycle
assert_eq "a tick a moment ago is no alarm" 0 "$(events orchestrator-quiet)"
old PreToolUse '{"tool":"Bash","tool_use_id":"toolu_1"}'
mkdir -p "$r/orch/.tick.lock"
printf '%s %s\n' "$$" "$(LC_ALL=C TZ=UTC ps -o lstart= -p "$$" | sed 's/^ *//; s/ *$//')" > "$r/orch/.tick.lock/pid"; cycle
assert_eq "a long tick that still runs is no alarm" 0 "$(events orchestrator-quiet)"
rm -rf "$r/orch/.tick.lock"
old Notification '{"notice":"permission_prompt"}'; cycle
assert_eq "a permission prompt has its own alert" 0 "$(events orchestrator-quiet)"
old Stop; rm -f "$r/hooks.jsonl"; cycle
assert_eq "with no hook log nothing is judged" 0 "$(events orchestrator-quiet)"
old Stop
jq '.watch.orchestrator_quiet_minutes = 0' "$pcfg" > "$base/c.json"; cp "$pcfg" "$base/keep.json"; cp "$base/c.json" "$pcfg"; cycle; cp "$base/keep.json" "$pcfg"
assert_eq "0 minutes switches the check off" 0 "$(events orchestrator-quiet)"

# An event after the alarm (the Mac slept, the orchestrator goes on by itself): no message, no restart.
cycle
assert_eq "20 quiet minutes are an alarm, once" "1 Stop waiting" "$(events orchestrator-quiet) $(field orchestrator-quiet .last_event) $(phase)"
sleep 1; hook PreToolUse 0; cycle
assert_eq "an orchestrator that goes on by itself gets no message" "1 0 0 none" \
  "$(events orchestrator-back) $(events back-message) $(events orchestrator-restart) $(phase)"

# ---- a hanging orchestrator: three messages, then it is closed and started again ----
calls_before=$(wc -l < "$HO_FAKE_CLAUDE_LOG" | tr -d ' ')
old Stop; cycle
assert_eq "the alarm itself starts no model session" "$calls_before" "$(wc -l < "$HO_FAKE_CLAUDE_LOG" | tr -d ' ')"
# The fake answers a message with no hook event.
for i in 1 2 3 4; do sleep 1; "$h" watch "$r" back-check > /dev/null 2>&1 || true; done
assert_eq "it gets three messages of this reason" "3 quiet" "$(events back-message) $(field back-message .why)"
assert_eq "then it is closed and started again" "1 0 closed" "$(events orchestrator-restart) $(field orchestrator-restart .rc) $(rec orch .status "$r")"

# One that hangs in the middle of its turn is not closed by force; a person is told once, and it gets
# no second round of messages within the hour.
new_run
old PreToolUse '{"tool":"Bash","tool_use_id":"toolu_2"}'
printf 'esc to interrupt\n' > "$HO_FAKE_TERM_DIR/$(rec orch .handle "$r" | tr -c 'A-Za-z0-9-\n' '_').out"
cycle; for i in 1 2 3 4; do sleep 1; "$h" watch "$r" back-check > /dev/null 2>&1 || true; done
held="$(events orchestrator-restart-failed) $(phase)"
cycle; cycle
assert_eq "a round that ended with a held close is not repeated" "1 none 1 3" "$held $(events orchestrator-quiet) $(events back-message)"
"$h" watch "$r" restart --idle > /dev/null 2>&1 || true
assert_eq "a close that is held: no restart, one owner action" "0 2 1" \
  "$(events orchestrator-restart) $(events orchestrator-restart-failed) $(jq -c 'select(.kind == "owner-action" and (.title | test("does not answer")))' "$r/ledger.jsonl" | wc -l | tr -d ' ')"

# ---- the size of the context ----
new_run
tr=""; i=0; while [ -z "$tr" ] && [ "$i" -lt 50 ]; do tr=$("$h" session "$r" status orch | jq -r '.transcript // ""'); i=$((i + 1)); [ -n "$tr" ] || sleep 0.2; done
usage() { jq -cn --argjson n "$1" '{type: "assistant", message: {role: "assistant", usage: {input_tokens: 2, cache_read_input_tokens: $n, cache_creation_input_tokens: 1000, output_tokens: 9}}}' >> "$tr"; }
ticks() { HO_ORCH_HANDOVER_AGE=${1:-0} HO_SESSION_NAME=orch HO_SESSION_ROLE=orchestrator HO_SESSION_ID=$(rec orch .session_id "$r") "$h" run tick "$r" 2>/dev/null | grep -c '^handover$' || true; }
# This test's own shell stands for the watch script, so that no tick starts one; the looks are made by hand.
fake_loop() { mkdir -p "$r/watch"; printf '%s %s\n' "$$" "$(LC_ALL=C TZ=UTC ps -o lstart= -p "$$" | sed 's/^ *//; s/ *$//')" > "$r/watch/watch.pid"; }
fake_loop
i=0; while ! grep -q '"Stop"' "$r/hooks.jsonl" 2>/dev/null && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
usage 148000
assert_eq "149002 tokens are under the default limit" "0 no" "$(ticks) $([ -e "$r/sessions/orch.handover" ] && echo yes || echo no)"
usage 149500
assert_eq "no handover in a session's first hour" 0 "$(ticks 3600)"
ev=$(rec orch '.hook_events' "$r")
jq '.hook_events = "PreToolUse PostToolUse"' "$r/sessions/orch.json" > "$base/s.json" && cp "$base/s.json" "$r/sessions/orch.json"
assert_eq "no handover when nothing would tell that the turn ended" 0 "$(ticks)"
jq --arg e "$ev" '.hook_events = $e' "$r/sessions/orch.json" > "$base/s.json" && cp "$base/s.json" "$r/sessions/orch.json"
assert_eq "150502 tokens: the tick says handover" "1 150502 150000" "$(ticks) $(field orchestrator-handover '"\(.tokens) \(.limit)"')"
: > "$r/hooks.jsonl"; hook PreToolUse 0 '{"tool":"Bash","tool_use_id":"toolu_3"}'; cycle
assert_eq "in the middle of its turn it is left alone" 0 "$(events orchestrator-restart)"
old StopFailure; cycle
assert_eq "a turn that broke off after the mark is seen by the quiet check" "1 0" "$(events orchestrator-quiet) $(events orchestrator-restart)"
jq '.back = {phase: "none"}' "$r/watch/state.json" > "$base/s.json" && cp "$base/s.json" "$r/watch/state.json"
: > "$r/hooks.jsonl"; hook Stop 0; cycle
new=$(field orchestrator-restart .name)
assert_eq "after its turn a fresh one starts from the handoff" "handoff 0 context closed" "$(field orchestrator-restart '"\(.how) \(.rc) \(.after)"') $(rec orch .status "$r")"
assert_eq "it is a new session" yes "$([ "$(rec "$new" .session_id "$r")" != "$(rec orch .session_id "$r")" ] && echo yes || echo no)"
assert_eq "no context watcher was started" 0 "$(jq -r 'select(.role == "watcher") | .name' "$r"/sessions/*.json | wc -l | tr -d ' ')"

# ---- closed, and no new one started: a signal between the close and the launch, a launch that failed ----
new_run
"$h" session "$r" close orch > /dev/null 2>&1 || true
assert_eq "setup: the orchestrator is closed and nothing recorded a restart" "closed 0" "$(rec orch .status "$r") $(events orchestrator-restart)"
cycle
assert_eq "a closed orchestrator with no newer one is started again" 1 "$(events orchestrator-restart)"
new_run
: > "$r/sessions/orch.handover"
"$h" session "$r" close orch > /dev/null 2>&1 || true
cycle
assert_eq "a handover that was cut off after the close starts a fresh one, outside the cap" "handoff 0 context" "$(field orchestrator-restart '"\(.how) \(.rc) \(.after)"')"
assert_eq "the mark is used once" "no yes" "$([ -e "$r/sessions/orch.handover" ] && echo yes || echo no) $([ -e "$r/sessions/orch.handover-tried" ] && echo yes || echo no)"

# ---- the watch script comes back after a signal, also with no orchestrator to start it ----
r=$("$h" run new)
HO_WATCH_GUARD_SECONDS=1 "$h" watch "$r" guard > /dev/null 2>&1 &
guard=$!; echo "$guard" >> "$base/extra.pids"
loop_pid() { cut -d' ' -f1 "$r/watch/watch.pid" 2>/dev/null || true; }
up() { local i=0; while { [ -z "$(loop_pid)" ] || [ "$(loop_pid)" = "${1-}" ] || ! alive "$(loop_pid)"; } && [ "$i" -lt 150 ]; do sleep 0.1; i=$((i + 1)); done; loop_pid; }
p1=$(up); ho_test_kill -KILL "$p1"; p2=$(up "$p1")
assert_eq "a killed watch script is started again" "yes 1" "$([ -n "$p2" ] && [ "$p1" != "$p2" ] && alive "$p2" && echo yes || echo no) $(events watch-restarted)"
jq -cn '{ts: (now | todate), kind: "stop", type: "hard:now", tickets: "all", stop_id: "stop-guard"}' >> "$r/ledger.jsonl"
ho_test_kill "$p2"; wait_gone "$guard" || true
assert_eq "a hard stop ends the guard too" "ended 1" "$(alive "$guard" && echo runs || echo ended) $(events watch-restarted)"
