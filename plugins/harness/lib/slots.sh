# shellcheck shell=bash
# Slots: the worker cap, the heavy-work slot and stage limits, enforced by the engine.
# H-104: the worker cap is set before launch (run new --workers N) or in the config
# (limits.workers); default 1, minimum 1, no shipped maximum. H-105 and D26a: a start takes a
# slot under one lock and the count is checked inside it; when two starts race for the last
# slot, one gets it and the other waits. H-107 and D26: one heavy job at a time from a
# shipped list of six types, and one browser stage at a time. The orchestrator may add a heavy
# type for a run but never raise a limit: limits come from the stamp written at run start. A person
# may change the worker cap of a live run within a maximum (issue #250, ho_slot_workers_main).
# S8-21: no free-memory check.
#
#   <run>/limits.json                    {workers, heavy, stages}: written by run new; after
#                                        that only the worker cap changes (run workers, and
#                                        lib/resources.sh), under the slot lock
#   <run>/slots/<kind>/<holder>.json     one slot held by one session (kind: worker, heavy,
#                                        stage-<id>)
#   <run>/slots/heavy-ops.extra          heavy types added for this run, one JSON line each
#   <run>/slots/.lock                    the lock (a folder; mkdir is atomic)
#
# A holder is a session of this run. Its slot is freed by release (a heavy or stage slot only from
# inside the holder session; ho_life_self of lib/lifecycle.sh), by session close, or when
# the session reads dead (every recorded process of it is gone) or closed (lib/liveness.sh), or
# its record is gone. The age of a record or a slot never frees a slot. A session that
# needs a stage slot and the heavy slot takes the stage slot first.
# Exit codes: 64 usage, 65 refused, 66 no such session, 73 no free slot (try again later),
# 78 bad limit in the config.

HO_SLOT_NOSLOT=73

# ho_slot_limit <kind>: the limit for a kind. A run without a readable limits.json gets 1, the
# lowest limit, so a damaged stamp can never widen anything.
ho_slot_limit() {
  local kind=$1 v
  v=$(jq -r --arg k "$kind" '
      if $k == "worker" then .workers elif $k == "heavy" then .heavy
      elif ($k | startswith("stage-")) then (.stages[$k[6:]] // 1) else null end' "$HO_RUN_DIR/limits.json" 2>/dev/null) || v=""
  case $v in '' | *[!0-9]* | 0) v=1 ;; esac
  printf '%s\n' "$v"
}

# ho_slot_kind <token>: worker, heavy or stage:<id> -> the folder name.
ho_slot_kind() {
  case ${1-} in
    worker | heavy) printf '%s\n' "$1" ;;
    stage:*)
      printf '%s' "${1#stage:}" | grep -Eq '^[a-z][a-z0-9-]{0,39}$' || { printf 'harness: stage id %s must use a-z 0-9 -\n' "${1#stage:}" >&2; return 65; }
      printf 'stage-%s\n' "${1#stage:}"
      ;;
    *) printf 'harness: slot kind must be worker, heavy or stage:<id>, not %s\n' "${1-}" >&2; return 64 ;;
  esac
}

# ho_heavy_ops: every heavy type id for this run, the shipped six first.
ho_heavy_ops() {
  jq -r '.ops[].id' "$HO_ROOT/limits/heavy-ops.json" || { echo "harness: cannot read the shipped heavy list" >&2; return 78; }
  [ -f "$HO_RUN_DIR/slots/heavy-ops.extra" ] || return 0
  jq -r 'select(type == "object") | .id // empty' "$HO_RUN_DIR/slots/heavy-ops.extra" 2>/dev/null || true
}

# ---- the lock: a folder made by mkdir, held only for a count and one file write. Safety does
# not rest on it alone: after its write, a taker counts again and backs out when over the limit,
# so two takers can never both keep the last slot.
ho_slot_lock_take() {
  local lock="$HO_RUN_DIR/slots/.lock" n=0 t
  until mkdir "$lock" 2>/dev/null; do
    t=$(ho_live_mtime "$lock")
    if [ -n "$t" ] && [ $(( $(date +%s) - t )) -ge 30 ]; then
      rm -rf "$lock" 2>/dev/null || true
      continue
    fi
    n=$((n + 1))
    [ "$n" -lt 1200 ] || { printf 'harness: the slot lock %s is held; nothing taken\n' "$lock" >&2; return 1; }
    sleep 0.05
  done
  printf '%s\n' "$$" > "$lock/pid" 2>/dev/null || true
}

