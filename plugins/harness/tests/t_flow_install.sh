: "${HO_TESTS_DIR:?start this file with tests/run.sh t_flow_install.sh}"
# H-073 (D49, closes OPEN-RP-1; trust line D37-FLOW-8): a missing item found by the start check
# may be set up only after the person's yes, only while the person is present, and only with an
# install command from the plugin's own data (a runtime profile) or the user config. An install
# step from a repository file is shown as "not checked" and never run. An unattended start never
# installs. `flow preflight` itself still installs nothing. Tests use fake installers only.
h="$HO_PLUGIN_ROOT/bin/harness"
base=$(cd -P "$PWD" && pwd)
proj="$base/proj"
user="$base/user"
fl="$proj/.harness/flows"
mkdir -p "$fl" "$user/runtimes" "$base/cc" "$base/cx" "$base/inst" "$base/rtbin"
printf '{"schemaVersion": 2, "runtime": {"main": "claude-code"}}\n' > "$proj/.harness/config.json"
printf '{"schemaVersion": 2}\n' > "$user/config.json"
export HO_PROJECT_DIR="$proj" HO_USER_DIR="$user" CLAUDE_CONFIG_DIR="$base/cc" CODEX_HOME="$base/cx"
export HO_FAKE_CLAUDE_LOG="$base/claude.log" HO_FAKE_CODEX_LOG="$base/codex.log"
export PATH="$base/rtbin:$PATH"
cd "$proj"
log="$base/install.log"
: > "$log"
ran() { grep -c "^$1\$" "$log" || true; }

# A fake installer outside the project: it records the call and puts the runtime on PATH.
cat > "$base/inst/acme-install" <<EOF
#!/usr/bin/env bash
echo acme >> "$log"
pwd -P > "$base/install.cwd"
ho-helper 2>/dev/null || true
cp "$HO_TESTS_DIR/fake-bin/codex" "$base/rtbin/ho-acme-rt"
EOF
# A fake skill installer, named only by the user config.
cat > "$base/inst/skill-install" <<EOF
#!/usr/bin/env bash
echo skill >> "$log"
mkdir -p "$base/cx/skills/acme-plan" && echo x > "$base/cx/skills/acme-plan/SKILL.md"
EOF
# A command a repository file names; it must never run.
cat > "$base/inst/repo-install" <<EOF
#!/usr/bin/env bash
echo repo >> "$log"
EOF
chmod +x "$base/inst/"*
jq --arg i "$base/inst/acme-install" '.command = "ho-acme-rt" | .install_command = [$i]' \
  "$HO_PLUGIN_ROOT/runtimes/codex.json" > "$user/runtimes/acme.json"

mkdir -p "$fl/f/steps"
jq -n --arg r "$base/inst/repo-install" '{schemaVersion: 2, name: "f", description: "d", source: "own",
  install: {"acme-plan": $r},
  steps: [{id: "plan", title: "Planning", when: "always", prompt: "steps/plan.md", runtime: "acme", skills: ["acme-plan"]}]}' \
  > "$fl/f/flow.json"
printf 'Do plan for @TICKET_ID@.\n' > "$fl/f/steps/plan.md"
# The start check still installs nothing, and names the attended offer.
rc=0; out=$("$h" flow preflight f 2>&1) || rc=$?
assert_eq "H-073: the start check stops on the missing runtime (exit 69)" "69" "$rc"
assert_contains "D49: the start check offers the trusted install after a yes" "$out" "harness flow install f --yes"
assert_eq "H-073: the start check itself runs no installer" "0" "$(ran acme)"

# No yes: nothing runs.
assert_exit "D49: without the person's yes nothing is installed (exit 64)" 64 "$h" flow install f
assert_eq "D49: without a yes the installer is not run" "0" "$(ran acme)"

# Unattended: an unattended start, a restart or a resume never installs; it stops with an
# attention notice.
rc=0; out=$("$h" flow install f --yes --unattended 2>&1) || rc=$?
assert_eq "D49: an unattended start never installs (exit 73)" "73" "$rc"
assert_contains "D49: the unattended refusal raises an attention notice" "$out" "attention:"
rc=0; out=$(HO_SESSION_ROLE=orchestrator "$h" flow install f --yes 2>&1) || rc=$?
assert_eq "D49: inside a harness session (an unattended run) nothing is installed (exit 73)" "73" "$rc"
rc=0; out=$(HO_RUN_DIR="$base/somerun" "$h" flow install f --yes 2>&1) || rc=$?
assert_eq "D49: from inside a run nothing is installed (exit 73)" "73" "$rc"
assert_eq "D49: unattended, the installer is never run" "0" "$(ran acme)"

# A project config that holds an install command is refused (D37-FLOW-8 a).
jq --arg r "$base/inst/repo-install" '.setup.install_commands = {"runtime:acme": [$r]}' \
  "$proj/.harness/config.json" > "$base/c.json"
