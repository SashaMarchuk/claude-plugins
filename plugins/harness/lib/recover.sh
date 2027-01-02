# shellcheck shell=bash
# Recovery (H-088, H-091, H-092, H-093, H-094, H-114; design D14, D20, D21, D28c, D32,
# D37-LIFECYCLE-1, D37-LIFECYCLE-2, D37-SESSIONS-1, D42h).
#
# The engine reports facts and runs the fixed order; the orchestrator calls "recover <run> tick"
# from its loop and may judge doubts itself (D20). For each ticket whose newest worker session
# reads dead, in this order:
#   1. leave it: a human-stop signal (a STOP file or a stop in force, the ticket's state label
#      changed away from in-progress, or the runtime's exit command typed by a human in the
#      transcript) leaves the ticket stopped (H-093, D20)
#   2. resume the same session by its ID, once, when the D14 conditions hold: the ID is
#      recorded, the transcript is on this machine, the working folder still exists, and the
#      runtime can resume by ID (H-092)
#   3. a new session with the context pack (D14): ticket text and thread (fenced), branch and
#      worktree, the current step, the step reports, the old session ID. Every launch of this
#      engine opens its own terminal tab or pane, so step 3 is also the "fresh terminal" step.
#   4. escalate: when the attempts run out, the ticket goes to blocked with one comment (H-094)
# Attempts and waits (D21): recovery.attempts (3) and recovery.waits_seconds ([60, 300, 900]).
# A failed resume counts as an attempt and the new session follows at once (D14). The late
# attempt (D37-SESSIONS-1) runs once, recovery.late_hours (12; 0 turns it off) after the block,
# while the run is alive, the ticket is still blocked and no human-stop signal exists; if it
# fails, one ledger line and no second comment.
# The attempt clock (D21) stops during outages, limit waits and sleep: each tick adds the time
# since the last tick, at most recovery.tick_cap_seconds (300), so a sleep counts as one cap at
# most; while a wait is open in the ledger (wait-begin with no wait-end), it adds nothing.
#
#   <run>/recovery/<ticket>.json        attempts, clock, phase, late due time (survives an
#                                       orchestrator restart)
#   <run>/recovery/<ticket>.pack.md     the context pack of the newest new session
#
# Reboot (D32, D37-LIFECYCLE-2): nothing starts by itself. "recover last" names the newest
# unfinished run of the project; "recover <run> reopen" resumes each session of the registry
# whose process is gone by its recorded ID (D42h) and leaves every live one. A recorded process
# ID is never signalled. With recovery.ask_first true, reopen asks first: it exits 77 and
# launches nothing unless --yes is given (H-088).
#
# Exit codes: 64 usage, 66 no run, 77 asks first, 78 config.

HO_REC_EXIT_ASK=77

ho_rec_dir() { printf '%s/recovery\n' "$HO_RUN_DIR"; }

ho_rec_settings() {
  HO_REC_ATTEMPTS=$(ho_cfg_int '.recovery.attempts' 3) || return 78
  HO_REC_WAITS=$(ho_cfg '.recovery.waits_seconds | tojson' '[60,300,900]') || return 78
  [ "$HO_REC_WAITS" = null ] && HO_REC_WAITS='[60,300,900]'
  printf '%s' "$HO_REC_WAITS" | jq -e 'type == "array" and length > 0 and all(type == "number" and . >= 0)' >/dev/null 2>&1 || {
    echo "harness: config recovery.waits_seconds must be a list of whole seconds" >&2; return 78; }
  HO_REC_LATE=$(ho_cfg_int '.recovery.late_hours' 12) || return 78
  HO_REC_CAP=$(ho_cfg_int '.recovery.tick_cap_seconds' 300) || return 78
}

# ho_rec_wait_open: 0 while a limit wait or an outage is open in the ledger (D21 clock stops).
# Waits of different reasons, or of different accounts, may overlap (an outage inside a limit wait):
# each is open while its newest line is a begin. Counted, two begins of one wait (the watch script and a
# tick at the same moment) with its one end stopped the clock for the rest of the run (home#460). An end with
# no runtime (from before #339) closes the waits of its account on each runtime.
ho_rec_wait_open() {
  ho_ledger_events | jq -se 'reduce (.[] | select(.kind == "wait-begin" or .kind == "wait-end")) as $e ([];
      [$e.reason // "", $e.account // "", $e.runtime // ""] as $k
      | if $e.kind == "wait-begin" then . + [$k]
        else map(select(.[0:2] != $k[0:2] or ($k[2] != "" and .[2] != $k[2]))) end) | length > 0' >/dev/null 2>&1
}

# A launch refused for now (73 no slot, 74 spawns paused, 75 stopped, 76 outage) is not an
# attempt: the ticket waits for the next tick (D37-LIMITS-4, D21, D22).
ho_rec_refused_now() { case $1 in 73 | 74 | 75 | 76) return 0 ;; esac; return 1; }

