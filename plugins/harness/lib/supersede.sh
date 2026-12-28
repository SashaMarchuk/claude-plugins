# shellcheck shell=bash
# harness run supersede: a person replaces a blocked ticket by a follow-up (issue #244).
#
# In an evaluation run three of eight tickets were split after their last corrective round. Each
# split took a new ticket, a note on the old one, an edit of every "Depends on" line that named it
# and a hand-over of branch and evidence, all by hand. One command does it now, in an order that
# starts no work half way: the follow-up is created blocked, the dependents move to it, the old
# ticket is closed, and only then the follow-up is set ready. A call that was cut off is run again
# and goes on with the same follow-up (.superseded_by).
# The follow-up's text names the branch, the commit and the files with the open findings. No word
# of a session is copied to the tracker.
# Work of the old ticket that is already in the integration branch reaches every later lane although
# nobody accepted it: the command says so, and so does the follow-up.
# Refused inside a harness session, for a ticket that is not blocked in both the run and the
# tracker, and on the adapter backend. Requires lib/orch.sh, lib/overrule.sh, lib/tickets.sh.

# Every ticket of a state must be read: a dependent left out would wait for the closed ticket for good.
HO_SUPERSEDE_LIMIT=${HO_SUPERSEDE_LIMIT:-5000}

ho_supersede_no() { ho_orch_err "ticket $1 is not superseded: $2"; return "${3:-65}"; }

# ho_supersede_merged <lane>: the lane's merged commits that are in the integration branch.
ho_supersede_merged() {
  local branch iwt s
  branch=$(jq -r '.branch // ""' "$HO_RUN_DIR/integration.json" 2>/dev/null) || return 0
  iwt=$(jq -r '.worktree // ""' "$HO_RUN_DIR/integration.json" 2>/dev/null) || return 0
  [ -n "$branch" ] && [ -n "$iwt" ] || return 0
  ho_ledger_events | jq -r --arg l "$1" 'select(.kind == "merge-confirmed" and .lane == $l) | .sha' | sort -u | while IFS= read -r s; do
    ! git -C "$iwt" merge-base --is-ancestor "$s" "refs/heads/$branch" 2>/dev/null || printf '%s\n' "$s"
  done
}

# ho_supersede_deps <old> <new> <body-in> <body-out>: the same text with <new> for <old> on its
# dependency lines (the form ho_in_deps reads). 1 when no such line names <old>.
ho_supersede_deps() {
  LC_ALL=C awk -v old="$1" -v new="$2" '
    { l = tolower($0); sub(/\r$/, "", l) }
    l ~ /^[ \t]*depends on:[ \t]*#?[0-9]+([ \t]*,[ \t]*#?[0-9]+)*[ \t]*\.?[ \t]*$/ {
      out = ""; rest = $0
      while (match(rest, /[0-9]+/)) {
        n = substr(rest, RSTART, RLENGTH)
        out = out substr(rest, 1, RSTART - 1)
        if (n + 0 == old + 0) { n = new; hit = 1 }
        out = out n; rest = substr(rest, RSTART + RLENGTH)
      }
      print out rest; next
    }
    { print }
    END { exit !hit }' "$3" > "$4"
}

