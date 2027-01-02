# shellcheck shell=bash
# Hard stops and the own stop message (H-085, H-087; design D25, D25c, S8-20b, S8-27,
# D37-LIFECYCLE-4, D37-LIFECYCLE-5, D37-LIFECYCLE-6). The soft stops live in lib/run.sh; a hard
# stop is recorded there by the same `state stop` verb and then acted on here.
#
#   hard:now      no message. The engine writes one record per session of this run (S8-20b),
#                 then force-closes each one by its exact recorded process ID (H-103).
#   hard:message  the default hard stop. The standard hard stop line (plus the own message)
#                 goes to every open session of this run by `session deliver`, with the
#                 send-now chord when stop.hard_message.force_send is true (default). The wait
#                 of stop.hard_message.wait_seconds (default 120) starts when the stop is
#                 issued. A session counts as parked when the hook log shows a Stop event for
#                 it after its transcript shows the stop message (S8-24); a session whose
#                 process is gone counts as stopped. A parked session is closed the normal way
#                 at once. A session that is not parked when the wait ends is escalated: one
#                 record, then a force-close by its exact process ID, one ledger line, and the
#                 stop output names it. With --service-down (the caller knows the service
#                 cannot be reached, D22) no message is sent and the stop acts as hard:now.
#
#   <run>/stops/<stop-id>/<name>.json   the engine's record of one session at a hard stop
#
# Requires lib/run.sh, lib/sessions.sh, lib/deliver.sh, lib/liveness.sh and lib/slots.sh.

# The standard hard stop line. A running shell command keeps running in the background when the
# message lands, so the line asks the session to stop it (D37-LIFECYCLE-4).
ho_stop_hard_text() {
  echo "Hard stop: stop now. Stop your background work, start nothing new, do not finish the step, and end your turn."
}

# ho_stop_own_text <text>: the own message as one line (line breaks become spaces), word for word.
ho_stop_own_text() { printf '%s' "$1" | tr '\r\n' '  '; }

# ho_stop_sessions: the names of this run's sessions that are not closed, one per line.
ho_stop_sessions() {
  local f
  ho_sess_open | while IFS= read -r f; do
    # The session that runs the stop is never closed by its own stop (as at the end of a run).
    [ "$(basename "$f" .json)" != "${HO_SESSION_NAME-}" ] || continue
    basename "$f" .json
  done
}

