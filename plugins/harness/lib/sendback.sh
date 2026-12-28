# shellcheck shell=bash
# harness run send-back: a person sends a pull request that waits back to work (issue #289).
#
# In the Codex run the person who does the merge review found a fault in a pull request that waited
# for its merge. A review bot's finding there starts a corrective round (issue #276), but a person
# had no such way, and the fault needed a new ticket. This verb starts the same round with the
# person's finding: the execution step runs again with it, a fresh validator judges the new commit,
# the engine pushes it to the same pull request, and the wait starts again. A change once judged
# critical still waits for a person (.judged, ho_orch_own_risk).
# The round is a person's, as after a ready label: it starts a new count of automatic rounds.
# The finding goes to the worker inside the ticket fence, and to the ledger; not to the tracker.
# It is refused:
#   - inside a harness session: only a person, or the person's own agent, may do it;
#   - for a ticket that does not wait for its merge, and in a run that has ended;
#   - when the pull request is merged or closed, or its head is not the judged commit: the round
#     would start from other code than the person read.
# Requires lib/orch.sh, lib/overrule.sh (its limits), lib/tickets.sh.

ho_sendback_no() { ho_orch_err "ticket $1 is not sent back: $2; nothing was changed"; return "${3:-65}"; }

ho_sendback_locked() { # <ticket> <finding-file>
  local t=$1 rf=$2 lane sha pr st="" head="" x
  [ "$(ho_orch_get "$t" phase)" = wait-merge ] \
    || { ho_sendback_no "$t" "it does not wait for its merge (phase: $(ho_orch_get "$t" phase))"; return; }
  x=$(ho_orch_exec_step "$t" strict)
  [ -n "$x" ] || { ho_sendback_no "$t" "its flow has no execution step to go back to"; return; }
  lane=$(ho_orch_get "$t" lane) sha=$(ho_orch_get "$t" sha)
  pr=$(jq -r '.pr // ""' "$HO_RUN_DIR/ship/$lane.json" 2>/dev/null) || pr=""
  [ -n "$pr" ] && [ -n "$sha" ] || { ho_sendback_no "$t" "it has no pull request"; return; }
  # shellcheck disable=SC2046 # "--repo <repo>" is two words, or none
  read -r st head < <(gh pr view "$pr" --json state,headRefOid $(ho_ship_gh_repo) 2>/dev/null | jq -r '"\(.state // "") \(.headRefOid // "")"' 2>/dev/null) || true
  [ -n "$st" ] && [ -n "$head" ] || { ho_sendback_no "$t" "PR #$pr cannot be read; try again" 69; return; }
  [ "$st" = OPEN ] || { ho_sendback_no "$t" "PR #$pr is $(printf '%s' "$st" | tr '[:upper:]' '[:lower:]'); a fault in it needs a new ticket"; return; }
  [ "$head" = "$sha" ] || { ho_sendback_no "$t" "the head of PR #$pr is $head, not the judged commit $sha"; return; }
  ho_tk_fence "finding of a person on PR #$pr" < "$rf" | ho_atomic_write "$(ho_orch_dir)/$t/findings.md" || return 1
  # What a person's ready label does too (ho_orch_rearm): a new pass with a new automatic budget.
  ho_orch_set "$t" 'del(.reconciled, .reconciles, .reconcile_base, .prereconciled, .base_updates, .reconcile_resume, .reconcile_from, .threads_why) | .auto_rounds = 0' || return 1
  ho_orch_corrective "$t" wait-merge @person || return 1
  ho_ledger_append orch-send-back ticket "$t" pr "$pr" sha "$sha" reason "$(head -c 300 "$rf" | tr '\n' ' ')"
  # The PR is not ready for a person now; the wait after the round asks again.
  [ "$(ho_orch_get "$t" human_merge)" != true ] || ho_ledger_append owner-action-resolved title "merge PR #$pr of ticket $t" reason "a person sent it back; a corrective round runs"
  printf 'sent back %s (PR #%s at %s); next: step %s\n' "$t" "$pr" "${sha:0:12}" "$x"
}

ho_sendback_main() { # [run-dir] <ticket> --reason TEXT | --reason-file FILE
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
  [ -n "${reason//[[:space:]]/}" ] || { ho_orch_err "send-back needs the finding (--reason or --reason-file): the worker fixes what it says"; return 64; }
  [ "${#reason}" -le "$HO_OVERRULE_MAX" ] || { ho_orch_err "the finding is longer than $HO_OVERRULE_MAX characters"; return 64; }
  if [ -n "${HO_SESSION_ID-}" ] || [ -n "${HO_SESSION_NAME-}" ]; then
    ho_orch_err "a person sends a pull request back, never a harness session; ticket $t stays as it is"
    return "$HO_EXIT_DENIED"
  fi
  HO_PROJECT_DIR=${HO_PROJECT_DIR:-$(ho_project_root 2>/dev/null || true)}
  run=$(ho_orch_run_arg "$run") || return 66
  ho_orch_bind "$run" || return
  ho_tk_source_resolve || return 78
  [ -f "$(ho_orch_rec "$t")" ] || { ho_sendback_no "$t" "run $HO_RUN_ID has no such ticket" 66; return; }
  # A tick changes the same records, and may merge the PR: wait for it, never beside it.
  until ho_orch_tick_lock >/dev/null; do
    [ "$n" -lt "$HO_OVERRULE_WAIT" ] || { ho_sendback_no "$t" "a tick is still at work after $HO_OVERRULE_WAIT s; try again" 75; return; }
    sleep 1; n=$((n + 1))
  done
  rf="$(ho_orch_dir)/$t/send-back.reason"
  if ho_run_ended; then ho_sendback_no "$t" "the run has ended, so no worker would take it" 75 || rc=$?
  else
    printf '%s\n' "$reason" > "$rf" && ho_sendback_locked "$t" "$rf" || rc=$?
    rm -f "$rf"
  fi
  rm -rf "$(ho_orch_dir)/.tick.lock"
  return "$rc"
}
