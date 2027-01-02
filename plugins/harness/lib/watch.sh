# shellcheck shell=bash
# The watch script: outage monitor and dead-orchestrator restart (H-095, H-096, H-097, H-098;
# design D22, D23, D32, D37-SESSIONS-3, D37-SESSIONS-4). It runs no model session: it makes
# plain HTTP checks, reads files and calls the engine's own verbs.
#
# Outage monitor (D22): two plain HTTP checks, the service and the internet (URLs from the
# runtime profile's outage block, or watch.service_url and watch.internet_url). The service is
# up when it answers with a status below 500; the internet is up when it answers at all. Every
# watch.up_seconds (300) while up, every watch.down_seconds (60) while down. A change is one
# ledger line (outage-begin with what failed, outage-end) and opens or closes a wait
# (wait-begin/wait-end reason outage), which stops the D21 attempt clock (lib/recover.sh).
# While an outage is open, "session deliver" sends nothing and "session launch" starts nothing
# (exit 76). The last value is in <run>/watch/state.json.
#
# Back (D37-SESSIONS-3, H-097): after the outage ends, the monitor looks at the orchestrator.
# If its last turn ended with an API error (a StopFailure hook line), the "service is back"
# message goes out at once. Otherwise the monitor waits watch.back_wait_seconds (120) for a hook
# event from the orchestrator: that event is the "I am back" marker, and no message is sent.
# With no event the message is sent, at most 3 times, 120 s apart; after the third with no
# event the restart below applies to the live, idle orchestrator. The monitor never writes to a
# worker.
#
# Restart (D23, D37-SESSIONS-4): "watch <run> restart" takes one lock and reads the recorded
# orchestrator first. A live orchestrator is left alone (unless --idle, the case above, where it
# is first closed the normal way; if it does not close it is not resumed). A dead one is
# resumed by its ID; if that fails, a new session starts with <run>/handoff.md when it exists. It
# starts from there at once when the run ended and was opened again since the session's launch, or
# when a headless turn ended without one "run tick" (issue #309): a resume would end the same way.
# At most watch.restarts_per_hour (3) restarts in any hour, counted in the run ledger, shared by
# every caller. With the cap used up: one owner-action line and one orchestrator-down event in
# that hour, and nothing restarts until the hour has passed or the next run or resume. Nothing
# restarts during an outage or after the run ended.
#
# Headless (session.mode headless): an orchestrator that runs through the runtime's
# non-interactive command ends when its turn ends. A turn that ended cleanly (exit 0, no limit
# hit) while the run goes on is continued the same restart way, by its ID with the continue
# prompt (lib/sessions.sh), recorded with after "turn-end": such continues do not use the
# hourly restart cap, but have their own, watch.continues_per_hour (6); past it a turn end
# counts as a restart. A turn that failed is a restart as before, and nothing restarts during a
# limit wait. Each cycle also starts the next turn of a headless session whose instructions wait
# in its queue (lib/deliver.sh ho_deliver_queue_drain), before the orchestrator is looked at.
#
# Supervision (D87, home#477): no model session watches the orchestrator. A session that asked every
# 2 minutes whether it lives used more tokens than the lead itself and never restarted anything; this
# script asks the same every cycle for nothing. It does two more things:
#   - Quiet: an orchestrator whose process lives, but which ran no tick and wrote no hook event for
#     watch.orchestrator_quiet_minutes (15), gets the messages and then the restart of "Back" above.
#   - Handover: a tick that finds the orchestrator's context over watch.orchestrator_context_tokens
#     marks it (<name>.handover); once its turn ended, a fresh one starts from the handoff file.
# "watch <run> loop" writes <run>/watch/watch.pid ("<pid> <start time>"). The orchestrator's tick
# calls "watch <run> pid-check" (0 alive, 1 not) and starts the loop again when it is not running;
# "watch <run> guard" runs the loop as its child and starts it again when a signal ended it, so the
# loop also comes back while no orchestrator lives. Nothing is installed into the operating system.
#
# Exit codes: 64 usage, 65 refused, 73 the restart cap is used up, 75 the run ended.

HO_EXIT_OUTAGE=76

ho_watch_dir() { printf '%s/watch\n' "$HO_RUN_DIR"; }

# ho_watch_outage_open: 0 while the newest outage line is an outage-begin.
ho_watch_outage_open() {
  [ -f "$HO_RUN_DIR/ledger.jsonl" ] || return 1
  [ "$(grep -F '"kind":"outage-' "$HO_RUN_DIR/ledger.jsonl" 2>/dev/null | tail -n 1 | jq -r '.kind' 2>/dev/null)" = outage-begin ]
}

ho_watch_state() {
  local f s
  f="$(ho_watch_dir)/state.json"
  s=$(jq -c 'select(type == "object")' "$f" 2>/dev/null) || s=""
  [ -n "$s" ] || s='{"state":"up","last_check":0,"back":{"phase":"none"}}'
  printf '%s\n' "$s"
}
ho_watch_save() { mkdir -p "$(ho_watch_dir)" && printf '%s\n' "$1" | ho_atomic_write "$(ho_watch_dir)/state.json"; }

# ho_watch_url <service|internet>: the URL for one check.
ho_watch_url() {
  local v profile
  v=$(ho_cfg ".watch.${1}_url" '') || return 78
  if [ -z "$v" ]; then
    profile=$(ho_runtime_profile 2>/dev/null) || profile=""
    [ -n "$profile" ] && v=$(jq -r --arg k "$1" '.outage[$k + "_url"] // ""' "$profile" 2>/dev/null)
  fi
  case $v in https://* | http://*) printf '%s\n' "$v" ;; *) return 1 ;; esac
}

# ho_watch_http <url>: the HTTP status code, or 000 when nothing answered.
ho_watch_http() {
  local code
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -- "$1" 2>/dev/null) || code=000
  case $code in [0-9][0-9][0-9]) ;; *) code=000 ;; esac
  printf '%s\n' "$code"
}

# watch <run> outage-check [--now]: one check when it is due; prints the state.
ho_watch_outage_check() {
  local now s due svc net sc nc up=1 what=""
  now=$(date +%s)
  s=$(ho_watch_state)
  if [ "${1-}" != --now ]; then
    due=$(jq -r '.next_check // 0' <<<"$s")
    [ "$now" -ge "$due" ] || { jq -r '.state' <<<"$s"; return 0; }
  fi
  svc=$(ho_watch_url service) || svc=""
  net=$(ho_watch_url internet) || net=""
  sc=-; nc=-
  if [ -n "$svc" ]; then sc=$(ho_watch_http "$svc"); [ "$sc" != 000 ] && [ "$sc" -lt 500 ] || { up=0; what="service $sc"; }; fi
  if [ -n "$net" ]; then nc=$(ho_watch_http "$net"); [ "$nc" != 000 ] || { up=0; what="${what:+$what, }internet"; }; fi
  if [ "$up" -eq 0 ] && ! ho_watch_outage_open; then
    ho_ledger_append outage-begin failed "$what"
    ho_ledger_append wait-begin reason outage
    s=$(jq -c '.back = {phase: "none"}' <<<"$s")
  elif [ "$up" -eq 1 ] && ho_watch_outage_open; then
    ho_ledger_append outage-end
    ho_ledger_append wait-end reason outage result back
    s=$(jq -c --argjson now "$now" '.back = {phase: "waiting", since: $now, sent: 0, last_sent: 0}' <<<"$s")
  fi
  local st=up interval
  [ "$up" -eq 1 ] || st=down
  if [ "$st" = up ]; then interval=$(ho_cfg_int '.watch.up_seconds' 300); else interval=$(ho_cfg_int '.watch.down_seconds' 60); fi
  s=$(jq -c --arg st "$st" --argjson now "$now" --argjson i "$interval" --arg sc "$sc" --arg nc "$nc" \
    '.state = $st | .last_check = $now | .next_check = ($now + $i) | .interval = $i | .service = $sc | .internet = $nc' <<<"$s")
  ho_watch_save "$s"
  echo "$st"
}

