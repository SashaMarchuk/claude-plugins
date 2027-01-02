: "${HO_TESTS_DIR:?start this file with tests/run.sh t_session_path_walk.sh}"
# issue #293: the checks that keep binaries of the project off PATH walk up from a folder and
# compare each level with every project folder and worktree. They started one process per level, per
# worktree and per PATH folder: with 139 worktrees left by old runs, about 12,500 for each launch,
# and a launch took 6 to 8 minutes on a busy machine. The walk starts none now, and the rules hold.
HO_ROOT=$HO_PLUGIN_ROOT
for l in common files isolation config sessions deliver; do . "$HO_PLUGIN_ROOT/lib/$l.sh"; done
base=$(cd -P "$PWD" && pwd)
HO_PROJECT_DIR="$base/proj"
mkdir -p "$HO_PROJECT_DIR/.harness" "$base/out/bin" "$base/a/b/c/d/bin"
printf '{"schemaVersion":2}\n' > "$HO_PROJECT_DIR/.harness/config.json"
git init -q -b main "$HO_PROJECT_DIR"
g() { git -C "$HO_PROJECT_DIR" -c user.name=t -c user.email=t@example.invalid "$@"; }
g commit -q --allow-empty -m base
for i in $(seq 60); do g worktree add -q --detach --no-checkout "$base/wt/w$i" >/dev/null 2>&1; done
mkdir -p "$base/wt/w60/sub/bin"
assert_eq "#293: setup: the project has many worktrees" 61 "$(g worktree list | wc -l | tr -d ' ')"
tool() { printf '#!/bin/sh\n' > "$1"; chmod +x "$1"; }
tool "$base/a/b/c/d/bin/rt"; tool "$base/wt/w60/sub/bin/rt"
ln -s "$base/wt/w60/sub/bin/rt" "$base/out/bin/rt"
ln -s "$base/wt/w60" "$base/linked"

# Every dirname call is counted: the walk must not start one per level and worktree.
dirname() { echo x >> "$base/calls"; command dirname "$@"; }
calls() { local n; n=$(wc -l < "$base/calls" 2>/dev/null) || n=0; : > "$base/calls"; echo $((n)); }
: > "$base/calls"

out=$(PATH="$base/a/b/c/d/bin:$base/wt/w60/sub/bin:$base/linked/sub/bin:$PATH" ho_session_clean_path)
n=$(calls)
has() { case ":$out:" in *":$1:"*) echo yes ;; *) echo no ;; esac; }
assert_eq "#293: a folder outside the project stays on PATH" yes "$(has "$base/a/b/c/d/bin")"
assert_eq "#293: a folder inside the last worktree is dropped, by its path and through a link" "no no" "$(has "$base/wt/w60/sub/bin") $(has "$base/linked/sub/bin")"
assert_eq "#293: cleaning PATH starts no process per level and worktree ($n calls)" yes "$([ "$n" -le 20 ] && echo yes || echo no)"

rc=0; ho_session_runtime_path_ok "$base/a/b/c/d/bin/rt" 2>/dev/null || rc=$?
n=$(calls)
assert_eq "#293: a runtime outside the project is accepted" 0 "$rc"
assert_eq "#293: that check starts no process per level and worktree ($n calls)" yes "$([ "$n" -le 20 ] && echo yes || echo no)"
for f in "$base/wt/w60/sub/bin/rt" "$base/linked/sub/bin/rt" "$base/out/bin/rt"; do
  rc=0; ho_session_runtime_path_ok "$f" 2>/dev/null || rc=$?
  assert_eq "#293: a runtime in a worktree is refused: ${f#"$base"/}" 65 "$rc"
done
calls >/dev/null

rc=0; ho_deliver_not_above_project "$base/a/b" || rc=$?
n=$(calls)
assert_eq "#293: a transcript folder beside the project is accepted" 0 "$rc"
assert_eq "#293: that check starts no process per level and worktree ($n calls)" yes "$([ "$n" -le 20 ] && echo yes || echo no)"
for d in "$base/wt/w60" "$base/wt" "$base" /; do
  rc=0; ho_deliver_not_above_project "$d" || rc=$?
  assert_eq "#293: a transcript folder at or above a worktree is refused: ${d#"$base"}" 1 "$rc"
done