# ho_slot_free_dead <kind-dir>: remove slots whose holder has no record or reads dead or closed;
# print one "<holder>\t<reason>" line for each. Called under the lock.
# A slot is freed only by a proven end, never by age (H-105). Before a "dead" holder's slot is
# freed, its close flag is written and the verdict is read again: a launcher records itself
# before it reads that flag, so either the second read sees the launcher alive and the slot is
# kept, or the launcher sees the flag and starts no session.
ho_slot_free_dead() {
  local f holder rec v
  for f in "$1"/*.json; do
    [ -f "$f" ] || continue
    holder=$(basename "$f" .json)
    rec="$HO_RUN_DIR/sessions/$holder.json"
    if [ ! -f "$rec" ]; then
      rm -f "$f" && printf '%s\tno session record\n' "$holder"
      continue
    fi
    v=$(ho_live_verdict "$rec")
    if [ "$v" = dead ]; then
      : > "$HO_RUN_DIR/sessions/$holder.closing" 2>/dev/null || continue
      v=$(ho_live_verdict "$rec")
    fi
    case $v in dead | closed) rm -f "$f" && printf '%s\tsession %s\n' "$holder" "$v" ;; esac
  done
}

ho_slot_count() {
  local f n=0
  for f in "$1"/*.json; do [ -f "$f" ] && n=$((n + 1)); done
  printf '%s\n' "$n"
}

# ho_slot_try <kind> <holder> <op>: one attempt. 0 taken (or already held), 73 full.
# Prints the freed slots for the ledger.
ho_slot_try() {
  local kind=$1 holder=$2 op=$3 dir="$HO_RUN_DIR/slots/$1" limit rc=0 hrec hv st
  mkdir -p "$dir" || return 1
  ho_slot_lock_take || return 1
  (
    trap 'rm -rf "$HO_RUN_DIR/slots/.lock"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    [ -f "$dir/$holder.json" ] && exit 0
    # The stop rule is read here, under the lock, at every try, so a stop recorded during a wait
    # is seen even when the slot frees before the next poll (review of PR #99). A worker slot
    # starts new work: a stop refuses it, except for a ticket that a soft:ticket stop lets
    # finish. A heavy or stage slot serves a session that already runs: a soft stop lets that
    # session finish its step (D25a, H-086). An unknown stop state refuses every kind.
    st=0
    if [ "$kind" = worker ]; then
      ho_stop_gate "$(jq -r '.ticket // ""' "$HO_RUN_DIR/sessions/$holder.json" 2>/dev/null || true)" || st=$?
    else
      ho_stop_gate_soft || st=$?
    fi
    [ "$st" -eq 0 ] || { echo "harness: the run is stopped (or its stop state is unknown); no slot taken" >&2; exit 75; }
    # The holder is checked again here, under the lock, at every try: a session that was closed
    # or ended while it waited for the slot gets none (review of PR #99).
    hrec="$HO_RUN_DIR/sessions/$holder.json"
    [ -f "$hrec" ] || { printf 'harness: %s is no longer a session of run %s; no slot taken\n' "$holder" "$HO_RUN_ID" >&2; exit 66; }
    hv=$(ho_live_verdict "$hrec")
    case $hv in dead | closed) printf 'harness: session %s reads %s; no slot taken\n' "$holder" "$hv" >&2; exit 65 ;; esac
    ho_slot_free_dead "$dir"
    # Read under the lock: the worker cap of a live run can change while a start waits here (#250).
    limit=$(ho_slot_limit "$kind")
    [ "$(ho_slot_count "$dir")" -lt "$limit" ] || exit "$HO_SLOT_NOSLOT"
    jq -n --arg run "$HO_RUN_ID" --arg kind "$kind" --arg holder "$holder" --arg op "$op" --arg ts "$(ho_now)" \
      '{run: $run, kind: $kind, holder: $holder, op: (if $op == "" then null else $op end), since: $ts}' \
      | ho_atomic_write "$dir/$holder.json" || exit 1
    if [ "$(ho_slot_count "$dir")" -gt "$limit" ]; then
      rm -f "$dir/$holder.json"
      exit "$HO_SLOT_NOSLOT"
    fi
    exit 0
  ) || rc=$?
  return "$rc"
}

# ho_slot_take <kind> <holder> <op> <wait-seconds>: take a slot, waiting up to the given time.
# 0 taken, 73 no free slot in time. Writes the ledger lines outside the lock.
ho_slot_take() {
  local kind=$1 holder=$2 op=$3 wait=${4:-0} deadline rc freed h why
  deadline=$(( $(date +%s) + wait ))
  while :; do
    rc=0
    freed=$(ho_slot_try "$kind" "$holder" "$op") || rc=$?
    while IFS="$(printf '\t')" read -r h why; do
      [ -n "$h" ] && ho_ledger_append slot-freed kind "$kind" holder "$h" reason "$why"
    done <<EOF_FREED
$freed
EOF_FREED
    case $rc in
      0) ho_ledger_append slot-taken kind "$kind" holder "$holder" op "$op" limit "$(ho_slot_limit "$kind")"; return 0 ;;
      "$HO_SLOT_NOSLOT") [ "$(date +%s)" -lt "$deadline" ] || return "$HO_SLOT_NOSLOT" ;;
      *) return "$rc" ;;
    esac
    sleep 0.5
  done
}

# ho_slot_give <kind> <holder>: give a slot back; nothing held is not an error.
ho_slot_give() {
  local f="$HO_RUN_DIR/slots/$1/$2.json"
  [ -f "$f" ] || return 0
  rm -f "$f" && ho_ledger_append slot-given kind "$1" holder "$2"
}

# ho_slot_give_all <holder>: every slot of one session (session close).
ho_slot_give_all() {
  local d
  for d in "$HO_RUN_DIR"/slots/*/; do
    [ -d "$d" ] || continue
    ho_slot_give "$(basename "$d")" "$1"
  done
}

