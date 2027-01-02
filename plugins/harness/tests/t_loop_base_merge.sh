: "${HO_TESTS_DIR:?start this file with tests/run.sh t_loop_base_merge.sh}"
# claude-plugins#319: "loop base-merge" brings the moved base into the lane of a waiting pull request. The
# verdict of the judged commit counts for that merge only on proof from git (H-055): no conflict, a base
# commit of the remote, and files that the validator judged or the gate passed. Everything else is
# refused and changes nothing. No session runs here; t_run_base_merge.sh is the same in a run.
h="$HO_PLUGIN_ROOT/bin/harness"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
base=$(cd -P "$PWD" && pwd); proj="$base/proj" int="$base/int" w="$base/w"
git init -q --bare -b main "$base/remote.git"; git clone -q "$base/remote.git" "$proj" 2>/dev/null
mkdir -p "$proj/.harness" "$base/user"
printf '.harness/\n' >> "$proj/.git/info/exclude"
printf '%s\n' '{"schemaVersion":2,"flow":{"use":"basic"},"autonomy":{"profile":"full"}}' > "$proj/.harness/config.json"
printf '%s\n' '{"schemaVersion":2,"gate":{"use":"t","list":{"t":{"command":"test -f a.txt"}}}}' > "$base/user/config.json"
printf 'zero\n' > "$proj/a.txt"; git -C "$proj" add a.txt; git -C "$proj" commit -qm base; git -C "$proj" push -q origin main
export HO_PROJECT_DIR="$proj" HO_USER_DIR="$base/user"
select_config "$proj"
run=$("$h" run new)
"$h" loop "$run" integration --repo "$proj" --base main --worktree "$int" >/dev/null
vsid=11111111-1111-4111-8111-111111111111
mkdir -p "$run/sessions" "$run/ship"
jq -n --arg run "$(basename "$run")" --arg sid "$vsid" '{schemaVersion: 2, run: $run, name: "val", role: "validator", session_id: $sid, status: "running"}' > "$run/sessions/val.json"
verb() { local rc=0; "$h" loop "$run" "$1" "$2" >/dev/null 2>"$base/err" || rc=$?; echo "$rc"; }
lane_new() { git -C "$proj" worktree add -q -b "lane-$1" "$w-$1" "$2"; }
save() { printf '%s\n' "$3" > "$1/$2"; git -C "$1" add "$2"; git -C "$1" commit -qm "$2: $3"; }
pass() { # <lane>: finalize, ready, a passed verdict, the engine's merge
  local s; git -C "$w-$1" commit -q --allow-empty -m "finalize($1): done"; s=$(git -C "$w-$1" rev-parse HEAD)
  "$h" loop "$run" ready "$1" --worktree "$w-$1" >/dev/null
  printf 'passed\nRisk: safe\n' | HO_SESSION_NAME=val HO_SESSION_ID=$vsid "$h" loop "$run" verdict "$1" --sha "$s" >/dev/null
  verb merge "$1" >/dev/null
}
shipped() { jq -n --arg l "$1" --arg s "$2" '{lane: $l, remote: "origin", base: "main", pr: 7, sha: $s}' > "$run/ship/$1.json"; }
head_of() { git -C "$w-$1" rev-parse HEAD; }
# publish <commit>: that commit is merged into main on the remote, as GitHub merges a pull request.
publish() { git -C "$base/gh" fetch -q "$proj" "$1" && git -C "$base/gh" merge -q --no-ff -m "Merge pull request" FETCH_HEAD && git -C "$base/gh" push -q origin main; }
git clone -q "$base/remote.git" "$base/gh"

# Lane b starts from the first form of lane a; lane a is corrected and published after that.
lane_new a main; save "$w-a" a.txt one; pass a
lane_new b "ho/$(basename "$run")"; save "$w-b" b.txt mine
save "$w-a" a.txt two; pass a
pass b; judged=$(head_of b); shipped b "$judged"
assert_eq "#319: the lane holds the base: nothing to do" 69 "$(verb base-merge b)"
publish "$(head_of a)"; tip=$(git -C "$base/remote.git" rev-parse main)
assert_eq "setup: the merge does not give the judged files, but those of the gated merge" "yes yes" \
  "$(t=$(git -C "$proj" fetch -q origin; git -C "$proj" merge-tree --write-tree "$tip" "$judged"); [ "$t" != "$(git -C "$proj" rev-parse "$judged^{tree}")" ] && echo yes || echo no) $([ "$(git -C "$proj" merge-tree --write-tree "$tip" "$judged")" = "$(git -C "$int" rev-parse 'HEAD^{tree}')" ] && echo yes || echo no)"

