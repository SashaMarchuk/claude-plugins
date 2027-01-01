: "${HO_TESTS_DIR:?start this file with tests/run.sh t_watch.sh}"
# The watch script: outage monitor and dead-orchestrator restart (H-095, H-096, H-097, H-098;
# design D22, D23, D32, D37-SESSIONS-3, D37-SESSIONS-4). The service is a fake curl built here.
# shellcheck source=sessions-setup.sh
. "$HO_TESTS_DIR/sessions-setup.sh"
mkdir -p "$base/bin"
cat > "$base/bin/curl" <<'SH'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE_HTTP_LOG"
case $(cat "$FAKE_HTTP_STATE" 2>/dev/null) in
  up) printf '200' ;;
  busy) printf '529' ;;
  *) printf '000'; exit 7 ;;
esac
SH
chmod +x "$base/bin/curl"
export PATH="$base/bin:$PATH" FAKE_HTTP_STATE="$base/http" FAKE_HTTP_LOG="$base/http.log"
pcfg="$proj/.harness/config.json"
jq '.watch = {service_url: "https://service.invalid/", internet_url: "https://net.invalid/", back_wait_seconds: 0}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
# Delivery safety settings are read from the user config only (a project value is refused).
jq '.delivery = {wait_seconds: 2, message_timeout_seconds: 1}' "$user/config.json" > "$base/c.json" && mv "$base/c.json" "$user/config.json"
events() { jq -c "select(.kind == \"$2\")" "$1/ledger.jsonl" | wc -l | tr -d ' '; }
orch() { "$h" session "$1" launch --role orchestrator --name "$2" --cwd "$proj/src" --prompt "$base/prompt.md" > /dev/null; }
die() {
  local p i=0
  p=$(jq -r .pid "$1/sessions/$2.json")
  ho_test_kill "$p"
  wait_gone "$p" || true
  while [ "$("$h" session "$1" status "$2" | jq -r .liveness)" != dead ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
}
hook() { jq -cn --arg sid "$(jq -r .session_id "$1/sessions/$2.json")" --arg e "$3" --argjson t "$(date +%s)" \
  '{t: $t, ts: "x", event: $e, session_id: $sid}' >> "$1/hooks.jsonl"; }

# ---- H-095 / D22: during an outage no prompt is sent and no session starts ----
r=$("$h" run new)
orch "$r" orch
echo up > "$FAKE_HTTP_STATE"
assert_eq "D22: both checks up reads up" up "$("$h" watch "$r" outage-check --now)"
assert_eq "D22: while up the next check is in 5 minutes" 300 "$(jq -r .interval "$r/watch/state.json")"
assert_contains "D22: the service and the internet are both checked" "$(cat "$FAKE_HTTP_LOG")" "https://net.invalid/"
assert_eq "D22: the next check waits until it is due" up "$(echo down > "$FAKE_HTTP_STATE"; "$h" watch "$r" outage-check)"
assert_eq "D22: a service that cannot be reached reads down" down "$("$h" watch "$r" outage-check --now)"
assert_eq "D22: while down the next check is in 60 seconds" 60 "$(jq -r .interval "$r/watch/state.json")"
assert_eq "H-096: the change is recorded once" 1 "$(events "$r" outage-begin)"
"$h" watch "$r" outage-check --now > /dev/null
assert_eq "H-096: a second down check adds no line" 1 "$(events "$r" outage-begin)"
claude_before=$(wc -l < "$HO_FAKE_CLAUDE_LOG" | tr -d ' ')
rc=0; "$h" session "$r" deliver orch --text "do the next step" > /dev/null 2>&1 || rc=$?
assert_eq "H-095: during an outage no prompt is sent (exit 76)" 76 "$rc"
assert_eq "H-095: nothing reached the session's messages" 0 "$(ls "$r/messages" 2>/dev/null | wc -l | tr -d ' ')"
r_main=$run; run=$r; rc=0; launch w-out > /dev/null 2>&1 || rc=$?; run=$r_main
assert_eq "D22: during an outage no new session starts (exit 76)" 76 "$rc"
assert_eq "D22: an outage opens a wait, so the retry clock stops" 1 "$(events "$r" wait-begin)"
"$h" watch "$r" cycle > /dev/null
assert_eq "H-096: the watch script runs no model session" "$claude_before" "$(wc -l < "$HO_FAKE_CLAUDE_LOG" | tr -d ' ')"
echo busy > "$FAKE_HTTP_STATE"
assert_eq "D22: a service answering 5xx still reads down" down "$("$h" watch "$r" outage-check --now)"

# ---- H-097 / D37-SESSIONS-3: back; the orchestrator's hook event is the marker ----
echo up > "$FAKE_HTTP_STATE"
"$h" watch "$r" outage-check --now > /dev/null
assert_eq "H-096: the service coming back is recorded once" 1 "$(events "$r" outage-end)"
sleep 1; hook "$r" orch PreToolUse
out=$("$h" watch "$r" back-check)
assert_contains "H-097: a hook event from the orchestrator after the outage marks it back" "$out" "is back"
assert_eq "D37-SESSIONS-3: an orchestrator that continued by itself gets no message" 0 "$(events "$r" back-message)"
# A second outage; this time no hook event comes: one message, then the event marks it back.
echo down > "$FAKE_HTTP_STATE"; "$h" watch "$r" outage-check --now > /dev/null
sleep 1; echo up > "$FAKE_HTTP_STATE"; "$h" watch "$r" outage-check --now > /dev/null
sleep 1
"$h" watch "$r" back-check > /dev/null
assert_eq "H-096: with no hook event one \"service is back\" message is sent" 1 "$(events "$r" back-message)"
sleep 1; hook "$r" orch PostToolUse
"$h" watch "$r" back-check > /dev/null
assert_eq "H-097: the first hook event after the message marks it back" 2 "$(events "$r" orchestrator-back)"
"$h" watch "$r" back-check > /dev/null
assert_eq "H-097: after the marker no more messages go out" 1 "$(events "$r" back-message)"
# home#460: while the orchestrator's account waits for a limit reset, no message is sent or counted.
lim() { printf '{"ts":"x","run":"%s","kind":"wait-%s","reason":"limit","account":"default","until":"%s","result":"reset"}\n' "$(basename "$r")" "$1" "$(( $(date +%s) + 600 ))" >> "$r/ledger.jsonl"; }
lim begin
echo down > "$FAKE_HTTP_STATE"; "$h" watch "$r" outage-check --now > /dev/null
sleep 1; echo up > "$FAKE_HTTP_STATE"; "$h" watch "$r" outage-check --now > /dev/null
for i in 1 2 3 4; do "$h" watch "$r" back-check > /dev/null 2>&1 || true; done
assert_eq "home#460: no back message during a limit wait" 1 "$(events "$r" back-message)"
assert_eq "home#460: and no restart of a live orchestrator" 0 "$(events "$r" orchestrator-restart)"
lim end
# Three messages at most; then the restart path.
echo down > "$FAKE_HTTP_STATE"; "$h" watch "$r" outage-check --now > /dev/null
sleep 1; echo up > "$FAKE_HTTP_STATE"; "$h" watch "$r" outage-check --now > /dev/null
for i in 1 2 3 4; do sleep 1; "$h" watch "$r" back-check > /dev/null 2>&1 || true; done
assert_eq "D22: the message repeats at most 3 times" 4 "$(events "$r" back-message)"
assert_eq "D37-SESSIONS-4: with no event after 3 messages the orchestrator is not back" 1 "$(events "$r" orchestrator-not-back)"
assert_eq "D37-SESSIONS-4: after 3 messages with no event the orchestrator is closed and resumed" 1 "$(events "$r" orchestrator-restart)"
assert_eq "D37-SESSIONS-4: the idle restart resumed the same session ID" "$(jq -r .session_id "$r/sessions/orch.json")" "$(jq -r .session_id "$r/sessions/$(jq -r 'select(.kind == "orchestrator-restart") | .name' "$r/ledger.jsonl").json")"

# ---- H-098 / D23: a dead orchestrator is restarted at most 3 times per hour ----
r=$("$h" run new)
orch "$r" boss
die "$r" boss
"$h" watch "$r" cycle > /dev/null 2>&1
assert_eq "D23: the watch script restarts a dead orchestrator" 1 "$(events "$r" orchestrator-restart)"
newest=$(jq -r 'select(.kind == "orchestrator-restart") | .name' "$r/ledger.jsonl" | tail -n 1)
assert_contains "D23: the restart resumes the session by its ID" "$(grep -F -- "--resume" "$HO_FAKE_CLAUDE_LOG" | tail -n 1)" "$(jq -r .session_id "$r/sessions/$newest.json")"
# home#186 (M6): a session resumed by its ID gets no new instruction, so the resumed orchestrator
# sat idle after "run resume". The watch script sends it one continue instruction.
assert_eq "M6: the resumed orchestrator gets a continue instruction" "$newest" \
  "$(jq -r 'select(.kind == "orchestrator-continue") | .name' "$r/ledger.jsonl" | head -n 1)"
# Here the fake session keeps no transcript, so delivery proves nothing and types nothing; the
# next cycles try again, at most HO_WATCH_CONTINUE_TRIES times in all.
HO_WATCH_CONTINUE_TRIES=2 "$h" watch "$r" cycle > /dev/null 2>&1 || true
HO_WATCH_CONTINUE_TRIES=2 "$h" watch "$r" cycle > /dev/null 2>&1 || true
assert_eq "M6: an instruction that was not delivered is tried again, within the limit" "1 2" \
  "$(jq -r --arg n "$newest" 'select(.kind == "orchestrator-continue" and .name == $n) | .try' "$r/ledger.jsonl" | tr '\n' ' ' | sed 's/ $//')"
assert_exit "D37-SESSIONS-4: a live orchestrator is left alone" 0 "$h" watch "$r" restart
assert_eq "D37-SESSIONS-4: the live check started nothing" 1 "$(events "$r" orchestrator-restart)"
for i in 1 2 3; do
  newest=$(jq -r 'select(.kind == "orchestrator-restart") | .name' "$r/ledger.jsonl" | tail -n 1)
  die "$r" "$newest"
  sleep 1
  "$h" watch "$r" restart > /dev/null 2>&1 || true
done
assert_eq "H-098: at most 3 restarts in an hour" 3 "$(events "$r" orchestrator-restart)"
# Only the cap's own line is counted: a continue instruction whose tries ran out above has its own.
down() { jq -s '[.[] | select(.kind == "owner-action" and .title == "orchestrator is down")] | length' "$r/ledger.jsonl"; }
assert_eq "D37-SESSIONS-4: the used-up cap writes one owner-action line" 1 "$(down)"
"$h" watch "$r" restart > /dev/null 2>&1 || true
assert_eq "D37-SESSIONS-4: the cap stays used up, with no second owner-action line" "3 1" "$(events "$r" orchestrator-restart) $(down)"

# ---- home#231: no resume of an ID from another runtime or of a start that failed ----
# A run started on Codex and resumed on Claude Code: the old ID does not exist in Claude Code.
r=$("$h" run new)
orch "$r" cx
die "$r" cx
jq '.runtime = "codex"' "$r/sessions/cx.json" > "$base/s.json" && mv "$base/s.json" "$r/sessions/cx.json"
cxsid=$(jq -r .session_id "$r/sessions/cx.json")
printf 'The engine is "/old/build/bin/harness".\n' > "$r/handoff.md"
"$h" watch "$r" restart > /dev/null 2>&1 || true
assert_eq "home#231: an ID from another runtime is not resumed" 0 "$(grep -F -- "--resume" "$HO_FAKE_CLAUDE_LOG" | grep -cF -- "$cxsid" || true)"
assert_eq "home#231: the skipped resume is recorded with its reason" 1 "$(jq -c 'select(.kind == "orchestrator-resume-skipped" and (.reason | test("ran on codex")))' "$r/ledger.jsonl" | wc -l | tr -d ' ')"
assert_eq "home#231: a new orchestrator starts from the handoff" "handoff 0" "$(jq -r 'select(.kind == "orchestrator-restart") | "\(.how) \(.rc)"' "$r/ledger.jsonl")"
assert_contains "home#231: the handoff names this engine again" "$(cat "$r/handoff.md")" "$h"
# A start that failed (the launcher gave up on every model) is not resumed again.
newest=$(jq -r 'select(.kind == "orchestrator-restart") | .name' "$r/ledger.jsonl" | tail -n 1)
die "$r" "$newest"
: > "$r/sessions/$newest.failed"
nsid=$(jq -r .session_id "$r/sessions/$newest.json")
sleep 1
"$h" watch "$r" restart > /dev/null 2>&1 || true
assert_eq "home#231: an ID whose start failed is not resumed" 0 "$(grep -F -- "--resume" "$HO_FAKE_CLAUDE_LOG" | grep -cF -- "$nsid" || true)"
assert_eq "home#231: the second restart also starts from the handoff" "handoff 0" "$(jq -r 'select(.kind == "orchestrator-restart") | "\(.how) \(.rc)"' "$r/ledger.jsonl" | tail -n 1)"
# A resume launch that fails at start keeps its record under the new name; the handoff launch
# that follows takes a name of its own instead of being refused as "already registered" (65).
newest=$(jq -r 'select(.kind == "orchestrator-restart") | .name' "$r/ledger.jsonl" | tail -n 1)
die "$r" "$newest"
sleep 1
HO_FAKE_CLAUDE_FAIL_RESUME=1 "$h" watch "$r" restart > /dev/null 2>&1 || true
last=$(jq -c 'select(.kind == "orchestrator-restart")' "$r/ledger.jsonl" | tail -n 1)
assert_eq "home#231: after a failed resume launch the handoff starts" "handoff 0" "$(printf '%s' "$last" | jq -r '"\(.how) \(.rc)"')"
assert_eq "home#231: the failed resume launch left its own record" 1 "$(jq -c 'select(.kind == "session-boot-failed")' "$r/ledger.jsonl" | wc -l | tr -d ' ')"
assert_eq "home#231: the handoff session has a name other than the failed launch's" yes \
  "$([ "$(printf '%s' "$last" | jq -r .name)" != "$(jq -r 'select(.kind == "session-boot-failed") | .name' "$r/ledger.jsonl" | tail -n 1)" ] && echo yes || echo no)"

# ---- D37-SESSIONS-4: a soft stop does not hold back the restart; a refused launch is deferred ----
r=$("$h" run new)
orch "$r" lead
die "$r" lead
"$h" state "$r" stop "testing a soft stop" > /dev/null
"$h" watch "$r" restart > /dev/null 2>&1 || true
assert_eq "D37-SESSIONS-4: during a soft stop the orchestrator is restarted as usual" "0" "$(jq -r 'select(.kind == "orchestrator-restart") | .rc' "$r/ledger.jsonl")"
# home#460: a hard stop ended the watch script in the middle of a restart; its lock stayed. The next
# restart takes it over at once. A lock whose holder lives is left alone.
started() { LC_ALL=C TZ=UTC ps -o lstart= -p "$1" | sed 's/^ *//; s/ *$//'; }
r=$("$h" run new)
orch "$r" lead1
die "$r" lead1
sleep 0 & ended=$!; wait "$ended"
mkdir -p "$r/watch/restart.lock"
printf '%s %s\n' "$$" "$(started "$$")" > "$r/watch/restart.lock/pid"
assert_contains "home#460: a restart that runs is left alone" "$("$h" watch "$r" restart 2>&1 || true)" "another restart is under way"
printf '%s x\n' "$ended" > "$r/watch/restart.lock/pid"
"$h" watch "$r" restart > /dev/null 2>&1 || true
assert_eq "home#460: the lock of an ended restart does not hold back the next one" 0 "$(jq -r 'select(.kind == "orchestrator-restart") | .rc' "$r/ledger.jsonl")"
assert_eq "home#460: the lock is gone after it" no "$([ -e "$r/watch/restart.lock" ] && echo yes || echo no)"
r=$("$h" run new)
orch "$r" lead2
die "$r" lead2
printf '{"ts":"x","run":"%s","kind":"outage-begin"}\n' "$(basename "$r")" >> "$r/ledger.jsonl"
"$h" watch "$r" restart > /dev/null 2>&1 || true
assert_eq "D22: nothing restarts during an outage" 0 "$(events "$r" orchestrator-restart)"

# ---- D32: the orchestrator and the context watcher check the watch script's process ----
jq '.watch.cycle_seconds = 1' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
r=$("$h" run new)
assert_exit "D32: with no watch script running, pid-check exits 1" 1 "$h" watch "$r" pid-check
"$h" watch "$r" loop --cycles 4 > /dev/null 2>&1 &
lp=$!
echo "$lp" >> "$base/extra.pids"
i=0; while [ ! -s "$r/watch/watch.pid" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
assert_exit "D32: while the watch script runs, pid-check exits 0" 0 "$h" watch "$r" pid-check
assert_exit "D32: a second watch script for the run is refused" 65 "$h" watch "$r" loop --cycles 1
wait "$lp" 2>/dev/null || true
assert_exit "D32: after the watch script ends, pid-check exits 1" 1 "$h" watch "$r" pid-check
# home#460: two that started at the same moment: the one that watch.pid does not name ends.
"$h" watch "$r" loop --cycles 60 > /dev/null 2>&1 &
lp=$!
echo "$lp" >> "$base/extra.pids"
i=0; while [ "$(cut -d' ' -f1 "$r/watch/watch.pid" 2>/dev/null)" != "$lp" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
printf '%s x\n' "$$" > "$r/watch/watch.pid"
assert_eq "home#460: a second watch script of one run ends by itself" yes "$(wait_gone "$lp" && echo yes || echo no)"
assert_eq "home#460: it leaves the record of the other one" "$$ x" "$(cat "$r/watch/watch.pid")"
rm -f "$r/watch/watch.pid"
assert_eq "D32: the plugin installs nothing into the operating system" "" "$(grep -lE 'launchctl|LaunchAgents' "$HO_PLUGIN_ROOT/lib/watch.sh" || true)"

# ---- H-138 / D42j: one wake assertion for the whole run, bound to the watch process ---------
# The fake caffeinate (tests/fake-bin) logs "<own pid> <arguments>"; with the hold it lives
# until the process it is bound to is gone, like the real one.
export HO_FAKE_CAFFEINATE_LOG="$base/caff.log" HO_FAKE_CAFFEINATE_HOLD=1
: > "$HO_FAKE_CAFFEINATE_LOG"
r=$("$h" run new)
"$h" watch "$r" loop --cycles 3 > /dev/null 2>&1 &
lp=$!
echo "$lp" >> "$base/extra.pids"
i=0; while [ ! -s "$r/watch/watch.pid" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
wpid=$(cut -d' ' -f1 "$r/watch/watch.pid" 2>/dev/null || true)
i=0; while [ ! -s "$HO_FAKE_CAFFEINATE_LOG" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
if [ "$(uname -s)" = Darwin ]; then
  assert_eq "H-138: the run holds exactly one wake assertion" 1 "$(wc -l < "$HO_FAKE_CAFFEINATE_LOG" | tr -d ' ')"
  assert_eq "H-138, D42j: it prevents idle sleep only and is bound to the watch process" "-i -w $wpid" \
    "$(cut -d' ' -f2- "$HO_FAKE_CAFFEINATE_LOG" | head -n 1)"
  cpid=$(cut -d' ' -f1 "$HO_FAKE_CAFFEINATE_LOG" | head -n 1)
  echo "$cpid" >> "$base/extra.pids"
  assert_eq "H-138: the assertion is held while the run's watch process lives" yes "$(alive "$cpid" && echo yes || echo no)"
  assert_eq "H-138: the run ledger records the assertion once" 1 "$(events "$r" keep-awake)"
  wait "$lp" 2>/dev/null || true
  assert_eq "H-138 (the run ends): the assertion ends with the watch process; nothing is left" yes \
    "$(wait_gone "$cpid" && echo yes || echo no)"
else
  wait "$lp" 2>/dev/null || true
  assert_eq "H-138: no wake assertion on a system without caffeinate" 0 "$(wc -l < "$HO_FAKE_CAFFEINATE_LOG" | tr -d ' ')"
fi
# A setting switches it off (keep_awake.run, on by default).
jq '.keep_awake.run = false' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
: > "$HO_FAKE_CAFFEINATE_LOG"
r=$("$h" run new)
"$h" watch "$r" loop --cycles 1 > /dev/null 2>&1 || true
assert_eq "H-138: keep_awake.run false holds no wake assertion" 0 "$(wc -l < "$HO_FAKE_CAFFEINATE_LOG" | tr -d ' ')"
jq 'del(.keep_awake)' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
unset HO_FAKE_CAFFEINATE_HOLD

# ---- A/B finding 5 (H-138 "the run ends or is stopped", H-087, D32): a hard stop ends the watch
# script and its wake assertion. A hard stop with a ticket in progress writes no run-end line, so
# the loop must end on the stop itself. The stop ends the loop and the assertion by the exact
# process IDs recorded at start (start time checked); a loop started after the hard stop exits at
# once and holds nothing. A soft stop keeps the loop until the run end it leads to (D32: the
# watch script still restarts a dead orchestrator while the stopped work finishes).
export HO_FAKE_CAFFEINATE_HOLD=1
: > "$HO_FAKE_CAFFEINATE_LOG"
jq '.watch.cycle_seconds = 30' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
r=$("$h" run new)
"$h" watch "$r" loop > /dev/null 2>&1 &
lp=$!
echo "$lp" >> "$base/extra.pids"
i=0; while [ ! -s "$r/watch/watch.pid" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
wpid=$(cut -d' ' -f1 "$r/watch/watch.pid" 2>/dev/null || true)
i=0; while [ ! -s "$HO_FAKE_CAFFEINATE_LOG" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
cpid=$(cut -d' ' -f1 "$HO_FAKE_CAFFEINATE_LOG" | head -n 1)
[ -z "$cpid" ] || echo "$cpid" >> "$base/extra.pids"
"$h" state "$r" stop --type soft:step "soft first" > /dev/null 2>&1 || true
sleep 1
assert_eq "A/B 5, D32: a soft stop with no run end leaves the watch script running" yes "$(alive "$wpid" && echo yes || echo no)"
"$h" state "$r" stop --type hard:now "hard stop with work in progress" > /dev/null 2>&1 || true
assert_eq "A/B 5: no run-end line was written (the case of the finding)" 0 "$(events "$r" run-end)"
assert_eq "A/B 5, H-087: the hard stop ends the watch script by its exact PID" yes "$(wait_gone "$wpid" && echo yes || echo no)"
if [ "$(uname -s)" = Darwin ]; then
  assert_eq "A/B 5, H-138: the hard stop releases the run's wake assertion" yes "$(wait_gone "$cpid" && echo yes || echo no)"
fi
assert_exit "A/B 5: after the hard stop, pid-check exits 1" 1 "$h" watch "$r" pid-check
: > "$HO_FAKE_CAFFEINATE_LOG"
"$h" watch "$r" loop --cycles 2 > /dev/null 2>&1 || true
assert_eq "A/B 5, D32: a loop started after a hard stop holds no wake assertion" 0 "$(wc -l < "$HO_FAKE_CAFFEINATE_LOG" | tr -d ' ')"
unset HO_FAKE_CAFFEINATE_HOLD

# ---- A/B finding 4 (D37-LIFECYCLE-3, D42g): at the run end the watch script retries a held close
# of the orchestrator or the context watcher itself, a bounded number of times, because the
# orchestrator that runs the lifecycle checks may already be closed. A held close (exit 1) is
# retried; once the screen proves the session idle, the close goes through.
jq '.watch.cycle_seconds = 1' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
r=$("$h" run new)
run=$r
"$h" session "$r" launch --role watcher --name watcher --cwd "$proj/src" --prompt "$base/prompt.md" > /dev/null
fo="$HO_FAKE_TERM_DIR/$(printf '%s' "$(rec watcher .handle "$r")" | tr -c 'A-Za-z0-9-' '_').out"
i=0; while [ ! -s "$fo" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
wp=$(rec watcher .pid "$r")
rule="────────────────────"
printf 'Thinking (esc to interrupt)\n%s\n\033[39m> \n%s\n' "$rule" "$rule" > "$fo"
jq -cn --arg run "$(basename "$r")" '{ts: (now | todate), run: $run, kind: "run-end", reason: "all-done"}' >> "$r/ledger.jsonl"
"$h" watch "$r" loop > "$base/endloop.out" 2>&1 &
lp=$!
echo "$lp" >> "$base/extra.pids"
i=0; while [ "$(jq -c 'select(.kind == "session-close-held" and .name == "watcher")' "$r/ledger.jsonl" | wc -l | tr -d ' ')" -lt 1 ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
assert_eq "A/B 4: the busy watcher's close at the run end is held first" yes "$([ "$i" -lt 100 ] && echo yes || echo no)"
printf '%s\n\033[39m> \n%s\n' "$rule" "$rule" > "$fo"
i=0; while alive "$lp" && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
assert_eq "A/B 4: the retry closes the watcher once its screen is idle" closed "$(rec watcher .status "$r")"
assert_eq "A/B 4: its process has ended" yes "$(wait_gone "$wp" && echo yes || echo no)"
assert_eq "A/B 4: the watch script ends after the retries" no "$(alive "$lp" && echo yes || echo no)"

# ---- close once (A/B run 3 of 1.0.1): at the run end another close of the watcher is under way
# (its close lock names a live closer). The watch script's pass types nothing and reads "closing";
# it tries again, so the session still closes once that other closer is gone, whatever it did.
r=$("$h" run new)
run=$r
"$h" session "$r" launch --role watcher --name watcher --cwd "$proj/src" --prompt "$base/prompt.md" > /dev/null
fo="$HO_FAKE_TERM_DIR/$(printf '%s' "$(rec watcher .handle "$r")" | tr -c 'A-Za-z0-9-' '_').out"
i=0; while [ ! -s "$fo" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
wp=$(rec watcher .pid "$r")
sleep 300 & sp=$!
echo "$sp" >> "$base/extra.pids"
mkdir "$r/sessions/watcher.close.lock"
printf '%s %s\n' "$sp" "$(LC_ALL=C TZ=UTC ps -o lstart= -p "$sp" | sed 's/^ *//; s/ *$//')" > "$r/sessions/watcher.close.lock/pid"
jq -cn --arg run "$(basename "$r")" '{ts: (now | todate), run: $run, kind: "run-end", reason: "all-done"}' >> "$r/ledger.jsonl"
"$h" watch "$r" loop > /dev/null 2>&1 &
lp=$!
echo "$lp" >> "$base/extra.pids"
i=0; while [ "$(events "$r" close-in-progress)" -lt 1 ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
assert_eq "close once: the watch script's pass finds the watcher's close under way and types nothing" "yes 0" \
  "$([ "$i" -lt 100 ] && echo yes || echo no) $(calls | grep -c -E "send-text $(rec watcher .handle "$r") /exit$" || true)"
ho_test_kill "$sp"
i=0; while alive "$lp" && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
assert_eq "close once: a later pass closes the watcher once the other closer is gone" closed "$(rec watcher .status "$r")"
assert_eq "close once: its process has ended, the exit command typed once" "yes 1" \
  "$(wait_gone "$wp" && echo yes || echo no) $(calls | grep -c -E "send-text $(rec watcher .handle "$r") /exit$" || true)"

# ---- A/B finding 5, the loop's own check: a hard stop recorded while the loop runs (its process
# not ended by the stop verb) ends the loop at the next cycle; a loop does not start while a hard
# stop is in force (exit 75); after a resume it starts again.
r=$("$h" run new)
"$h" watch "$r" loop > /dev/null 2>&1 &
lp=$!
echo "$lp" >> "$base/extra.pids"
i=0; while [ ! -s "$r/watch/watch.pid" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
jq -cn --arg run "$(basename "$r")" '{ts: (now | todate), run: $run, kind: "stop", source: "verb", type: "hard:now", tickets: "all", stop_id: "stop-0000aaaa", reason: "t"}' >> "$r/ledger.jsonl"
i=0; while alive "$lp" && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
assert_eq "A/B 5: a hard stop in force ends the running loop by itself" no "$(alive "$lp" && echo yes || echo no)"
assert_exit "A/B 5, D32: a loop does not start while a hard stop is in force (75)" 75 "$h" watch "$r" loop --cycles 1
"$h" state "$r" resume > /dev/null
assert_exit "A/B 5, D32: after a resume the loop starts again" 0 "$h" watch "$r" loop --cycles 1

# ---- H-082, D80: with on_only_review at its default end, the run end that the lifecycle check
# writes when only review tickets are left ends the watch loop and the run's wake assertion; the
# orchestrator and the context watcher close with every other session of the run.
export HO_FAKE_CAFFEINATE_HOLD=1
: > "$HO_FAKE_CAFFEINATE_LOG"
jq '.watch.cycle_seconds = 1' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
r=$("$h" run new)
export HO_TICKETS_SOURCE=local HO_TICKETS_DIR="$base/tk-review"
printf '## Outcome\nx\n## Scope\nx\n## Acceptance criteria\nx\n' > "$base/body.md"
"$h" tickets add "t-review" "$base/body.md" needs-review > /dev/null
orch "$r" orch
"$h" session "$r" launch --role watcher --name watcher --cwd "$proj/src" --prompt "$base/prompt.md" > /dev/null
po=$(rec orch .pid "$r") pw=$(rec watcher .pid "$r")
"$h" watch "$r" loop > /dev/null 2>&1 &
lp=$!
echo "$lp" >> "$base/extra.pids"
i=0; while [ ! -s "$r/watch/watch.pid" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
i=0; while [ ! -s "$HO_FAKE_CAFFEINATE_LOG" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
cpid=$(cut -d' ' -f1 "$HO_FAKE_CAFFEINATE_LOG" | head -n 1)
[ -z "$cpid" ] || echo "$cpid" >> "$base/extra.pids"
assert_eq "H-082, D80: only review tickets left with the default setting ends the run" end \
  "$(o=$("$h" lifecycle "$r" check 2>/dev/null); printf '%s\n' "$o" | head -n 1)"
i=0; while alive "$lp" && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
assert_eq "H-082, D80: that run end ends the watch loop" no "$(alive "$lp" && echo yes || echo no)"
if [ "$(uname -s)" = Darwin ]; then
  assert_eq "H-082, D80, H-138: and the run's wake assertion" yes "$(wait_gone "$cpid" && echo yes || echo no)"
fi
assert_eq "H-082, D80: the orchestrator and the context watcher close" "yes yes" \
  "$(wait_gone "$po" && echo yes || echo no) $(wait_gone "$pw" && echo yes || echo no)"
unset HO_FAKE_CAFFEINATE_HOLD HO_TICKETS_SOURCE HO_TICKETS_DIR

# ---- home#186 (item G): a fresh run and a fresh user folder: no "No such file" noise ----------
# The loop removes its own watch.pid before its end reads the PID files, and a fresh user folder
# has no awake/ folder: a read of a missing file must stay silent (bash reports a failed "<"
# before a later "2>/dev/null" applies).
fu="$base/fresh-user"; mkdir -p "$fu"; cp "$user/config.json" "$fu/config.json"
rf=$(HO_USER_DIR=$fu "$h" run new)
FAKE_HTTP_STATE="$base/http-up"; printf 'up\n' > "$FAKE_HTTP_STATE"
err=$(HO_USER_DIR=$fu "$h" watch "$rf" loop --cycles 1 2>&1 >/dev/null || true)
assert_eq "item G: one loop on a fresh run and user folder writes no missing-file error" "" "$(printf '%s\n' "$err" | grep 'No such file' || true)"
assert_eq "item G: the loop removed its PID file at its end" no "$([ -e "$rf/watch/watch.pid" ] && echo yes || echo no)"