# ho_rec_state <ticket>: the ticket's recovery state (JSON).
ho_rec_state() {
  local f s
  f="$(ho_rec_dir)/$1.json"
  s=$(jq -c 'select(type == "object")' "$f" 2>/dev/null) || s=""
  [ -n "$s" ] || s=$(jq -cn --arg t "$1" --argjson now "$(date +%s)" '{ticket: $t, attempts: 0, clock: 0, last_tick: $now, phase: "watching", due: 0, late_due: null, late_done: false}')
  printf '%s\n' "$s"
}
ho_rec_save() { mkdir -p "$(ho_rec_dir)" && printf '%s\n' "$2" | ho_atomic_write "$(ho_rec_dir)/$1.json"; }

# ho_rec_h <args>: the engine itself, as a child process (its own exits stay its own).
ho_rec_h() { HO_PROJECT_DIR=$HO_PROJECT_DIR "$HO_ROOT/bin/harness" "$@"; }

# ho_rec_ticket_state <ticket>: in-progress, blocked, ..., unknown when no state lists it, or unread when
# the tracker did not answer: that says nothing about the ticket.
ho_rec_ticket_state() {
  local s ids
  for s in in-progress blocked ready needs-review done; do
    ids=$(ho_rec_h tickets ids "$s" 2>/dev/null) || { echo unread; return 0; }
    printf '%s\n' "$ids" | grep -qx -- "$1" && { echo "$s"; return 0; }
  done
  echo unknown
}

# ho_rec_human_exit <record>: 0 when the transcript holds the runtime's exit command typed as a
# user line and no close by the harness was under way.
ho_rec_human_exit() {
  local rec=$1 tr profile exitcmd name
  name=$(jq -r .name "$rec")
  [ -e "$HO_RUN_DIR/sessions/$name.closing" ] && return 1
  [ "$(jq -r '.status // ""' "$rec")" = closed ] && return 1
  tr=$(ho_live_transcript "$rec" 2>/dev/null) || tr=""
  [ -n "$tr" ] && [ -r "$tr" ] || return 1
  profile=$(ho_runtime_profile 2>/dev/null) || return 1
  exitcmd=$(jq -r '.exit_command // ""' "$profile")
  [ -n "$exitcmd" ] || return 1
  # The record shape comes from the runtime data (transcript.kind_path and content_path, as in
  # lib/deliver.sh); without them the default shape (type, message.content).
  jq -e --arg x "$exitcmd" --argjson tr "$(jq -c '.transcript // {}' "$profile")" '
    ($tr.user_types // ["user"]) as $ut | ($tr.kind_path // ["type"]) as $kp
    | select(type == "object" and (getpath($kp) as $t | $ut | index($t)))
    | (if $tr.content_path then getpath($tr.content_path) else (.message.content // .content) end // "")
    | if type == "array" then map(.text? // "") | join("") else tostring end
    | gsub("^\\s+|\\s+$"; "") == $x' "$tr" >/dev/null 2>&1
}

# ho_rec_gave_up <ticket>: 0 when recovery does no more for the ticket.
ho_rec_gave_up() {
  case $(jq -r '.phase // ""' "$(ho_rec_dir)/$1.json" 2>/dev/null) in blocked | stopped | late) return 0 ;; esac
  return 1
}

# ho_rec_human_stop <ticket> <record>: print the signal and return 0 when a human stopped it.
ho_rec_human_stop() {
  local st=0 ts
  ho_stopped 2>/dev/null || st=$?
  [ "$st" -ne 1 ] && { echo "stop"; return 0; }
  ts=$(ho_rec_ticket_state "$1")
  case $ts in in-progress) ;; unread) echo unread; return 0 ;; *) echo "ticket state $ts"; return 0 ;; esac
  ho_rec_human_exit "$2" && { echo "exit typed by a human"; return 0; }
  return 1
}

# ho_rec_resumable <record>: the D14 conditions for a resume by ID.
ho_rec_resumable() {
  local rec=$1 sid cwd tr profile
  sid=$(jq -r '.session_id // ""' "$rec"); cwd=$(jq -r '.cwd // ""' "$rec")
  ho_session_uuid_ok "$sid" 2>/dev/null || return 1
  [ -n "$cwd" ] && [ -d "$cwd" ] || return 1
  tr=$(ho_live_transcript "$rec" 2>/dev/null) || tr=""
  [ -n "$tr" ] && [ -r "$tr" ] || return 1
  profile=$(ho_runtime_profile "$(jq -r '.runtime // "" | strings' "$rec")" 2>/dev/null) || return 1
  jq -e '(.argv.resume | type) == "array" and (.argv.resume | length) > 0' "$profile" >/dev/null 2>&1
}

