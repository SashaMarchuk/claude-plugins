# shellcheck shell=bash
# Minimal run loop (tasks.md 8.1): the local integration branch of a run and the engine-checked
# merge into it. H-055: no merge without a plain "passed" verdict of the independent validator
# for the exact commit. H-046: a merge counts only when git confirms it. Design Rebuild reuse
# list: one local integration branch per run, the gate re-run on the merged tree, and the
# finalize commit as the only completion signal.
#
#   <run>/integration.json            {branch, worktree, base, tip}; tip is the last confirmed tip
#   <run>/lanes/<lane>.json           {lane, worktree, branch, sha, worker_session}: the finalize
#                                     commit, and the session that called ready (null outside one)
#   <run>/verdicts/<lane>/<sha>.json  {lane, sha, session_id, session_name, text}: the validator
#                                     verdict for that exact commit, written only by `verdict`
#   <run>/gates/<lane>-<sha>.log      output of the gate on the merged tree
#
# Verdict author (H-055, D37-FLOW-8a): `verdict` runs inside a launched session. It takes the
# session name and ID that the launcher exports and records the session ID with the verdict.
# A merge accepts the verdict only when that session ID belongs to this run's registry with the
# role validator and with no other role (a resumed worker keeps its session ID), and when it is
# not the session that called ready for the lane. This guards against a worker that uses its own
# session identity, and against a file in the repository, passing as the validator. It does not
# guard against a same-user process, a worker included, that sets the two variables to the
# validator's values or edits the run folder by hand: D37-FLOW-8a puts that outside the beta's
# boundary (the owner confirms this reading).
#
# Exit codes: 64 usage, 65 refused before any merge, 69 the merge would change nothing, 70 the
# merge was not confirmed (conflict or a failed git check) or the branch is left for a person,
# 72 the gate failed on the merged tree, 75 the run is stopped, the merge was stopped by a signal
# or another merge holds the lock, 78 config error. On 69, 72, 75 and a failed merge or check
# (70) the integration branch is put back at its old tip, but only while it is still at the old
# tip or at this merge's commit. When it moved to anything else, or the roll back fails, it is
# left for a person (70) and the message never says "rolled back".
# Requires lib/run.sh, lib/config.sh, lib/files.sh, lib/common.sh, ho_cfg_user from
# lib/sessions.sh, and ho_au_profile and ho_au_decide from lib/autonomy.sh.

HO_EXIT_NOOP=69
HO_EXIT_UNCONFIRMED=70
HO_EXIT_GATE=72

ho_loop_err() { printf 'harness: %s\n' "$*" >&2; }

# A lane name becomes a path and part of the finalize subject: a-z 0-9 . - only.
ho_loop_lane_ok() {
  case ${1-} in
    '' | [.-]* | *..* | *[!a-z0-9.-]*) ho_loop_err "lane name must use a-z 0-9 . - and not start with . or -: ${1-}"; return 65 ;;
  esac
}

# ho_loop_clean <worktree>: 0 clean, 1 dirty, 2 cannot read (never taken as clean).
ho_loop_clean() {
  local out
  out=$(git -C "$1" status --porcelain --untracked-files=all 2>/dev/null) || return 2
  [ -z "$out" ] || return 1
  ! git -C "$1" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 || return 1
}

ho_loop_ref() { git -C "$1" rev-parse -q --verify "$2^{commit}" 2>/dev/null; }

ho_loop_field() { jq -er --arg k "$2" '.[$k] | strings' "$1" 2>/dev/null; }

# ---- integration --repo R --base B --worktree W -------------------------------------------
ho_loop_integration() {
  local repo="" base="" wt="" f="$HO_RUN_DIR/integration.json" sha branch
  while [ $# -gt 0 ]; do
    case $1 in
      --repo | --base | --worktree)
        # A flag with no value is a usage error (shift 2 would fail and the loop would never end).
        [ $# -ge 2 ] && [ -n "$2" ] || { ho_loop_usage; return 64; }
        case $1 in --repo) repo=$2 ;; --base) base=$2 ;; *) wt=$2 ;; esac
        shift 2 ;;
      *) ho_loop_usage; return 64 ;;
    esac
  done
  [ -n "$repo" ] && [ -n "$base" ] && [ -n "$wt" ] || { ho_loop_usage; return 64; }
  ho_assert_abs "$wt" "integration worktree" || return 65
  [ ! -e "$f" ] || { ho_loop_err "run $HO_RUN_ID already has an integration branch ($(ho_loop_field "$f" branch))"; return 65; }
  git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || { ho_loop_err "not a git repository: $repo"; return 65; }
  sha=$(ho_loop_ref "$repo" "$base") || { ho_loop_err "base $base is not a commit in $repo"; return 65; }
  [ ! -e "$wt" ] || { ho_loop_err "integration worktree already exists: $wt"; return 65; }
  branch="ho/$HO_RUN_ID"
  ! git -C "$repo" show-ref -q --verify "refs/heads/$branch" || { ho_loop_err "branch $branch already exists"; return 65; }
  git -C "$repo" worktree add -q -b "$branch" "$wt" "$sha" || { ho_loop_err "cannot create the integration worktree $wt"; return 1; }
  wt=$(cd -P "$wt" && pwd -P)
  jq -n --arg branch "$branch" --arg worktree "$wt" --arg base "$sha" --arg tip "$sha" '$ARGS.named' \
    | ho_atomic_write "$f" || return 1
  ho_ledger_append integration-start branch "$branch" base "$sha"
  printf '%s\n' "$branch"
}