refused() { # <name> <part of the reason>
  assert_eq "$1: refused" 65 "$(verb base-merge b)"
  assert_contains "$1: the reason" "$(cat "$base/err")" "$2"
  assert_eq "$1: nothing changed" "$judged $judged" "$(head_of b) $(jq -r .sha "$run/lanes/b.json")"
}
main_at() { git -C "$base/remote.git" update-ref refs/heads/main "$1"; git -C "$base/gh" fetch -q origin; git -C "$base/gh" reset -q --hard "$1"; }
save "$base/gh" notes.txt "somebody else"; git -C "$base/gh" push -q origin main
refused "#319: other work on the base" "files that were not checked together"
verb base-merge b >/dev/null
assert_eq "#319: the same refusal is one ledger line" 1 "$(jq -c 'select(.kind == "base-merge-refused")' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
main_at "$tip"; save "$base/gh" b.txt theirs; git -C "$base/gh" push -q origin main
refused "#319: a conflict" "a conflict in b.txt"
main_at "$tip"; printf 'x\n' > "$w-b/dirty.txt"
refused "#319: a lane that is not clean" "not clean"
rm "$w-b/dirty.txt"
# The commits that only say they are such a merge: judged by git, never by their words.
forge() { git -C "$proj" commit-tree "$1" -p "$judged" -p "$2" -m "finalize(b): base merged with $2"; }
counts() { # <commit>: does the verdict count for it?
  git -C "$w-b" reset -q --hard "$1"; "$h" loop "$run" ready b --worktree "$w-b" >/dev/null
  if [ "$(verb merge b)" = 65 ] && grep -q "needs a verdict of its own" "$base/err"; then echo no; else echo yes; fi
}
good=$(git -C "$int" rev-parse 'HEAD^{tree}')
blob=$(printf 'mine, and more\n' | git -C "$proj" hash-object -w --stdin)
bad=$(git -C "$proj" ls-tree "$good" | sed "s/blob [0-9a-f]*\(.b.txt\)/blob $blob\1/" | git -C "$proj" mktree)
off=$(git -C "$proj" commit-tree "$tip^{tree}" -p "$tip" -m "not on the base")
assert_eq "H-055: one other line needs a verdict of its own" no "$(counts "$(forge "$bad" "$tip")")"
assert_eq "H-055: so does a second parent that is not on the remote base" no "$(counts "$(forge "$good" "$off")")"
git -C "$w-b" reset -q --hard "$judged"; "$h" loop "$run" ready b --worktree "$w-b" >/dev/null

assert_eq "#319: the base goes into the lane" 0 "$(verb base-merge b)"
new=$(head_of b)
assert_eq "#319: as a merge of the judged commit and the base's tip" "$judged $tip" "$(git -C "$proj" log -1 --format=%P "$new")"
assert_eq "#319: the lane record follows, and its files are the gated ones" "$new $good" "$(jq -r .sha "$run/lanes/b.json") $(git -C "$proj" rev-parse "$new^{tree}")"
assert_eq "#319: the verdict counts for it, and no other one was written" "yes 3" "$(counts "$new") $(find "$run/verdicts" -name '*.json' | wc -l | tr -d ' ')"
# Cut off between the lane's move and its record: the next call takes the commit that is there.
jq --arg s "$judged" '.sha = $s' "$run/lanes/b.json" > "$base/l" && cp "$base/l" "$run/lanes/b.json"
assert_eq "#319: after a cut-off the same commit is taken" "0 $new $new" "$(verb base-merge b) $(head_of b) $(jq -r .sha "$run/lanes/b.json")"
# The base's history is rewritten: the proof is gone, and with it the verdict.
main_at "$(git -C "$proj" rev-parse "$tip^1")"; git -C "$proj" fetch -q origin +main:refs/remotes/origin/main
assert_eq "H-055: a base that no longer holds that commit ends the proof" no "$(counts "$new")"