# ho_rec_pack <ticket> <record> <file>: write the context pack (D14).
ho_rec_pack() {
  local t=$1 rec=$2 out=$3 cwd branch step reports
  cwd=$(jq -r '.cwd // ""' "$rec")
  branch=$( [ -d "$cwd" ] && git -C "$cwd" rev-parse --abbrev-ref HEAD 2>/dev/null ) || branch=""
  step=$(ho_ledger_events | jq -r --arg t "$t" 'select(.kind == "step-begin" and (.ticket | tostring) == $t) | .step' | tail -n 1)
  reports=$(ho_ledger_events | jq -r --arg t "$t" 'select((.kind == "step-done" or .kind == "step") and (.ticket | tostring) == $t) | "- \(.step // "?"): \(.result // "")"')
  {
    printf '# Continue ticket %s (recovery context pack)\n\n' "$t"
    printf 'A session working on this ticket stopped. Continue the work from the current step; do not start over.\n\n'
    printf -- '- Old session ID (for reference): %s\n' "$(jq -r '.session_id // "-"' "$rec")"
    printf -- '- Worktree: %s\n' "${cwd:--}"
    printf -- '- Branch: %s\n' "${branch:--}"
    printf -- '- Current step: %s\n' "${step:--}"
    # The run wiring (lib/orch.sh) reads the step result from this file; a new session writes it.
    if [ -n "$step" ] && [ -f "$HO_RUN_DIR/orch/$t.json" ]; then
      printf -- '- Step result file: %s (first line pass, fail: <reason> or blocked: <question>)\n' "$HO_RUN_DIR/orch/$t/$step.result"
    fi
    printf '\n'
    printf '## Step reports\n\n%s\n\n' "${reports:-none}"
    printf '## Ticket text and thread\n\n'
    # The text a session gets (H-022, H-144): a change the run did not accept stays out.
    ho_rec_h intake "$HO_RUN_DIR" text "$t" 2>/dev/null || printf '(the ticket could not be read)\n'
  } > "$out"
}

# ho_rec_base <name>: the session name without a recovery suffix.
ho_rec_base() { printf '%s\n' "$1" | sed -E 's/-r[0-9]+$//'; }