# ho_watch_orch: the newest orchestrator record of the run (ho_session_newest_of: a restart in the
# same second as its predecessor has the same .created; the open record wins the tie).
ho_watch_orch() {
  local best
  best=$(ho_sess_q 'select(type == "object" and .role == "orchestrator") | input_filename' | ho_session_newest_of)
  [ -n "$best" ] && printf '%s\n' "$best"
}

ho_watch_h() { HO_PROJECT_DIR=$HO_PROJECT_DIR "$HO_ROOT/bin/harness" "$@"; }

# ho_watch_hook_after <session-id> <epoch>: 0 when the session wrote a hook event other than a
# StopFailure after that time (the "I am back" marker).
ho_watch_hook_after() {
  local log
  log=$(ho_live_hook_log)
  [ -f "$log" ] || return 1
  { grep -F -- "\"$1\"" "$log" 2>/dev/null || true; } | jq -R -s -e --arg sid "$1" --argjson t "$2" '
    [split("\n")[] | select(length > 0) | (try fromjson catch null)
      | select(type == "object" and .session_id == $sid and (.t | type) == "number" and .t > $t and .event != "StopFailure")] | length > 0' >/dev/null 2>&1
}

# ho_watch_stop_error <session-id>: 0 when the session's last hook event is a StopFailure.
ho_watch_stop_error() {
  local log
  log=$(ho_live_hook_log)
  [ -f "$log" ] || return 1
  [ "$({ grep -F -- "\"$1\"" "$log" 2>/dev/null || true; } | jq -R -r --arg sid "$1" '(try fromjson catch null) | select(type == "object" and .session_id == $sid) | .event' 2>/dev/null | tail -n 1)" = StopFailure ]
}

HO_WATCH_BACK_TEXT="The service is back after an outage. Continue the run from where you stopped."
HO_WATCH_QUIET_TEXT="The run is still open, and no tick ran for some time. Continue the run loop now: run tick, then wait, as your instructions say."

# watch <run> back-check: the "service is back" steps after an outage (D37-SESSIONS-3).
ho_watch_back_check() {
  local s now rec sid name phase since sent last wait max ref
  s=$(ho_watch_state)
  phase=$(jq -r '.back.phase // "none"' <<<"$s")
  [ "$phase" = waiting ] || return 0
  ho_watch_outage_open && return 0
  rec=$(ho_watch_orch) || { ho_watch_save "$(jq -c '.back.phase = "none"' <<<"$s")"; return 0; }
  sid=$(jq -r '.session_id // ""' "$rec"); name=$(jq -r .name "$rec")
  now=$(date +%s)
  since=$(jq -r .back.since <<<"$s"); sent=$(jq -r .back.sent <<<"$s"); last=$(jq -r .back.last_sent <<<"$s")
  wait=$(ho_cfg_int '.watch.back_wait_seconds' 120); max=3
  ref=$since; [ "$last" -gt "$ref" ] && ref=$last
  if ho_watch_hook_after "$sid" "$ref"; then
    ho_ledger_append orchestrator-back name "$name" messages "$sent"
    ho_watch_save "$(jq -c '.back.phase = "none"' <<<"$s")"
    echo "orchestrator $name is back"
    return 0
  fi
  local due=0
  if [ "$sent" -eq 0 ]; then
    { ho_watch_stop_error "$sid" || [ $((now - since)) -ge "$wait" ]; } && due=1
  elif [ "$sent" -lt "$max" ] && [ $((now - last)) -ge "$wait" ]; then
    due=1
  elif [ "$sent" -ge "$max" ] && [ $((now - last)) -ge "$wait" ]; then
    ho_watch_save "$(jq -c '.back.phase = "none"' <<<"$s")"
    ho_ledger_append orchestrator-not-back name "$name" messages "$sent"
    echo "orchestrator $name did not come back after $sent messages; restarting"
    ho_watch_restart --idle
    return 0
  fi
  [ "$due" -eq 1 ] || return 0
  # A limit wait of its account refuses every message; the wait has its own continue after the reset.
  # A wait that is over ends here first, or it would read as neither waiting nor due for its continue.
  ho_limits_end_due || true
  ! ho_limits_wait_active "$(ho_limits_session_account "$name")" >/dev/null && ! ho_limits_pending "$name" || return 0
  sent=$((sent + 1))
  ho_watch_save "$(jq -c --argjson n "$sent" --argjson now "$now" '.back.sent = $n | .back.last_sent = $now' <<<"$s")"
  local rc=0
  local text=$HO_WATCH_BACK_TEXT why
  why=$(jq -r '.back.why // "outage"' <<<"$s")
  [ "$why" = outage ] || text=$HO_WATCH_QUIET_TEXT
  ho_watch_h session "$HO_RUN_DIR" deliver "$name" --text "$text" --id "back-$now-$sent" >/dev/null 2>&1 || rc=$?
  ho_ledger_append back-message name "$name" n "$sent" rc "$rc" why "$why"
  echo "$why: message $sent to $name (rc $rc)"
}

# ho_watch_wake <why>: start the steps of ho_watch_back_check (an event within the wait, at most 3
# messages, the restart) for a reason other than an outage.
ho_watch_wake() {
  ho_watch_save "$(ho_watch_state | jq -c --arg w "$1" --argjson now "$(date +%s)" '.back = {phase: "waiting", since: $now, sent: 0, last_sent: 0, why: $w}')"
}

# ho_watch_quiet_check <orchestrator record>: home#477. The process lives, yet no tick began, no hook
# event came and no tick runs now for watch.orchestrator_quiet_minutes (15; 0 switches it off): its turn
# ended or hangs. Nothing is judged from missing facts (no hook log), and a permission prompt and a limit
# wait have their own paths. A sleep of the machine looks the same at first; the wait for an event
# before the first message covers it.
ho_watch_quiet_check() {
  local rec=$1 n min st age held pid
  min=$(ho_cfg_int '.watch.orchestrator_quiet_minutes' 15)
  [ "$min" -gt 0 ] || return 0
  n=$(basename "$rec" .json)
  [ -z "$(find "$rec" "$HO_RUN_DIR/sessions/$n.ticked" -mmin "-$min" 2>/dev/null)" ] || return 0
  held=$(cat "$HO_RUN_DIR/orch/.tick.lock/pid" 2>/dev/null) || held=""
  pid=${held%% *}
  case $pid in '' | *[!0-9]*) ;; *) [ "$(ho_proc_start "$pid")" != "${held#* }" ] || return 0 ;; esac
  ! ho_limits_wait_active "$(ho_limits_session_account "$n")" >/dev/null && ! ho_limits_pending "$n" || return 0
  st=$(ho_watch_h session "$HO_RUN_DIR" status "$n" 2>/dev/null < /dev/null) || return 0
  age=$(jq -r 'select(.liveness == "working" and .hooks.state == "present" and .hooks.permission_since == null)
    | .hooks.last_event_age_seconds // empty | floor' <<<"$st" 2>/dev/null) || age=""
  [ -n "$age" ] && [ "$age" -ge $((min * 60)) ] || return 0
  # A round that ended with a held close is not repeated for an hour, unless an event came since.
  ! ho_watch_state | jq -e --arg n "$n" --argjson now "$(date +%s)" --argjson age "$age" \
    '.quiet_held | .name == $n and .t > $now - 3600 and .t >= $now - $age' >/dev/null 2>&1 || return 0
  ho_ledger_append orchestrator-quiet name "$n" seconds "$age" last_event "$(jq -r '.hooks.last_event // ""' <<<"$st")"
  ho_watch_wake quiet
  echo "orchestrator $n is quiet for $((age / 60)) min"
}

