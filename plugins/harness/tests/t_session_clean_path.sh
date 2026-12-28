: "${HO_TESTS_DIR:?start this file with tests/run.sh t_session_clean_path.sh}"
# home#216 item 10: a runtime session puts the bin folder of every plugin it has enabled on PATH,
# so worker launchers carried the bin folder of another, older harness build (07-verify-C, V8).
# The PATH the engine gives its sessions (ho_session_clean_path) drops the bin folder of any
# other harness plugin build, from either runtime's plugin layout, and keeps the running engine's
# own bin folder (also when reached through a link) and an unrelated tool named harness. Nothing
# is put in front of PATH. Starts no process.
HO_ROOT=$HO_PLUGIN_ROOT
. "$HO_PLUGIN_ROOT/lib/common.sh"
. "$HO_PLUGIN_ROOT/lib/files.sh"
. "$HO_PLUGIN_ROOT/lib/isolation.sh"
. "$HO_PLUGIN_ROOT/lib/config.sh"
. "$HO_PLUGIN_ROOT/lib/sessions.sh"
base=$(cd -P "$PWD" && pwd)
HO_PROJECT_DIR="$base/proj"
mkdir -p "$HO_PROJECT_DIR"

# mkplugin <folder> <manifest folder> <name>: a plugin build with an executable bin/harness.
mkplugin() {
  mkdir -p "$1/bin" "$1/$2"
  printf '#!/bin/sh\necho stale\n' > "$1/bin/harness"
  chmod +x "$1/bin/harness"
  printf '{"name": "%s", "version": "1.0.4"}\n' "$3" > "$1/$2/plugin.json"
}
mkplugin "$base/cache/a/harness/1.0.4" .claude-plugin harness
mkplugin "$base/cache/b/harness/1.0.3" .codex-plugin harness
mkplugin "$base/cache/c/other/2.0.0" .claude-plugin other
mkdir -p "$base/tools/bin"
printf '#!/bin/sh\necho mine\n' > "$base/tools/bin/harness"
chmod +x "$base/tools/bin/harness"
ln -s "$HO_ROOT/bin" "$base/own-link"
own=$(cd -P "$HO_ROOT/bin" && pwd)

rest=$(ho_session_clean_path)
out=$(PATH="$base/cache/a/harness/1.0.4/bin:$base/own-link:$base/cache/b/harness/1.0.3/bin:$base/tools/bin:$own:$base/cache/c/other/2.0.0/bin:$PATH" ho_session_clean_path)
lines=$(printf '%s' "$out" | tr ':' '\n')
assert_eq "home#216 item 10: the bin folder of another harness build (first runtime's layout) is dropped" "" \
  "$(printf '%s\n' "$lines" | grep -xF "$base/cache/a/harness/1.0.4/bin" || true)"
assert_eq "home#216 item 10: the bin folder of another harness build (second runtime's layout) is dropped" "" \
  "$(printf '%s\n' "$lines" | grep -xF "$base/cache/b/harness/1.0.3/bin" || true)"
assert_eq "home#216 item 10: the running engine's own bin folder stays, by its given path and through a link" \
  "$base/own-link
$own" "$(printf '%s\n' "$lines" | grep -xF -e "$base/own-link" -e "$own")"
assert_eq "home#216 item 10: an unrelated tool named harness stays" "$base/tools/bin" \
  "$(printf '%s\n' "$lines" | grep -xF "$base/tools/bin" || true)"
assert_eq "home#216 item 10: a harness command of another plugin stays" "$base/cache/c/other/2.0.0/bin" \
  "$(printf '%s\n' "$lines" | grep -xF "$base/cache/c/other/2.0.0/bin" || true)"
assert_eq "home#216 item 10: nothing is put in front and the order is kept" \
  "$base/own-link:$base/tools/bin:$own:$base/cache/c/other/2.0.0/bin:$rest" "$out"

# home#261: with no project folder (the first setup's plan check in a new repository), the guard
# has no project to keep out: it keeps every folder and prints no shell error under set -u.
err=$( (set -u; unset HO_PROJECT_DIR; PATH="$base/tools/bin:$PATH" ho_session_clean_path >/dev/null) 2>&1 )
assert_eq "home#261: no project folder: no shell error" "" "$err"
out=$( (set -u; unset HO_PROJECT_DIR; PATH="$base/tools/bin:/usr/bin" ho_session_clean_path) 2>/dev/null )
assert_eq "home#261: no project folder: every other folder stays" "$base/tools/bin:/usr/bin" "$out"