# ho_rec_step_open <ticket>: 0 when the ticket's last step that reached a worker (orch-step-start)
# has no result file yet: that worker was cut off in its step. A done step, or no step, is 1.
# A step whose send or launch was cut off with its tick has no such line yet: the record names it (#336).
ho_rec_step_open() {
  local s
  s=$(jq -r 'if (.session // "") == "" then .delivery.step // ((.launching // "") | split(" ")[0]) // "" else "" end' "$HO_RUN_DIR/orch/$1.json" 2>/dev/null) || s=""
  [ -n "$s" ] || s=$(ho_ledger_events | jq -rs --arg t "$1" '[.[] | select(.kind == "orch-step-start" and ((.ticket // "") | tostring) == $t)] | last | .step // empty' 2>/dev/null) || s=""
  case $s in '' | */* | .*) return 1 ;; esac
  [ ! -e "$HO_RUN_DIR/orch/$1/$s.result" ]
}

# ho_rec_continue <name>: a worker resumed in a terminal takes no prompt, so it waits at an empty
# input line and its step never goes on (home#231). It gets the continue instruction through
# "session deliver" with its proof: tried again only while delivery proves it was not sent (the
# session may still be starting), at most HO_REC_CONTINUE_TRIES times; otherwise one owner
# action. A headless resume has the continue prompt already.
HO_REC_CONTINUE_TRIES=${HO_REC_CONTINUE_TRIES:-6} HO_REC_CONTINUE_GAP=${HO_REC_CONTINUE_GAP:-5}
ho_rec_continue() {
  local n=$1 r="$HO_RUN_DIR/sessions/$1.json" f i=0 rc id outcome=not-sent
  [ "$(jq -r '.headless // false' "$r" 2>/dev/null)" != true ] || return 0
  f=$(ho_session_continue_prompt) || f=""
  while [ -n "$f" ] && [ "$outcome" = not-sent ] && [ "$i" -lt "$HO_REC_CONTINUE_TRIES" ]; do
    [ "$i" -eq 0 ] || sleep "$HO_REC_CONTINUE_GAP"
    i=$((i + 1)); rc=0
    id="ho-wcont-$(printf '%s' "$n" | cksum | awk '{ print $1 }')-$i-$(date +%s)"
    ho_rec_h session "$HO_RUN_DIR" deliver "$n" --id "$id" --file "$f" >/dev/null 2>&1 || rc=$?
    outcome=$(ho_limits_continue_outcome "$id" "$rc")
  done
  ho_ledger_append worker-continue name "$n" outcome "$outcome" tries "$i"
  [ "$outcome" = delivered ] || ho_ledger_append owner-action title "session $n did not take the continue instruction" \
    why "it was resumed by its ID and waits at an empty input line; the continue instruction ended $outcome after $i tries" \
    command "harness session $HO_RUN_DIR deliver $n --file $HO_RUN_DIR/continue.md" verify "the session goes on with its task"
  return 0
}

# ho_rec_launch <ticket> <record> <how: resume|new> <n>: launch the attempt; 0 started.
ho_rec_launch() {
  local t=$1 rec=$2 how=$3 n=$4 name new cwd pack rc=0
  name=$(jq -r .name "$rec"); cwd=$(jq -r '.cwd // ""' "$rec")
  # A new count of attempts (a ready label) meets the names of the earlier one.
  local k=$n
  while new="$(ho_rec_base "$name")-r$k"; [ -e "$HO_RUN_DIR/sessions/$new.json" ]; do k=$((k + 1)); done
  # H-075: a new attempt runs on the runtime of the session it replaces, read-only if that was.
  local -a rtargs=()
  local rrt
  rrt=$(jq -r '.runtime // "" | strings' "$rec" 2>/dev/null) || rrt=""
  [ -z "$rrt" ] || rtargs=(--runtime "$rrt")
  [ "$(jq -r '.read_only // false' "$rec" 2>/dev/null)" != true ] || rtargs+=(--read-only)
  if [ "$how" = resume ]; then
    # The old record is closed the normal way first (a gone process is only marked closed); a
    # resume never runs beside an open record of the same session ID.
    ho_rec_h session "$HO_RUN_DIR" close "$name" >/dev/null 2>&1 || true
    ho_rec_h session "$HO_RUN_DIR" launch --role worker --name "$new" --cwd "$cwd" --ticket "$t" \
      --resume "$(jq -r .session_id "$rec")" ${rtargs[@]+"${rtargs[@]}"} >/dev/null 2>&1 || rc=$?
    [ "$rc" -ne 0 ] || ! ho_rec_step_open "$t" || ho_rec_continue "$new"
  else
    pack="$(ho_rec_dir)/$t.pack.md"
    ho_rec_pack "$t" "$rec" "$pack"
    ho_rec_h session "$HO_RUN_DIR" launch --role worker --name "$new" --cwd "$cwd" --ticket "$t" \
      --prompt "$pack" ${rtargs[@]+"${rtargs[@]}"} >/dev/null 2>&1 || rc=$?
  fi
  ho_ledger_append recover-attempt ticket "$t" name "$new" how "$how" attempt "$n" from "$name" rc "$rc"
  return "$rc"
}

# ho_rec_live <record>: the liveness "session status" gives. A closed record of this run is
# closed whatever its processes do (ho_live_verdict), so only the others cost a status call.
ho_rec_live() {
  local v
  v=$(jq -r --arg run "$HO_RUN_ID" 'select(type == "object" and .run == $run and .status == "closed") | "closed"' "$1" 2>/dev/null) || v=""
  [ -z "$v" ] || { echo closed; return 0; }
  v=$(ho_rec_h session "$HO_RUN_DIR" status "$(jq -r '.name // ""' "$1" 2>/dev/null)" 2>/dev/null < /dev/null | jq -r '.liveness // "unknown"' 2>/dev/null) || v=""
  printf '%s\n' "${v:-unknown}"
}

# ho_rec_newest <ticket>: the newest worker record of the ticket.
ho_rec_newest() {
  local f best="" bt="" c
  while IFS=$'\t' read -r c f; do
    [ -n "$f" ] || continue
    if [ -z "$best" ] || [[ "$c" > "$bt" ]] || { [ "$c" = "$bt" ] && [[ "$f" > "$best" ]]; }; then best=$f; bt=$c; fi
  done < <(ho_sess_q 'select(type == "object" and .role == "worker" and ((.ticket // "") | tostring) == $t)
    | "\(.created // "-")\t\(input_filename)"' --arg t "$1")
  [ -n "$best" ] && printf '%s\n' "$best"
}

# ho_rec_block <ticket> <reason> [again]: escalate: blocked with one comment (H-094, D20). 1 when the tracker did
# not take it: the caller then tries again at the next pass ("again": a reason that is there already is
# not posted twice).
ho_rec_block() {
  local t=$1 why f
  f=$(mktemp "${TMPDIR:-/tmp}/ho-rec.XXXXXX")
  why=$2
  printf '%s\n' "$why" > "$f"
  HO_TK_ASK_AGAIN=${3:-} ho_rec_h tickets block "$t" "$f" >/dev/null 2>&1 || { rm -f "$f"; return 1; }
  rm -f "$f"
  ho_ledger_append recover-blocked ticket "$t" reason "$why"
}

# ho_rec_finished <ticket> <record>: 0 when the session ran without a terminal, its exit code
# is 0 and a step result of the ticket (<run>/orch/<ticket>/*.result) is newer than its launcher
# (written at launch), so a result left by an earlier session never counts.
ho_rec_finished() {
  local rec=$2 base launcher
  [ "$(jq -r '.mode // ""' "$rec" 2>/dev/null)" = noninteractive ] || return 1
  base=${rec%.json}
  [ "$(head -n 1 "$base.exit" 2>/dev/null | tr -d ' \r')" = 0 ] || return 1
  launcher=$(jq -r '.launcher // ""' "$rec" 2>/dev/null) || launcher=""
  [ -n "$launcher" ] && [ -f "$launcher" ] || return 1
  [ -d "$HO_RUN_DIR/orch/$1" ] || return 1
  [ -n "$(find "$HO_RUN_DIR/orch/$1" -maxdepth 1 -type f -name '*.result' -newer "$launcher" 2>/dev/null | head -n 1)" ]
}

# ho_rec_tick_one <ticket>: one pass of the order for one ticket. Prints what it did.
ho_rec_tick_one() {
  local t=$1 s rec live now delta sig n wait how rc
  s=$(ho_rec_state "$t")
  now=$(date +%s)
  delta=$(jq -n --argjson s "$s" --argjson now "$now" --argjson cap "$HO_REC_CAP" '[([($now - $s.last_tick), 0] | max), $cap] | min')
  ho_rec_wait_open && delta=0
  s=$(jq -c --argjson d "$delta" --argjson now "$now" '.clock += $d | .last_tick = $now' <<<"$s")
  rec=$(ho_rec_newest "$t") || { ho_rec_save "$t" "$s"; return 0; }
  live=$(ho_rec_live "$rec")
  case $(jq -r .phase <<<"$s") in
    blocked)
      # The late attempt (D37-SESSIONS-1).
      if [ "$(jq -r '.late_done' <<<"$s")" != true ] && [ "$(jq -r '.late_due // "null"' <<<"$s")" != null ] \
        && jq -e '.clock >= .late_due' <<<"$s" >/dev/null && [ "$live" != working ]; then
        local ts
        ts=$(ho_rec_ticket_state "$t")
        [ "$ts" != unread ] || { ho_rec_save "$t" "$s"; echo "late attempt for ticket $t waits: the tracker does not answer"; return 0; }
        s=$(jq -c '.late_done = true' <<<"$s"); ho_rec_save "$t" "$s"
        if [ "$ts" != blocked ] || [ "$(ho_ledger_events | jq -r --arg t "$t" 'select(.ticket == $t and (.kind == "recover-blocked" or .kind == "recover-unblocked")) | .kind' | tail -n 1)" != recover-blocked ]; then
          ho_ledger_append recover-late-skipped ticket "$t" reason "the ticket is no longer blocked for the same reason"
          echo "late attempt skipped for ticket $t"; return 0
        fi
        sig=$(ho_rec_human_stop_blocked "$t") && { ho_ledger_append recover-late-skipped ticket "$t" reason "$sig"; echo "late attempt skipped for ticket $t: $sig"; return 0; }
        rc=0; ho_rec_launch "$t" "$rec" new "$(( $(jq -r .attempts <<<"$s") + 1 ))" || rc=$?
        if ho_rec_refused_now "$rc"; then
          s=$(jq -c '.late_done = false' <<<"$s"); ho_rec_save "$t" "$s"
          echo "late attempt for ticket $t waits: the launch was refused for now (rc $rc)"; return 0
        fi
        s=$(jq -c '.attempts += 1 | .phase = "late"' <<<"$s"); ho_rec_save "$t" "$s"
        [ "$rc" -eq 0 ] && echo "late attempt for ticket $t" || { ho_ledger_append recover-late-failed ticket "$t" rc "$rc"; echo "late attempt for ticket $t failed"; }
        return 0
      fi
      ho_rec_save "$t" "$s"; return 0 ;;
    late)
      if [ "$live" = dead ] && [ "$(jq -r '.late_failed // false' <<<"$s")" != true ]; then
        ho_ledger_append recover-late-failed ticket "$t" name "$(jq -r .name "$rec")"
        s=$(jq -c '.late_failed = true' <<<"$s")
        ho_slot_give_all "$(jq -r .name "$rec")"
      fi
      ho_rec_save "$t" "$s"; return 0 ;;
    stopped) ho_rec_save "$t" "$s"; return 0 ;;
  esac
  # A record that recovery itself closed for a resume that was refused for now still needs it.
  if [ "$live" = closed ] && [ "$(jq -r '.pending_from // ""' <<<"$s")" = "$(jq -r .name "$rec")" ]; then live=dead; fi
  [ "$live" = dead ] || { ho_rec_save "$t" "$s"; return 0; }
  # A headless session whose turn ended with instructions in its queue gets its next turn from
  # the watch script (lib/deliver.sh ho_deliver_queue_drain); recovery leaves it alone.
  if [ "$(jq -r '.headless // false' "$rec")" = true ] && ho_deliver_queued "$(jq -r '.session_id // ""' "$rec")"; then
    ho_rec_save "$t" "$s"
    echo "ticket $t: session $(jq -r .name "$rec") has queued instructions; its next turn comes from the watch script"
    return 0
  fi
  # E2 of the 1.0.4 evaluation: a session without a terminal ends by itself when its step is done.
  # One that exited 0 and left a step result newer than its launch finished; it is not relaunched
  # (the tick reads the result). One ledger line per session.
  if ho_rec_finished "$t" "$rec"; then
    if [ "$(jq -r '.finished_ok // ""' <<<"$s")" != "$(jq -r .name "$rec")" ]; then
      s=$(jq -c --arg n "$(jq -r .name "$rec")" '.finished_ok = $n' <<<"$s")
      ho_ledger_append recover-skipped ticket "$t" name "$(jq -r .name "$rec")" reason "the session ended with exit 0 and a step result"
    fi
    ho_rec_save "$t" "$s"
    echo "ticket $t: session $(jq -r .name "$rec") ended with its result; not relaunched"
    return 0
  fi
  # A dead session: the fixed order (D20).
  if sig=$(ho_rec_human_stop "$t" "$rec"); then
    if [ "$sig" = unread ]; then ho_rec_save "$t" "$s"; echo "ticket $t waits: the tracker does not answer"; return 0; fi
    if [ "$sig" = stop ]; then
      # A run-level stop is not sticky: after a resume the ticket is recovered as usual. One
      # ledger line per stop.
      ho_stop_read
      if [ "$(jq -r '.left_stop // ""' <<<"$s")" != "${HO_STOP_ID:-file}" ]; then
        s=$(jq -c --arg id "${HO_STOP_ID:-file}" '.left_stop = $id' <<<"$s")
        ho_ledger_append recover-left ticket "$t" name "$(jq -r .name "$rec")" reason "human stop: $sig"
      fi
      ho_rec_save "$t" "$s"
      echo "ticket $t left stopped ($sig)"
      return 0
    fi
    s=$(jq -c '.phase = "stopped"' <<<"$s"); ho_rec_save "$t" "$s"
    ho_slot_give_all "$(jq -r .name "$rec")"
    ho_ledger_append recover-left ticket "$t" name "$(jq -r .name "$rec")" reason "human stop: $sig"
    echo "ticket $t left stopped ($sig)"
    return 0
  fi
  n=$(jq -r .attempts <<<"$s")
  if [ "$n" -ge "$HO_REC_ATTEMPTS" ]; then
    local cause=""
    ho_ledger_events | jq -e --arg t "$t" 'select(.kind == "oom-check" and .ticket == $t and .result == "confirmed")' >/dev/null 2>&1 \
      && cause=" The cause was a confirmed out-of-memory stop of its container (D37-LIMITS-4)."
    ho_rec_block "$t" "Recovery attempts ran out: $n attempts failed for this ticket's session.$cause The ticket is blocked; set the ready label to try again." "$(jq -r 'if .block_failed then "1" else "" end' <<<"$s")" || {
      local bf
      bf=$(( $(jq -r '.block_failed // 0' <<<"$s") + 1 ))
      [ "$bf" -ne 1 ] || ho_ledger_append recover-block-failed ticket "$t"
      [ "$bf" -ne 10 ] || ho_ledger_append owner-action title "ticket $t is blocked, but the tracker does not take it" \
        why "its session could not be recovered, and the block failed $bf times in a row" command "harness tickets show $t" verify "the ticket is blocked; the next passes try again by themselves"
      ho_rec_save "$t" "$(jq -c --argjson n "$bf" '.block_failed = $n' <<<"$s")"
      echo "ticket $t: attempts ran out, and the tracker does not take the block; the next pass tries again"
      return 0
    }
    s=$(jq -c --argjson late "$HO_REC_LATE" '.phase = "blocked" | del(.block_failed) | .late_due = (if $late > 0 then .clock + $late * 3600 else null end)' <<<"$s")
    ho_rec_save "$t" "$s"
    # The session is proven dead, and nothing starts it again by itself: its worker place is free, or a run
    # with one worker takes no ticket any more.
    ho_slot_give_all "$(jq -r .name "$rec")"
    echo "ticket $t blocked: attempts ran out"
    return 0
  fi
  # The wait before this attempt, on the clock that stops during waits and sleep (D21).
  if [ "$(jq -r '.waiting_since // "null"' <<<"$s")" = null ]; then s=$(jq -c '.waiting_since = .clock' <<<"$s"); fi
  wait=$(jq -n --argjson w "$HO_REC_WAITS" --argjson n "$n" '$w[[($n), ($w | length - 1)] | min]')
  if ! jq -e --argjson w "$wait" '.clock - .waiting_since >= $w' <<<"$s" >/dev/null; then
    ho_rec_save "$t" "$s"; echo "ticket $t waits before attempt $((n + 1))"; return 0
  fi
  how=new
  [ "$n" -eq 0 ] && ho_rec_resumable "$rec" && how=resume
  s=$(jq -c '.attempts += 1 | del(.waiting_since)' <<<"$s"); ho_rec_save "$t" "$s"
  rc=0; ho_rec_launch "$t" "$rec" "$how" "$((n + 1))" || rc=$?
  if ho_rec_refused_now "$rc"; then
    s=$(jq -c --arg n "$(jq -r .name "$rec")" '.attempts -= 1 | .pending_from = $n | .waiting_since = .clock' <<<"$s"); ho_rec_save "$t" "$s"
    echo "ticket $t waits: the launch was refused for now (rc $rc); no attempt counted"
    return 0
  fi
  s=$(jq -c 'del(.pending_from)' <<<"$s"); ho_rec_save "$t" "$s"
  if [ "$rc" -ne 0 ] && [ "$how" = resume ] && [ "$((n + 1))" -lt "$HO_REC_ATTEMPTS" ]; then
    # A failed or refused resume counts as an attempt; the new session starts at once (D14).
    echo "ticket $t: resume failed (rc $rc); a new session follows"
    s=$(jq -c '.attempts += 1' <<<"$s"); ho_rec_save "$t" "$s"
    how=new; n=$((n + 1)); rc=0
    ho_rec_launch "$t" "$rec" new "$((n + 1))" || rc=$?
    if ho_rec_refused_now "$rc"; then
      s=$(jq -c --arg n "$(jq -r .name "$rec")" '.attempts -= 1 | .pending_from = $n' <<<"$s"); ho_rec_save "$t" "$s"
      echo "ticket $t waits: the launch was refused for now (rc $rc); no attempt counted"
      return 0
    fi
  fi
  echo "ticket $t: attempt $((n + 1)) $how rc $rc"
}

# ho_rec_human_stop_blocked <ticket>: human-stop signals for a blocked ticket (no state check).
ho_rec_human_stop_blocked() {
  local st=0
  ho_stopped 2>/dev/null || st=$?
  [ "$st" -ne 1 ] && { echo "stop"; return 0; }
  return 1
}

# recover <run> tick: one pass over every ticket with a worker session.
ho_rec_tick() {
  local t
  ho_rec_settings || return 78
  ho_tk_bind_project_dir
  for t in $(ho_sess_q 'select(type == "object" and .role == "worker") | .ticket // empty | tostring' | sort -u); do
    case $t in '' | *[!0-9]*) continue ;; esac
    ho_rec_tick_one "$t"
  done
}

# recover last: the newest run of this project that has not ended.
ho_rec_last() {
  local proj d best=""
  proj=$(ho_project_root) || { echo "harness: no project here" >&2; return 66; }
  for d in "$proj/.harness/runs"/*/; do
    d=${d%/}
    [ -f "$d/run.json" ] || continue
    ( ho_run_open "$d" >/dev/null 2>&1 && ! ho_run_ended ) 2>/dev/null || continue
    best=$d
  done
  [ -n "$best" ] || { echo "harness: no unfinished run in this project" >&2; return 66; }
  printf '%s\n' "$best"
}