# ho_watch_handover <name>: replace an orchestrator that a tick marked for a handover (its context is over
# the set size), once its turn ended. 1 when there is nothing to replace yet: a turn that hangs or broke
# off after the mark is for the quiet check.
ho_watch_handover() {
  [ -e "$HO_RUN_DIR/sessions/$1.handover" ] || return 1
  [ "$(ho_watch_h session "$HO_RUN_DIR" status "$1" 2>/dev/null < /dev/null | jq -r '.activity // ""' 2>/dev/null)" = idle ] || return 1
  ho_watch_restart --idle --context || true
}

# ho_watch_restarts_last_hour: restarts recorded in the last hour. The one restart after a limit
# reset is not counted.
ho_watch_restarts_last_hour() {
  ho_ledger_events | jq -s --argjson now "$(date +%s)" \
    '[.[] | select(.kind == "orchestrator-restart" and ((.after // "") | IN("limit", "turn-end", "context") | not)) | (.ts | try fromdateiso8601 catch 0) | select(. > $now - 3600)] | length'
}

# ho_watch_continues_last_hour: headless turn-end continues recorded in the last hour.
ho_watch_continues_last_hour() {
  ho_ledger_events | jq -s --argjson now "$(date +%s)" \
    '[.[] | select(.kind == "orchestrator-restart" and .after == "turn-end") | (.ts | try fromdateiso8601 catch 0) | select(. > $now - 3600)] | length'
}

# ho_watch_turn_ended <record>: 0 when the record is a headless session whose turn ended cleanly:
# exit code 0 and no limit hit in its files.
ho_watch_turn_ended() {
  [ "$(jq -r '.headless // false' "$1" 2>/dev/null)" = true ] || return 1
  [ "$(head -n 1 "${1%.json}.exit" 2>/dev/null | tr -d ' \r')" = 0 ] || return 1
  ! ho_limits_session_hit "$(jq -r .name "$1")" >/dev/null 2>&1
}

# ho_watch_limit_files <record>: 0 when the session's runtime says a hit limit in its own files
# (runtime data limit_hit). Only then does the restart hold back during a limit wait and restart
# once after it (C2); for any other runtime the restart works as before.
ho_watch_limit_files() {
  local p
  p=$(ho_rt_file "$(jq -r '.runtime // ""' "$1" 2>/dev/null)" 2>/dev/null) || return 1
  jq -e --arg m "$(jq -r '.mode // "interactive"' "$1" 2>/dev/null)" '.limit_hit | type == "object" and (.modes == null or (.modes | index([$m]) != null))' "$p" >/dev/null 2>&1
}

# ho_watch_limit_restart_due <orchestrator record>: 0 when the orchestrator died before the newest
# limit wait of its account ended with the reset, and no restart after that reset was made yet
# (C2 of the 1.0.4 evaluation): that one restart does not count against the hourly cap. A wait a
# STOP ended gives none.
ho_watch_limit_restart_due() {
  local rec=$1 a dead
  ho_watch_limit_files "$rec" || return 1
  a=$(ho_limits_session_account "$(jq -r .name "$rec")")
  dead=$(jq -r '.dead_at // ""' "$rec" 2>/dev/null) || dead=""
  ho_ledger_events | jq -se --arg a "$a" --arg dead "$dead" "$HO_LIMITS_JQ"'
    [.[] | select((.kind == "wait-end" and .reason == "limit" and of($a)) or (.kind == "orchestrator-restart" and .after == "limit"))]
    | last | . != null and .kind == "wait-end" and .result == "reset" and ($dead == "" or $dead <= .ts)' >/dev/null 2>&1
}

# ho_watch_unlock <lock>: free the restart lock while it is this process's own.
ho_watch_unlock() {
  local held=""
  read -r held _ 2>/dev/null < "$1/pid" || true
  [ "$held" != "$$" ] || rm -rf "$1"
}

