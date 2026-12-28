: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_short_route_diff.sh}"
# issue #245: what is no planning diff. Each case is one lane state, asked of the engine's own check.
RUN_STEPS='["plan","execute","verify"]'
RUN_CONFIG_EDIT='.flow.docs_paths = ["docs/", "NOTES.md"]'
. "$HO_TESTS_DIR/run-setup.sh"
start=$(git -C "$wt" rev-parse HEAD)
for l in common config select run sessions orch; do . "$HO_PLUGIN_ROOT/lib/$l.sh"; done
HO_ROOT=$HO_PLUGIN_ROOT HO_RUN_DIR=$run
set +e
is() { # is <label> <yes|no>
  local r=no; ho_orch_docs_only "$t" && r=yes
  assert_eq "#245: $1" "$2" "$r"
  git -C "$wt" reset -q --hard "$start"; git -C "$wt" clean -qfd
}
c() { git -C "$wt" add -A && git -C "$wt" commit -qm x; }
is "an empty diff proves nothing" no
mkdir -p "$wt/docs/a"; echo x > "$wt/docs/a/b c.md"; echo y > "$wt/NOTES.md"; c; is "files under the paths" yes
echo x > "$wt/docsx.md"; c; is "a name that only begins like the folder" no
mkdir -p "$wt/sub"; echo x > "$wt/sub/NOTES.md"; c; is "the same file name in another folder" no
mkdir -p "$wt/docs"; ln -s ../README.txt "$wt/docs/link.md"; c; is "a link" no
mkdir -p "$wt/docs"; echo x > "$wt/docs/run.sh"; chmod +x "$wt/docs/run.sh"; c; is "an executable file" no
mkdir -p "$wt/docs"; git -C "$wt" mv README.txt docs/README.txt; c; is "a file moved in from outside" no
git -C "$wt" rm -q README.txt; c; is "a file deleted outside" no
mkdir -p "$wt/docs"; printf 'x\n' > "$wt/docs/a	b.md"; c; is "a name git must quote" no
assert_eq "#245: the run keeps the list it started with" '["docs/","NOTES.md"]' "$(jq -c . "$run/docs-paths.json")"
jq '.flow.docs_paths += ["src/"]' "$proj/.harness/config.json" > "$base/cfg" && cp "$base/cfg" "$proj/.harness/config.json"
mkdir -p "$wt/src"; echo x > "$wt/src/p.sh"; c; is "a path added to the config during the run" no
for v in '["/"]' '["../"]' '["docs/../"]' '["docs/", 3]' '[]' '"docs/"' '["*"]' 'null'; do
  printf '%s\n' "$v" > "$run/docs-paths.json"
  mkdir -p "$wt/docs"; echo x > "$wt/docs/p.md"; c; is "with the list $v" no
done
set -e
