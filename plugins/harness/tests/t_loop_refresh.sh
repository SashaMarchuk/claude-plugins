: "${HO_TESTS_DIR:?start this file with tests/run.sh t_loop_refresh.sh}"
# home#173 (owner 07.12, Q11 «Так, одразу після відповідей»: a fresh branch at lane start):
# `loop refresh` merges the remote target's new commits into the run's integration branch under
# the merge lock: 0 merged, 69 nothing new, 70 a conflict (aborted, the branch stays as it was).
h="$HO_PLUGIN_ROOT/bin/harness"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
base=$(cd -P "$PWD" && pwd)
git init -q --bare -b main "$base/remote.git"
git clone -q "$base/remote.git" "$base/proj" 2>/dev/null
proj="$base/proj"
mkdir -p "$proj/.harness" "$base/user"
printf '%s\n' '{"schemaVersion":2,"autonomy":{"profile":"draft-pr"}}' > "$proj/.harness/config.json"
printf '.harness/\n' >> "$proj/.git/info/exclude"
printf 'base\n' > "$proj/shared.txt"
git -C "$proj" add shared.txt && git -C "$proj" commit -qm base && git -C "$proj" push -q origin main
export HO_PROJECT_DIR="$proj" HO_USER_DIR="$base/user"
select_config "$proj"
run=$("$h" run new)
"$h" loop "$run" integration --repo "$proj" --base main --worktree "$base/int" >/dev/null
iwt=$(jq -r .worktree "$run/integration.json")
# push <file> <content>: a commit someone else merged on the remote target.
git clone -q "$base/remote.git" "$base/other" 2>/dev/null
push() { printf '%s\n' "$2" > "$base/other/$1"; git -C "$base/other" add "$1"; git -C "$base/other" commit -qm "other $1"; git -C "$base/other" push -q origin main; }

rc=0; "$h" loop "$run" refresh >/dev/null 2>&1 || rc=$?
assert_eq "home#173: with nothing new on the target, refresh changes nothing (69)" 69 "$rc"
push new.txt hello
rc=0; out=$("$h" loop "$run" refresh 2>&1) || rc=$?
assert_eq "home#173: refresh merges the target's new commit (0)" 0 "$rc"
assert_eq "home#173: the integration branch now holds it" hello "$(cat "$iwt/new.txt" 2>/dev/null)"
assert_eq "home#173: the recorded tip follows the branch" "$(git -C "$iwt" rev-parse HEAD)" "$(jq -r .tip "$run/integration.json")"
assert_eq "home#173: one integration-refreshed ledger line" 1 "$(jq -c 'select(.kind == "integration-refreshed")' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
# A run-side change and a target change to the same line conflict: the branch stays as it was.
printf 'run side\n' > "$iwt/shared.txt"; git -C "$iwt" commit -qam "run side"
jq --arg t "$(git -C "$iwt" rev-parse HEAD)" '.tip = $t' "$run/integration.json" > "$base/i.json" && mv "$base/i.json" "$run/integration.json"
before=$(git -C "$iwt" rev-parse HEAD)
push shared.txt "target side"
rc=0; "$h" loop "$run" refresh >/dev/null 2>&1 || rc=$?
assert_eq "home#173: a conflict is not merged (70)" 70 "$rc"
assert_eq "home#173: after a conflict the branch stays at its tip" "$before" "$(git -C "$iwt" rev-parse HEAD)"
assert_eq "home#173: after a conflict the worktree is clean" "" "$(git -C "$iwt" status --porcelain)"
assert_eq "home#173: the conflict has its ledger line" 1 "$(jq -c 'select(.kind == "integration-refresh-conflict")' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
# A person's git setting merge.ff=only stops no refresh of a branch that has commits of its own (home#460).
git -C "$proj" config merge.ff only
push ffonly.txt hello
printf 'run side again\n' > "$iwt/own.txt"; git -C "$iwt" add own.txt; git -C "$iwt" commit -qm "run side again"
git -C "$iwt" checkout -q "$(jq -r .branch "$run/integration.json")" 2>/dev/null || true
up=$(git -C "$base/remote.git" rev-parse main)
git -C "$iwt" fetch -q origin main; git -C "$iwt" -c merge.ff=true merge -q -X ours --no-edit "$up~1" >/dev/null 2>&1 || true
jq --arg t "$(git -C "$iwt" rev-parse HEAD)" '.tip = $t' "$run/integration.json" > "$base/i.json" && mv "$base/i.json" "$run/integration.json"
rc=0; "$h" loop "$run" refresh >/dev/null 2>&1 || rc=$?
assert_eq "home#460: with merge.ff=only a refresh of diverged branches still merges" "0 hello" "$rc $(cat "$iwt/ffonly.txt" 2>/dev/null)"
git -C "$proj" config --unset merge.ff

