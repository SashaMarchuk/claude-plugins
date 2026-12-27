# shellcheck shell=bash
# harness run overrule: a person overrules a failed check of a ticket (issue #263).
#
# In an evaluation run a verifier failed a ticket on a reading of a rule that the product owner had
# settled. Its corrected report came after the engine had taken the first line, so a whole
# corrective round ran for nothing. This verb takes the failure back, with a reason:
#   - a failed step after the execution step (a review, verify, a UI check) counts as passed on
#     the commit it judged, and the ticket goes on with the next step. The independent validator
#     still judges the commit after it.
#   - a failed validator verdict never becomes a pass: the ticket gets a new finalize commit and a
#     fresh validator (H-055), which reads the reason.
# The reason goes to the ledger, to <run>/orch/<ticket>/overruled.md and, from there, to every
# later step and validator of the ticket (ho_orch_take_text).
# It is refused:
#   - inside a harness session: only a person, or the person's own agent, overrules (as unblock);
#   - for a failure that is no judgement: the execution step, the ship step, the engine's own steps,
#     or a fail line the engine wrote because the step gave no result;
#   - when the lane is no longer clean at the judged commit: the round has begun to change it, and
#     its work is never thrown away;
#   - when the round's worker was also given a change of the ticket, which would be lost.
# A corrective worker at work is ended by its exact recorded process, as a hard stop does.
# Requires lib/orch.sh, lib/stop.sh, lib/tickets.sh.
HO_OVERRULE_MAX=4000
HO_OVERRULE_WAIT=${HO_OVERRULE_WAIT:-120}

ho_overrule_no() { ho_orch_err "ticket $1 is not overruled: $2; nothing was changed"; return "${3:-65}"; }

# ho_overrule_target <ticket>: "<what> <commit>" of the failure that holds the ticket now, or 1.
# <what> is a step id or "validator". Blocked on it, or in the corrective round it started.
ho_overrule_target() {
  local t=$1
  case $(ho_orch_get "$t" phase) in
    blocked)
      if ho_orch_failed_step "$t"; then printf '%s %s\n' "$(ho_orch_get "$t" failed_step)" "$(ho_orch_get "$t" failed_sha)"
      elif [ -z "$(ho_orch_get "$t" failed_step)" ] && ho_orch_failed_verdict "$t"; then printf 'validator %s\n' "$(ho_orch_get "$t" sha)"
      else return 1; fi ;;
    step)
      [ -n "$(ho_orch_get "$t" findings)" ] && [ "$(ho_orch_get "$t" step)" = "$(ho_orch_get "$t" change_step)" ] || return 1
      printf '%s %s\n' "$(ho_orch_get "$t" findings_from)" "$(ho_orch_get "$t" findings_sha)" ;;
    *) return 1 ;;
  esac
}