# recover <run> reopen [--yes]: resume every session whose process is gone, by its recorded ID
# (D42h, D37-LIFECYCLE-2). A live session is left alone; no recorded PID is ever signalled.
ho_rec_reopen() {
  local yes=0 f name live role sid cwd ticket rc n=0 nn
  [ "${1-}" = --yes ] && yes=1
  if [ "$(ho_cfg '.recovery.ask_first' 'false')" = true ] && [ "$yes" -eq 0 ]; then
    echo "harness: recovery.ask_first is on; run again with --yes to resume the run's sessions" >&2
    return "$HO_REC_EXIT_ASK"
  fi
  # Of the closed records only two kinds can still be reopened (below): a worker that a hard stop
  # closed, and one whose earlier reopen failed. The rest are left out in one read: with a few
  # hundred closed records this pass took over 8 minutes and found nothing (home#401).
  local list again
  again=$(ho_ledger_events | jq -cs '[.[] | select(.kind == "reopen" and .rc != "0") | .from // empty] | unique' 2>/dev/null) || again='[]'
  list=$(ho_sess_q 'select(type == "object") | select((.status // "") != "closed"
      or (.role == "worker" and .closed_reason == "force-closed") or (.name as $n | $again | index([$n]) != null))
    | input_filename' --argjson again "${again:-[]}")
  while IFS= read -r f <&9; do
    [ -f "$f" ] || continue
    name=$(jq -r '.name // ""' "$f" 2>/dev/null); [ -n "$name" ] || continue
    live=$(ho_rec_live "$f")
    # A session closed by an earlier reopen whose launch failed is tried again.
    if [ "$live" = closed ] && ho_ledger_events | jq -e --arg n "$name" 'select(.kind == "reopen" and .from == $n and .rc != "0")' >/dev/null 2>&1; then live=dead; fi
    # home#231: a worker that a hard stop closed while its ticket's last step had begun with no
    # result yet was cut off in that step: it is resumed as one whose process died, or its ticket
    # waits for ever (recovery acts on dead sessions only). A worker whose step was done stays
    # closed. The orchestrator and the watcher come back by their own restart.
    if [ "$live" = closed ] && [ "$(jq -r '"\(.role // "")/\(.closed_reason // "")"' "$f" 2>/dev/null)" = worker/force-closed ] \
      && ho_rec_step_open "$(jq -r '.ticket // "" | tostring' "$f" 2>/dev/null)"; then live=dead; fi
    [ "$live" = dead ] || continue
    # A session that a later reopen or recovery already replaced is not reopened twice.
    ho_ledger_events | jq -e --arg n "$name" 'select((.kind == "recover-attempt" or .kind == "reopen") and .from == $n and .rc == "0")' >/dev/null 2>&1 && continue
    role=$(jq -r .role "$f"); sid=$(jq -r '.session_id // ""' "$f"); cwd=$(jq -r '.cwd // ""' "$f"); ticket=$(jq -r '.ticket // "" | tostring' "$f")
    # Issue #309: an orchestrator that saw the run end is not resumed; its own restart starts a new one.
    [ "$role" != orchestrator ] || ! ho_session_saw_end "$name" "$sid" || continue
    # home#468: nor is one whose instructions name another engine version, or one that is to be replaced.
    # home#477: the context watcher of a run from before 1.0.15 does not come back; the watch script does its work.
    case $role in
      orchestrator) [ ! -e "$HO_RUN_DIR/sessions/$name.handover" ] && [ ! -e "$HO_RUN_DIR/sessions/$name.handover-tried" ] && ! ho_session_old_engine "$HO_RUN_DIR/handoff.md" "$name" || continue ;;
      watcher) ho_rec_h session "$HO_RUN_DIR" close "$name" >/dev/null 2>&1 || true; continue ;;
    esac
    # Issue #154: a session ID exists only in its own runtime, so the reopen runs on the runtime
    # of the session it resumes, read-only if that was (as ho_rec_launch does, H-075); a step on a
    # second runtime is never resumed on the main one.
    local -a rtargs=()
    local rrt
    rrt=$(jq -r '.runtime // "" | strings' "$f" 2>/dev/null) || rrt=""
    [ -z "$rrt" ] || rtargs=(--runtime "$rrt")
    [ "$(jq -r '.read_only // false' "$f" 2>/dev/null)" != true ] || rtargs+=(--read-only)
    n=$((n + 1))
    rc=0
    ho_rec_h session "$HO_RUN_DIR" close "$name" >/dev/null 2>&1 || true
    nn="$(ho_rec_base "$name")-o$(date +%s)$n"
    ho_rec_h session "$HO_RUN_DIR" launch --role "$role" --name "$nn" --cwd "$cwd" --resume "$sid" \
      ${ticket:+--ticket "$ticket"} ${rtargs[@]+"${rtargs[@]}"} >/dev/null 2>&1 || rc=$?
    ho_ledger_append reopen from "$name" session_id "$sid" rc "$rc"
    # A session resumed by its ID in a terminal waits at an empty input line (home#460: after a reboot
    # the orchestrator sat there and nothing ran a tick). The orchestrator gets its instruction from
    # the watch script, which starts after this loop: told here, its tick could start the recovery of
    # a worker that the loop is still to reopen.
    if [ "$rc" -eq 0 ]; then
      case $role in
        worker) ! ho_rec_step_open "$ticket" || ho_rec_continue "$nn" ;;
        orchestrator)
          [ "$(jq -r '.headless // false' "$HO_RUN_DIR/sessions/$nn.json" 2>/dev/null)" = true ] \
            || ho_watch_save "$(ho_watch_state | jq -c --arg n "$nn" '.continue_pending = $n | .continue_tries = 0')" ;;
        *) # A validator whose verdict is recorded has nothing left to do.
          [ "$role" = validator ] && [ -n "$ticket" ] \
            && [ -f "$HO_RUN_DIR/verdicts/$(ho_orch_get "$ticket" lane)/$(ho_orch_get "$ticket" sha).json" ] || ho_rec_continue "$nn" ;;
      esac
    elif [ "$role" = worker ] && [ -n "$ticket" ] && ho_rec_step_open "$ticket"; then
      # Its record is closed now, and recovery acts on a closed one only when its state names it.
      ho_rec_save "$ticket" "$(ho_rec_state "$ticket" | jq -c --arg n "$name" '.pending_from = $n')" || true
    fi
    printf 'reopen %s session %s rc %s\n' "$name" "$sid" "$rc"
  done 9<<EOF_LIST
$list
EOF_LIST
  [ "$n" -gt 0 ] || echo "nothing to reopen"
}

ho_rec_usage() {
  cat >&2 <<'USAGE'
usage: harness recover last                 the newest unfinished run of this project
       harness recover <run-dir> tick       one recovery pass over the run's tickets (D20 order)
       harness recover <run-dir> reopen [--yes]
                                            resume every session whose process is gone by its ID
       harness recover <run-dir> state <ticket>
                                            the ticket's recovery state, one JSON line
USAGE
}

ho_rec_main() {
  [ "${1-}" = last ] && { ho_rec_last; return $?; }
  [ $# -ge 2 ] || { ho_rec_usage; exit 64; }
  ho_run_open "$1"
  HO_PROJECT_DIR=${HO_PROJECT_DIR:-$(dirname "$(dirname "$(dirname "$HO_RUN_DIR")")")}
  export HO_PROJECT_DIR
  case $2 in
    tick) ho_rec_tick ;;
    reopen) shift 2; ho_rec_reopen "$@" ;;
    state) [ -n "${3-}" ] || { ho_rec_usage; exit 64; }; ho_rec_state "$3" ;;
    *) ho_rec_usage; exit 64 ;;
  esac
}