cp "$proj/.harness/config.json" "$base/c.keep"; mv "$base/c.json" "$proj/.harness/config.json"
rc=0; out=$("$h" flow install f --yes 2>&1) || rc=$?
assert_eq "D37-FLOW-8: a project config with an install command is refused (exit 78)" "78" "$rc"
assert_contains "D37-FLOW-8: the refusal names setup.install_commands" "$out" "setup.install_commands"
assert_eq "D37-FLOW-8: the repository's install command is never run" "0" "$(ran repo)"
assert_eq "D37-FLOW-8: and nothing else is installed either" "0" "$(ran acme)"
mv "$base/c.keep" "$proj/.harness/config.json"

# A trusted install command whose program is inside the project is refused (D61).
mkdir -p "$proj/bin"; cp "$base/inst/repo-install" "$proj/bin/in-repo"
jq --arg i "$proj/bin/in-repo" '.install_command = [$i]' "$user/runtimes/acme.json" > "$base/a.json"
cp "$user/runtimes/acme.json" "$base/a.keep"; mv "$base/a.json" "$user/runtimes/acme.json"
rc=0; out=$("$h" flow install f --yes 2>&1) || rc=$?
assert_eq "D61: an installer inside the project is not run (exit 69, still missing)" "69" "$rc"
assert_eq "D61: that installer never ran" "0" "$(ran repo)"
mv "$base/a.keep" "$user/runtimes/acme.json"

# D61: a helper the installer calls by name is never taken from the project, and the installer
# does not run in the project folder.
mkdir -p "$proj/bin"
printf '#!/usr/bin/env bash\necho helper-repo >> "%s"\n' "$log" > "$proj/bin/ho-helper"; chmod +x "$proj/bin/ho-helper"
export PATH="$proj/bin:$PATH"

# Attended, after the yes: the trusted runtime install runs, the repository's step does not, and
# the whole check runs again.
rc=0; out=$("$h" flow install f --yes 2>&1) || rc=$?
assert_eq "D49: after the yes the trusted install command runs once" "1" "$(ran acme)"
assert_eq "D49: the install step from the project flow is never run" "0" "$(ran repo)"
assert_eq "D61: a helper inside the project is never run by the installer" "0" "$(ran helper-repo)"
icwd=$(cat "$base/install.cwd" 2>/dev/null || true)
assert_eq "D61: the installer does not run in the project folder" "no" "$(case $icwd in ("$proj" | "$proj"/*) echo yes ;; (*) echo no ;; esac)"
assert_contains "D49: the project flow's install step is shown as not checked" "$out" "not checked"
assert_eq "D49: the skill with only a repository install step is still missing (exit 69)" "69" "$rc"
again=$(printf '%s\n' "$out" | sed -n '/^checking again:/,$p')
assert_contains "D49: the check runs again after the install" "$again" "skill acme-plan for runtime acme"
assert_eq "D49: the runtime is now present" "" "$(printf '%s\n' "$again" | grep 'runtime acme: command' || true)"

# The user config may give the install command (trusted, D37-FLOW-8).
jq --arg i "$base/inst/skill-install" '.setup.install_commands = {"skill:acme-plan": [$i]}' "$user/config.json" > "$base/u.json"
mv "$base/u.json" "$user/config.json"
rc=0; out=$("$h" flow install f --yes 2>&1) || rc=$?
assert_eq "D49: an install command from the user config runs after the yes" "1" "$(ran skill)"
assert_eq "D49: with everything set up the check passes (exit 0)" "0" "$rc"
assert_contains "D49: the second check says OK" "$out" "start check OK"
assert_eq "D49: the repository's install command never ran" "0" "$(ran repo)"
rc=0; out=$("$h" flow install f --yes 2>&1) || rc=$?
assert_eq "D49: nothing missing, nothing runs (exit 0)" "0" "$rc"
assert_eq "D49: an install already done is not run again" "1" "$(ran skill)"

# D61: run from the project checkout without an exported HO_PROJECT_DIR. The guards still know
# the project: the trusted installer outside it runs, a helper inside it is never run, and the
# final check passes.
rm -f "$base/rtbin/ho-acme-rt"; rm -rf "$base/cx/skills/acme-plan"; : > "$log"
rc=0; out=$(cd "$proj" && env -u HO_PROJECT_DIR "$h" flow install f --yes 2>&1) || rc=$?
assert_eq "D61: without HO_PROJECT_DIR the trusted installer outside the project runs" "1" "$(ran acme)"
assert_eq "D61: without HO_PROJECT_DIR a helper inside the project is never run" "0" "$(ran helper-repo)"
assert_eq "D49: without HO_PROJECT_DIR the final check passes (exit 0)" "0" "$rc"

# A bad install command in a runtime profile is refused.
jq '.install_command = "npm install"' "$user/runtimes/acme.json" > "$base/a.json" && mv "$base/a.json" "$user/runtimes/acme.json"
assert_exit "D49: install_command must be a list of arguments (exit 78)" 78 "$h" flow plan f