# watch <run> restart [--idle] [--after-limit]: the one restart command (D23, D37-SESSIONS-4).
# For an orchestrator whose runtime says a hit limit in its files (ho_watch_limit_files): while a
# limit wait of its account holds, nothing is restarted and nothing is written (C2). --after-limit is the one restart after the
# reset: it skips the hourly cap and is recorded with after "limit".
ho_watch_restart() {
  local idle=0 after="" turn=0 lock held rec name live sid cwd cap n rc=0 how=resume new u base nort ort
  while [ $# -gt 0 ]; do
    case $1 in --idle) idle=1 ;; --after-limit) after=limit ;; --turn-end) after=turn-end turn=1 ;; --context) after=context ;; esac
    shift
  done
  ho_run_ended && { echo "harness: the run has ended; the orchestrator is not restarted" >&2; return 75; }
  ho_watch_outage_open && { echo "the service is down; no restart during an outage"; return 0; }
  mkdir -p "$(ho_watch_dir)"
  lock="$(ho_watch_dir)/restart.lock"
  # The lock names its holder. A hard stop ends the watch script with TERM, also in the middle of a
  # restart; the lock that stayed then refused the restart of the next resume (home#460).
  if ! mkdir "$lock" 2>/dev/null; then
    held=$(cat "$lock/pid" 2>/dev/null) || held=""
    ho_session_close_holder_live "$held" || ho_ledger_takeover "$lock" "$held" || true
    mkdir "$lock" 2>/dev/null || { echo "another restart is under way"; return 0; }
  fi
  printf '%s %s\n' "$$" "$(ho_proc_start "$$")" > "$lock/pid"
  # The trap fires once: it would run again when the callers return, on a lock that is then another's.
  # shellcheck disable=SC2064
  trap "ho_watch_unlock '$lock'; trap - RETURN" RETURN
  rec=$(ho_watch_orch) || { echo "harness: the run has no orchestrator record" >&2; return 65; }
  name=$(jq -r .name "$rec"); sid=$(jq -r '.session_id // ""' "$rec"); cwd=$(jq -r '.cwd // ""' "$rec")
  if ho_watch_limit_files "$rec" && u=$(ho_limits_wait_active "$(ho_limits_session_account "$name")"); then
    echo "orchestrator $name waits for the limit reset at $(jq -rn --argjson u "$u" '$u | todate'); not restarted"
    return 0
  fi
  live=$(ho_watch_h session "$HO_RUN_DIR" status "$name" 2>/dev/null | jq -r '.liveness // "unknown"') || live=unknown
  case $live in
    working | starting) [ "$idle" -eq 1 ] || { echo "orchestrator $name is alive; nothing to do"; return 0; } ;;
    dead | closed) ;;
    *) echo "orchestrator $name reads $live; not restarted"; return 0 ;;
  esac
  # A headless turn end past its own hourly cap counts as a restart.
  if [ "$after" = turn-end ] && [ "$(ho_watch_continues_last_hour)" -ge "$(ho_cfg_int '.watch.continues_per_hour' 6)" ]; then after=""; fi
  cap=$(ho_cfg_int '.watch.restarts_per_hour' 3)
  n=$(ho_watch_restarts_last_hour)
  if [ -z "$after" ] && [ "$n" -ge "$cap" ]; then
    if [ "$(ho_ledger_events | jq -s --argjson now "$(date +%s)" '[.[] | select(.kind == "orchestrator-down") | (.ts | try fromdateiso8601 catch 0) | select(. > $now - 3600)] | length')" -eq 0 ]; then
      ho_ledger_append orchestrator-down name "$name" restarts "$n"
      ho_ledger_append owner-action title "orchestrator is down" \
        why "it was restarted $n times in the last hour, the most the harness does" \
        command "harness:resume" verify "the orchestrator session runs again"
    fi
    echo "harness: the restart cap ($cap per hour) is used up; the orchestrator is not restarted" >&2
    return 73
  fi
  if [ "$idle" -eq 1 ] && [ "$live" != dead ] && [ "$live" != closed ]; then
    ho_watch_h session "$HO_RUN_DIR" close "$name" >/dev/null 2>&1 || true
    live=$(ho_watch_h session "$HO_RUN_DIR" status "$name" 2>/dev/null | jq -r '.liveness // "unknown"') || live=unknown
    case $live in dead | closed) ;; *)
      ho_ledger_append orchestrator-restart-failed name "$name" reason "the old process did not close"
      if [ "$after" = context ]; then
        # For example a person's text in its input line. It goes on with its large context; no tick
        # asks for the handover again for an hour.
        mv -f "$HO_RUN_DIR/sessions/$name.handover" "$HO_RUN_DIR/sessions/$name.handover-failed" 2>/dev/null || true
        ho_watch_wake handover-failed
      else ho_watch_save "$(ho_watch_state | jq -c --arg n "$name" --argjson now "$(date +%s)" '.quiet_held = {name: $n, t: $now}')"
      fi
      if [ "$after" != context ] && [ "$(ho_ledger_events | jq -s --argjson now "$(date +%s)" '[.[] | select(.kind == "owner-action" and .title == "the orchestrator does not answer and did not close") | (.ts | try fromdateiso8601 catch 0) | select(. > $now - 3600)] | length')" -eq 0 ]; then
        ho_ledger_append owner-action title "the orchestrator does not answer and did not close" \
          why "session $name took none of the messages and its close was held, so it cannot be restarted" \
          command "harness session $HO_RUN_DIR status $name" verify "after its terminal is closed the watch script starts it again"
      fi
      echo "harness: orchestrator $name did not close; it is not resumed" >&2
      return 65 ;;
    esac
  fi
  ho_watch_h session "$HO_RUN_DIR" close "$name" >/dev/null 2>&1 || true
  base="$(printf '%s' "$name" | sed -E 's/-r[0-9]+$//')"
  new="$base-r$(date +%s)"
  # home#231: a session ID is resumed only on the runtime it ran on, and only when its last
  # start did not fail. After a runtime switch (a run started on one runtime, resumed on another)
  # the old ID does not exist in the new runtime, and a start that failed fails again: the
  # restart went round its hourly cap and the run stopped with no orchestrator.
  # A headless turn that ended and a session after a usage limit are resumed as before.
  nort=$(ho_cfg '.runtime.main' '' 2>/dev/null) || nort=""
  ort=$(jq -r '.runtime // ""' "$rec")
  if ! ho_session_uuid_ok "$sid" 2>/dev/null; then rc=65
  elif [ -n "$nort" ] && [ -n "$ort" ] && [ "$ort" != "$nort" ]; then
    rc=65; ho_ledger_append orchestrator-resume-skipped name "$name" session_id "$sid" \
      reason "it ran on $ort; the orchestrator now runs on $nort"
  elif [ -z "$after" ] && [ "$(jq -r '.headless // false' "$rec")" != true ] \
    && { [ -e "$HO_RUN_DIR/sessions/$name.failed" ] || [ "$(jq -r '.status // ""' "$rec")" = boot-failed ]; }; then
    rc=65; ho_ledger_append orchestrator-resume-skipped name "$name" session_id "$sid" reason "its last start failed"
  elif [ -e "$HO_RUN_DIR/sessions/$name.handover" ] || [ -e "$HO_RUN_DIR/sessions/$name.handover-tried" ]; then
    rc=65; ho_ledger_append orchestrator-resume-skipped name "$name" session_id "$sid" reason "its context is over the set size"
  elif ho_session_saw_end "$name" "$sid"; then
    rc=65; ho_ledger_append orchestrator-resume-skipped name "$name" session_id "$sid" reason "the run ended after its launch and was opened again"
  elif ho_session_old_engine "$HO_RUN_DIR/handoff.md" "$name"; then
    # Kept by name: the handoff is written again below, also when its launch is then refused for now.
    ho_watch_save "$(ho_watch_state | jq -c --arg n "$name" '.old_engine = $n')"
    rc=65; ho_ledger_append orchestrator-resume-skipped name "$name" session_id "$sid" reason "its instructions name another engine version"
  elif [ "$turn" -eq 1 ] && [ ! -e "$HO_RUN_DIR/sessions/$name.ticked" ]; then
    rc=65; ho_ledger_append orchestrator-resume-skipped name "$name" session_id "$sid" reason "its turn ended without a run tick"
  else
    ho_watch_h session "$HO_RUN_DIR" launch --role orchestrator --name "$new" --cwd "$cwd" --resume "$sid" >/dev/null 2>&1 || rc=$?
  fi
  # A launch refused for now (73 to 76) is tried again with the same session, never with a new one.
  if [ "$rc" -ne 0 ] && ! ho_rec_refused_now "$rc" && [ -s "$HO_RUN_DIR/handoff.md" ]; then
    how=handoff; rc=0
    # The handoff names the engine by its path; a run resumed on another build (or another
    # runtime's plugin copy) gets it written again for this engine.
    ho_orch_prompt orchestrator "$HO_RUN_DIR/handoff.md" 2>/dev/null || true
    # A resume launch that failed keeps its record under the new name; the new session needs its own.
    [ ! -e "$HO_RUN_DIR/sessions/$new.json" ] || new="$base-r$(( $(date +%s) + 1 ))"
    ho_watch_h session "$HO_RUN_DIR" launch --role orchestrator --name "$new" --cwd "$cwd" --prompt "$HO_RUN_DIR/handoff.md" >/dev/null 2>&1 || rc=$?
  fi
  case $rc in 73 | 74 | 75 | 76)
    # Refused for now: not a restart, so the hourly cap is not used; the next cycle tries again.
    ho_ledger_append orchestrator-restart-deferred from "$name" rc "$rc"
    echo "orchestrator restart deferred (rc $rc)"
    return 0 ;;
  esac
  # A handover is outside the hourly cap once. When its launch failed, the next tries count.
  [ ! -e "$HO_RUN_DIR/sessions/$name.handover" ] || mv -f "$HO_RUN_DIR/sessions/$name.handover" "$HO_RUN_DIR/sessions/$name.handover-tried" 2>/dev/null || true
  # home#186 (M6): a session resumed by its ID gets no new instruction, and one that was told to
  # park before the stop waited 17 minutes after "run resume". It gets one continue instruction
  # (ho_watch_continue_pending, in this and the next cycles).
  # A headless session resumes with the engine's continue prompt already (lib/sessions.sh).
  if [ "$rc" -eq 0 ] && [ "$how" = resume ] && [ "$(jq -r '.headless // false' "$HO_RUN_DIR/sessions/$new.json" 2>/dev/null)" != true ]; then
    ho_watch_save "$(ho_watch_state | jq -c --arg n "$new" '.continue_pending = $n | .continue_tries = 0')"
  fi
  if [ -n "$after" ]; then
    ho_ledger_append orchestrator-restart name "$new" from "$name" how "$how" rc "$rc" after "$after"
  else
    ho_ledger_append orchestrator-restart name "$new" from "$name" how "$how" rc "$rc"
  fi
  case $after in
    limit) echo "orchestrator restarted as $new ($how, rc $rc, after the limit reset)" ;;
    context) echo "orchestrator replaced by $new ($how, rc $rc, its context was over the set size)" ;;
    turn-end) echo "orchestrator continued as $new ($how, rc $rc, after its headless turn ended)" ;;
    *) echo "orchestrator restarted as $new ($how, rc $rc)" ;;
  esac
}

