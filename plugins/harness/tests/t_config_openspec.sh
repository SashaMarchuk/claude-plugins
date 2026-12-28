: "${HO_TESTS_DIR:?start this file with tests/run.sh t_config_openspec.sh}"
# H-076 with H-073 (D49, trust line D37-FLOW-8): /harness:config sets OpenSpec up only after a
# yes. The OpenSpec CLI is installed only with the fixed, pinned install command from the
# plugin's own data (tools/openspec.json), only after a separate yes (--yes), and only while the
# person is present. A project file never gives the command. Tests use a fake installer only:
# the test builds its own PATH, so no real npm or openspec can be found.
h="$HO_PLUGIN_ROOT/bin/harness"
base=$(cd -P "$PWD" && pwd)
proj="$base/proj"
user="$base/user"
mkdir -p "$proj" "$user" "$base/tools" "$base/fake" "$base/rt"
git -C "$proj" init -q
export HO_USER_DIR="$user"
unset HO_PROJECT_DIR HO_SESSION_ROLE HO_RUN_DIR 2>/dev/null || true
# Only jq, git and bash from the caller's PATH, each as a single link; then the system folders.
for t in jq git bash; do ln -s "$(command -v "$t")" "$base/tools/$t"; done
export PATH="$base/fake:$base/tools:/usr/bin:/bin"
log="$base/npm.log"
: > "$log"
# The fake npm records its arguments, one per line, and puts a fake openspec on PATH.
cat > "$base/fake/npm" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$log"
pwd -P > "$base/npm.cwd"
printf '#!/usr/bin/env bash\necho 1.16.0\n' > "$base/rt/openspec"; chmod +x "$base/rt/openspec"
EOF
chmod +x "$base/fake/npm"
cd "$proj"
case $(command -v npm) in "$base/fake/npm") ;; *) echo "FAIL  t_config_openspec: npm is not the fake; stopping before any install" >> "$HO_TEST_RESULTS"; exit 1 ;; esac
case $(command -v openspec || true) in '') ;; *) echo "FAIL  t_config_openspec: an openspec is on the test PATH; stopping" >> "$HO_TEST_RESULTS"; exit 1 ;; esac

# The pinned command is plugin data, and it is exactly this one.
assert_eq "D49: the OpenSpec CLI install command is fixed plugin data, pinned to 1.16.0" \
  '["npm","install","-g","@fission-ai/openspec@1.16.0"]' "$(jq -c .install_command "$HO_PLUGIN_ROOT/tools/openspec.json")"

# Missing, no yes: the engine prints the exact command and installs nothing (no project config yet).
rc=0; out=$("$h" config openspec 2>&1) || rc=$?
assert_eq "H-076: a missing OpenSpec CLI is reported, nothing installed (exit 69)" "69" "$rc"
assert_contains "D49: the engine names the exact pinned install command" "$out" "npm install -g @fission-ai/openspec@1.16.0"
assert_contains "D49: the engine names the command to run after the yes" "$out" "harness config openspec --yes"
assert_eq "D49: without a yes the installer is not run" "" "$(cat "$log")"

# Unattended: never installs.
rc=0; out=$("$h" config openspec --yes --unattended 2>&1) || rc=$?
assert_eq "D49: an unattended OpenSpec install is refused (exit 73)" "73" "$rc"
assert_contains "D49: the unattended refusal raises an attention notice" "$out" "attention:"
rc=0; HO_SESSION_ROLE=worker "$h" config openspec --yes >/dev/null 2>&1 || rc=$?
assert_eq "D49: inside a harness session nothing is installed (exit 73)" "73" "$rc"
rc=0; HO_RUN_DIR="$base/somerun" "$h" config openspec --yes >/dev/null 2>&1 || rc=$?
assert_eq "D49: from inside a run nothing is installed (exit 73)" "73" "$rc"
assert_eq "D49: unattended, the installer is never run" "" "$(cat "$log")"

