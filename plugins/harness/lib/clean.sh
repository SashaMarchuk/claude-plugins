# shellcheck shell=bash
# harness run clean: the worktrees that a finished run left behind (issue #293).
#
# A run keeps a worktree for each ticket, and none was ever removed: every "git worktree" command of
# the project then walks all of them. Removing one can lose work, so nothing does it by itself. A person
# asks for it; without --yes the command only says what it would do. A worktree goes only when all of
# these hold, and any check that cannot be made keeps it:
#   - the run ended as all done, so nothing resumes it;
#   - the ticket is done, and git shows its commit in the pull request's base on the remote (a squash
#     merge does not show it);
#   - the folder is the one the run made for that ticket, and is still on the ticket's branch;
#   - it holds nothing but that commit: no change, no other file (ignored ones too), no other commit;
#   - no session record that is open, and no live process, uses it.
# git removes it without --force, and the branch stays. Requires lib/orch.sh.

ho_clean_keep() { printf 'keep %s: %s\n' "$1" "$2"; }

# ho_clean_users <folder>: 0 and one line when something uses the folder, 1 when nothing does, 2 when
# that cannot be told.
ho_clean_users() {
  local wt=$1 f n out
  for f in "$HO_RUN_DIR"/sessions/*.json; do
    [ -f "$f" ] || continue
    n=$(jq -r --arg w "$wt" 'select(.status != "closed" and ((.cwd // "") | . == $w or startswith($w + "/"))) | .name' "$f" 2>/dev/null) || return 2
    [ -z "$n" ] || { echo "session $n is not closed"; return 0; }
  done
  command -v lsof >/dev/null 2>&1 || return 2
  # lsof exits 1 when it could not read some process: another user's is not this run's.
  out=$(lsof -w -a -u "$(id -u)" -d cwd -Fpn 2>/dev/null) || true
  [ -n "$out" ] || return 2
  n=$(printf '%s\n' "$out" | W=$wt awk '/^p/ { p = substr($0, 2) } /^n/ { d = substr($0, 2); w = ENVIRON["W"]; if (!f && (d == w || index(d, w "/") == 1)) f = p } END { print f }')
  [ -n "$n" ] || return 1
  echo "process $n works in it"
}

ho_clean_one() { # <ticket> <yes>
  local t=$1 yes=$2 lane wt real branch sha tip why rc=0
  lane=$(ho_orch_get "$t" lane) wt=$(ho_orch_get "$t" worktree) sha=$(ho_orch_get "$t" sha) branch=$(ho_orch_get "$t" branch)
  [ -d "$wt" ] || return 0
  [ "$(ho_orch_get "$t" phase)" = done ] && [ -n "$sha" ] || { ho_clean_keep "$t" "the ticket is not done"; return 0; }
  real=$(cd -P "$wt" 2>/dev/null && pwd) || { ho_clean_keep "$t" "its folder cannot be read"; return 0; }
  [ -n "$lane" ] && [ "$real" = "$(cd -P "$HO_RUN_DIR" && pwd)/worktrees/$lane" ] && [ "$(git -C "$wt" rev-parse --show-toplevel 2>/dev/null)" = "$real" ] \
    || { ho_clean_keep "$t" "$wt is not the folder the run made for it"; return 0; }
  [ -n "$branch" ] && [ "$(git -C "$wt" symbolic-ref -q --short HEAD 2>/dev/null)" = "$branch" ] \
    || { ho_clean_keep "$t" "its folder is not on the ticket's branch"; return 0; }
  [ "$(git -C "$wt" rev-parse -q --verify HEAD 2>/dev/null)" = "$sha" ] || { ho_clean_keep "$t" "its folder has other commits than the judged one"; return 0; }
  if ! ho_orch_lane_clean "$wt" || ! why=$(git -C "$wt" -c core.fsmonitor=false status --porcelain --ignored --untracked-files=all 2>/dev/null) || [ -n "$why" ]; then
    ho_clean_keep "$t" "its folder holds files that are in no commit (ignored files count)"; return 0
  fi
  tip=$(ho_orch_base_tip "$t" "$lane" 2>/dev/null) && git -C "$wt" merge-base --is-ancestor "$sha" "$tip" 2>/dev/null \
    || { ho_clean_keep "$t" "git does not show its commit in the remote base"; return 0; }
  why=$(ho_clean_users "$real") || rc=$?
  case $rc in
    1) ;;
    0) ho_clean_keep "$t" "$why"; return 0 ;;
    *) ho_clean_keep "$t" "it cannot be told whether a process uses its folder"; return 0 ;;
  esac
  [ "$yes" = 1 ] || { printf 'would remove %s: %s\n' "$t" "$wt"; return 0; }
  git -C "$HO_PROJECT_DIR" worktree remove "$wt" >/dev/null 2>&1 || { ho_clean_keep "$t" "git refused to remove it"; return 0; }
  ho_ledger_append worktree-removed ticket "$t" lane "$lane" sha "$sha" path "$wt"
  printf 'removed %s: %s (branch %s stays)\n' "$t" "$wt" "$branch"
}

ho_clean_main() { # [run-dir] [--yes]
  local run="" yes=0 f end
  while [ $# -gt 0 ]; do
    case $1 in
      --yes) yes=1; shift ;;
      -*) ho_orch_usage; return 64 ;;
      *) [ -z "$run" ] || { ho_orch_usage; return 64; }; run=$1; shift ;;
    esac
  done
  if [ -n "${HO_SESSION_ID-}" ] || [ -n "${HO_SESSION_NAME-}" ]; then
    ho_orch_err "a person removes the worktrees of a run, never a harness session; nothing was changed"
    return "$HO_EXIT_DENIED"
  fi
  HO_PROJECT_DIR=${HO_PROJECT_DIR:-$(ho_project_root 2>/dev/null || true)}
  [ -n "$run" ] || run=$(ho_orch_newest) || { ho_orch_err "no run in this project"; return 66; }
  ho_orch_bind "$run" || return
  end=$(ho_ledger_events | jq -r 'select(.kind == "run-end" or .kind == "resume") | "\(.kind) \(.reason // "")"' | tail -n 1)
  [ "$end" = "run-end all-done" ] || { ho_orch_err "run $HO_RUN_ID did not end with all tickets done; nothing was changed"; return 65; }
  for f in "$(ho_orch_dir)"/*.json; do
    [ -f "$f" ] || continue
    ho_clean_one "$(basename "$f" .json)" "$yes"
  done
  [ "$yes" = 1 ] || echo "nothing was removed; add --yes to remove the ones above"
}