# ho_watch_continue_pending: the continue instruction of an orchestrator resumed by its ID. It goes
# through "session deliver" with its proof; a session that is busy or not yet idle gets nothing
# typed, and the next cycle tries again, at most HO_WATCH_CONTINUE_TRIES times (a busy session
# is at work, so no owner action follows). One orchestrator-continue ledger line per try.
HO_WATCH_CONTINUE_TRIES=${HO_WATCH_CONTINUE_TRIES:-5}
ho_watch_continue_pending() {
  local s n tries rc=0
  s=$(ho_watch_state); n=$(jq -r '.continue_pending // ""' <<<"$s"); [ -n "$n" ] || return 0
  tries=$(jq -r '.continue_tries // 0' <<<"$s")
  if [ "$tries" -ge "$HO_WATCH_CONTINUE_TRIES" ] || [ "$(jq -r '.status // ""' "$HO_RUN_DIR/sessions/$n.json" 2>/dev/null)" = closed ]; then
    ho_watch_save "$(jq -c 'del(.continue_pending, .continue_tries)' <<<"$s")"
    # home#231: every try found the session busy, so the run may wait with no orchestrator at
    # work and nothing else tells the person.
    [ "$tries" -lt "$HO_WATCH_CONTINUE_TRIES" ] || ho_ledger_append owner-action title "orchestrator $n never took the continue instruction" \
      why "it read busy at each of $tries tries after its restart; the run may wait with no orchestrator at work" \
      command "harness session $HO_RUN_DIR status $n" verify "the orchestrator works (run tick lines in the ledger), or the owner sends it the continue instruction by hand"
    return 0
  fi
  # Each try has its own instruction ID, and only a try that delivery proved not sent is tried
  # again (as the limit-reset continue, ho_limits_continue_outcome): an unknown outcome may have
  # reached the session, so it ends the tries with one owner action and is never sent twice
  # (review of PR #192).
  local err id outcome seq
  # Unique within the run: the number of earlier tries of this session, whatever its pending round.
  seq=$(ho_ledger_events | jq -s --arg n "$n" '[.[] | select(.kind == "orchestrator-continue" and .name == $n)] | length + 1' 2>/dev/null) || seq=""
  case $seq in '' | *[!0-9]*) seq=0 ;; esac
  id="ho-cont-$(printf '%s' "$n" | cksum | awk '{ print $1 }')-$seq-$(date +%s)"
  err=$(ho_watch_h session "$HO_RUN_DIR" deliver "$n" --id "$id" --text "The harness restarted this session after the run stopped or the session ended. Continue the run loop now: run tick, then wait, as your instructions say." 2>&1 >/dev/null) || rc=$?
  outcome=$(ho_limits_continue_outcome "$id" "$rc")
  ho_ledger_append orchestrator-continue name "$n" rc "$rc" try "$((tries + 1))" id "$id" outcome "$outcome" error "$(printf '%s' "$err" | tail -n 1 | cut -c1-200)"
  case $outcome in
    delivered)
      ho_watch_save "$(jq -c 'del(.continue_pending, .continue_tries)' <<<"$s")"
      echo "orchestrator $n continued" ;;
    not-sent) ho_watch_save "$(jq -c '.continue_tries += 1' <<<"$s")" ;;
    *)
      ho_watch_save "$(jq -c 'del(.continue_pending, .continue_tries)' <<<"$s")"
      ho_ledger_append owner-action title "orchestrator $n did not confirm the continue instruction" \
        why "the outcome of continue instruction $id is unknown (exit $rc); it is not sent again" \
        command "harness session $HO_RUN_DIR proof $n $id" verify "proof prints delivered and the orchestrator works, or the owner sends the instruction by hand" ;;
  esac
}

# watch <run> pid-check: 0 when the watch loop of this run runs.
ho_watch_pid_check() {
  local f pid start
  f="$(ho_watch_dir)/watch.pid"
  read -r pid start 2>/dev/null < "$f" || { echo "the watch script is not running"; return 1; }
  case $pid in '' | *[!0-9]*) echo "the watch script is not running"; return 1 ;; esac
  [ -n "$start" ] && [ "$(ho_proc_start "$pid")" = "$start" ] && { echo "the watch script runs as $pid"; return 0; }
  echo "the watch script is not running; start it with: harness watch <run-dir> loop"
  return 1
}

# ho_watch_limit_looks: every watch.limit_look_seconds (60), one "limits look" at each running
# session of the run (H-114, H-113 in use; D28c): a limit notice opens the account's wait, and
# after the reset the session gets one continue instruction (lib/limits.sh). It runs here, in
# the process that runs no model session, because on one account the orchestrator stops at the
# same limit.
ho_watch_limit_looks() {
  local s now every f
  s=$(ho_watch_state); now=$(date +%s); every=$(ho_cfg_int '.watch.limit_look_seconds' 60)
  [ $((now - $(jq -r '.last_limit_look // 0' <<<"$s"))) -ge "$every" ] || return 0
  ho_watch_save "$(jq -c --argjson now "$now" '.last_limit_look = $now' <<<"$s")"
  ho_limits_end_due
  local list
  list=$(ho_sess_open)
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    # A headless session whose turn ended at the limit is looked at too: its continue
    # instruction after the reset is its next turn (lib/deliver.sh), so recovery spends no attempt.
    # A headless orchestrator comes back the one restart way instead (after "limit").
    [ "$(jq -r 'if type == "object" then (if .status == "running" or (.status == "dead" and .headless == true and .role != "orchestrator") then "yes" else "" end) else "" end' "$f" 2>/dev/null)" = yes ] || continue
    ho_watch_h limits "$HO_RUN_DIR" look "$(basename "$f" .json)" 2>/dev/null < /dev/null \
      | sed -n -E "s/^(wait|continued|not-continued|stopped)/limits $(basename "$f" .json) &/p" || true
  done <<EOF_OPEN
$list
EOF_OPEN
}