ho_supersede_locked() { # <ticket> <title or ""> <body-file or "">
  local HO_TK_GH_LIMIT=$HO_SUPERSEDE_LIMIT # read by the listing below
  local t=$1 title=$2 bodyf=$3 d new lane branch sha merged who st id moved="" left="" out
  d="$(ho_orch_dir)/$t"
  [ "$(ho_orch_get "$t" phase)" = blocked ] || { ho_supersede_no "$t" "it is not blocked in the run (phase: $(ho_orch_get "$t" phase)); nothing was changed"; return; }
  new=$(ho_orch_get "$t" superseded_by)
  if [ -z "$new" ]; then
    st=$(ho_tk_state_of "$t") || { ho_supersede_no "$t" "the tracker cannot be read; nothing was changed" 69; return; }
    [ "$st" = blocked ] || { ho_supersede_no "$t" "the tracker shows it as ${st:-unknown}, not blocked; nothing was changed"; return; }
  fi
  if ho_tk_gh; then
    who=$(ho_tk_own_login)
    [ -n "$who" ] && [ "$(ho_tk_access "$who")" = writer ] || { ho_supersede_no "$t" "the signed-in account has no confirmed write access to $HO_TK_REPO"; return; }
  fi
  lane=$(ho_orch_get "$t" lane)
  sha=$(git -C "$(ho_orch_get "$t" worktree)" rev-parse HEAD 2>/dev/null) || sha=""
  branch=$(git -C "$(ho_orch_get "$t" worktree)" symbolic-ref -q --short HEAD 2>/dev/null) || branch=""
  merged=$(ho_supersede_merged "$lane")
  if [ -z "$new" ]; then
    # The follow-up is written by a writer's account, so its text counts as approved. On GitHub it is
    # the revision bound at pickup, never the live one, which the author of the ticket may have
    # edited since with no write access (security review of PR #275).
    local bt="$HO_RUN_DIR/intake/watch/$t" ot=""
    if ! ho_tk_gh; then
      ho_tk_raw_body "$t" > "$d/supersede.old" || { ho_supersede_no "$t" "its text cannot be read; nothing was changed" 69; return; }
      ot=$(ho_tk_raw_title "$t")
    else
      if [ -f "$bt.body" ] && [ ! -L "$bt.body" ]; then cp "$bt.body" "$d/supersede.old" || return 1
      elif [ -z "$bodyf" ]; then ho_supersede_no "$t" "the run holds no approved text of it; give the follow-up's text with --body-file; nothing was changed"; return; fi
      [ ! -f "$bt.title" ] || [ -L "$bt.title" ] || ot=$(cat "$bt.title")
    fi
    [ -n "$title" ] || title="Follow-up of #$t${ot:+: $(printf '%s' "$ot" | tr '\r\n\t' '   ' | cut -c1-180)}"
    {
      cat "${bodyf:-$d/supersede.old}"
      printf '\n\n## Follow-up of #%s\n\nThis ticket replaces #%s, which was blocked. Do not start from nothing:\n\n' "$t" "$t"
      [ -z "$sha" ] || printf -- '- Earlier work: branch `%s`, commit `%s`. Read it first and merge that commit when its work holds.\n' "${branch:-(no branch)}" "$sha"
      printf -- '- Open findings and evidence: the folder `orch/%s/` of run %s' "$t" "$HO_RUN_ID"
      st=$(ho_orch_get "$t" failed_step); [ -z "$st" ] || printf ' (the failed step: `%s.result`)' "$st"
      [ ! -d "$HO_RUN_DIR/verdicts/$lane" ] || printf ', and the verdicts in `verdicts/%s/`' "$lane"
      printf '.\n'
      [ -z "$merged" ] || printf -- '- Work of #%s that nobody accepted is already in the integration branch: %s. Every lane that starts now holds it. This ticket must finish it or take it back.\n' "$t" "$(printf '%s' "$merged" | tr '\n' ' ')"
    } > "$d/supersede.body" || return 1
    out=$(ho_tickets add "$title" "$d/supersede.body" blocked) || { ho_supersede_no "$t" "the follow-up could not be created" 69; return; }
    new=$(printf '%s\n' "$out" | sed -n 's/^OK created ticket \([0-9][0-9]*\).*/\1/p' | head -n 1)
    [ -n "$new" ] || { ho_supersede_no "$t" "the follow-up's number could not be read: $out" 70; return; }
    ho_orch_set "$t" '.superseded_by = $n' --arg n "$new" || return 1
    ho_ledger_append orch-supersede-begun ticket "$t" by "$new"
  fi
  # The dependents: tickets nobody works on yet. One this run has a record of keeps its text (an edit
  # would count as a change of its work) and is named.
  for st in ready blocked in-progress; do
    out=$(ho_tickets ids "$st") || { ho_supersede_no "$t" "the $st tickets cannot be listed; #$new exists and stays blocked, run the command again" 69; return; }
    [ "$(printf '%s\n' "$out" | grep -c .)" -lt "$HO_SUPERSEDE_LIMIT" ] || { ho_supersede_no "$t" "there are $HO_SUPERSEDE_LIMIT or more $st tickets, so some that wait on it may not be listed; #$new exists and stays blocked"; return; }
    for id in $out; do
      [ "$id" != "$t" ] && [ "$id" != "$new" ] || continue
      ho_tk_raw_body "$id" > "$d/supersede.in" || { ho_supersede_no "$t" "ticket $id cannot be read; #$new exists and stays blocked, run the command again" 69; return; }
      ho_supersede_deps "$t" "$new" "$d/supersede.in" "$d/supersede.out" || continue
      if [ "$st" = in-progress ] || [ -f "$(ho_orch_rec "$id")" ]; then left="$left #$id"; continue; fi
      ho_tk_set_body "$id" "$d/supersede.out" || { ho_supersede_no "$t" "ticket $id could not be edited; #$new exists and stays blocked, run the command again" 69; return; }
      moved="$moved #$id"
    done
  done
  if [ "$(ho_orch_get "$t" superseded_closed)" != true ]; then
    ho_tk_supersede_close "$t" && ho_tk_status_comment "$t" harness blocked superseded "a person replaced this ticket by #$new" \
      "The work goes on in #$new. Tickets that waited for this one now wait for it." >/dev/null \
      || { ho_supersede_no "$t" "it could not be closed; #$new exists and stays blocked, run the command again" 69; return; }
    ho_orch_set "$t" '.superseded_closed = true' || return 1
  fi
  # The record stays blocked until the follow-up is free, so a failed release can be run again.
  st=$(ho_tk_state_of "$new") || st=blocked
  if [ "$st" = blocked ]; then
    ho_tk_unblock_terminal "$new" >/dev/null || { ho_supersede_no "$t" "#$new could not be set ready; it stays blocked, run the command again" 69; return; }
  fi
  ho_orch_set "$t" '.phase = "done" | .why = $w' --arg w "superseded by #$new" || return 1
  ho_ledger_append orch-superseded ticket "$t" by "$new" dependents "${moved# }" left "${left# }" merged "$(printf '%s' "$merged" | tr '\n' ' ')"
  rm -f "$d"/supersede.old "$d"/supersede.in "$d"/supersede.out
  printf 'superseded %s by %s; dependents moved:%s\n' "$t" "$new" "${moved:- none}"
  [ -z "$left" ] || printf 'NOTE these tickets are already in work and still name #%s:%s\n' "$t" "$left"
  [ -z "$merged" ] || printf 'NOTE work of #%s that nobody accepted is already in the integration branch (%s): every lane that starts now holds it, until #%s finishes it or takes it back\n' "$t" "$(printf '%s' "$merged" | tr '\n' ' ' | sed 's/ $//')" "$new"
}