# ---- home#460: a refresh cut off between its merge and the write of the tip ----
# The branch is ahead of the recorded tip. Before, every later merge and refresh of the run was refused.
git -C "$base/other" fetch -q && git -C "$base/other" reset -q --hard origin/main
cut_off() { # <old tip> <upstream>: the record as the cut left it
  jq --arg t "$1" --arg u "$2" '.tip = $t | .refreshing = $u' "$run/integration.json" > "$base/i.json" && mv "$base/i.json" "$run/integration.json"
}
run=$("$h" run new)
"$h" loop "$run" integration --repo "$proj" --base origin/main --worktree "$base/int2" >/dev/null
iwt=$(jq -r .worktree "$run/integration.json")
git -C "$iwt" reset -q --hard "$(git -C "$base/remote.git" rev-parse main)"
old=$(git -C "$iwt" rev-parse HEAD)
jq --arg t "$old" '.tip = $t' "$run/integration.json" > "$base/i.json" && mv "$base/i.json" "$run/integration.json"
for shape in fast-forward merge; do # the two shapes that a refresh leaves
  if [ "$shape" = merge ]; then
    git -C "$iwt" commit -q --allow-empty -m "run side"; old=$(git -C "$iwt" rev-parse HEAD)
    jq --arg t "$old" '.tip = $t' "$run/integration.json" > "$base/i.json" && mv "$base/i.json" "$run/integration.json"
  fi
  push "$shape.txt" "$shape"
  up=$(git -C "$base/remote.git" rev-parse main)
  "$h" loop "$run" refresh >/dev/null 2>&1 || true
  assert_eq "test setup: the refresh ran ($shape)" "$shape null" "$(cat "$iwt/$shape.txt" 2>/dev/null) $(jq -r .refreshing "$run/integration.json")"
  cut_off "$old" "$up"
  rc=0; "$h" loop "$run" refresh >/dev/null 2>&1 || rc=$?
  assert_eq "home#460: the next refresh repairs a cut-off one ($shape)" "0 null" "$rc $(jq -r .refreshing "$run/integration.json")"
  assert_eq "home#460: the recorded tip follows the branch again ($shape)" "$(git -C "$iwt" rev-parse HEAD)" "$(jq -r .tip "$run/integration.json")"
  assert_eq "home#460: the target's commit is there ($shape)" "$shape" "$(cat "$iwt/$shape.txt" 2>/dev/null)"
done
# Cut off in a conflict, before the abort: the half merge is taken back. A person's own solution stays.
printf 'mine\n' > "$iwt/both.txt"; git -C "$iwt" add both.txt; git -C "$iwt" commit -qm "mine"; old=$(git -C "$iwt" rev-parse HEAD)
push both.txt theirs; up=$(git -C "$base/remote.git" rev-parse main)
git -C "$iwt" fetch -q origin main; git -C "$iwt" merge -q "$up" >/dev/null 2>&1 || true
cut_off "$old" "$up"
rc=0; "$h" loop "$run" refresh >/dev/null 2>&1 || rc=$?
assert_eq "home#460: a refresh cut off in a conflict leaves no half merge" "70 $old " "$rc $(git -C "$iwt" rev-parse HEAD) $(git -C "$iwt" status --porcelain)"
git -C "$iwt" merge -q "$up" >/dev/null 2>&1 || true
printf 'mine and theirs\n' > "$iwt/both.txt"; git -C "$iwt" add both.txt; git -C "$iwt" commit -qm "solved by a person"; person=$(git -C "$iwt" rev-parse HEAD)
cut_off "$old" "$up"
"$h" loop "$run" refresh >/dev/null 2>&1 || true
assert_eq "home#460: a person's merge of the two is not rolled back" "$person" "$(git -C "$iwt" rev-parse HEAD)"