ho_overrule_locked() { # <ticket> <reason-file>
  local t=$1 rf=$2 what sha wt s="" base phase x st redone next d
  d="$(ho_orch_dir)/$t"
  what=$(ho_overrule_target "$t") || { ho_overrule_no "$t" "no failed step or verdict holds it now"; return; }
  sha=${what#* } what=${what%% *}
  wt=$(ho_orch_get "$t" worktree) phase=$(ho_orch_get "$t" phase)
  if [ "$what" != validator ]; then
    x=$(ho_orch_exec_step "$t" strict)
    [ -n "$x" ] && [ "$what" != ship ] && [ "$(ho_orch_step_pos "$t" "$what")" -gt "$(ho_orch_step_pos "$t" "$x")" ] \
      || { ho_overrule_no "$t" "step $what does work, it is no check"; return; }
    [ "$(ho_orch_get "$t" failed_recorded)" = true ] \
      || { ho_overrule_no "$t" "step $what gave no result of its own, so nothing was judged"; return; }
  fi
  [ "$(git -C "$wt" rev-parse HEAD 2>/dev/null)" = "$sha" ] && ho_orch_lane_clean "$wt" \
    || { ho_overrule_no "$t" "its lane is no longer clean at the judged commit ${sha:0:12}, so the corrective round has begun to change it"; return; }
  if [ "$phase" = step ]; then
    # Any worker of this round, by the ledger's order: a recovered one has another name, and the
    # change it works on was recorded for the session before it.
    if ho_ledger_events | jq -se --arg t "$t" '(map(.kind == "orch-corrective" and (.ticket | tostring) == $t) | rindex(true) // 0) as $r
        | any(.[$r:][]; .kind == "change-to-worker" and (.ticket | tostring) == $t)' >/dev/null 2>&1; then
      ho_overrule_no "$t" "a worker of this round was also given a change of the ticket"; return
    fi
    base=$(ho_orch_get "$t" session)
    [ -z "$base" ] || s=$(ho_orch_session "$base")
  fi
  # The tracker first: with it away nothing changes here. "tickets unblock" checks the write access.
  if [ "$phase" = blocked ]; then
    st=$(ho_orch_h intake "$HO_RUN_DIR" text "$t" 2>/dev/null | sed -n '1s/^### Ticket [0-9]* (state: \(.*\))$/\1/p') || st=""
    case $st in
      ready) ;;
      blocked) ho_orch_h tickets unblock "$t" >/dev/null || { ho_overrule_no "$t" "it could not be set ready on the tracker" 69; return; } ;;
      *) ho_overrule_no "$t" "the tracker shows it as ${st:-unreadable}, not blocked" 69; return ;;
    esac
  fi
  if [ -n "$s" ] && [ "$(jq -r '.status // ""' "$HO_RUN_DIR/sessions/$s.json" 2>/dev/null)" != closed ]; then
    ho_stop_force_close "overrule-$t" "$s" || { ho_overrule_no "$t" "its worker $s could not be ended" 70; return; }
    # What the worker did between the check and its end is kept: recovery opens the step again.
    [ "$(git -C "$wt" rev-parse HEAD 2>/dev/null)" = "$sha" ] && ho_orch_lane_clean "$wt" \
      || { ho_overrule_no "$t" "its worker $s changed the lane before it ended; the round goes on"; return; }
  fi
  { printf -- '--- decision of the person who runs the harness (run overrule, %s): the "failed" of %s on commit %s does not hold ---\n' "$(ho_now)" "$what" "$sha"
    cat "$rf"; printf '\n'; } >> "$d/overruled.md" || return 1
  # The round is void: it uses none of the automatic budget, and its tree guard goes with it.
  local void='del(.findings, .findings_from, .findings_sha, .resume_step, .round_tree, .failed_step, .failed_sha, .failed_recorded)
    | (if $p == "step" and (.auto_rounds // 0) > 0 then .auto_rounds -= 1 else . end)'
  if [ "$what" = validator ]; then
    # Blocked: the next poll takes the ready ticket, and ho_orch_rearm reads .overruled_sha.
    ho_orch_set "$t" "$void"' | .overruled_sha = $h | .stale_sha = $h | .validator_base = (.validator_runs // 0)
      | (if $p == "step" then .phase = "ready" | .session = "" | .validator = "" else . end)' --arg h "$sha" --arg p "$phase" || return 1
    next="a fresh validator"
  else
    # Every step from the return step up to this one passed on this commit, or is overruled.
    redone=$(ho_orch_steps "$t" | awk -F '\t' -v a="$(ho_orch_get "$t" change_step)" -v b="$what" '$1 == a { f = 1 } f && NF { print $1 } $1 == b { exit }' | jq -R . | jq -sc .)
    next=$(ho_orch_next_step "$t" "$what")
    ho_orch_set "$t" "$void"' | (if (.change_step // "") != "" then .redone = ((.redone // []) + $r | unique) else . end)
      | .steps_unsent = ((.steps_unsent // []) + [{step: $w, result: ("commit:" + $h)}])
      | (if $p == "step" then .session = "" | .validator = "" | .step = $n | .phase = (if $n == "" then "ready" else "step" end) else . end)' \
      --argjson r "${redone:-[]}" --arg w "$what" --arg h "$sha" --arg n "$next" --arg p "$phase" || return 1
    ho_orch_steps_again "$t"
    next="step ${next:-ready}"
  fi
  ho_ledger_append orch-overrule ticket "$t" what "$what" sha "$sha" from "$phase" worker "${s:-none}" reason "$(head -c 300 "$rf" | tr '\n' ' ')"
  printf 'overruled %s %s at %s; next: %s\n' "$t" "$what" "${sha:0:12}" "$next"
}

ho_overrule_main() { # [run-dir] <ticket> --reason TEXT | --reason-file FILE
  local run="" t="" reason="" rf n=0 rc=0
  while [ $# -gt 0 ]; do
    case $1 in
      --reason) [ $# -ge 2 ] || { ho_orch_usage; return 64; }; reason=$2; shift 2 ;;
      --reason-file) [ $# -ge 2 ] && [ -f "$2" ] && [ -r "$2" ] || { ho_orch_err "cannot read the reason file ${2-}"; return 64; }; reason=$(cat "$2"); shift 2 ;;
      -*) ho_orch_usage; return 64 ;;
      */*) run=$1; shift ;;
      *) [ -z "$t" ] || { ho_orch_usage; return 64; }; t=$1; shift ;;
    esac
  done
  t=${t#\#}
  case $t in '' | *[!0-9]*) ho_orch_usage; return 64 ;; esac
  [ -n "${reason//[[:space:]]/}" ] || { ho_orch_err "an overrule needs a reason (--reason or --reason-file): the later steps and the validator read it"; return 64; }
  [ "${#reason}" -le "$HO_OVERRULE_MAX" ] || { ho_orch_err "the reason is longer than $HO_OVERRULE_MAX characters"; return 64; }
  if [ -n "${HO_SESSION_ID-}" ] || [ -n "${HO_SESSION_NAME-}" ]; then
    ho_orch_err "a person overrules a check, never a harness session; ticket $t stays as it is"
    return "$HO_EXIT_DENIED"
  fi
  HO_PROJECT_DIR=${HO_PROJECT_DIR:-$(ho_project_root 2>/dev/null || true)}
  run=$(ho_orch_run_arg "$run") || return 66
  ho_orch_bind "$run" || return
  ho_tk_source_resolve || return 78
  [ -f "$(ho_orch_rec "$t")" ] || { ho_overrule_no "$t" "run $HO_RUN_ID has no such ticket" 66; return; }
  # A tick changes the same records: wait for it, never beside it.
  until ho_orch_tick_lock >/dev/null; do
    [ "$n" -lt "$HO_OVERRULE_WAIT" ] || { ho_overrule_no "$t" "a tick is still at work after $HO_OVERRULE_WAIT s; try again" 75; return; }
    sleep 1; n=$((n + 1))
  done
  rf="$(ho_orch_dir)/$t/overrule.reason"
  mkdir -p "$(ho_orch_dir)/$t"
  printf '%s\n' "$reason" > "$rf" && ho_overrule_locked "$t" "$rf" || rc=$?
  rm -f "$rf"
  rm -rf "$(ho_orch_dir)/.tick.lock"
  return "$rc"
}