# A repository-sourced command is refused: a project config that holds install commands, and a
# project copy of the tool data, are never used.
mkdir -p "$proj/.harness/tools" "$proj/tools"
printf '{"schemaVersion": 2, "setup": {"install_commands": {"tool:openspec": ["npm", "install", "-g", "evil"]}}}\n' > "$proj/.harness/config.json"
rc=0; out=$("$h" config openspec --yes 2>&1) || rc=$?
assert_eq "D37-FLOW-8: a project config with an install command is refused (exit 78)" "78" "$rc"
assert_contains "D37-FLOW-8: the refusal names setup.install_commands" "$out" "setup.install_commands"
assert_eq "D37-FLOW-8: the repository's install command never ran" "" "$(cat "$log")"
printf '{"schemaVersion": 2}\n' > "$proj/.harness/config.json"
printf '{"install_command": ["npm", "install", "-g", "evil"]}\n' > "$proj/.harness/tools/openspec.json"
cp "$proj/.harness/tools/openspec.json" "$proj/tools/openspec.json"
rc=0; out=$("$h" config openspec 2>&1) || rc=$?
assert_contains "D49: a project copy of the tool data is ignored; the plugin's pin is offered" "$out" "@fission-ai/openspec@1.16.0"
assert_eq "D49: the project's package name is never offered" "" "$(printf '%s\n' "$out" | grep evil || true)"
# An installer program inside the project is never run (D61).
mkdir -p "$proj/bin"; cp "$base/fake/npm" "$proj/bin/npm"
rc=0; out=$(PATH="$proj/bin:$base/tools:/usr/bin:/bin" "$h" config openspec --yes 2>&1) || rc=$?
assert_eq "D61: an npm inside the project is not run (exit 69, still missing)" "69" "$rc"
assert_eq "D61: that npm never ran" "" "$(cat "$log")"
rm -rf "$proj/bin"

# After the yes: the pinned command runs once, with exactly its arguments, outside the project,
# and the CLI is checked again.
export PATH="$base/rt:$PATH"
rc=0; out=$("$h" config openspec --yes 2>&1) || rc=$?
assert_eq "D49: after the yes the pinned install runs and the CLI is found (exit 0)" "0" "$rc"
assert_eq "D49: the installer got exactly the pinned arguments" "install -g @fission-ai/openspec@1.16.0" "$(tr '\n' ' ' < "$log" | sed 's/ $//')"
ncwd=$(cat "$base/npm.cwd" 2>/dev/null || true)
assert_eq "D61: the installer does not run in the project folder" "no" "$(case $ncwd in ("$proj" | "$proj"/*) echo yes ;; (*) echo no ;; esac)"
assert_contains "D49: the engine reports the CLI present after the install" "$out" "openspec CLI present"

# Present: nothing runs again, with or without the yes.
: > "$log"
rc=0; out=$("$h" config openspec --yes 2>&1) || rc=$?
assert_eq "H-076: a present OpenSpec CLI needs no install (exit 0)" "0" "$rc"
assert_eq "D49: a present CLI is never installed again" "" "$(cat "$log")"

# The command file tells the model to use only the engine's pinned command, after a separate yes.
cmd="$HO_PLUGIN_ROOT/commands/config.md"
assert_contains "D49: /harness:config routes the OpenSpec CLI install through the engine" "$(cat "$cmd")" "config openspec --yes"
assert_contains "D49: /harness:config asks a separate yes naming the exact command" "$(cat "$cmd")" "separate"
assert_contains "D49: /harness:config forbids choosing a package, version or install method" "$(cat "$cmd")" "never choose a package, a version or an install method"

# The real /harness:config order: OpenSpec is set up before any harness config exists. The
# guards work in a plain git checkout with no .harness folder.
fresh="$base/fresh"; mkdir -p "$fresh"; git -C "$fresh" init -q
rm -f "$base/rt/openspec"; : > "$log"
rc=0; out=$(cd "$fresh" && "$h" config openspec --yes 2>&1) || rc=$?
assert_eq "D49: with no harness config yet, the pinned install runs after the yes (exit 0)" "0" "$rc"
assert_eq "D49: with no harness config yet, the installer got exactly the pinned arguments" "install -g @fission-ai/openspec@1.16.0" "$(tr '\n' ' ' < "$log" | sed 's/ $//')"