# ho_watch_permission_check: home#173. A launched session that waits on a permission prompt for
# liveness.permission_alert_minutes (default 3) gets one owner-action line and one "blocked"
# event per prompt (the eval of 06.12 lost 41 to 64 minutes three times, with no word to anyone).
# With names, only these sessions (ho_watch_ask). The status read also marks a session whose process
# is gone as dead, and records a usage limit it ended at.
ho_watch_permission_check() {
  local f n st since wait lim s key
  lim=$(ho_cfg_int '.liveness.permission_alert_minutes' 3 2>/dev/null) || lim=3
  local list=""
  if [ $# -eq 0 ]; then list=$(ho_sess_open)
  else for n in "$@"; do list="$list$HO_RUN_DIR/sessions/$n.json"$'\n'; done; fi
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    n=$(basename "$f" .json)
    st=$(ho_watch_h session "$HO_RUN_DIR" status "$n" 2>/dev/null < /dev/null) || continue
    since=$(printf '%s' "$st" | jq -r '.hooks.permission_since // empty' 2>/dev/null) || since=""
    wait=$(printf '%s' "$st" | jq -r '.hooks.permission_wait_seconds // empty' 2>/dev/null) || wait=""
    [ -n "$since" ] && [ -n "$wait" ] && [ "$wait" -ge $((lim * 60)) ] 2>/dev/null || continue
    key="$n@$since"
    s=$(ho_watch_state)
    ! printf '%s' "$s" | jq -e --arg k "$key" '(.permission_alerts // []) | index($k) != null' >/dev/null 2>&1 || continue
    ho_watch_save "$(printf '%s' "$s" | jq -c --arg k "$key" '.permission_alerts = (((.permission_alerts // []) + [$k])[-50:])')"
    ho_ledger_append owner-action title "session $n waits on a permission prompt" \
      why "the session asked for a permission $((wait / 60)) min ago and nothing answered it" \
      command "open the session's terminal and answer the prompt" verify "the session works again"
    ho_nt_event blocked - "session $n waits on a permission prompt for $((wait / 60)) min; open its terminal and answer it" >/dev/null 2>&1 < /dev/null || true
  done <<EOF_OPEN
$list
EOF_OPEN
}

# ---- the facts of one look (issue #297) ---------------------------------------------------------
# A cycle asked every session, setting and time limit through commands of their own, each time: a run
# with many sessions started hundreds of processes per cycle to learn that nothing had changed. The
# loop now keeps these facts and reads each group again only when its files changed (ho_look_same).
# Whether a process lives is no fact of a file: one "ps" asks that for all sessions, at every look.
HO_W_T0="" HO_W_OUTAGE="" HO_W_NEXT=0 HO_W_PHASE=none HO_W_LIMIT=0 HO_W_SAMPLE=0 HO_W_CONT="" HO_W_QUIET=0
HO_W_LIMIT_EVERY=60 HO_W_SAMPLE_EVERY=300 HO_W_ORCH="" HO_W_OPEN="" HO_W_PROMPTS=" " HO_W_ALIVE=" " HO_W_USER="" HO_W_ASK=()

ho_watch_facts() {
  local v log d="$HO_RUN_DIR/sessions" p="$HO_PROJECT_DIR/.harness"
  # The outage, from the ledger.
  if ! ho_look_same outage "$HO_RUN_DIR/ledger.jsonl"; then
    ho_look_mark outage
    if ho_watch_outage_open; then HO_W_OUTAGE=1; else HO_W_OUTAGE=""; fi
  fi
  # What the loop itself keeps in state.json.
  if ! ho_look_same state "$HO_RUN_DIR/watch" "$HO_RUN_DIR/watch/state.json"; then
    ho_look_mark state
    v=$(ho_watch_state | jq -r 'def n: if type == "number" then floor else 0 end;
      "\(.next_check | n)|\(.back.phase? // "none")|\(.last_limit_look | n)|\(.last_sample | n)|\(.continue_pending // "")"' 2>/dev/null) || v="0|none|0|0|"
    IFS='|' read -r HO_W_NEXT HO_W_PHASE HO_W_LIMIT HO_W_SAMPLE HO_W_CONT <<<"$v"
  fi
  # The two intervals, from the settings of the project and the user.
  [ -n "$HO_W_USER" ] || HO_W_USER=$(ho_user_config)
  if ! ho_look_same config "$p" "$p"/*.json "${HO_W_USER%/*}" "$HO_W_USER"; then
    ho_look_mark config
    HO_W_LIMIT_EVERY=$(ho_cfg_int '.watch.limit_look_seconds' 60) || HO_W_LIMIT_EVERY=60
    HO_W_SAMPLE_EVERY=$(ho_cfg_int '.watch.sample_seconds' 300) || HO_W_SAMPLE_EVERY=300
  fi
  # The newest orchestrator, and every session that is not closed.
  if ! ho_look_same sessions "$d" "$d"/*.json; then
    ho_look_mark sessions
    HO_W_ORCH=$(ho_watch_orch) || HO_W_ORCH=""
    HO_W_OPEN=$(ho_sess_q 'select(type == "object" and .run == $run and (.status // "") != "closed")
      | [(input_filename | sub(".*/"; "") | sub("\\.json$"; "")), .status, .pid, .session_id, .pid_ns] | map(. // "" | tostring | gsub("[|\\n]"; " ")) | join("|")' --arg run "$HO_RUN_ID")
    # Another set of open sessions: their prompts are read again.
    rm -f "$HO_RUN_DIR/.look.$$.prompts"
  fi
  # The sessions that wait on a permission prompt, from the hook log.
  log=$(ho_live_hook_log)
  if ! ho_look_same prompts "$log"; then
    ho_look_mark prompts
    HO_W_PROMPTS=" $(ho_watch_prompts "$log" | tr '\n' ' ') "
  fi
}

# ho_watch_prompts <hook log>: the IDs of the open sessions whose newest events are a permission prompt
# with nothing after it (the rule of ho_live_hooks). Most runs have no such line, which one grep tells.
ho_watch_prompts() {
  local sid ids rest
  local -a pats=()
  [ -f "$1" ] || return 0
  ids=$'\n'$(grep -F '"permission_prompt"' "$1" 2>/dev/null | jq -rR '(try fromjson catch null) | select(type == "object") | .session_id | strings' 2>/dev/null)$'\n'
  [ "$ids" != $'\n\n' ] || return 0
  while IFS='|' read -r rest rest rest sid rest; do
    [ -n "$sid" ] || continue
    case $ids in *$'\n'"$sid"$'\n'*) pats+=(-e "\"$sid\"") ;; esac
  done <<<"$HO_W_OPEN"
  [ "${#pats[@]}" -gt 0 ] || return 0
  grep -F "${pats[@]}" "$1" 2>/dev/null | jq -rnR 'reduce (inputs | (try fromjson catch null)
      | select(type == "object" and (.session_id | type) == "string" and (.t | type) == "number" and (.event | type) == "string" and .t <= now + 60)) as $e ({};
      if $e.event == "Notification" then (if $e.notice == "permission_prompt" then .[$e.session_id] = true else . end)
      elif $e.event != "SessionStart" then .[$e.session_id] = false else . end)
    | to_entries[] | select(.value) | .key' 2>/dev/null || true
}

# ho_watch_ask: sets HO_W_ASK, the names of the open sessions whose status must be read: the process of
# a running session is not seen alive, or it waits on a permission prompt. Sets HO_W_ALIVE too. Alive is what ho_live_sid_state calls so: that PID's command line holds the session ID.
ho_watch_ask() {
  local name status pid sid ns list="" cmds="" own=""
  HO_W_ALIVE=" " HO_W_ASK=()
  while IFS='|' read -r name status pid sid ns; do
    case $pid in '' | *[!0-9]*) ;; *) list="$list${list:+,}$pid" ;; esac
    [ -z "$ns" ] || own=1
  done <<<"$HO_W_OPEN"
  [ -z "$list" ] || cmds=$'\n'$(ps -ww -o pid= -o command= -p "$list" 2>/dev/null | sed 's/^ *//')$'\n' || true
  # A record of another PID namespace (a container) is not judged from here.
  [ -z "$own" ] || own=$(ho_live_ns)
  while IFS='|' read -r name status pid sid ns; do
    [ -n "$name" ] || continue
    if [ -n "$pid" ] && [ -n "$sid" ] && [ "$ns" = "${ns:+$own}" ]; then
      case $cmds in *$'\n'"$pid "*)
        pid=${cmds#*$'\n'"$pid "}
        case ${pid%%$'\n'*} in *"$sid"*) HO_W_ALIVE="$HO_W_ALIVE$name " ;; esac ;;
      esac
    fi
    case $HO_W_PROMPTS in *" ${sid:-none} "*) HO_W_ASK+=("$name"); continue ;; esac
    case $HO_W_ALIVE in *" $name "*) continue ;; esac
    # Only a running record is marked dead by the read; the others are known to have ended, or to start.
    case $status in dead | launch-failed | boot-failed | launching) ;; *) HO_W_ASK+=("$name") ;; esac
  done <<<"$HO_W_OPEN"
}