ho_slot_usage() {
  cat >&2 <<'USAGE'
usage: harness slot <run-dir> <verb> [args]
  acquire heavy --holder NAME --op TYPE [--wait SECONDS]
  acquire stage:<id> --holder NAME [--wait SECONDS]
                       take the slot; exit 73 when none is free in time (try again later),
                       75 when the run is stopped (before or during the wait), 65 or 66 when the session
                       is closed, ends or is gone during the wait (nothing is taken)
  release heavy|stage:<id> --holder NAME
                       only from inside the holder session itself (its launcher's
                       HO_SESSION_NAME and HO_SESSION_ID); any other caller is refused (65)
  release worker|heavy|stage:<id> --holder NAME --force
                       for the owner, at a terminal: free the slot of a session that cannot
                       be judged (it reads unknown or dead); asks for the name and writes a
                       ledger line (a worker slot also gets the close flag). Never for a
                       working or starting one. If that session is in fact alive, the run then
                       has one holder more than the limit.
  list                 kind, holder, operation and since, one line per held slot
  limits               the limits of this run (a person changes the worker cap with
                       "harness run workers"; the others are fixed at run start)
  heavy-ops            the heavy types of this run
  heavy-add TYPE REASON
                       count one more operation type as heavy for this run; never raises a limit
Worker slots are taken by "session launch --role worker" and given back by "session close".
USAGE
}