ho_supersede_main() { # [run-dir] <ticket> [--title TEXT] [--body-file FILE]
  local run="" t="" title="" bodyf="" n=0 rc=0
  while [ $# -gt 0 ]; do
    case $1 in
      --title) [ $# -ge 2 ] && [ -n "$2" ] || { ho_orch_usage; return 64; }; title=$2; shift 2 ;;
      --body-file) [ $# -ge 2 ] && [ -s "$2" ] && [ -r "$2" ] || { ho_orch_err "cannot read the body file ${2-}"; return 64; }; bodyf=$2; shift 2 ;;
      -*) ho_orch_usage; return 64 ;;
      */*) run=$1; shift ;;
      *) [ -z "$t" ] || { ho_orch_usage; return 64; }; t=$1; shift ;;
    esac
  done
  t=${t#\#}
  case $t in '' | *[!0-9]*) ho_orch_usage; return 64 ;; esac
  if [ -n "${HO_SESSION_ID-}" ] || [ -n "${HO_SESSION_NAME-}" ]; then
    ho_orch_err "a person supersedes a ticket, never a harness session; ticket $t stays as it is"
    return "$HO_EXIT_DENIED"
  fi
  HO_PROJECT_DIR=${HO_PROJECT_DIR:-$(ho_project_root 2>/dev/null || true)}
  run=$(ho_orch_run_arg "$run") || return 66
  ho_orch_bind "$run" || return
  ho_tk_source_resolve && ho_tk_settings || return 78
  ! ho_tk_ad || { ho_supersede_no "$t" "this works with local and GitHub tickets only" 64; return; }
  [ -f "$(ho_orch_rec "$t")" ] || { ho_supersede_no "$t" "run $HO_RUN_ID has no such ticket" 66; return; }
  # A tick changes the same records: wait for it, never beside it.
  until ho_orch_tick_lock >/dev/null; do
    [ "$n" -lt "$HO_OVERRULE_WAIT" ] || { ho_supersede_no "$t" "a tick is still at work after $HO_OVERRULE_WAIT s; try again" 75; return; }
    sleep 1; n=$((n + 1))
  done
  ho_supersede_locked "$t" "$title" "$bodyf" || rc=$?
  rm -rf "$(ho_orch_dir)/.tick.lock"
  return "$rc"
}