# watch <run> cycle: one pass: the outage check when due, the back steps, a dead orchestrator. Each
# part runs when the facts say that it has something to do, and then looks for itself as before.
ho_watch_cycle() {
  local rec live now n
  # The clock without a process: SECONDS follows the system clock.
  [ -n "$HO_W_T0" ] || HO_W_T0=$(( $(date +%s) - SECONDS ))
  now=$((HO_W_T0 + SECONDS))
  ho_watch_facts
  if [ "${1-}" = --now ] || [ "$now" -ge "$HO_W_NEXT" ]; then
    ho_watch_outage_check "${1-}" >/dev/null
    ho_watch_facts
  fi
  [ -z "$HO_W_OUTAGE" ] || return 0
  [ "$HO_W_PHASE" != waiting ] || ho_watch_back_check
  [ $((now - HO_W_LIMIT)) -lt "$HO_W_LIMIT_EVERY" ] || ho_watch_limit_looks
  ho_watch_facts
  ho_watch_ask
  [ "${#HO_W_ASK[@]}" -eq 0 ] || ho_watch_permission_check "${HO_W_ASK[@]}"
  ho_deliver_queue_drain 2>/dev/null || true
  ho_watch_facts
  rec=$HO_W_ORCH
  [ -n "$rec" ] || return 0
  n=${rec##*/}; n=${n%.json}
  case $HO_W_ALIVE in
    *" $n "*) live=working ;;
    *) live=$(ho_watch_h session "$HO_RUN_DIR" status "$(jq -r .name "$rec")" 2>/dev/null | jq -r '.liveness // "unknown"') || live=unknown ;;
  esac
  # A closed one with no newer one still needs a restart: one that was refused, that failed, or that a
  # signal ended between the close and the launch (home#477). The end of the run and a hard stop end the loop.
  if [ "$live" = closed ] && ! ho_run_ended && ! ho_watch_hard_stopped; then live=dead; fi
  if [ "$live" = dead ]; then
    if ho_watch_limit_restart_due "$rec"; then ho_watch_restart --after-limit || true
    elif [ -e "${rec%.json}.handover" ]; then ho_watch_restart --context || true
    elif ho_watch_turn_ended "$rec"; then ho_watch_restart --turn-end || true
    else ho_watch_restart || true; fi
  fi
  ho_watch_facts
  [ -z "$HO_W_CONT" ] || ho_watch_continue_pending || true
  # home#477: a live orchestrator that is to be replaced, or that does nothing. Asked once a minute.
  if [ "$live" = working ] && [ "$HO_W_PHASE" != waiting ] && [ -z "$HO_W_CONT" ]; then
    if ! ho_watch_handover "$n" && [ $((now - HO_W_QUIET)) -ge 60 ]; then
      HO_W_QUIET=$now
      ho_watch_quiet_check "$rec" || true
    fi
  fi
  # H-108: a usage reading every watch.sample_seconds (300) while the run is active.
  if [ $((now - HO_W_SAMPLE)) -ge "$HO_W_SAMPLE_EVERY" ]; then
    ho_res_sample >/dev/null 2>&1 || true
    ho_watch_save "$(ho_watch_state | jq -c --argjson now "$now" '.last_sample = $now')"
  fi
}

# ---- keep-awake (H-138, D42j) ------------------------------------------------------------------
# One wake assertion for the whole run, bound to the watch process, and one for an attended
# controlling session, bound to that session's exact process ID. Each is "caffeinate -i -w <pid>":
# it prevents idle sleep only and ends by itself with the process it is bound to, so nothing is
# left behind and no chain of short assertions is used. Settings keep_awake.run and
# keep_awake.controlling_session (both on by default) switch each one off. Only on macOS, where
# caffeinate exists; on other systems nothing is held.

# ho_awake_hold <pid> <kind> <setting>: start the assertion bound to <pid>; one ledger line.
# Prints the holder's PID.
ho_awake_hold() {
  local pid=$1 kind=$2 setting=$3 cmd holder
  [ "$(ho_cfg ".keep_awake.$setting" true)" != false ] || return 0
  [ "$(uname -s 2>/dev/null)" = Darwin ] || return 0
  cmd=$(command -v caffeinate 2>/dev/null) || return 0
  case $pid in '' | *[!0-9]*) return 0 ;; esac
  "$cmd" -i -w "$pid" > /dev/null 2>&1 < /dev/null &
  holder=$!
  ho_ledger_append keep-awake kind "$kind" pid "$pid" holder "$holder"
  printf '%s\n' "$holder"
}

# ho_awake_controlling: the attended controlling session's assertion (D42j). That session is the
# process of the runtime's command (runtime.main's "command") nearest above this harness
# command; a command run inside a harness session (HO_SESSION_NAME set) has none. One assertion
# per process: a second command from the same session adds none while the first is held.
ho_awake_controlling() {
  local want p comm i=0 f holder hstart
  [ -z "${HO_SESSION_NAME-}" ] || return 0
  [ "$(ho_cfg '.keep_awake.controlling_session' true)" != false ] || return 0
  want=$(jq -r '.command // ""' "$(ho_runtime_profile 2>/dev/null)" 2>/dev/null) || want=""
  [ -n "$want" ] || return 0
  p=$PPID
  while :; do
    case $p in '' | *[!0-9]* | 0 | 1) return 0 ;; esac
    [ "$i" -lt 30 ] || return 0
    comm=$(ps -o comm= -p "$p" 2>/dev/null | sed 's/^ *//; s/ *$//') || return 0
    [ "${comm##*/}" != "$want" ] || break
    p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ') || return 0
    i=$((i + 1))
  done
  f="${HO_USER_DIR:-$HOME/.claude/harness}/awake/controlling-$p-$(ho_proc_start "$p" | cksum | cut -d' ' -f1)"
  if read -r holder hstart 2>/dev/null < "$f" && [ -n "$holder" ] && [ "$(ho_proc_start "$holder")" = "$hstart" ]; then
    return 0
  fi
  holder=$(ho_awake_hold "$p" controlling-session controlling_session) || return 0
  [ -n "$holder" ] || return 0
  mkdir -p "$(dirname "$f")" && printf '%s %s\n' "$holder" "$(ho_proc_start "$holder")" > "$f" 2>/dev/null || true
}

# ho_watch_hard_stopped: 0 when the stop in force is a hard stop (A/B finding 5). A hard stop
# with a ticket in progress writes no run-end line, so the watch script ends on the stop itself.
ho_watch_hard_stopped() {
  ho_stop_read
  [ "$HO_STOP_STATE" = stop ] || return 1
  case " $HO_STOP_HARD_TYPES " in *" $HO_STOP_TYPE "*) return 0 ;; esac
  return 1
}