ho_slot_cli_take_or_give() {
  local verb=$1 token=${2-} kind holder="" op="" wait=0 rec v
  [ -n "$token" ] || { ho_slot_usage; return 64; }
  shift 2
  kind=$(ho_slot_kind "$token") || return $?
  local force=0
  while [ $# -gt 0 ]; do
    case $1 in
      --force) force=1; shift; continue ;;
      --holder | --op | --wait)
        [ $# -ge 2 ] || { ho_slot_usage; return 64; }
        case $1 in --holder) holder=$2 ;; --op) op=$2 ;; --wait) wait=$2 ;; esac
        shift 2
        ;;
      *) printf 'harness: unknown slot argument %s\n' "$1" >&2; return 64 ;;
    esac
  done
  [ -n "$holder" ] || { ho_slot_usage; return 64; }
  ho_session_name_ok "$holder" || return 65
  if [ "$kind" = worker ]; then
    [ "$verb" = release ] && [ "$force" -eq 1 ] || { echo 'harness: worker slots are taken by "session launch" and given back by "session close" (the owner may use "release worker --holder NAME --force")' >&2; return 65; }
  fi
  if [ "$force" -eq 1 ]; then
    [ "$verb" = release ] || { echo "harness: --force is only for release" >&2; return 64; }
    ho_slot_force_release "$kind" "$holder"
    return $?
  fi
  if [ "$verb" = release ]; then
    # Item F (owner interview answer): only the holder session gives back its heavy or stage
    # slot; close and a dead holder free it as before. The owner's way out is --force.
    if ! ho_life_self "$HO_RUN_DIR/sessions/$holder.json"; then
      printf 'harness: only session %s itself gives back its %s slot; the owner may use "release %s --holder %s --force" at a terminal\n' \
        "$holder" "$token" "$token" "$holder" >&2
      return 65
    fi
    ho_slot_give "$kind" "$holder"
    printf 'OK released %s %s\n' "$token" "$holder"
    return 0
  fi
  case $wait in '' | *[!0-9]*) echo "harness: --wait must be whole seconds" >&2; return 64 ;; esac
  rec="$HO_RUN_DIR/sessions/$holder.json"
  [ -f "$rec" ] || { printf 'harness: %s is not a session of run %s\n' "$holder" "$HO_RUN_ID" >&2; return 66; }
  v=$(ho_live_verdict "$rec")
  case $v in dead | closed) printf 'harness: session %s reads %s; no slot taken\n' "$holder" "$v" >&2; return 65 ;; esac
  if [ "$kind" = heavy ]; then
    [ -n "$op" ] || { echo "harness: a heavy slot needs --op TYPE (see heavy-ops)" >&2; return 64; }
    ho_heavy_ops | grep -qxF -- "$op" || {
      printf 'harness: %s is not a heavy type of this run; add it with heavy-add first, or run it without the heavy slot\n' "$op" >&2
      return 65
    }
  else
    [ -z "$op" ] || { echo "harness: --op is only for the heavy slot" >&2; return 64; }
  fi
  local rc=0
  ho_slot_take "$kind" "$holder" "$op" "$((10#$wait))" || rc=$?
  case $rc in
    0) printf 'OK %s held by %s\n' "$token" "$holder" ;;
    "$HO_SLOT_NOSLOT") printf 'harness: no free %s slot (limit %s); wait and try again\n' "$token" "$(ho_slot_limit "$kind")" >&2 ;;
  esac
  return "$rc"
}

# ho_slot_force_release <kind> <holder>: the owner's way out for a slot whose holder cannot be
# judged (a record from older code, an unreadable record, a process view that cannot see the
# session). It needs a terminal where the session name is typed. That stops an accident, not a
# script: a program that opens a terminal passes it, so it is a speed bump, not a security
# boundary (D37-FLOW-8a). A holder that reads working or starting is refused, before the prompt
# and again after the answer. If the holder is in fact alive (a view that cannot see it), the run
# then has one worker more than the cap, and the close flag left behind stops that session's
# model fallback (a later "session close" still works).
# A heavy or stage slot gets no close flag: it only frees the slot, the session's launch is left
# alone (item F).
ho_slot_force_release() {
  local kind=$1 holder=$2 f="$HO_RUN_DIR/slots/$1/$2.json" rec="$HO_RUN_DIR/sessions/$2.json" v=unknown ans=""
  [ -f "$f" ] || { printf 'OK %s holds no %s slot\n' "$holder" "$kind"; return 0; }
  [ ! -f "$rec" ] || v=$(ho_live_verdict "$rec")
  case $v in working | starting)
    printf 'harness: session %s reads %s; its slot is not released. Close it with "session close".\n' "$holder" "$v" >&2
    return 65 ;;
  esac
  if ! { exec 3<>/dev/tty; } 2>/dev/null; then
    printf 'harness: a forced release needs the owner at a terminal; nothing was released\n' >&2
    return 65
  fi
  printf 'Session %s reads %s. Releasing its %s slot lets another session take it; do it only when you know its process has ended.\nType the session name to release it: ' "$holder" "$v" "$kind" >&3
  IFS= read -r -t 120 ans <&3 || ans=""
  exec 3>&-
  [ "$ans" = "$holder" ] || { printf 'harness: the answer did not match %s; nothing was released\n' "$holder" >&2; return 65; }
  # Read again after the answer: the holder may have come alive while the prompt waited.
  [ ! -f "$rec" ] || v=$(ho_live_verdict "$rec")
  case $v in working | starting)
    printf 'harness: session %s now reads %s; its slot is not released\n' "$holder" "$v" >&2
    return 65 ;;
  esac
  # The flag first: a launcher that has not started yet then starts nothing (see ho_slot_free_dead).
  [ "$kind" != worker ] || : > "$HO_RUN_DIR/sessions/$holder.closing" 2>/dev/null || true
  rm -f "$f" || return 1
  ho_ledger_append slot-force-released slot "$kind" holder "$holder" verdict "$v" confirmed terminal
  printf 'OK released the %s slot of %s\n' "$kind" "$holder"
}

