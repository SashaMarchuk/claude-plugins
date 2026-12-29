: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_clean.sh}"
# claude-plugins#293: "run clean" removes the worktrees of a finished run. Each condition that keeps
# one is broken once; only then is it removed.
. "$HO_TESTS_DIR/ship-setup.sh"
mkrun draft-pr
git -C "$proj" worktree remove "$wt"
lane=t7 wt="$run/worktrees/t7"
mkdir -p "$run/worktrees" "$run/orch" "$run/ship"
git -C "$proj" worktree add -q -b harness/x/t7 "$wt" origin/main
printf '*.log\n' > "$wt/.gitignore"; git -C "$wt" add .gitignore; git -C "$wt" commit -qm work
sha=$(git -C "$wt" rev-parse HEAD)
jq -n --arg w "$wt" --arg s "$sha" '{ticket: "7", lane: "t7", worktree: $w, branch: "harness/x/t7", sha: $s, phase: "done"}' > "$run/orch/7.json"
jq -n '{lane: "t7", ticket: "7", remote: "origin", base: "main"}' > "$run/ship/t7.json"
line() { jq -cn --arg r "$(basename "$run")" --arg k "$1" --arg w "${2-}" '{ts: (now | todate), run: $r, kind: $k, reason: $w}' >> "$run/ledger.jsonl"; }
clean() { out=$("$h" run clean "$run" "$@" 2>&1) && rc=0 || rc=$?; }
kept() { clean --yes; assert_contains "#293: kept: $1" "$out" "keep 7: $2"; assert_eq "#293: its folder is there ($1)" yes "$([ -d "$wt" ] && echo yes || echo no)"; }
rec_set() { jq "$1" "$run/orch/7.json" > "$base/r" && cp "$base/r" "$run/orch/7.json"; }

clean --yes
assert_eq "#293: a run that has not ended is refused" "65 yes" "$rc $([ -d "$wt" ] && echo yes || echo no)"
line run-end stop; clean --yes
assert_eq "#293: a run that a stop ended can be resumed, so it is refused" 65 "$rc"
line run-end all-done; line resume; clean --yes
assert_eq "#293: a run opened again is refused" 65 "$rc"
line run-end all-done
rc=0; HO_SESSION_NAME=w1 "$h" run clean "$run" --yes >/dev/null 2>&1 || rc=$?
assert_eq "#293: a harness session is refused" 77 "$rc"

kept "its commit is not in the remote base" "git does not show its commit in the remote base"
git -C "$proj" push -q origin "$sha:main"
rec_set '.phase = "blocked"'; kept "the ticket is not done" "the ticket is not done"; rec_set '.phase = "done"'
echo x > "$wt/note.txt"; kept "an untracked file" "its folder holds files that are in no commit"; rm "$wt/note.txt"
echo x > "$wt/a.log"; kept "an ignored file" "its folder holds files that are in no commit"; rm "$wt/a.log"
echo more >> "$wt/shared.txt"; kept "a changed file" "its folder holds files that are in no commit"; git -C "$wt" checkout -q shared.txt
git -C "$wt" commit -q --allow-empty -m later; kept "a later commit" "its folder has other commits"; git -C "$wt" reset -q --hard "$sha"
git -C "$wt" checkout -q --detach; kept "another branch" "its folder is not on the ticket's branch"; git -C "$wt" checkout -q harness/x/t7
jq -n --arg w "$wt" '{name: "w7", role: "worker", status: "running", cwd: $w}' > "$run/sessions/w7.json"
kept "an open session" "session w7 is not closed"
jq '.status = "closed"' "$run/sessions/w7.json" > "$base/r" && cp "$base/r" "$run/sessions/w7.json"
( cd "$wt" && exec sleep 300 ) & p=$!
i=0; while [ "$i" -lt 50 ] && ! ps -o command= -p "$p" | grep -q '^sleep'; do sleep 0.1; i=$((i + 1)); done
kept "a process works in it" "process $p works in it"
ho_test_kill "$p"; wait "$p" 2>/dev/null || true
other="$base/other"; git -C "$proj" worktree add -q -b other "$other" "$sha"
rec_set ".worktree = \"$other\""; clean --yes
assert_contains "#293: kept: a folder the run did not make" "$out" "is not the folder the run made for it"
assert_eq "#293: that folder is there" yes "$([ -d "$other" ] && echo yes || echo no)"
rec_set ".worktree = \"$wt\""

clean
assert_contains "#293: without --yes it only says what it would do" "$out" "would remove 7: $wt"
assert_eq "#293: and removes nothing" yes "$([ -d "$wt" ] && echo yes || echo no)"
clean --yes
assert_contains "#293: a merged, clean and unused worktree is removed" "$out" "removed 7: $wt"
assert_eq "#293: its folder is gone, git has no record of it, its branch stays" "no 0 $sha" \
  "$([ -d "$wt" ] && echo yes || echo no) $(git -C "$proj" worktree list | grep -c 'worktrees/t7' || true) $(git -C "$proj" rev-parse harness/x/t7)"