# ho_watch_end <reason>: end this run's watch script with its guard and its wake assertion by the exact process
# IDs recorded at start (H-138 "the run ends or is stopped", H-087; A/B finding 5). Each PID is
# ended only while its start time still matches the record; one ledger line each.
ho_watch_end() {
  local what f pid start
  # The guard first, or it would start the loop again. The loop's own end leaves the guard, its parent, alone.
  for what in guard watch awake; do
    f="$(ho_watch_dir)/$what.pid"
    read -r pid start 2>/dev/null < "$f" || continue
    [ "$pid" != "$PPID" ] || continue
    case $pid in '' | *[!0-9]*) rm -f "$f"; continue ;; esac
    if [ "$pid" != "$$" ] && [ -n "$start" ] && [ "$(ho_proc_start "$pid")" = "$start" ]; then
      ho_signal TERM "$pid" || true
      ho_ledger_append watch-ended part "$what" pid "$pid" reason "$1"
    fi
    rm -f "$f"
  done
}

# ho_watch_end_sweep: at the run end, a held close of the orchestrator or the context watcher is
# tried again here, in the process that runs no session and outlives them (A/B finding 4;
# D37-LIFECYCLE-3). "lifecycle check" on an ended run closes what is still open; it runs again,
# watch.cycle_seconds apart and at most 8 times, while a close is held (exit 1) or another close
# of a session is under way ("closing": that close may still be held). It runs with no session
# identity, so no session counts as the caller.
ho_watch_end_sweep() {
  local n=0 every out
  every=$(ho_cfg_int '.watch.cycle_seconds' 15)
  [ "$every" -ge 1 ] || every=1
  while :; do
    out=$(HO_PROJECT_DIR=$HO_PROJECT_DIR env -u HO_SESSION_NAME -u HO_SESSION_ID -u HO_SESSION_ROLE \
      "$HO_ROOT/bin/harness" lifecycle "$HO_RUN_DIR" check 2>/dev/null) || true
    printf '%s\n' "$out" | grep -Eq '^(left-open [^ ]+ exit 1|closing [^ ]+)$' || return 0
    n=$((n + 1))
    [ "$n" -lt 8 ] || return 0
    sleep "$every"
  done
}

# watch <run> loop [--cycles N]: the watch script. Ends when the run ends or a hard stop is in
# force; at the run end it first retries a held close of the orchestrator or the context watcher.
ho_watch_loop() {
  local cycles=0 n=0 every holder own
  [ "${1-}" = --cycles ] && { cycles=${2-0}; case $cycles in '' | *[!0-9]*) ho_watch_usage; return 64 ;; esac; }
  ho_watch_pid_check >/dev/null 2>&1 && { echo "harness: the watch script already runs for this run" >&2; return 65; }
  ho_watch_hard_stopped && { echo "harness: a hard stop is in force; the watch script does not start (a resume starts it again)" >&2; return 75; }
  mkdir -p "$(ho_watch_dir)"
  printf '%s %s\n' "$$" "$(ho_proc_start "$$")" | ho_atomic_write "$(ho_watch_dir)/watch.pid"
  every=$(ho_cfg_int '.watch.cycle_seconds' 15)
  [ "$every" -ge 1 ] || every=1
  # H-138, D42j: one wake assertion for the whole run, bound to this process. Its PID and start
  # time are recorded, so a stop can end it by its exact PID.
  holder=$(ho_awake_hold "$$" run run) || holder=""
  [ -z "$holder" ] || printf '%s %s\n' "$holder" "$(ho_proc_start "$holder")" | ho_atomic_write "$(ho_watch_dir)/awake.pid"
  rm -f "$HO_RUN_DIR"/.look.* 2>/dev/null || true
  while :; do
    # Two that started at the same moment both passed the check above: the one watch.pid names goes on.
    own=""; read -r own _ 2>/dev/null < "$(ho_watch_dir)/watch.pid" || true
    [ -z "$own" ] || [ "$own" = "$$" ] || { ho_look_end; return 0; }
    # The end of the run and a hard stop are lines of the ledger.
    if ! ho_look_same ended "$HO_RUN_DIR/ledger.jsonl"; then
      ho_look_mark ended
      ! ho_run_ended && ! ho_watch_hard_stopped || break
    fi
    ho_watch_cycle || true
    n=$((n + 1))
    [ "$cycles" -eq 0 ] || [ "$n" -lt "$cycles" ] || break
    sleep "$every"
  done
  ho_look_end
  ! ho_run_ended || ho_watch_end_sweep
  rm -f "$(ho_watch_dir)/watch.pid"
  ho_watch_end "the watch script ended"
}

# watch <run> guard: run the loop as a child and start it again when a signal ended it (home#477). It
# runs no check itself. It ends with a loop that ended by itself, with the run or a hard stop (which
# ends the loop by a signal too), and when another loop runs: a tick started that one, with its own guard.
ho_watch_guard() {
  local rc
  mkdir -p "$(ho_watch_dir)"
  printf '%s %s\n' "$$" "$(ho_proc_start "$$")" | ho_atomic_write "$(ho_watch_dir)/guard.pid"
  while :; do
    rc=0
    "$HO_ROOT/bin/harness" watch "$HO_RUN_DIR" loop || rc=$?
    [ "$rc" -gt 128 ] || return "$rc"
    sleep "${HO_WATCH_GUARD_SECONDS:-10}"
    [ -f "$HO_RUN_DIR/run.json" ] && ! ho_run_ended && ! ho_watch_hard_stopped || return 0
    ! ho_watch_pid_check >/dev/null 2>&1 || return 0
    ho_ledger_append watch-restarted exit "$rc"
  done
}

ho_watch_usage() {
  cat >&2 <<'USAGE'
usage: harness watch <run-dir> <verb>
  loop [--cycles N]     the watch script: outage monitor and orchestrator restart, until the run ends
  guard                 run the loop, and start it again when a signal ended it
  cycle [--now]         one pass of the loop
  outage-check [--now]  one outage check when due; prints up or down
  back-check            the "service is back" steps after an outage
  restart [--idle] [--after-limit] [--context]
                        the one orchestrator restart command (3 per hour; the one restart
                        after a limit reset is not counted)
  pid-check             exit 0 when the watch script of this run runs
  permission-check      one alert per session that waits on a permission prompt (home#173)
USAGE
}

ho_watch_main() {
  [ $# -ge 2 ] || { ho_watch_usage; exit 64; }
  ho_run_open "$1"
  HO_PROJECT_DIR=${HO_PROJECT_DIR:-$(dirname "$(dirname "$(dirname "$HO_RUN_DIR")")")}
  export HO_PROJECT_DIR
  local verb=$2 rc=0
  shift 2
  case $verb in
    # The loop is the engine's own: its ledger lines, and those of the commands it runs, read
    # "engine" (home#216 item 7), also when it inherited the identity of the session that started it.
    loop) export HO_ACTOR=engine; ho_watch_loop "$@" || rc=$? ;;
    guard) export HO_ACTOR=engine; ho_watch_guard || rc=$? ;;
    cycle) ho_look_end; ho_watch_cycle "$@" || rc=$?; ho_look_end ;;
    outage-check) ho_watch_outage_check "$@" || rc=$? ;;
    back-check) ho_watch_back_check || rc=$? ;;
    restart) ho_watch_restart "$@" || rc=$? ;;
    pid-check) ho_watch_pid_check || rc=$? ;;
    permission-check) ho_watch_permission_check || rc=$? ;;
    *) ho_watch_usage; rc=64 ;;
  esac
  exit "$rc"
}