# heavy-add: the name is all the orchestrator gives. Limits are not read from this list, so no
# entry can raise one.
ho_slot_heavy_add() {
  local op=${1-} reason=${2-}
  [ -n "$op" ] && [ -n "$reason" ] || { ho_slot_usage; return 64; }
  printf '%s' "$op" | grep -Eq '^[a-z][a-z0-9-]{1,39}$' || {
    printf 'harness: heavy type %s must be 2 to 40 of a-z 0-9 - (a name only; limits cannot be set here)\n' "$op" >&2
    return 65
  }
  if ho_heavy_ops | grep -qxF -- "$op"; then printf 'OK %s is already heavy\n' "$op"; return 0; fi
  mkdir -p "$HO_RUN_DIR/slots"
  jq -cn --arg id "$op" --arg reason "$reason" --arg ts "$(ho_now)" '{id: $id, reason: $reason, added: $ts}' \
    >> "$HO_RUN_DIR/slots/heavy-ops.extra" || return 1
  ho_ledger_append heavy-op-added op "$op" reason "$reason"
  printf 'OK %s counts as heavy for run %s\n' "$op" "$HO_RUN_ID"
}

# ---- the worker cap of a live run (issue #250) --------------------------------------------------
# In two evaluation runs the machine was overloaded and no command could lower the cap, so the
# operator edited limits.json by hand. "run workers" sets it. It ends no session: a cap below the
# number of held slots only holds back new workers (ho_slot_try) and new tickets (ho_orch_free).
# Only a person may do it, or the person's own agent outside the run: a harness session is refused.

# ho_slot_workers_max: "<maximum><tab><why>" for a raise. The higher of the project's own cap
# (limits.workers now) and the cap the run started with (a person gave it at launch, H-104). After a
# confirmed out-of-memory stop it is at most the cap that stop left: that cap is never raised again
# in the run (D37-LIMITS-2).
ho_slot_workers_max() {
  local cfg start oom
  cfg=$(ho_limit_value '.limits.workers' 1 'the worker cap') || return 78
  start=$(jq -r '.workers_configured // .workers' "$HO_RUN_DIR/limits.json") || return 65
  # From limits.json, and from the ledger for a run that an earlier version started.
  oom=$(ho_ledger_events | jq -rs --slurpfile l "$HO_RUN_DIR/limits.json" '[($l[0].workers_ceiling // empty), (.[] | select(.kind == "oom-check" and .result == "confirmed") | .cap_to | tonumber?)] | min // ""') || return 65
  if [ "$start" -gt "$cfg" ]; then cfg=$start; fi
  if [ -n "$oom" ] && [ "$oom" -le "$cfg" ]; then printf '%s\tan out-of-memory stop of this run lowered it\n' "$oom"
  else printf '%s\tthe higher of limits.workers in the config and the cap the run started with\n' "$cfg"; fi
}