# ---- ready <lane> --worktree W: the finalize commit is the only completion signal -----------
ho_loop_ready() {
  local lane=${1-} wt="" branch sha subj rc=0 ticket=""
  shift || true
  while [ $# -gt 0 ]; do
    case $1 in
      --worktree) [ -n "${2-}" ] || { ho_loop_usage; return 64; }; wt=$2; shift 2 ;;
      --ticket) [ $# -ge 2 ] || { ho_loop_usage; return 64; }; ticket=$(ho_stop_ticket_arg "$2") || return 64; shift 2 ;;
      *) ho_loop_usage; return 64 ;;
    esac
  done
  [ -n "$wt" ] || { ho_loop_usage; return 64; }
  ho_loop_lane_ok "$lane" || return 65
  [ -f "$HO_RUN_DIR/integration.json" ] || { ho_loop_err "run $HO_RUN_ID has no integration branch yet"; return 65; }
  # The ticket decides whether a soft:ticket stop lets the lane merge (D25a). Called as a worker
  # session of this run, the ticket must be the one in that worker's own record (#110).
  local sf srole sticket
  case ${HO_SESSION_NAME-} in '' | */* | .*) sf="" ;; *) sf="$HO_RUN_DIR/sessions/$HO_SESSION_NAME.json" ;; esac
  if [ -n "$sf" ] && [ -f "$sf" ] && [ "$(jq -r '.session_id // ""' "$sf" 2>/dev/null)" = "${HO_SESSION_ID-}" ]; then
    srole=$(jq -r '.role // ""' "$sf" 2>/dev/null) || srole=""
    sticket=$(jq -r '.ticket // "" | tostring' "$sf" 2>/dev/null) || sticket=""
    if [ "$srole" = worker ] && [ -n "$ticket" ] && [ "$ticket" != "$sticket" ]; then
      ho_loop_err "lane $lane: --ticket $ticket is not the ticket of worker $HO_SESSION_NAME (${sticket:-none}); not ready"
      return 65
    fi
  fi
  branch=$(git -C "$wt" symbolic-ref -q --short HEAD 2>/dev/null) || { ho_loop_err "lane $lane: $wt is not on a branch"; return 65; }
  ho_loop_clean "$wt" || rc=$?
  [ "$rc" -eq 0 ] || { ho_loop_err "lane $lane: the worktree $wt is not clean (or cannot be read); not ready"; return 65; }
  sha=$(ho_loop_ref "$wt" HEAD) || { ho_loop_err "lane $lane: cannot read HEAD of $wt"; return 65; }
  subj=$(git -C "$wt" log -1 --format=%s "$sha")
  case $subj in
    "finalize($lane):"*) ;;
    *) ho_loop_err "lane $lane: the tip is not a finalize($lane): commit; not ready"; return 65 ;;
  esac
  wt=$(cd -P "$wt" && pwd -P)
  mkdir -p "$HO_RUN_DIR/lanes"
  jq -n --arg lane "$lane" --arg worktree "$wt" --arg branch "$branch" --arg sha "$sha" --arg ws "${HO_SESSION_ID-}" --arg t "$ticket" \
    '{lane: $lane, worktree: $worktree, branch: $branch, sha: $sha, worker_session: (if $ws == "" then null else $ws end),
      ticket: (if $t == "" then null else $t end)}' \
    | ho_atomic_write "$HO_RUN_DIR/lanes/$lane.json" || return 1
  ho_ledger_append lane-ready lane "$lane" sha "$sha"
  printf '%s\n' "$HO_RUN_DIR/verdicts/$lane/$sha.json"
}

# ho_loop_author_ok <session-id> <lane worker session>: prints why not and returns 1 unless the
# session is a validator of this run and nothing else, and not the lane's worker. The role comes
# from the registry, never from the caller.
ho_loop_author_ok() {
  local sid=$1 worker=$2 sdir="$HO_RUN_DIR/sessions" f roles
  [ -n "$sid" ] || { echo "the verdict names no author session"; return 1; }
  [ -d "$sdir" ] && [ ! -L "$sdir" ] || { echo "run $HO_RUN_ID has no session registry"; return 1; }
  # Every record file with that ID counts, whatever its name.
  roles=$(ho_sess_q 'select(type == "object" and .session_id == $sid) | input_filename' --arg sid "$sid" | while IFS= read -r f; do
      [ -f "$f" ] && [ ! -L "$f" ] || continue
      jq -r --arg sid "$sid" --arg run "$HO_RUN_ID" \
        'select(type == "object" and .session_id == $sid) | if .run == $run then (.role | tostring) else "of another run" end' "$f" 2>/dev/null || true
    done | LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ $//')
  [ -n "$roles" ] || { echo "session $sid is not in the session registry of run $HO_RUN_ID"; return 1; }
  [ "$roles" = validator ] || { echo "session $sid has the role(s) $roles in run $HO_RUN_ID; only a session that is a validator and nothing else counts"; return 1; }
  [ "$sid" != "$worker" ] || { echo "session $sid is the lane's own worker"; return 1; }
}

# ho_loop_vdir_ok <lane>: the verdicts folder and the lane's folder are no links.
ho_loop_vdir_ok() {
  local d
  for d in "$HO_RUN_DIR/verdicts" "$HO_RUN_DIR/verdicts/$1"; do
    [ ! -L "$d" ] || { echo "$d is a link; a verdict is never read or written through a link"; return 1; }
  done
}

# ---- planning-merge: a conflict in the flow's shared planning files only (issue #248) ----
# Such a conflict needs no worker and no new validation. The engine merges the integration tip into
# the lane by rule (lib/planmerge.sh) and the lane goes on at that commit:
#   parents: the judged finalize commit, then the integration tip
#   subject: finalize(<lane>): planning files merged with <tip>
# H-055 says that a verdict covers one exact commit. The verdict of the first parent counts for
# this commit only on proof, worked out from git at every use: the second parent is on the
# integration branch's own line, and the same merge, done again, gives exactly this tree. So the
# commit holds what a clean merge of the judged commit would hold, except for the listed files.
HO_LOOP_PM_MAX=5
HO_LOOP_PM_SUBJECT="planning files merged with"

# ---- base-merge: a waiting pull request takes its moved base (issue #319) ----
# A pull request can hold commits of another one in an older form. Once that one is merged, GitHub
# can report a conflict where git itself merges the two cleanly, and it starts no checks. The engine
# then makes that merge in the lane:
#   parents: the lane's commit, then the base's tip as the remote has it
#   subject: finalize(<lane>): base merged with <tip>
# The verdict of the first parent counts for it only on proof, worked out from git at every use: the
# second parent is on the remote base, the two merge with no conflict, that merge gives exactly this
# tree, and the tree is one that was checked already: the tree of the first parent, or the tree of
# the engine's own confirmed merge of the lane into the integration branch, on which the gate passed.
HO_LOOP_BM_SUBJECT="base merged with"

# ho_loop_made <repo> <lane> <sha>: 0 when the commit says that the engine made it as one of these two
# merges; HO_LOOP_MADE is then "planning" or "base". It proves nothing.
HO_LOOP_MADE=""
ho_loop_made() {
  HO_LOOP_MADE=""
  case $(git -C "$1" log -1 --format=%s "$3" 2>/dev/null) in
    "finalize($2): $HO_LOOP_PM_SUBJECT "*) HO_LOOP_MADE=planning ;;
    "finalize($2): $HO_LOOP_BM_SUBJECT "*) HO_LOOP_MADE=base ;;
    *) return 1 ;;
  esac
}

# ho_loop_under_base <repo> <lane> <sha>: the commit under the lane's base merges: the one the engine
# merged into the integration branch. It proves nothing.
ho_loop_under_base() {
  local x=$3 n=0
  while ho_loop_made "$1" "$2" "$x" && [ "$HO_LOOP_MADE" = base ] && [ "$n" -lt "$HO_LOOP_PM_MAX" ]; do
    x=$(ho_loop_ref "$1" "$x^1") || return 1
    n=$((n + 1))
  done
  printf '%s\n' "$x"
}

# ho_loop_base_tree <repo> <lane> <commit> <base commit> [store]: the tree of their merge, when the
# rule above holds for it; 1 with why on stderr when it does not.
ho_loop_base_tree() {
  local repo=$1 lane=$2 c=$3 u=$4 remote base tree x tip m rc=0
  remote=$(ho_ship_remote) && base=$(ho_ship_base) || return 1
  git -C "$repo" merge-base --is-ancestor "$u" "refs/remotes/$remote/$base" 2>/dev/null || { echo "$u is not on $remote/$base" >&2; return 1; }
  tree=$(ho_pm_tree "$repo" "$u" "$c" '{}' ${5:+"$5"}) || rc=$?
  [ "$rc" -eq 2 ] && [ -n "$tree" ] || { [ "$rc" -eq 1 ] || echo "the merge failed" >&2; return 1; }
  if [ "$tree" != "$(git -C "$repo" rev-parse -q --verify "$c^{tree}" 2>/dev/null)" ]; then
    x=$(ho_loop_under_base "$repo" "$lane" "$c") && tip=$(ho_loop_field "$HO_RUN_DIR/integration.json" tip) || return 1
    m=$(git -C "$repo" rev-list --first-parent --parents "$tip" 2>/dev/null | awk -v x="$x" 'NF == 3 && $3 == x && !n { print $1; n = 1 }') || m=""
    [ -n "$m" ] && [ "$tree" = "$(git -C "$repo" rev-parse -q --verify "$m^{tree}" 2>/dev/null)" ] \
      || { echo "the merge with the base gives files that were not checked together" >&2; return 1; }
  fi
  printf '%s\n' "$tree"
}

# ho_loop_judged <lane> <sha>: the commit whose verdict and test results count for <sha>: itself, or
# the judged commit under proven planning and base merges. 1 when <sha> says it is one and the proof fails,
# or when that cannot be read. HO_LOOP_PROVEN holds what this process has proven already
# (ho_loop_prove), never anything from a file or the caller's environment.
HO_LOOP_PROVEN=""
ho_loop_judged() {
  local lane=$1 sha=$2 n=0 ij="$HO_RUN_DIR/integration.json" repo branch rules="" p1 p2 p3 tree
  [ ! -f "$HO_RUN_DIR/verdicts/$lane/$sha.json" ] || { printf '%s\n' "$sha"; return 0; }
  case $HO_LOOP_PROVEN in *" $lane/$sha="*) tree=${HO_LOOP_PROVEN#*" $lane/$sha="}; printf '%s\n' "${tree%% *}"; return 0 ;; esac
  repo=$(ho_loop_field "$ij" worktree) && branch=$(ho_loop_field "$ij" branch) && ho_loop_ref "$repo" "$sha" >/dev/null || return 1
  while ho_loop_made "$repo" "$lane" "$sha"; do
    [ ! -f "$HO_RUN_DIR/verdicts/$lane/$sha.json" ] || break
    [ "$n" -lt "$HO_LOOP_PM_MAX" ] || return 1
    n=$((n + 1))
    read -r _ p1 p2 p3 < <(git -C "$repo" rev-list --parents -n 1 "$sha" 2>/dev/null) || return 1
    [ -n "$p2" ] && [ -z "$p3" ] || return 1
    if [ "$HO_LOOP_MADE" = base ]; then
      tree=$(ho_loop_base_tree "$repo" "$lane" "$p1" "$p2" 2>/dev/null) || return 1
    else
      git -C "$repo" rev-list --first-parent "refs/heads/$branch" 2>/dev/null | grep -x "$p2" >/dev/null || return 1
      [ -n "$rules" ] || rules=$(ho_pm_rules) || return 1
      tree=$(ho_pm_tree "$repo" "$p2" "$p1" "$rules" 2>/dev/null) || return 1
    fi
    [ -n "$tree" ] && [ "$tree" = "$(git -C "$repo" rev-parse -q --verify "$sha^{tree}" 2>/dev/null)" ] || return 1
    sha=$p1
  done
  printf '%s\n' "$sha"
}

# ho_loop_prove <lane> <sha>: remember the answer of ho_loop_judged for the rest of this process, when
# it is another commit. A tick asks for it many times (each pull request asks about every other).
ho_loop_prove() {
  local j
  j=$(ho_loop_judged "$1" "$2") && [ "$j" != "$2" ] || return 0
  HO_LOOP_PROVEN="$HO_LOOP_PROVEN $1/$2=$j "
}

# ho_loop_adopt <lane>: the lane moved to a planning or base merge of its recorded commit and the record did
# not follow (a cut-off between the two writes): the record takes it, on the same proof.
ho_loop_adopt() {
  local lj="$HO_RUN_DIR/lanes/$1.json" lwt lsha head a b
  lwt=$(ho_loop_field "$lj" worktree) && lsha=$(ho_loop_field "$lj" sha) || return 0
  head=$(ho_loop_ref "$lwt" HEAD) || return 0
  [ "$head" != "$lsha" ] && [ "$(ho_loop_ref "$lwt" "$head^1")" = "$lsha" ] && ho_loop_made "$lwt" "$1" "$head" || return 0
  a=$(ho_loop_judged "$1" "$head") && b=$(ho_loop_judged "$1" "$lsha") && [ "$a" = "$b" ] || return 0
  ho_loop_pm_record "$1" "$lsha" "$head"
}

# ho_loop_pm_record <lane> <old commit> <new commit>
ho_loop_pm_record() {
  local lj="$HO_RUN_DIR/lanes/$1.json" new why="only the flow's shared planning files were in conflict; the engine merged them by rule"
  ho_loop_made "$HO_PROJECT_DIR" "$1" "$3" || return 1
  [ "$HO_LOOP_MADE" = planning ] || why="the pull request's base moved; it merges with no conflict into files that were checked already"
  new=$(jq --arg s "$3" '.sha = $s' "$lj") || return 1
  printf '%s\n' "$new" | ho_atomic_write "$lj" || return 1
  ho_loop_ledger "$HO_LOOP_MADE-merged" lane "$1" from "$2" sha "$3" base "$(ho_loop_ref "$HO_PROJECT_DIR" "$3^2")" reason "$why"
}

ho_loop_planning_refuse() { ho_loop_ledger planning-merge-refused lane "$1" sha "$2" reason "$3"; ho_loop_err "planning-merge refused: $3"; return 65; }

# planning-merge <lane>: see above. 0 the lane is at the new commit, 65 it is not and nothing changed.
ho_loop_planning_merge_locked() {
  local lane=$1 ij="$HO_RUN_DIR/integration.json" lj="$HO_RUN_DIR/lanes/$1.json" stopped=0 rc=0
  local iwt branch tip lwt lbranch lsha worker rules tree new why tmp
  ho_stop_gate "$(jq -r '.ticket // ""' "$lj" 2>/dev/null || true)" || stopped=$?
  [ "$stopped" -eq 0 ] && [ "$ho_loop_sig" -eq 0 ] || { ho_loop_err "the run is stopped (or its stop state is unknown); no planning merge"; return 75; }
  iwt=$(ho_loop_field "$ij" worktree) && branch=$(ho_loop_field "$ij" branch) && tip=$(ho_loop_field "$ij" tip) || { ho_loop_err "integration.json is unreadable"; return 65; }
  ho_loop_adopt "$lane" || return 1
  lwt=$(ho_loop_field "$lj" worktree) && lbranch=$(ho_loop_field "$lj" branch) && lsha=$(ho_loop_field "$lj" sha) || { ho_loop_err "lane record of $lane is unreadable"; return 65; }
  worker=$(jq -r '.worker_session // ""' "$lj" 2>/dev/null) || worker=""
  rules=$(ho_pm_rules) || { ho_loop_planning_refuse "$lane" "$lsha" "the flow cannot be read"; return; }
  [ "$rules" != '{}' ] || { ho_loop_err "the flow names no shared planning files"; return 65; }
  ho_loop_verdict_check "$lane" "$lsha" "$worker" || { ho_loop_planning_refuse "$lane" "$lsha" "$HO_LOOP_VWHY"; return; }
  [ "$(ho_loop_ref "$iwt" "refs/heads/$branch")" = "$tip" ] || { ho_loop_planning_refuse "$lane" "$lsha" "$branch is not at its confirmed tip"; return; }
  [ "$(git -C "$lwt" symbolic-ref -q HEAD 2>/dev/null)" = "refs/heads/$lbranch" ] && [ "$(ho_loop_ref "$lwt" HEAD)" = "$lsha" ] && ho_loop_clean "$lwt" \
    || { ho_loop_planning_refuse "$lane" "$lsha" "the lane is not clean at its recorded commit"; return; }
  tmp=$(mktemp "${TMPDIR:-/tmp}/ho-pm.XXXXXX") || return 1
  # The merge that was refused ran with the repository's own attributes and drivers. A conflict it
  # saw in another file, where the plain text merge sees none, stays a conflict.
  why=$(git -C "$iwt" merge-tree --write-tree --name-only --no-messages "$tip" "$lsha" 2>/dev/null | tail -n +2 \
    | while IFS= read -r why; do printf '%s' "$rules" | jq -e --arg p "$why" 'has($p)' >/dev/null || { printf '%s\n' "$why"; break; }; done)
  [ -z "$why" ] || { rm -f "$tmp"; ho_loop_planning_refuse "$lane" "$lsha" "a conflict in $why"; return; }
  tree=$(ho_pm_tree "$iwt" "$tip" "$lsha" "$rules" store 2>"$tmp") || rc=$?
  why=$(head -n 3 "$tmp" | tr '\n' ' '); rm -f "$tmp"
  [ "$rc" -ne 2 ] || why="git merges the two with no conflict"
  [ "$rc" -eq 0 ] && [ -n "$tree" ] || { ho_loop_planning_refuse "$lane" "$lsha" "${why:-the merge failed}"; return; }
  new=$(git -C "$lwt" commit-tree "$tree" -p "$lsha" -p "$tip" -m "finalize($lane): $HO_LOOP_PM_SUBJECT $tip" \
      -m "Made by the harness. Only shared planning files were in conflict and they were merged by rule; the validator judged the first parent.") \
    || { ho_loop_planning_refuse "$lane" "$lsha" "git commit-tree failed"; return; }
  [ "$(ho_loop_judged "$lane" "$new")" = "$(ho_loop_judged "$lane" "$lsha")" ] || { ho_loop_planning_refuse "$lane" "$lsha" "the new commit does not prove itself"; return; }
  [ "$ho_loop_sig" -eq 0 ] || return 75
  if ! git -C "$lwt" -c core.hooksPath=/dev/null merge -q --ff-only "$new" >/dev/null 2>&1 || [ "$(ho_loop_ref "$lwt" HEAD)" != "$new" ]; then
    ho_loop_planning_refuse "$lane" "$lsha" "the lane cannot move to $new"; return
  fi
  ho_loop_pm_record "$lane" "$lsha" "$new" || return 1
  printf 'planning files of lane %s merged with %s: %s\n' "$lane" "$tip" "$new"
}

ho_loop_planning_merge() {
  [ $# -eq 1 ] || { ho_loop_usage; return 64; }
  ho_loop_lane_ok "$1" || return 65
  ho_loop_locked ho_loop_planning_merge_locked "$1"
}

# ho_loop_base_refuse <lane> <sha> <base tip> <reason>: 65, with one ledger line per commit, tip and
# reason: the pull request asks again at every tick.
ho_loop_base_refuse() {
  ho_ledger_events | jq -e --arg l "$1" --arg s "$2" --arg b "$3" --arg r "$4" \
    'select(.kind == "base-merge-refused" and .lane == $l and .sha == $s and .base == $b and .reason == $r)' >/dev/null 2>&1 \
    || ho_loop_ledger base-merge-refused lane "$1" sha "$2" base "$3" reason "$4"
  ho_loop_err "base-merge refused: $4"
  return 65
}

# base-merge <lane>: see above. 0 the lane is at the new commit, 65 it is not and nothing changed,
# 69 the lane holds the base already, 70 the base cannot be fetched.
ho_loop_base_merge_locked() {
  local lane=$1 lj="$HO_RUN_DIR/lanes/$1.json" sj="$HO_RUN_DIR/ship/$1.json" stopped=0
  local lwt lbranch lsha worker remote base up tree new why tmp
  ho_stop_gate "$(jq -r '.ticket // ""' "$lj" 2>/dev/null || true)" || stopped=$?
  [ "$stopped" -eq 0 ] && [ "$ho_loop_sig" -eq 0 ] || { ho_loop_err "the run is stopped (or its stop state is unknown); no base merge"; return 75; }
  ho_loop_adopt "$lane" || return 1
  lwt=$(ho_loop_field "$lj" worktree) && lbranch=$(ho_loop_field "$lj" branch) && lsha=$(ho_loop_field "$lj" sha) || { ho_loop_err "lane record of $lane is unreadable"; return 65; }
  worker=$(jq -r '.worker_session // ""' "$lj" 2>/dev/null) || worker=""
  remote=$(ho_ship_remote) && base=$(ho_ship_base) || return 78
  [ "$(jq -r '"\(.remote) \(.base) \(.pr // "")"' "$sj" 2>/dev/null)" = "$remote $base $(jq -r '.pr // "none"' "$sj" 2>/dev/null)" ] \
    || { ho_loop_err "lane $lane has no pull request on $remote/$base"; return 65; }
  git -C "$lwt" fetch -q "$remote" "+refs/heads/$base:refs/remotes/$remote/$base" 2>/dev/null && up=$(ho_loop_ref "$lwt" "refs/remotes/$remote/$base") \
    || { ho_loop_err "cannot fetch $base from $remote"; return 70; }
  # A merge that was cut off before its push: the lane has it already.
  [ "$(ho_loop_field "$sj" sha)" = "$lsha" ] || { ho_loop_made "$lwt" "$lane" "$lsha" && ho_loop_judged "$lane" "$lsha" >/dev/null && return 0; ho_loop_err "lane $lane is at $lsha, which is not the pushed commit"; return 65; }
  ! git -C "$lwt" merge-base --is-ancestor "$up" "$lsha" 2>/dev/null || { ho_loop_err "lane $lane holds $remote/$base already"; return "$HO_EXIT_NOOP"; }
  ho_loop_verdict_check "$lane" "$lsha" "$worker" || { ho_loop_base_refuse "$lane" "$lsha" "$up" "$HO_LOOP_VWHY"; return; }
  [ "$(git -C "$lwt" symbolic-ref -q HEAD 2>/dev/null)" = "refs/heads/$lbranch" ] && [ "$(ho_loop_ref "$lwt" HEAD)" = "$lsha" ] && ho_loop_clean "$lwt" \
    || { ho_loop_base_refuse "$lane" "$lsha" "$up" "the lane is not clean at its recorded commit"; return; }
  tmp=$(mktemp "${TMPDIR:-/tmp}/ho-pm.XXXXXX") || return 1
  tree=$(ho_loop_base_tree "$lwt" "$lane" "$lsha" "$up" store 2>"$tmp") || tree=""
  why=$(head -n 3 "$tmp" | tr '\n' ' '); rm -f "$tmp"
  [ -n "$tree" ] || { ho_loop_base_refuse "$lane" "$lsha" "$up" "${why:-the merge failed}"; return; }
  new=$(git -C "$lwt" commit-tree "$tree" -p "$lsha" -p "$up" -m "finalize($lane): $HO_LOOP_BM_SUBJECT $up" \
      -m "Made by the harness. The base of the pull request moved; the two merge with no conflict into files that were checked already. The validator judged the lane's own commit.") \
    || { ho_loop_base_refuse "$lane" "$lsha" "$up" "git commit-tree failed"; return; }
  [ "$(ho_loop_judged "$lane" "$new")" = "$(ho_loop_judged "$lane" "$lsha")" ] || { ho_loop_base_refuse "$lane" "$lsha" "$up" "the new commit does not prove itself"; return; }
  [ "$ho_loop_sig" -eq 0 ] || return 75
  if ! git -C "$lwt" -c core.hooksPath=/dev/null merge -q --ff-only "$new" >/dev/null 2>&1 || [ "$(ho_loop_ref "$lwt" HEAD)" != "$new" ]; then
    ho_loop_base_refuse "$lane" "$lsha" "$up" "the lane cannot move to the merge"; return
  fi
  ho_loop_pm_record "$lane" "$lsha" "$new" || return 1
  printf 'lane %s took its base %s: %s\n' "$lane" "$up" "$new"
}

ho_loop_base_merge() {
  [ $# -eq 1 ] || { ho_loop_usage; return 64; }
  ho_loop_lane_ok "$1" || return 65
  ho_loop_locked ho_loop_base_merge_locked "$1"
}

# ho_loop_verdict_check <lane> <sha> <lane worker session>: 0 when the verdict allows a merge;
# then HO_LOOP_VSNAP holds the record exactly as read (one snapshot). Otherwise 1, and
# HO_LOOP_VWHY says why.
ho_loop_verdict_check() {
  local lane=$1 sha worker=$3 vf snap why first sid
  HO_LOOP_VSNAP=""
  HO_LOOP_VWHY=""
  sha=$(ho_loop_judged "$lane" "$2") || { HO_LOOP_VWHY="no verdict file for $2"; ! ho_loop_made "$HO_PROJECT_DIR" "$lane" "$2" || HO_LOOP_VWHY="$2 says it only merges $([ "$HO_LOOP_MADE" = planning ] && echo "planning files" || echo "the base") into a judged commit, and git does not prove it; it needs a verdict of its own"; return 1; }
  vf="$HO_RUN_DIR/verdicts/$lane/$sha.json"
  why=$(ho_loop_vdir_ok "$lane") || { HO_LOOP_VWHY=$why; return 1; }
  if [ -L "$vf" ] || [ ! -f "$vf" ]; then HO_LOOP_VWHY="no verdict file for $sha (a link does not count)"; return 1; fi
  snap=$(cat "$vf" 2>/dev/null) || { HO_LOOP_VWHY="the verdict for $sha cannot be read"; return 1; }
  why=$(printf '%s' "$snap" | jq -rs --arg lane "$lane" --arg sha "$sha" '
    if length != 1 or (.[0] | type) != "object" then "the verdict record is not one JSON object"
    else .[0] | if .lane != $lane or .sha != $sha then "the verdict record is not for lane \($lane) at \($sha)"
      elif (.text | type) != "string" then "the verdict record holds no text"
      elif (.session_id | type) != "string" then "the verdict names no author session; only the validator verdict counts, recorded with harness loop verdict"
      else "" end end' 2>/dev/null) || why="the verdict record is not readable JSON"
  [ -z "$why" ] || { HO_LOOP_VWHY=$why; return 1; }
  sid=$(printf '%s' "$snap" | jq -r .session_id)
  why=$(ho_loop_author_ok "$sid" "$worker") || { HO_LOOP_VWHY="the verdict for $sha is not from the independent validator: $why"; return 1; }
  first=$(printf '%s' "$snap" | jq -r '.text | split("\n")[0]')
  # home#173: under remarks: note, "passed with remarks" is a pass whose remarks are notes.
  if [ "$first" = "passed with remarks" ] && ho_au_remarks_note; then first=passed; fi
  [ "$first" = passed ] || { HO_LOOP_VWHY="the verdict for $sha is not \"passed\" (first line: ${first:0:60})"; return 1; }
  # The remarks path (H-058, D37-VERIFICATION-6, lib/verify.sh): a lane handed to a human never
  # merges by itself, and after fix rounds only a validator session not used in a round counts.
  if [ -e "$HO_RUN_DIR/verify/$lane.handed" ]; then HO_LOOP_VWHY="lane $lane was handed to a human ($(head -n 1 "$HO_RUN_DIR/verify/$lane.handed"))"; return 1; fi
  if [ -f "$HO_RUN_DIR/verify/$lane.rounds.jsonl" ] && jq -e --arg s "$sid" 'select(.validator == $s)' "$HO_RUN_DIR/verify/$lane.rounds.jsonl" >/dev/null 2>&1; then
    HO_LOOP_VWHY="the verdict for $sha comes from a validator session that judged an earlier remarks round; a fresh validator must check it"; return 1
  fi
  HO_LOOP_VSNAP=$snap
}

# ---- verdict <lane> --sha S: the validator records its verdict (text on stdin) ----------------
ho_loop_verdict() {
  local lane=${1-} sha lj lsha worker sid name rec why text f
  shift || true
  [ "${1-}" = --sha ] && [ -n "${2-}" ] && [ $# -eq 2 ] || { ho_loop_usage; return 64; }
  sha=$2
  ho_loop_lane_ok "$lane" || return 65
  lj="$HO_RUN_DIR/lanes/$lane.json"
  [ -f "$lj" ] || { ho_loop_err "lane $lane is not ready (no finalize commit recorded)"; return 65; }
  lsha=$(ho_loop_field "$lj" sha) || { ho_loop_err "lane record of $lane is unreadable"; return 65; }
  [ "$sha" = "$lsha" ] || { ho_loop_err "lane $lane is recorded at $lsha, not $sha; a verdict covers only the recorded commit"; return 65; }
  sid=${HO_SESSION_ID-}
  name=${HO_SESSION_NAME-}
  if [ -z "$sid" ] || [ -z "$name" ]; then
    ho_loop_err "a verdict is recorded only from inside the validator's session (HO_SESSION_NAME and HO_SESSION_ID are not set)"
    return 65
  fi
  rec="$HO_RUN_DIR/sessions/$name.json"
  if ! ho_session_name_ok "$name" 2>/dev/null || [ -L "$rec" ] || [ ! -f "$rec" ] \
      || [ "$(jq -r '.session_id // ""' "$rec" 2>/dev/null)" != "$sid" ]; then
    ho_loop_err "session $name ($sid) is not a session of run $HO_RUN_ID"
    return 65
  fi
  worker=$(jq -r '.worker_session // ""' "$lj" 2>/dev/null) || worker=""
  why=$(ho_loop_author_ok "$sid" "$worker") || { ho_loop_err "verdict refused: $why"; return 65; }
  text=$(cat; printf x) || { ho_loop_err "cannot read the verdict text"; return 65; }
  text=${text%x}
  [ -n "$text" ] || { ho_loop_err "the verdict text is empty"; return 65; }
  why=$(ho_loop_vdir_ok "$lane") || { ho_loop_err "$why"; return 65; }
  mkdir -p "$HO_RUN_DIR/verdicts/$lane" || return 1
  why=$(ho_loop_vdir_ok "$lane") || { ho_loop_err "$why"; return 65; }
  f="$HO_RUN_DIR/verdicts/$lane/$sha.json"
  [ ! -L "$f" ] || { ho_loop_err "$f is a link; nothing is written through it"; return 65; }
  jq -n --arg lane "$lane" --arg sha "$sha" --arg sid "$sid" --arg name "$name" --arg text "$text" --arg ts "$(ho_now)" \
    '{schemaVersion: 2, lane: $lane, sha: $sha, session_id: $sid, session_name: $name, text: $text, written: $ts}' \
    | ho_atomic_write "$f" || return 1
  ho_ledger_append verdict-recorded lane "$lane" sha "$sha" session_id "$sid" verdict "$(printf '%s' "$text" | head -n 1 | cut -c1-60)"
  printf 'verdict for lane %s at %s recorded from session %s\n' "$lane" "$sha" "$name"
}

# ho_loop_gate_cmd: the gate command (D37-FLOW-8 (a): from the user config only; the
# project or user config selects its label with gate.use).
ho_loop_gate_cmd() {
  local proj label cmd has
  proj=$(ho_project_root) || { ho_loop_err "no project here (no .harness/config.json)"; return 78; }
  proj=$(ho_project_config_file "$proj")
  # No project config (the confirmed default): nothing in the project can hold a command. A real
  # config file that jq cannot read still counts as holding one (refused).
  has=0
  [ "$proj" = /dev/null ] || has=$(jq -r '[(.gate.command? // empty), ((.gate.list? // {}) | to_entries[]? | .value.command? // empty)]
      | map(select(. != "" and . != null)) | length' "$proj" 2>/dev/null) || has=1
  if [ "$has" != 0 ]; then
    ho_loop_err "the project config $proj holds a gate command. A command is never read from a project config; move it to gate.list.<label>.command in the user config $(ho_user_config) and keep only gate.use in the project config"
    return 65
  fi
  label=$(ho_cfg '.gate.use' '') || return 78
  case $label in
    '' ) ho_loop_err "no gate is configured (gate.use); a merge without the gate is refused"; return 65 ;;
    -* | *[!a-z0-9-]*) ho_loop_err "gate.use must be a label of a-z 0-9 -: $label"; return 65 ;;
  esac
  cmd=$(ho_cfg_user ".gate.list[\"$label\"].command" | jq -r 'strings // ""') || return 78
  [ -n "$cmd" ] || { ho_loop_err "gate $label has no command in gate.list of the user config $(ho_user_config)"; return 65; }
  printf '%s\n' "$cmd"
}

# ho_loop_ledger <kind> [key value]...: a ledger line from inside the merge subshell. The ledger
# append resets the TERM, INT and HUP traps when it frees its lock, so the merge's own signal
# trap is set again after it (outside a merge, ho_loop_sig is unset and nothing is set).
ho_loop_ledger() {
  ho_ledger_append "$@"
  [ -z "${ho_loop_sig+x}" ] || trap 'ho_loop_sig=1' TERM INT HUP
}

ho_loop_refuse() { # <code> <lane> <reason>
  ho_loop_ledger merge-refused lane "$2" reason "$3"
  ho_loop_err "merge of lane $2 refused: $3"
  return "$1"
}

# ho_loop_pristine <worktree>: prints the first line of `git status` when the worktree holds
# anything at all: an uncommitted change, an untracked file or an ignored file. Returns 1 then,
# 2 when git cannot tell, 0 when it is pristine. The engine itself writes no file into the
# integration worktree (the gate runs in its own throwaway worktree), so nothing is excepted.
ho_loop_pristine() {
  local st
  st=$(git -C "$1" status --porcelain=v1 --untracked-files=all --ignored 2>/dev/null) || { echo "git status failed"; return 2; }
  [ -z "$st" ] || { printf '%s\n' "$st" | head -n 1; return 1; }
  ! git -C "$1" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 || { echo "a merge is in progress"; return 1; }
}

# ho_loop_rollback <worktree> <branch> <old> <merge>: put the checked-out integration branch
# back to <old>. It acts only while the branch is checked out at <old> or at this merge's
# commit <merge> (so no commit made meanwhile is thrown away) and while the worktree is
# pristine, ignored files included (so no edit, untracked or ignored file is thrown away).
# Then `git reset --keep`, inside its own worktree, never update-ref (field note C5); --keep
# itself refuses to overwrite a local change. Returns 0 put back, 1 the reset failed, 2 left
# alone before any reset (HO_LOOP_LEFT_WHY says why).
ho_loop_rollback() {
  local wt=$1 branch=$2 old=$3 mc=$4 cur head first
  cur=$(ho_loop_ref "$wt" "refs/heads/$branch") || cur=""
  head=$(git -C "$wt" symbolic-ref -q HEAD 2>/dev/null || true)
  HO_LOOP_LEFT_WHY=""
  if [ "$head" != "refs/heads/$branch" ]; then
    HO_LOOP_LEFT_WHY="$wt does not have $branch checked out (HEAD is ${head:-detached}), so nothing is reset"
  elif [ "$cur" != "$old" ] && [ "$cur" != "$mc" ]; then
    HO_LOOP_LEFT_WHY="$branch is at ${cur:-an unreadable tip}, not at $old or this merge, so nothing is reset"
  fi
  if [ -z "$HO_LOOP_LEFT_WHY" ] && git -C "$wt" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; then
    # The worktree was pristine before the merge, so aborting the merge loses nothing.
    git -C "$wt" merge --abort >/dev/null 2>&1 || true
  fi
  if [ -z "$HO_LOOP_LEFT_WHY" ] && ! first=$(ho_loop_pristine "$wt"); then
    HO_LOOP_LEFT_WHY="$wt is not clean ($first): it holds an uncommitted change, an untracked or an ignored file, so nothing is reset and nothing is lost"
  fi
  if [ -n "$HO_LOOP_LEFT_WHY" ]; then
    ho_loop_ledger merge-rollback-skipped branch "$branch" tip "${cur:-unknown}" expected "$mc" reason "$HO_LOOP_LEFT_WHY" || true
    return 2
  fi
  git -C "$wt" reset -q --keep "$old" >/dev/null 2>&1 || true
  if [ "$(ho_loop_ref "$wt" "refs/heads/$branch")" = "$old" ] && ho_loop_pristine "$wt" >/dev/null; then
    return 0
  fi
  ho_loop_ledger merge-rollback-failed branch "$branch" tip "$old" || true
  return 1
}

# ho_loop_undo <code> <lane> <reason> <merge>: roll back, then refuse with a message that says
# what really happened. Uses iwt, branch and old of the caller.
ho_loop_undo() {
  local r=0
  ho_loop_rollback "$iwt" "$branch" "$old" "$4" || r=$?
  case $r in
    0) ho_loop_refuse "$1" "$2" "$3; rolled back to $old" ;;
    1) ho_loop_refuse "$HO_EXIT_UNCONFIRMED" "$2" "$3; putting $branch back to $old failed in $iwt, so it is left for a person to fix before the next merge" ;;
    *) ho_loop_refuse "$HO_EXIT_UNCONFIRMED" "$2" "$3; $HO_LOOP_LEFT_WHY; it is left for a person" ;;
  esac
}

# ho_loop_recover: a merge that was cut off between git and its record (issue #129: a crash, a
# KILL, a failed ledger write). Uses ij, iwt, branch and old of the caller; acts only while the
# integration branch is checked out and its tip is not the recorded tip. Two cases, each proven:
#   - the ledger has a merge-confirmed line from the recorded tip to the branch tip: the merge
#     passed every check and only the tip write was lost. The tip is written (old moves on).
#   - the branch tip is a merge commit the engine made and never confirmed: exactly two parents,
#     the first the recorded tip, the subject "merge(<lane>): <second parent> into <branch>". It
#     is rolled back the safe way (ho_loop_rollback), and this merge then runs every check again,
#     the gate included. A rollback that cannot run leaves it to the tip check, which refuses.
#   - a refresh was cut off (.refreshing names the commit it took): the branch tip is that commit itself
#     (a fast-forward) or its merge onto the recorded tip. It is rolled back; the next refresh takes it.
# Anything else is left to the tip check. Returns 1 only when a write fails.
ho_loop_recover() {
  local cur p2 subj line up r=0
  [ "$(git -C "$iwt" symbolic-ref -q HEAD 2>/dev/null)" = "refs/heads/$branch" ] || return 0
  cur=$(ho_loop_ref "$iwt" "refs/heads/$branch") || return 0
  up=$(jq -r '.refreshing // ""' "$ij" 2>/dev/null) || up=""
  # A refresh that was cut off in a conflict, before its own abort.
  if [ "$cur" = "$old" ] && [ -n "$up" ] && [ "$(ho_loop_ref "$iwt" MERGE_HEAD)" = "$up" ]; then
    git -C "$iwt" merge --abort >/dev/null 2>&1 || return 0
    ho_loop_ledger refresh-recovered branch "$branch" base "$old" tip "$cur" upstream "$up" || return 1
  fi
  [ "$cur" != "$old" ] || return 0
  line=$(ho_ledger_events | jq -c --arg b "$old" --arg t "$cur" --arg br "$branch" \
    'select(.kind == "merge-confirmed" and .base == $b and .tip == $t and .branch == $br)' 2>/dev/null | tail -n 1) || line=""
  if [ -n "$line" ]; then
    jq --arg tip "$cur" '.tip = $tip' "$ij" | ho_atomic_write "$ij" || return 1
    ho_loop_ledger merge-tip-recovered lane "$(printf '%s' "$line" | jq -r '.lane // ""')" branch "$branch" base "$old" tip "$cur" || return 1
    old=$cur
    return 0
  fi
  # A merge commit of the two whose files are not git's own clean merge is a person's work: it stays.
  if [ -n "$up" ] && { [ "$cur" = "$up" ] || { [ "$(ho_loop_ref "$iwt" "$cur^1")" = "$old" ] && [ "$(ho_loop_ref "$iwt" "$cur^2")" = "$up" ] \
    && [ "$(git -C "$iwt" merge-tree --write-tree "$old" "$up" 2>/dev/null)" = "$(git -C "$iwt" rev-parse "$cur^{tree}")" ]; }; }; then
    ho_loop_rollback "$iwt" "$branch" "$old" "$cur" || return 0
    jq 'del(.refreshing)' "$ij" | ho_atomic_write "$ij" || return 1
    ho_loop_ledger refresh-recovered branch "$branch" base "$old" tip "$cur" upstream "$up" || return 1
    return 0
  fi
  [ "$(ho_loop_ref "$iwt" "$cur^1")" = "$old" ] || return 0
  p2=$(ho_loop_ref "$iwt" "$cur^2") || return 0
  ! ho_loop_ref "$iwt" "$cur^3" >/dev/null || return 0
  subj=$(git -C "$iwt" log -1 --format=%s "$cur" 2>/dev/null) || return 0
  case $subj in "merge("*"): $p2 into $branch") ;; *) return 0 ;; esac
  ho_loop_rollback "$iwt" "$branch" "$old" "$cur" || r=$?
  [ "$r" -eq 0 ] || return 0
  ho_loop_ledger merge-recovered branch "$branch" base "$old" tip "$cur" sha "$p2" \
    reason "an unconfirmed merge commit of the engine was rolled back; the merge runs again with every check" || return 1
  return 0
}

# ho_loop_ij_guard <file> <snapshot>: 0 while the integration record is a plain file with the text it
# had before the gate. Under the merge lock only the merge itself writes it, so any change came from
# the gate's code (issue #260): the record is put back from the snapshot and 1 is returned.
ho_loop_ij_guard() {
  [ -L "$1" ] || [ ! -f "$1" ] || [ "$(cat "$1" 2>/dev/null)" != "$2" ] || return 0
  printf '%s\n' "$2" | ho_atomic_write "$1" || true
  return 1
}

# ---- merge <lane> ------------------------------------------------------------------------
ho_loop_merge_locked() {
  local lane=$1 ij="$HO_RUN_DIR/integration.json" lj="$HO_RUN_DIR/lanes/$1.json"
  local iwt branch old lwt lbranch lsha worker why vsnap gate mc stopped=0 rc=0 new gw log grc=0 gpid prof lticket isnap touched=0
  # A stop refuses the merge, except for the lane of a ticket that a soft:ticket stop lets run to
  # its end (H-086, D25a); a lane with no ticket counts as new work.
  lticket=$(jq -r '.ticket // ""' "$lj" 2>/dev/null || true)
  ho_stop_gate "$lticket" || stopped=$?
  [ "$stopped" -eq 0 ] || { ho_loop_err "the run is stopped (or its stop state is unknown); no merge"; return 75; }
  [ "$ho_loop_sig" -eq 0 ] || { ho_loop_err "the merge was stopped by a signal before it started"; return 75; }
  [ -f "$ij" ] || { ho_loop_err "run $HO_RUN_ID has no integration branch"; return 65; }
  [ -f "$lj" ] || ho_loop_refuse 65 "$lane" "lane is not ready (no finalize commit recorded)" || return
  iwt=$(ho_loop_field "$ij" worktree) && branch=$(ho_loop_field "$ij" branch) && old=$(ho_loop_field "$ij" tip) \
    || ho_loop_refuse 65 "$lane" "integration.json is unreadable" || return
  ho_loop_adopt "$lane" || return 1
  lwt=$(ho_loop_field "$lj" worktree) && lbranch=$(ho_loop_field "$lj" branch) && lsha=$(ho_loop_field "$lj" sha) \
    || ho_loop_refuse 65 "$lane" "lane record is unreadable" || return
  worker=$(jq -r '.worker_session // ""' "$lj" 2>/dev/null) || worker=""
  # D12, S8-08a: the run's autonomy profile decides whether it merges at all (lib/autonomy.sh).
  # A refusal is recorded by the merge's own ledger line.
  prof=$(ho_au_profile) || ho_loop_refuse 78 "$lane" "the autonomy profile cannot be read" || return
  ho_au_decide "$prof" merge "$lane" "" "" 1
  [ "$HO_AU_RC" -eq 0 ] || ho_loop_refuse 65 "$lane" "profile $(printf '%s' "$prof" | jq -r .name): $HO_AU_WHY" || return
  gate=$(ho_loop_gate_cmd) || { rc=$?; ho_loop_ledger merge-refused lane "$lane" reason "gate not configured"; return "$rc"; }

  # H-055: a plain "passed" verdict of the independent validator for the exact finalize commit.
  ho_loop_verdict_check "$lane" "$lsha" "$worker" || { ho_loop_refuse 65 "$lane" "$HO_LOOP_VWHY"; return; }
  vsnap=$HO_LOOP_VSNAP

  # The lane: still at the validated finalize commit, clean (PR-9).
  [ "$(ho_loop_ref "$lwt" "refs/heads/$lbranch")" = "$lsha" ] && [ "$(ho_loop_ref "$lwt" HEAD)" = "$lsha" ] \
    || { ho_loop_refuse 65 "$lane" "the lane tip moved after $lsha was validated; no verdict for the new tip"; return; }
  case $(git -C "$lwt" log -1 --format=%s "$lsha") in
    "finalize($lane):"*) ;;
    *) ho_loop_refuse 65 "$lane" "$lsha is not a finalize($lane): commit"; return ;;
  esac
  rc=0; ho_loop_clean "$lwt" || rc=$?
  [ "$rc" -eq 0 ] || { ho_loop_refuse 65 "$lane" "the lane worktree is not clean (or cannot be read)"; return; }

  # Issue #129: a merge cut off before its record is recovered first (ho_loop_recover).
  ho_loop_recover || return 1

  # Tip check before: the checked-out integration branch is at the last confirmed tip, clean.
  [ "$(git -C "$iwt" symbolic-ref -q HEAD 2>/dev/null)" = "refs/heads/$branch" ] \
    || { ho_loop_refuse 65 "$lane" "$iwt does not have $branch checked out"; return; }
  [ "$(ho_loop_ref "$iwt" "refs/heads/$branch")" = "$old" ] \
    || { ho_loop_refuse 65 "$lane" "the tip of $branch is not the last confirmed tip $old; it moved outside the engine or a merge was interrupted"; return; }
  # Pristine, ignored files included: a roll back later needs it, and resets nothing otherwise.
  why=$(ho_loop_pristine "$iwt") || { ho_loop_refuse 65 "$lane" "the integration worktree is not clean, ignored files included ($why)"; return; }
  ho_loop_ref "$iwt" "$lsha" >/dev/null || { ho_loop_refuse 65 "$lane" "$lsha is not in the integration repository"; return; }

  # No-op before merging: the lane is already in the branch. Exit 1 is "no"; any other code is a
  # git error, never a "no".
  rc=0; git -C "$iwt" merge-base --is-ancestor "$lsha" "$old" 2>/dev/null || rc=$?
  case $rc in
    0) ho_loop_refuse "$HO_EXIT_NOOP" "$lane" "no-op: $lsha is already in $branch; nothing would change"; return ;;
    1) ;;
    *) ho_loop_refuse "$HO_EXIT_UNCONFIRMED" "$lane" "git cannot tell whether $lsha is already in $branch (git exit $rc)"; return ;;
  esac
  [ "$ho_loop_sig" -eq 0 ] || { ho_loop_refuse 75 "$lane" "the merge was stopped by a signal before it started"; return; }

  mkdir -p "$HO_RUN_DIR/gates"
  if ! git -C "$iwt" merge -q --no-ff --no-edit -m "merge($lane): $lsha into $branch" "$lsha" \
      > "$HO_RUN_DIR/gates/$lane-$lsha.merge.log" 2>&1; then
    # Issue #102: git can end after its commit (a signal during a slow post-merge hook). A
    # commit that is provably this merge (parents: the old tip and the lane commit) is undone
    # too; anything else is left for a person.
    mc=$old
    new=$(ho_loop_ref "$iwt" "refs/heads/$branch") || new=""
    if [ -n "$new" ] && [ "$(ho_loop_ref "$iwt" "$new^1")" = "$old" ] && [ "$(ho_loop_ref "$iwt" "$new^2")" = "$lsha" ]; then mc=$new; fi
    ho_loop_undo "$HO_EXIT_UNCONFIRMED" "$lane" "git merge failed (conflict, error or signal, log gates/$lane-$lsha.merge.log)" "$mc"; return
  fi

  # H-046: confirm through git, from the branch ref, not from what the merge printed.
  new=$(ho_loop_ref "$iwt" "refs/heads/$branch") || new=""
  if [ -z "$new" ] || [ "$new" = "$old" ] \
      || [ "$(ho_loop_ref "$iwt" HEAD)" != "$new" ] \
      || [ "$(git -C "$iwt" symbolic-ref -q HEAD 2>/dev/null)" != "refs/heads/$branch" ] \
      || [ "$(ho_loop_ref "$iwt" "$new^1")" != "$old" ] \
      || [ "$(ho_loop_ref "$iwt" "$new^2")" != "$lsha" ] \
      || ! git -C "$iwt" merge-base --is-ancestor "$lsha" "refs/heads/$branch" 2>/dev/null \
      || ! ho_loop_clean "$iwt"; then
    # Only a commit that is provably this merge (parents old and the lane commit) may be undone;
    # anything else on the branch is left for a person.
    mc=$old
    if [ -n "$new" ] && [ "$(ho_loop_ref "$iwt" "$new^1")" = "$old" ] && [ "$(ho_loop_ref "$iwt" "$new^2")" = "$lsha" ]; then mc=$new; fi
    ho_loop_undo "$HO_EXIT_UNCONFIRMED" "$lane" "git does not confirm the merge of $lsha into $branch" "$mc"; return
  fi
  rc=0; git -C "$iwt" diff --quiet "$old" "$new" 2>/dev/null || rc=$?
  case $rc in
    0) ho_loop_undo "$HO_EXIT_NOOP" "$lane" "no-op: the merge of $lsha changed no file in $branch" "$new"; return ;;
    1) ;;
    *) ho_loop_undo "$HO_EXIT_UNCONFIRMED" "$lane" "git cannot compare $old with $new (git exit $rc), so the merge is not confirmed" "$new"; return ;;
  esac
  [ "$ho_loop_sig" -eq 0 ] || { ho_loop_undo 75 "$lane" "the merge was stopped by a signal" "$new"; return; }

  # The gate re-runs on the merged tree, in a throwaway detached worktree, so whatever the
  # gate writes never dirties the integration worktree (field note C1). It runs in its own
  # process group, so a signal stops it and every child it started (by exact group ID).
  log="$HO_RUN_DIR/gates/$lane-$lsha.log"
  if ! { gw=$(mktemp -d "${TMPDIR:-/tmp}/ho-gate.XXXXXX") && rmdir "$gw" \
      && git -C "$iwt" worktree add -q --detach "$gw" "$new" >/dev/null 2>&1; }; then
    ho_loop_undo "$HO_EXIT_UNCONFIRMED" "$lane" "cannot create a worktree to run the gate on the merged tree" "$new"; return
  fi
  # A signal that came while the worktree was made is acted on now, before the gate starts.
  if [ "$ho_loop_sig" -ne 0 ]; then
    git -C "$iwt" worktree remove --force "$gw" >/dev/null 2>&1 || rm -rf "$gw"
    git -C "$iwt" worktree prune >/dev/null 2>&1 || true
    ho_loop_undo 75 "$lane" "the merge was stopped by a signal before the gate started" "$new"; return
  fi
  isnap=$(cat "$ij") || { ho_loop_undo "$HO_EXIT_UNCONFIRMED" "$lane" "integration.json cannot be read before the gate" "$new"; return; }
  local -a HO_LOW=()
  ho_low_priority
  ho_group_start ${HO_LOW[@]+"${HO_LOW[@]}"} /bin/bash -c 'cd "$1" && exec /bin/bash -c "$2"' ho-gate "$gw" "$gate" < /dev/null > "$log" 2>&1
  gpid=$HO_GROUP_PID
  while :; do
    grc=0; wait "$gpid" || grc=$?
    kill -0 "$gpid" 2>/dev/null || break
    # wait was cut short by a signal while the gate still runs.
    [ "$ho_loop_sig" -eq 0 ] || { ho_group_stop "$gpid"; grc=143; break; }
  done
  # What the gate left behind in its own process group (a server) would hold its port for the next gate.
  ho_deliver_stop_group "$gpid" pid-gone
  git -C "$iwt" worktree remove --force "$gw" >/dev/null 2>&1 || rm -rf "$gw"
  git -C "$iwt" worktree prune >/dev/null 2>&1 || true
  ho_loop_ij_guard "$ij" "$isnap" || { touched=1; ho_loop_ledger merge-record-restored lane "$lane" file integration.json reason "it changed while the gate ran"; }
  [ "$ho_loop_sig" -eq 0 ] || { ho_loop_undo 75 "$lane" "the merge was stopped by a signal while the gate ran" "$new"; return; }
  if [ "$grc" -ne 0 ]; then
    ho_loop_undo "$HO_EXIT_GATE" "$lane" "the gate failed on the merged tree (exit $grc, log $log)" "$new"; return
  fi
  # Tip check after: nothing moved the branch while the gate ran.
  if [ "$(ho_loop_ref "$iwt" "refs/heads/$branch")" != "$new" ] || ! ho_loop_pristine "$iwt" >/dev/null; then
    ho_loop_refuse "$HO_EXIT_UNCONFIRMED" "$lane" "$branch moved or got dirty while the gate ran; the merge is not confirmed and the branch is left for a person"; return
  fi
  [ "$touched" -eq 0 ] || { ho_loop_undo 65 "$lane" "integration.json changed while the gate ran; the record was put back" "$new"; return; }
  # H-055 again, under the merge lock after the gate: the verdict is the same one, still passed.
  if ! ho_loop_verdict_check "$lane" "$lsha" "$worker" || [ "$HO_LOOP_VSNAP" != "$vsnap" ]; then
    ho_loop_undo 65 "$lane" "the verdict for $lsha changed while the gate ran${HO_LOOP_VWHY:+ ($HO_LOOP_VWHY)}" "$new"; return
  fi
  # The stop and the run end again, after the gate (#110): a stop or a run end that came while
  # the gate ran refuses the merge before it is confirmed, with the same rule as before it.
  stopped=0; ho_stop_gate "$lticket" 2>/dev/null || stopped=$?
  [ "$stopped" -eq 0 ] || { ho_loop_undo 75 "$lane" "the run was stopped or ended while the gate ran (or its stop state is unknown)" "$new"; return; }
  [ "$ho_loop_sig" -eq 0 ] || { ho_loop_undo 75 "$lane" "the merge was stopped by a signal" "$new"; return; }

  # Confirm and record. Ledger line first: if the tip write then fails, the next merge refuses
  # on the tip check. From here on a signal no longer undoes the merge: TERM, INT and HUP are
  # ignored, also when they go to the whole process group (a closed terminal). The ledger line
  # is written by a fresh shell that starts with them ignored, so the ledger code cannot set
  # its own traps for them; the tip write runs here with them ignored. The merge is then
  # complete, so a signal that came meanwhile changes nothing and the result is reported.
  trap '' TERM INT HUP
  /bin/bash -c 'set -euo pipefail; HO_ROOT=$1; export HO_ROOT
    for l in common files config run; do . "$HO_ROOT/lib/$l.sh"; done
    ho_run_open "$2"; shift 2; ho_ledger_append "$@"' ho-ledger "$HO_ROOT" "$HO_RUN_DIR" \
    merge-confirmed lane "$lane" sha "$lsha" branch "$branch" base "$old" tip "$new" || return 1
  printf '%s\n' "$isnap" | jq --arg tip "$new" '.tip = $tip' | ho_atomic_write "$ij" || return 1
  printf 'merged lane %s (%s) into %s at %s\n' "$lane" "$lsha" "$branch" "$new"
}

# ho_loop_lock_old <path>: the path exists and was last changed more than one minute ago.
ho_loop_lock_old() { [ -n "$(find "$1" -maxdepth 0 -mmin +1 2>/dev/null)" ]; }

# ho_loop_lock_take <lock> <me>: one merge at a time per run (its own lock, not the ledger
# lock). A lock whose holder is dead is taken over in place, under <lock>/takeover, and is never
# removed by a waiter: so a waiter can never delete a lock that another waiter has just made.
# A lock with no PID (holder killed between mkdir and writing it) counts as dead after a minute.
ho_loop_lock_take() {
  local lock=$1 me=$2 n=0 pid stale
  until mkdir "$lock" 2>/dev/null; do
    [ "$ho_loop_sig" -eq 0 ] || { ho_loop_err "stopped by a signal while waiting for the merge lock"; return 75; }
    pid=$(cat "$lock/pid" 2>/dev/null || true)
    stale=0
    if [ -n "$pid" ]; then kill -0 "$pid" 2>/dev/null || stale=1; else ho_loop_lock_old "$lock" && stale=1; fi
    if [ "$stale" -eq 1 ]; then
      if mkdir "$lock/takeover" 2>/dev/null; then
        HO_LOOP_TAKEOVER=1
        # Under the takeover folder no other waiter changes the PID file: check it again, then
        # write ours. (The age of a lock with no PID was checked above; the takeover folder
        # itself changes the lock folder's time.)
        if [ "$(cat "$lock/pid" 2>/dev/null || true)" = "$pid" ] \
            && { [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; } \
            && printf '%s\n' "$me" > "$lock/pid.$me" && mv -f "$lock/pid.$me" "$lock/pid"; then
          rmdir "$lock/takeover" 2>/dev/null || true
          HO_LOOP_TAKEOVER=0
          return 0
        fi
        rm -f "$lock/pid.$me"
        rmdir "$lock/takeover" 2>/dev/null || true
        HO_LOOP_TAKEOVER=0
        continue
      fi
      # A waiter that died while taking over leaves an empty takeover folder; after a minute it goes.
      if ho_loop_lock_old "$lock/takeover"; then rmdir "$lock/takeover" 2>/dev/null || true; continue; fi
    fi
    n=$((n + 1))
    [ "$n" -lt 1800 ] || { ho_loop_err "another merge of run $HO_RUN_ID holds $lock (holder ${pid:-unknown})"; return 75; }
    sleep 0.1
  done
  printf '%s\n' "$me" > "$lock/pid"
}

# The merge runs in a background subshell under the lock, so its traps stay local and the
# caller can wait for it. A TERM, INT or HUP to the caller is passed on to that exact subshell,
# which stops the gate, rolls back as far as it safely can, releases its lock and exits 75; the
# caller then returns that code. So a killed caller never leaves a merge running behind it.
ho_loop_merge() {
  [ $# -eq 1 ] || { ho_loop_usage; return 64; }
  ho_loop_lane_ok "$1" || return 65
  ho_loop_locked ho_loop_merge_locked "$1"
}

# ho_loop_locked <function> [args]: runs the function under the run's merge lock, in a child that
# a signal reaches; returns its exit code.
ho_loop_locked() {
  local fn=$1 mpid rc
  shift
  # Armed before the fork, so a signal that comes before the PID is known is passed on too.
  mpid=""
  ho_loop_caller_sig=0
  trap 'ho_loop_caller_sig=1; if [ -n "$mpid" ]; then ho_signal TERM "$mpid" || true; fi' TERM INT HUP
  (
    HO_LOOP_LOCK="$HO_RUN_DIR/merge.lock"
    HO_LOOP_TAKEOVER=0
    ho_loop_sig=0
    ho_loop_rc=70
    trap 'ho_loop_sig=1' TERM INT HUP
    # This subshell's own PID (bash 3.2 has no BASHPID): exec keeps the PID of the substitution
    # child, whose parent is this subshell.
    me=$(exec sh -c 'echo "$PPID"')
    held=0
    # The code stays 70 until the merge step returns: a step that ends with exit (a failed
    # ledger write) must never leave through this trap as 0. Only our own lock is released.
    trap 'if [ "$HO_LOOP_TAKEOVER" = 1 ]; then rmdir "$HO_LOOP_LOCK/takeover" 2>/dev/null || true; fi
          if [ "$held" = 1 ] && [ "$(cat "$HO_LOOP_LOCK/pid" 2>/dev/null || true)" = "$me" ]; then rm -rf "$HO_LOOP_LOCK"; fi
          exit "$ho_loop_rc"' EXIT
    if ho_loop_lock_take "$HO_LOOP_LOCK" "$me"; then held=1; else ho_loop_rc=$?; exit "$ho_loop_rc"; fi
    if "$fn" "$@"; then ho_loop_rc=0; else ho_loop_rc=$?; fi
    exit "$ho_loop_rc"
  ) &
  mpid=$!
  [ "$ho_loop_caller_sig" -eq 0 ] || ho_signal TERM "$mpid" || true
  while :; do
    rc=0; wait "$mpid" || rc=$?
    kill -0 "$mpid" 2>/dev/null || break
  done
  trap - TERM INT HUP
  return "$rc"
}

# ---- refresh: the integration branch takes the remote target's new commits (home#173) ----------
# The eval of 06.12 lost hours to an integration branch frozen at run start: merges a person made
# on the target were invisible, lanes went stale and PRs conflicted. Before each new lane the
# orchestrator calls refresh: under the merge lock it fetches git.target (or the stage branch)
# from git.remote and merges it into the integration branch, which keeps the run's own merges.
# 0 merged, 69 nothing new, 70 not done (a conflict, which is aborted, or a branch that is not
# clean or not at its recorded tip), 75 stopped.
ho_loop_refresh_locked() {
  local ij="$HO_RUN_DIR/integration.json" iwt branch old cur remote target up new
  [ "$ho_loop_sig" -eq 0 ] || return 75
  [ -f "$ij" ] || { ho_loop_err "run $HO_RUN_ID has no integration branch"; return 65; }
  iwt=$(ho_loop_field "$ij" worktree) && branch=$(ho_loop_field "$ij" branch) && old=$(ho_loop_field "$ij" tip) \
    || { ho_loop_err "integration.json is unreadable"; return 65; }
  [ "$(git -C "$iwt" symbolic-ref -q HEAD 2>/dev/null)" = "refs/heads/$branch" ] || { ho_loop_err "$branch is not checked out in $iwt"; return 70; }
  ho_loop_recover || return 70
  cur=$(ho_loop_ref "$iwt" "refs/heads/$branch") || return 70
  [ "$cur" = "$old" ] || { ho_loop_err "$branch is at $cur, not at its recorded tip $old; no refresh"; return 70; }
  [ -z "$(git -C "$iwt" status --porcelain 2>/dev/null)" ] || { ho_loop_err "the integration worktree is not clean; no refresh"; return 70; }
  remote=$(ho_ship_remote) || return 78
  target=$(ho_ship_base) || return 78
  git -C "$iwt" fetch -q "$remote" "refs/heads/$target" 2>/dev/null || { ho_loop_err "cannot fetch $target from $remote"; return 70; }
  up=$(git -C "$iwt" rev-parse -q --verify FETCH_HEAD) || return 70
  if git -C "$iwt" merge-base --is-ancestor "$up" "$old" 2>/dev/null; then return 69; fi
  # A kill between the merge and the write of the tip below is repaired from this (ho_loop_recover).
  jq --arg u "$up" '.refreshing = $u' "$ij" | ho_atomic_write "$ij" || return 1
  if ! git -C "$iwt" merge -q --ff --no-edit -m "refresh: $remote/$target at $up into $branch" "$up" >/dev/null 2>&1; then
    git -C "$iwt" merge --abort >/dev/null 2>&1 || git -C "$iwt" reset -q --hard "$old" >/dev/null 2>&1 || true
    jq 'del(.refreshing)' "$ij" | ho_atomic_write "$ij" || true
    ho_loop_ledger integration-refresh-conflict branch "$branch" tip "$old" upstream "$up" || true
    ho_loop_err "$remote/$target does not merge cleanly into $branch; the branch stays at $old"
    return 70
  fi
  new=$(ho_loop_ref "$iwt" "refs/heads/$branch") || return 70
  jq --arg tip "$new" '.tip = $tip | del(.refreshing)' "$ij" | ho_atomic_write "$ij" || return 1
  ho_loop_ledger integration-refreshed branch "$branch" base "$old" tip "$new" upstream "$up" || return 1
  printf 'refreshed %s from %s/%s: %s\n' "$branch" "$remote" "$target" "$new"
}

ho_loop_status() {
  [ -f "$HO_RUN_DIR/integration.json" ] || { echo "no integration branch"; return 0; }
  jq -r '"integration \(.branch) at \(.tip) (base \(.base)) in \(.worktree)"' "$HO_RUN_DIR/integration.json"
  ho_ledger_events | jq -r 'select(.kind == "merge-confirmed") | "merged \(.lane) \(.sha) -> \(.tip)"'
}

ho_loop_usage() {
  cat >&2 <<'USAGE'
usage: harness loop <run-dir> <verb> [args]
  integration --repo R --base B --worktree W   create the run's local integration branch
  ready <lane> --worktree W [--ticket ID]      the lane's tip must be a finalize(<lane>): commit
                                               on a clean tree; prints the verdict record path;
                                               the ticket lets a soft:ticket stop merge the lane
  verdict <lane> --sha S                       from inside the validator's session: record its
                                               verdict for commit S (text on stdin)
  merge <lane>                                 merge only on a "passed" verdict of the validator,
                                               clean trees and checked tips; confirmed through
                                               git; gate re-run
  planning-merge <lane>                        a passed lane conflicts with the integration branch
                                               only in the flow's shared planning files: merge
                                               them by rule into the lane, which keeps its verdict
  base-merge <lane>                            the base of the lane's waiting pull request moved: merge
                                               it into the lane, which keeps its verdict, only when
                                               the result holds files that were checked already
  refresh                                      merge the remote target's new commits into the
                                               integration branch (before a new lane)
  status                                       the integration tip and the confirmed merges
exit: 64 usage, 65 refused, 69 no-op, 70 not confirmed or left for a person, 72 gate failed,
      75 run stopped, merge stopped by a signal or merge lock held by another merge,
      78 config error
USAGE
}

ho_loop_main() {
  [ $# -ge 2 ] || { ho_loop_usage; exit 64; }
  ho_run_open "$1"
  # The run's config (the autonomy profile, the gate choice) comes from the project the run
  # belongs to, never the caller's (H-036).
  ho_session_bind_project || exit $?
  local verb=$2 rc=0
  shift 2
  case $verb in
    integration) ho_loop_integration "$@" || rc=$? ;;
    ready) ho_loop_ready "$@" || rc=$? ;;
    verdict) ho_loop_verdict "$@" || rc=$? ;;
    merge) ho_loop_merge "$@" || rc=$? ;;
    planning-merge) ho_loop_planning_merge "$@" || rc=$? ;;
    base-merge) ho_loop_base_merge "$@" || rc=$? ;;
    refresh) [ $# -eq 0 ] || { ho_loop_usage; exit 64; }; ho_loop_locked ho_loop_refresh_locked || rc=$? ;;
    status) ho_loop_status || rc=$? ;;
    *) ho_loop_usage; rc=64 ;;
  esac
  exit "$rc"
}