# ho_stop_record <stop-id> <name> <reason>: write the engine's one record of a session (S8-20b).
# The session itself saves nothing.
ho_stop_record() {
  local id=$1 name=$2 why=$3 rec="$HO_RUN_DIR/sessions/$2.json" dir="$HO_RUN_DIR/stops/$1" pid
  mkdir -p "$dir" || return 1
  pid=$(ho_session_current_pid "$rec" 2>/dev/null) || pid=""
  jq --arg id "$id" --arg why "$why" --arg ts "$(ho_now)" --arg pid "$pid" \
    '{stop_id: $id, reason: $why, recorded: $ts, name, role, ticket: (.ticket // null), session_id, status,
      pid: (if $pid == "" then null else ($pid | tonumber) end), runtime: (.runtime // null), cwd: (.cwd // null)}' \
    "$rec" | ho_atomic_write "$dir/$name.json" || return 1
  ho_ledger_append hard-stop-record stop_id "$id" name "$name" reason "$why"
}

# ho_stop_force_close <stop-id> <name>: end the session's exact recorded process (H-087, H-103):
# SIGTERM, then SIGKILL after a short grace, then an existence check of up to 10 seconds (D42d).
# The process must still carry the session ID; nothing is matched by name. 0 closed, 1 not.
ho_stop_force_close() {
  local id=$1 name=$2 rec="$HO_RUN_DIR/sessions/$2.json" sid pid handle tag n max=20
  # The recorded process of a session with no terminal is a wrapper that ends its runtime first, which
  # takes it about a second (lib/sessions.sh): a KILL before that would leave the runtime alive (#337).
  [ "$(jq -r '.mode // ""' "$rec")" != noninteractive ] || max=50
  sid=$(jq -r '.session_id // ""' "$rec")
  : > "$HO_RUN_DIR/sessions/$name.closing" 2>/dev/null || true
  pid=$(ho_session_current_pid "$rec" 2>/dev/null) || pid=""
  if [ -n "$pid" ] && ho_session_identity "$pid" "$sid"; then
    ho_ledger_append hard-stop-kill stop_id "$id" name "$name" session_id "$sid" pid "$pid"
    ho_signal TERM "$pid" || true
    n=0
    while kill -0 "$pid" 2>/dev/null && [ "$n" -lt "$max" ]; do sleep 0.1; n=$((n + 1)); done
    ! kill -0 "$pid" 2>/dev/null || ! ho_session_identity "$pid" "$sid" || ho_signal KILL "$pid" || true
    n=0
    while [ "$(ho_live_sid_state "$pid" "$sid")" != gone ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    if [ "$(ho_live_sid_state "$pid" "$sid")" != gone ]; then
      ho_ledger_append hard-stop-not-closed stop_id "$id" name "$name" pid "$pid"
      printf 'harness: session %s (pid %s) is still there after the force-close; reported as not closed\n' "$name" "$pid" >&2
      return 1
    fi
  fi
  # Marked closed only on proof that the session's process is gone (as session close does).
  if [ "$(ho_live_session_state "$rec" 2>/dev/null || echo unknown)" != gone ]; then
    ho_ledger_append hard-stop-not-closed stop_id "$id" name "$name" reason "the session's process can be neither identified nor proven gone"
    printf 'harness: session %s: its process can be neither identified nor proven gone; reported as not closed\n' "$name" >&2
    return 1
  fi
  handle=$(jq -r '.handle // ""' "$rec") tag=$(jq -r '.term_tag // ""' "$rec")
  if [ -n "$handle" ]; then
    HO_TERM_BACKEND=$(jq -r '.backend // ""' "$rec")
    ho_term_close "$handle" "$tag" "$sid" >/dev/null 2>&1 \
      || ho_ledger_append session-close-terminal-skipped name "$name" session_id "$sid" handle "$handle" reason "after a force-close"
  fi
  ho_session_set "$rec" '.status = "closed" | .closed = $ts | .closed_reason = "force-closed"' --arg ts "$(ho_now)" || return 1
  ho_ledger_append session-close name "$name" session_id "$sid" result force-closed stop_id "$id"
  ho_slot_give_all "$name"
  return 0
}

# How long a hard stop waits for the launch command of a session that is still launching (seconds).
HO_STOP_LAUNCH_WAIT=${HO_STOP_LAUNCH_WAIT:-10}
# ho_stop_parked <name> <proof-id> <since>: 0 when the hook log shows a Stop event of the session
# at or after <since> (the last poll before the transcript showed the stop message).
ho_stop_parked() {
  local sid log
  sid=$(jq -r '.session_id // ""' "$HO_RUN_DIR/sessions/$1.json")
  log=$(ho_live_hook_log)
  [ -n "$sid" ] && [ -f "$log" ] || return 1
  { grep -F -- "\"$sid\"" "$log" 2>/dev/null || true; } | jq -R -s -e --arg sid "$sid" --argjson since "$3" '
    [split("\n")[] | select(length > 0) | (try fromjson catch null)
      | select(type == "object" and .session_id == $sid and .event == "Stop" and (.t | type) == "number" and .t >= $since)]
    | length > 0' >/dev/null 2>&1
}

# ho_stop_now <stop-id> <names...>: records first for every session, then the force-closes.
ho_stop_now() {
  local id=$1 n bad=0
  shift
  for n in "$@"; do [ ! -e "$HO_RUN_DIR/sessions/$n.json" ] || ho_stop_record "$id" "$n" hard:now || bad=1; done
  for n in "$@"; do
    # A launch that saw the stop by itself has taken its record back.
    [ -e "$HO_RUN_DIR/sessions/$n.json" ] || continue
    if ho_stop_force_close "$id" "$n"; then printf 'closed %s (forced)\n' "$n"; else bad=1; fi
  done
  return "$bad"
}

# ho_stop_left_tickets: after a hard stop, one line per ticket the run was working on. F11 of
# home#253: such a ticket stays in progress on the tracker, and "tickets unblock" refuses it.
ho_stop_left_tickets() {
  local f
  for f in "$HO_RUN_DIR"/orch/*.json; do
    [ -f "$f" ] || continue
    jq -r --arg run "$HO_RUN_DIR" 'select((.phase // "") != "" and .phase != "done" and .phase != "blocked")
      | "ticket \(.ticket) stays in progress (lane phase \(.phase)): \"harness run resume \($run)\" goes on with it, or \"harness tickets release \(.ticket)\" gives it back to ready"' "$f" 2>/dev/null || true
  done
}

# ho_stop_hard <type> <stop-id> <own text> <service-down 0|1>
ho_stop_hard() {
  local type=$1 id=$2 own=$3 down=$4 names n
  ho_session_bind_project || return $?
  # A/B finding 5 (H-138, H-087): the watch script and its wake assertion end first, by their
  # exact PIDs, so it neither restarts the orchestrator closed below nor runs on after the stop.
  ho_watch_end "hard stop $id"
  ho_orch_merge_stop
  names=$(ho_stop_sessions | tr '\n' ' ')
  printf 'sessions: %s\n' "${names:-none}"
  [ -z "${HO_SESSION_NAME-}" ] || [ ! -f "$HO_RUN_DIR/sessions/$HO_SESSION_NAME.json" ] || printf 'self %s (the calling session is not closed by its own stop)\n' "$HO_SESSION_NAME"
  if [ "$type" = hard:message ] && [ "$down" = 1 ]; then
    ho_ledger_append hard-stop-as-now stop_id "$id" reason "the service is down; no message is sent"
    printf 'note: the service is down; no message is sent and the stop acts as hard:now\n'
    type=hard:now
  fi
  if [ "$type" = hard:now ]; then
    [ -z "$own" ] || printf 'note: hard:now sends no message; your own message was not sent (it is in the run ledger)\n'
    # shellcheck disable=SC2086
    ho_stop_now "$id" $names
    return $?
  fi
  local wait force text start deadline i=0 pending="" parked="" escalated="" gone=""
  wait=$(ho_cfg_int '.stop.hard_message.wait_seconds' 120) || return $?
  force=$(ho_cfg '.stop.hard_message.force_send' true) || return $?
  text=$(ho_stop_hard_text)
  [ -z "$own" ] || text="$text $own"
  start=$(date +%s)
  deadline=$((start + wait))
  mkdir -p "$HO_RUN_DIR/stops/$id" || return 1
  # Each session gets its own delivery id (the stop id plus its place), so the chord marker of
  # one delivery never blocks another. The deliveries run side by side; the wait does not wait
  # for them.
  local -a dpids=()
  for n in $names; do
    i=$((i + 1))
    printf '%s\n' "$id-$i" > "$HO_RUN_DIR/stops/$id/$n.delivery"
    (
      if [ "$force" = true ]; then ho_session_deliver "$n" --text "$text" --id "$id-$i" --force-send
      else ho_session_deliver "$n" --text "$text" --id "$id-$i"; fi
    ) > "$HO_RUN_DIR/stops/$id/$n.deliver.log" 2>&1 &
    dpids+=("$!")
    pending="$pending $n"
  done
  # Poll every session until it is gone, parked, or the wait ends. After the wait each session is
  # looked at once more: a poll takes seconds on a busy machine, and a session that parked right
  # after its own check in the last poll was force-closed as not parked (#170).
  local seen rest st last=0 launching=""
  while [ -n "${pending// /}" ]; do
    rest=""
    for n in $pending; do
      st=$(ho_live_session_state "$HO_RUN_DIR/sessions/$n.json" 2>/dev/null || echo unknown)
      if [ "$st" = gone ]; then
        # No process yet: a session that is still launching. Its launcher must find the mark now, not
        # after the wait for the others.
        if [ "$(jq -r '.status // ""' "$HO_RUN_DIR/sessions/$n.json" 2>/dev/null)" = launching ]; then
          : > "$HO_RUN_DIR/sessions/$n.closing" || true
          launching="$launching $n "
        fi
        gone="$gone $n"; continue
      fi
      seen="$HO_RUN_DIR/stops/$id/$n.seen"
      # The message landed after the last poll that did not see it, so a Stop event from that
      # second on counts; a session that parks between two polls is not missed.
      if [ ! -f "$seen" ]; then
        if ho_session_proof "$n" "$(cat "$HO_RUN_DIR/stops/$id/$n.delivery")" >/dev/null 2>&1; then
          cat "$HO_RUN_DIR/stops/$id/$n.miss" 2>/dev/null > "$seen" || echo "$start" > "$seen"
          [ -s "$seen" ] || echo "$start" > "$seen"
        else
          date +%s > "$HO_RUN_DIR/stops/$id/$n.miss"
        fi
      fi
      if [ -f "$seen" ] && ho_stop_parked "$n" "$id" "$(cat "$seen")"; then parked="$parked $n"; continue; fi
      rest="$rest $n"
    done
    pending=$rest
    [ -n "${pending// /}" ] || break
    [ "$last" -eq 0 ] || break
    if [ "$(date +%s)" -ge "$deadline" ]; then last=1; else sleep 0.5; fi
  done
  escalated=$pending
  local bad=0 i
  for n in $gone; do
    # A close refuses a record while its launch command runs, and that command writes the record once more
    # at its end: so it gets a short time to end first. A session that started just before the mark is then
    # closed as any other.
    i=0
    while [ "$(jq -r '.status // ""' "$HO_RUN_DIR/sessions/$n.json" 2>/dev/null)" = launching ] && ho_live_launch_cmd_alive "$HO_RUN_DIR/sessions/$n.json" \
      && [ "$i" -lt "$HO_STOP_LAUNCH_WAIT" ]; do sleep 1; i=$((i + 1)); done
    # The launch saw the stop by itself and took its record back: nothing runs.
    [ -e "$HO_RUN_DIR/sessions/$n.json" ] || { printf 'stopped %s (its launch ended by itself)\n' "$n"; continue; }
    # One that was launching ends as force-closed, so a resume takes it up again (ho_rec_reopen).
    case $launching in *" $n "*) ;; *) ! ho_session_close "$n" >/dev/null 2>&1 || { printf 'stopped %s (process gone)\n' "$n"; continue; } ;; esac
    ho_stop_record "$id" "$n" "its launch had not ended" || bad=1
    if ho_stop_force_close "$id" "$n"; then printf 'closed %s (forced, its launch had not ended)\n' "$n"; else bad=1; fi
  done
  for n in $parked; do
    if ho_session_close "$n" >/dev/null 2>&1; then printf 'closed %s (parked)\n' "$n"
    else bad=1; printf 'harness: parked session %s did not close the normal way\n' "$n" >&2; fi
  done
  if [ -n "${escalated// /}" ]; then
    for n in $escalated; do
      ho_ledger_append hard-stop-escalated stop_id "$id" name "$n" wait_seconds "$wait" reason "not parked within the wait"
    done
    printf 'escalated to hard:now (not parked within %s s):%s\n' "$wait" "$escalated"
    # shellcheck disable=SC2086
    ho_stop_now "$id" $escalated || bad=1
  fi
  # The deliveries end by their own timeouts; each is waited for by its exact process ID.
  for i in ${dpids[@]+"${dpids[@]}"}; do wait "$i" 2>/dev/null || true; done
  return "$bad"
}