# ho_slot_workers_set <n>: the change, under the slot lock. Prints the cap from before. A lower cap
# needs no maximum.
ho_slot_workers_set() (
  local n=$1 w max why
  mkdir -p "$HO_RUN_DIR/slots" && ho_slot_lock_take || exit 1
  trap 'rm -rf "$HO_RUN_DIR/slots/.lock"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  w=$(jq -r '.workers | select(type == "number" and . >= 1 and . == floor)' "$HO_RUN_DIR/limits.json" 2>/dev/null) || w=""
  [ -n "$w" ] || { printf 'harness: %s/limits.json cannot be read, so the run works with a cap of 1; nothing was changed\n' "$HO_RUN_DIR" >&2; exit 65; }
  if [ "$n" -gt "$w" ]; then
    max=$(ho_slot_workers_max) || exit $?
    why=${max#*$'\t'} max=${max%%$'\t'*}
    [ "$n" -le "$max" ] || { printf 'harness: the worker cap stays %s: the maximum is %s (%s)\n' "$w" "$max" "$why" >&2; exit 65; }
  fi
  if [ "$n" -ne "$w" ]; then
    jq --argjson n "$n" '.workers_configured = (.workers_configured // .workers) | .workers = $n' "$HO_RUN_DIR/limits.json" \
      | ho_atomic_write "$HO_RUN_DIR/limits.json" || exit 1
    ho_ledger_append cap-changed from "$w" to "$n" reason "run workers"
  fi
  printf '%s\n' "$w"
)

# ho_slot_workers_line: the cap for run status.
ho_slot_workers_line() {
  local w start held
  w=$(ho_slot_limit worker) held=$(ho_slot_count "$HO_RUN_DIR/slots/worker")
  start=$(jq -r '.workers_configured // .workers' "$HO_RUN_DIR/limits.json" 2>/dev/null) || start=$w
  printf 'worker cap: %s%s, %s held%s\n' "$w" "$([ "$start" = "$w" ] || printf ' (the run started with %s)' "$start")" "$held" \
    "$([ "$held" -le "$w" ] || printf '; no new worker starts until fewer than %s are held' "$w")"
}

ho_slot_workers_main() { # [run-dir] <N>
  local run="" n="" w held rc=0
  case $# in 1) n=$1 ;; 2) run=$1 n=$2 ;; *) ho_orch_usage; return 64 ;; esac
  case $n in '' | *[!0-9]* | 0* | ???????*) ho_orch_err "the worker cap must be a whole number from 1 to 999999, not ${n:-empty}"; return 64 ;; esac
  if [ -n "${HO_SESSION_ID-}" ] || [ -n "${HO_SESSION_NAME-}" ]; then
    ho_orch_err "a person changes the worker cap, never a harness session; it stays as it is"
    return "$HO_EXIT_DENIED"
  fi
  HO_PROJECT_DIR=${HO_PROJECT_DIR:-$(ho_project_root 2>/dev/null || true)}
  run=$(ho_orch_run_arg "$run") || { ho_orch_err "no unfinished run in this project"; return 66; }
  ho_orch_bind "$run" || return
  ! ho_run_ended || { ho_orch_err "run $HO_RUN_ID has ended; its worker cap is not changed"; return "$HO_EXIT_STOPPED"; }
  w=$(ho_slot_workers_set "$n") || { rc=$?; return "$rc"; }
  [ "$w" -ne "$n" ] || { printf 'OK the worker cap of run %s is already %s\n' "$HO_RUN_ID" "$n"; return 0; }
  printf 'OK worker cap %s -> %s for run %s\n' "$w" "$n" "$HO_RUN_ID"
  held=$(ho_slot_count "$HO_RUN_DIR/slots/worker")
  [ "$held" -le "$n" ] || printf '%s workers hold a slot and go on; no new worker starts until fewer than %s are held\n' "$held" "$n"
}

ho_slot_list() {
  local f
  printf 'KIND\tHOLDER\tOP\tSINCE\n'
  for f in "$HO_RUN_DIR"/slots/*/*.json; do
    [ -f "$f" ] || continue
    jq -r '[.kind, .holder, (.op // "-"), .since] | @tsv' "$f" 2>/dev/null || printf '%s\t%s\tunreadable\n' "$(basename "$(dirname "$f")")" "$(basename "$f" .json)"
  done
}

ho_slot_main() {
  [ $# -ge 2 ] || { ho_slot_usage; exit 64; }
  ho_run_open "$1"
  local verb=$2 rc=0
  shift 2
  case $verb in
    acquire | release) ho_slot_cli_take_or_give "$verb" "$@" || rc=$? ;;
    list) ho_slot_list ;;
    limits)
      if [ -f "$HO_RUN_DIR/limits.json" ]; then jq -c 'del(.schemaVersion)' "$HO_RUN_DIR/limits.json"
      else jq -cn '{workers: 1, heavy: 1, stages: {browser: 1}, note: "no limits.json; the lowest limits apply"}'; fi
      ;;
    heavy-ops) ho_heavy_ops || rc=$? ;;
    heavy-add) ho_slot_heavy_add "$@" || rc=$? ;;
    *) ho_slot_usage; rc=64 ;;
  esac
  exit "$rc"
}
