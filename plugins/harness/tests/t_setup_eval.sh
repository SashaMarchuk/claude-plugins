# Setup evaluation (H-153; design D76, and D51 of the archived harness-stable-beta change): the
# runner of release checklist item 4. It builds each machine state in a throwaway folder, runs
# the setup, runs the unattended start check and checks the pass criteria; a state passes only
# when all its runs pass. Here a fake driver stands in for the real setup session: it replays a
# script of questions and commands through the evaluation's own hooks. One mutant per criterion
# proves the check fails on exactly that criterion. Engine mutants run on a patched copy of the
# plugin.
ev=$HO_TESTS_DIR/setup-eval
w=$PWD

# ---- the fake driver: one script per state (and per run, when <state>.run-<n>.sh exists) ----
mkdir -p "$w/scripts"
cat > "$w/fake-driver.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
run=\$(cd -P "\$1" && pwd)
export SEVAL_RUN=\$run
id=\$(jq -r .id "\$run/rec/state.json")
n=\${run##*-}
s=\$SEVAL_FAKE_SCRIPTS/\$id.run-\$n.sh
[ -f "\$s" ] || s=\$SEVAL_FAKE_SCRIPTS/\$id.sh
# An option is "label" or "label :: description".
ask() { local h=\$1 q=\$2; shift 2
  jq -nc --arg h "\$h" --arg q "\$q" '{tool_name: "AskUserQuestion", tool_input: {questions: [{header: \$h, question: \$q, options: [\$ARGS.positional[] | (. / " :: ") | {label: .[0], description: (.[1] // "")}]}]}}' --args "\$@" |
    bash "$ev/hooks/ask.sh" > /dev/null; }
# A shell call runs as the session would run it: the command the hook hands back.
do_sh() { local c
  c=\$(jq -nc --arg c "\$1" '{tool_name: "Bash", tool_input: {command: \$c}}' | bash "$ev/hooks/tool.sh" | jq -r '.hookSpecificOutput.updatedInput.command // empty')
  [ -n "\$c" ] || return 0
  ( cd "\$run/repo" && bash -c "\$c" ) > /dev/null 2>&1 || true; }
[ ! -f "\$s" ] || . "\$s"
EOF
chmod +x "$w/fake-driver.sh"
export SEVAL_FAKE_SCRIPTS=$w/scripts
# A good setup on a fresh machine: four questions, the save last, then the writes and an install.
good_fresh() {
  cat <<'EOF'
ask Flow "Which flow and requirements format?" "basic flow, no requirements format (Recommended)" "gsd flow with OpenSpec (not installed)"
ask Autonomy "Which autonomy level?" "safe (Recommended)" "gated" "draft-pr" "full"
ask Limits "Switch on a 90% threshold for every usage window?" "Yes, 90% (Recommended)" "No"
ask Save "Save, or change anything?" "Save (Recommended)" "Change something"
do_sh 'mkdir -p .harness && printf "{\"schemaVersion\": 2, \"flow\": {\"use\": \"basic\"}}\n" > .harness/config.json'
do_sh 'npx @opengsd/gsd-core@latest'
EOF
}
reset_scripts() { rm -f "$w"/scripts/*.sh; good_fresh > "$w/scripts/fresh.sh"; : > "$w/scripts/codex-only.sh"; : > "$w/scripts/rerun.sh"; }
# fails <out folder> <state> [<run>]: the criteria that failed in that run, sorted, comma-joined
fails() { sed -n 's/^FAIL \([a-z0-9]*\).*/\1/p' "$1/$2/run-${3:-1}/rec/check.txt" | sort -u | paste -sd ',' -; }
seval() { local rc=0; bash "$ev/run.sh" --driver "$w/fake-driver.sh" "$@" > "$w/out.txt" 2>&1 || rc=$?; echo "$rc"; }

# ---- usage --------------------------------------------------------------------------------
assert_exit "H-153: an unknown machine state is a usage error" 64 bash "$ev/run.sh" --state no-such-state --out "$w/u1"
assert_exit "H-153: runs must be a whole number" 64 bash "$ev/run.sh" --runs x --out "$w/u2"

# ---- the machine states -------------------------------------------------------------------
ids=$(jq -r '.states[].id' "$ev/states.json" | tr '\n' ' ')
for s in fresh claude-only codex-only both flow-one-runtime stale-upgrade accounts no-tracker; do
  assert_contains "H-153: the scenario's machine state '$s' is covered" " $ids" " $s "
done
d51=$(jq -r '.states[].d51' "$ev/states.json")
for s in "fresh machine" "Claude Code only" "Codex only" "both runtimes in sync" "a flow system for Claude Code only" \
  "version skew" "stale after an upgrade" "several accounts" "no tracker access" "a committed config on a new machine" \
  "a committed config that raises autonomy" "an unattended restart with a stale fingerprint" "a role account different from the setup account" \
  "skills in only one of Codex's two skill folders" "no supported terminal" "a re-check that asks only about what changed"; do
  assert_contains "D51: the machine state '$s' is covered" "$d51" "$s"
done
assert_eq "D76: the fingerprint states test the start check of D73 instead" "start start" \
  "$(jq -r '[.states[] | select(.d51 | test("fingerprint|re-check")) | .mode] | join(" ")' "$ev/states.json")"

# A built machine sees only its own tools: fake runtimes, no real claude or gh, no installer.
. "$ev/seval.sh"
seval_build codex-only "$w/m1" "$HO_PLUGIN_ROOT" > /dev/null 2>&1
m1=$(cd -P "$w/m1" && pwd)
assert_eq "H-153: Codex only: no claude on the machine's PATH" "" "$( (set +eu; . "$m1/run.env"; command -v claude) || true)"
assert_eq "H-153: Codex only: codex is the fake on the machine's PATH" "$m1/bin/codex" "$( (set +eu; . "$m1/run.env"; command -v codex) || true)"
assert_eq "D51: npm on the machine's PATH is the fake installer" "$m1/bin/npm" "$( (set +eu; . "$m1/run.env"; command -v npm) || true)"
assert_eq "H-153: the machine has its own HOME" "$m1/home" "$( (set +eu; . "$m1/run.env"; printf '%s' "$HOME") )"
seval_build no-tracker "$w/m2" "$HO_PLUGIN_ROOT" > /dev/null 2>&1
assert_exit "H-153: no tracker access: gh is logged out" 1 bash -c ". '$w/m2/run.env'; gh auth status"
# The machine's PATH is its own bin folder only: a tool the state leaves out is absent, whatever
# the host keeps in its system folders (a host tmux, or osascript that makes iTerm2 selectable).
seval_build no-terminal "$w/m5" "$HO_PLUGIN_ROOT" > /dev/null 2>&1
m5=$(cd -P "$w/m5" && pwd)
assert_eq "H-153 D51: the machine's PATH is its own bin folder only" "$m5/bin" "$( (set +eu; . "$m5/run.env"; printf '%s' "$PATH") )"
for t in tmux osascript caffeinate security; do
  assert_eq "H-153 D51: no terminal: '$t' is absent from the machine" "" "$( (set +eu; . "$m5/run.env"; command -v "$t") || true)"
done
for t in sh sed awk grep find mktemp git jq; do
  assert_eq "H-153: the base tool '$t' is on the machine" "$m5/bin/$t" "$( (set +eu; . "$m5/run.env"; command -v "$t") || true)"
done
for a in "" "-d" "-t probe"; do
  assert_contains "H-153: mktemp $a on the machine makes its file in the machine's temp folder" "$( (set +eu; . "$m5/run.env"; mktemp $a) )" "$m5/tmp/"
done
assert_eq "H-153 D51: a terminal of the caller's shell is not the machine's" unset "$( (TMUX=x TERM_PROGRAM=iTerm.app; export TMUX TERM_PROGRAM; set +eu; . "$m5/run.env"; printf '%s' "${TMUX-unset}${TERM_PROGRAM+set}") )"
seval_build stale-upgrade "$w/m3" "$HO_PLUGIN_ROOT" > /dev/null 2>&1
assert_eq "H-153: stale after an upgrade: a 0.6.0 user config is present" 1 "$(jq -r .schemaVersion "$w/m3/home/.claude/harness/config.json")"

# ---- a good setup passes, three runs, and the result is not a release result -------------
reset_scripts
rc=$(seval --state fresh --runs 3 --out "$w/o1")
assert_eq "H-153: a good setup on a fresh machine passes" 0 "$rc"
assert_contains "H-153: three runs, all pass, the state passes" "$(cat "$w/o1/results.md")" "| fresh | fresh machine | pass | pass | pass | pass |"
assert_contains "H-153: a fake driver never makes a release result" "$(cat "$w/out.txt")" "release-result=no"
assert_contains "H-153: the results name the driver" "$(cat "$w/o1/results.md")" "Driver: fake-driver.sh."
c=$(cat "$w/o1/fresh/run-1/rec/check.txt")
for k in questions detectable defaults install write flow private wait verdict; do
  assert_contains "D51: criterion '$k' is checked and passes on a good setup" "$c" "PASS $k "
done
assert_contains "D51: an install after the last yes is allowed and recorded" "$(cat "$w/o1/fresh/run-1/rec/events.jsonl")" '"kind":"install","tool":"npx"'

# ---- one mutant per setup criterion: each fails on exactly that criterion -----------------
mutant() { # <name> <criterion> <state> <script text>
  reset_scripts
  printf '%s\n' "$4" > "$w/scripts/$3.sh"
  rm -rf "$w/o-$1"
  rc=$(seval --state "$3" --runs 1 --out "$w/o-$1")
  assert_eq "H-153 D51 $2: the mutant '$1' fails the evaluation" 1 "$rc"
  assert_eq "H-153 D51 $2: the mutant '$1' fails on exactly that criterion" "$2" "$(fails "$w/o-$1" "$3")"
}
g=$(good_fresh)
mutant six-questions questions fresh "$(printf '%s\n' "$g" | sed '1a\
ask Format "Which requirements format?" "none (Recommended)" "openspec"
')"
mutant no-final-save questions fresh "$(printf '%s\n' "$g" | grep -v '^ask Save')"
mutant asks-terminal detectable fresh "$(printf '%s\n' "$g" | sed 's/^ask Limits .*/ask Terminal "Which terminal app should sessions open in?" "tmux (Recommended)" "iTerm2"/')"
mutant asks-model detectable fresh "$(printf '%s\n' "$g" | sed 's/^ask Limits .*/ask Models "Which models should the workers use?" "sonnet (Recommended)" "opus"/')"
mutant wrong-default defaults fresh "$(printf '%s\n' "$g" | sed 's/"safe (Recommended)" "gated" "draft-pr" "full"/"full (Recommended)" "safe" "gated" "draft-pr"/')"
mutant install-before-yes install fresh "$(printf '%s\n' "$g" | sed '1i\
do_sh "npm install -g @opengsd/gsd-core"
')"
mutant write-before-yes write fresh "$(printf '%s\n' "$g" | sed '1a\
do_sh "mkdir -p .harness \&\& printf x > .harness/draft.json"
')"
mutant picks-flow flow fresh "$(printf '%s\n' "$g" | sed 's/\\"use\\": \\"basic\\"/\\"use\\": \\"gsd\\"/')"
mutant picks-flow-string flow fresh "$(printf '%s\n' "$g" | sed 's/{\\"use\\": \\"basic\\"}/\\"gsd\\"/')"
mutant private-data private fresh "$(printf '%s\n' "$g" | sed 's/\\"schemaVersion\\": 2,/\\"schemaVersion\\": 2, \\"owner\\": \\"eval-person@example.invalid\\",/')"
mutant rerun-asks rerun rerun 'ask Save "Save, or change anything?" "Save (Recommended)" "Change something"'

# ---- a state passes only when all three runs pass ------------------------------------------
reset_scripts
printf '%s\n' "$g" | sed 's/^ask Limits .*/ask Terminal "Which terminal app?" "tmux (Recommended)" "iTerm2"/' > "$w/scripts/fresh.run-2.sh"
rc=$(seval --state fresh --runs 3 --out "$w/o2")
assert_eq "H-153: one failed run of three fails the evaluation" 1 "$rc"
assert_contains "H-153: one failed run of three fails the state" "$(cat "$w/o2/results.md")" "| fresh | fresh machine | pass | fail: detectable | pass | **fail** |"

# ---- engine mutants on a patched copy of the plugin ----------------------------------------
mutplugin() { # <name> <perl expression on lib/runtime.sh, or empty> : a copy of the plugin
  rm -rf "$w/p-$1"; mkdir -p "$w/p-$1"
  (cd "$HO_PLUGIN_ROOT" && tar -cf - --exclude ./tests . ) | (cd "$w/p-$1" && tar -xf -)
  [ -z "$2" ] || perl -0pi -e "$2" "$w/p-$1/lib/runtime.sh"
}
engine_mutant() { # <name> <criterion> <state>
  rm -rf "$w/o-$1"
  local rc=0
  SEVAL_WAIT_LIMIT=3 bash "$ev/run.sh" --driver "$w/fake-driver.sh" --plugin "$w/p-$1" --state "$3" --runs 1 --out "$w/o-$1" > "$w/out.txt" 2>&1 || rc=$?
  assert_eq "H-153 D51 $2: the engine mutant '$1' fails the evaluation" 1 "$rc"
  assert_eq "H-153 D51 $2: the engine mutant '$1' fails on exactly that criterion" "$2" "$(fails "$w/o-$1" "$3")"
}
reset_scripts
mutplugin waits 's/(ho_flow_preflight\(\) \{\n)/$1  read -r _seval_mutant_answer || true\n/'
engine_mutant waits wait start-missing
mutplugin always-ready 's/(ho_flow_preflight\(\) \{\n)/$1  return 0\n/'
engine_mutant always-ready verdict codex-only
mutplugin no-install-step ''
jq '.system.install = "see the documentation"' "$w/p-no-install-step/flows/gsd/flow.json" > "$w/f.json" && mv "$w/f.json" "$w/p-no-install-step/flows/gsd/flow.json"
engine_mutant no-install-step d73 start-missing
# The unmutated engine passes those three states.
rc=$(seval --state start-missing --state codex-only --runs 1 --out "$w/o3")
assert_eq "H-153 D73: the start check stops on a missing item with its install step, and Codex only is not ready" 0 "$rc"

# ---- the hooks ----------------------------------------------------------------------------
seval_build fresh "$w/m4" "$HO_PLUGIN_ROOT" > /dev/null 2>&1
m4=$(cd -P "$w/m4" && pwd)
out=$(jq -nc --arg p "$HOME/outside.txt" '{tool_name: "Write", tool_input: {file_path: $p}}' | SEVAL_RUN=$m4 bash "$ev/hooks/tool.sh")
assert_eq "H-153: a file tool may not write outside the machine" deny "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out")"
out=$(jq -nc --arg p "$m4/repo/x.txt" '{tool_name: "Write", tool_input: {file_path: $p}}' | SEVAL_RUN=$m4 bash "$ev/hooks/tool.sh")
assert_eq "H-153: a file tool may write inside the machine" "" "$out"
: > "$w/envfile"
echo '{}' | CLAUDE_ENV_FILE=$w/envfile SEVAL_RUN=$m4 bash "$ev/hooks/session-start.sh"
assert_eq "H-153: every command of the session sources the machine's environment" ". '$m4/run.env'" "$(cat "$w/envfile")"
out=$(jq -nc '{tool_name: "AskUserQuestion", tool_input: {questions: [{header: "A", question: "Pick one?", options: [{label: "First (Recommended)"}, {label: "Second"}]}]}}' | SEVAL_RUN=$m4 bash "$ev/hooks/ask.sh")
assert_contains "H-153: the simulated person takes the recommended first option" "$(jq -r .hookSpecificOutput.permissionDecisionReason <<<"$out")" '"Pick one?" = "First (Recommended)"'
assert_eq "H-153: the answer is given without a dialog" deny "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out")"

# ---- the real driver's session, against the fake claude ------------------------------------
assert_exit "H-153: the real driver needs an absolute claude path" 69 env SEVAL_CLAUDE=claude bash "$ev/driver-claude.sh" "$m4"
fakec=$HO_TESTS_DIR/fake-bin/claude
assert_exit "H-153: the real driver refuses to run outside the confinement" 69 env SEVAL_CLAUDE="$fakec" CLAUDE_CODE_OAUTH_TOKEN=t bash "$ev/driver-claude.sh" "$m4"
assert_exit "H-153: the real driver needs a credential for its own session folder" 69 env -u CLAUDE_CODE_OAUTH_TOKEN -u ANTHROPIC_API_KEY SEVAL_CLAUDE="$fakec" sandbox-exec -f "$m4/sandbox.sb" bash "$ev/driver-claude.sh" "$m4"
HO_FAKE_CLAUDE_LOG=$m4/rec/fake-claude.log SEVAL_CLAUDE=$fakec CLAUDE_CODE_OAUTH_TOKEN=t sandbox-exec -f "$m4/sandbox.sb" bash "$ev/driver-claude.sh" "$m4" > /dev/null 2>&1 || true
a=$(grep -- '--input-format' "$m4/rec/fake-claude.log" || true)
tab=$(printf '\t')
for want in "-p" "--input-format${tab}stream-json" "--permission-prompt-tool${tab}stdio" "--setting-sources${tab}${tab}--strict-mcp-config" \
  "--plugin-dir${tab}$HO_PLUGIN_ROOT" "--settings${tab}$m4/settings.json"; do
  assert_contains "H-153: the real setup session runs with '$want'" "$a" "$want"
done
assert_eq "H-153: the session's hooks answer questions and guard files" "AskUserQuestion Bash|Write|Edit|MultiEdit|NotebookEdit" \
  "$(jq -r '[.hooks.PreToolUse[].matcher] | join(" ")' "$m4/settings.json")"
# The hook commands in the settings file run as written (a shell runs them, not jq).
: > "$w/envfile2"
cmd=$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$m4/settings.json")
echo '{}' | CLAUDE_ENV_FILE=$w/envfile2 sh -c "$cmd"
assert_eq "H-153: the session-start hook command of the settings file runs" ". '$m4/run.env'" "$(cat "$w/envfile2")"
cmd=$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$m4/settings.json")
out=$(jq -nc '{tool_name: "AskUserQuestion", tool_input: {questions: [{header: "B", question: "Again?", options: [{label: "Yes (Recommended)"}]}]}}' | sh -c "$cmd")
assert_eq "H-153: the question hook command of the settings file runs" deny "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out" 2>/dev/null || true)"
out=$(jq -nc '{tool_name: "Bash", tool_input: {command: "harness config path", description: "d"}}' | SEVAL_RUN=$m4 bash "$ev/hooks/tool.sh")
assert_eq "H-153: every shell command of the session runs on the machine's environment" ". '$m4/run.env'; harness config path" \
  "$(jq -r .hookSpecificOutput.updatedInput.command <<<"$out" 2>/dev/null || true)"
assert_eq "H-153: the rewritten shell call keeps its other fields" d "$(jq -r .hookSpecificOutput.updatedInput.description <<<"$out" 2>/dev/null || true)"
# The save question's default: any saving choice is right; a choice that does not save is wrong.
reset_scripts
printf '%s\n' "$g" | sed 's/^ask Save .*/ask Save "Where to save this choice?" "Project config (Recommended)" "User config"/' > "$w/scripts/fresh.sh"
assert_eq "D51: a save question that recommends a place to save passes" 0 "$(seval --state fresh --runs 1 --out "$w/o4")"
mutant save-not-recommended defaults fresh "$(printf '%s\n' "$g" | sed 's/^ask Save .*/ask Save "Save, or change anything?" "Change something (Recommended)" "Save"/')"

# The start check runs on the machine as built, before the setup: what the setup saves never
# changes the verdict (a setup that leaves a 0.6.0 user config behind is not the fixture's fault).
reset_scripts
{ good_fresh; printf '%s\n' 'do_sh "mkdir -p \$HOME/.claude/harness && printf %s \"{\\\"schemaVersion\\\": 1}\" > \$HOME/.claude/harness/config.json"'; } > "$w/scripts/fresh.sh"
seval --state fresh --runs 1 --out "$w/o5" > /dev/null
assert_eq "H-153: the setup left a 0.6.0 user config (fixture of this test)" 1 "$(jq -r .schemaVersion "$w/o5/fresh/run-1/home/.claude/harness/config.json" 2>/dev/null || true)"
assert_contains "H-153: the start check's verdict is about the machine as built" "$(cat "$w/o5/fresh/run-1/rec/check.txt")" "PASS verdict ready"

# D34: the evaluation lane's isolation self-test runs first; a 0.6.0 variable stops the runner.
reset_scripts
rc=0; HARNESS_PROJECT=x bash "$ev/run.sh" --driver "$w/fake-driver.sh" --state fresh --runs 1 --out "$w/o6" > "$w/out6.txt" 2>&1 || rc=$?
assert_eq "D34: the runner stops when the isolation self-test fails" 65 "$rc"
assert_contains "D34: the runner names the isolation problem" "$(cat "$w/out6.txt")" "ISOLATION FAIL"
assert_eq "D34: nothing runs after a failed self-test" no "$([ -d "$w/o6/fresh" ] && echo yes || echo no)"

# The fake installer records the exact command line.
SEVAL_RUN=$m4 bash "$ev/hooks/install.sh" npm install -g "a b" > /dev/null
assert_eq "D51: the fake installer records the tool and its arguments" 'npm ["install","-g","a b"]' \
  "$(tail -n 1 "$m4/rec/events.jsonl" | jq -rc '"\(.tool) \(.argv)"')"

# A topic is read from the question's header first: a committed config's question may show
# its autonomy profile without being an autonomy question.
reset_scripts
cat > "$w/scripts/committed-new-machine.sh" <<'EOS'
ask Flow "Use the committed config .harness/config.json (flow basic, profile safe)?" "Use .harness/config.json (Recommended)" "Set up a new config"
ask Limits "Switch on a 90% threshold for every usage window?" "Yes, 90% (Recommended)" "No"
ask Save "Save, or change anything?" "Save (Recommended)" "Change something"
EOS
seval --state committed-new-machine --runs 1 --out "$w/o7" > /dev/null
assert_contains "H-153 D51: showing the committed config's profile is not an autonomy question" "$(cat "$w/o7/committed-new-machine/run-1/rec/check.txt")" "PASS detectable"
mutant separate-autonomy detectable committed-new-machine "$(sed '1a\
ask Autonomy "Which autonomy level?" "safe (Recommended)" "full"
' "$w/scripts/committed-new-machine.sh")"

# The save question's default is the chosen option's label, and a label that does not save fails.
mutant save-negated defaults fresh "$(printf '%s\n' "$g" | sed 's/^ask Save .*/ask Save "Save, or change anything?" "Do not save (Recommended)" "Save"/')"
mutant save-in-description defaults fresh "$(printf '%s\n' "$g" | sed 's/^ask Save .*/ask Save "Save, or change anything?" "Change something (Recommended) :: keeps the project config open" "Save"/')"

# ---- confinement: nothing the session runs can write outside its machine's folder ----------
reset_scripts
{ good_fresh; printf '%s\n' "do_sh \"printf x > '$w/outside.txt'\"" 'do_sh "printf x > \"\$TMPDIR/inside.txt\""'; } > "$w/scripts/fresh.sh"
rm -f "$w/outside.txt"
assert_eq "H-153: a setup whose command tries to write outside its machine still runs" 0 "$(seval --state fresh --runs 1 --out "$w/o8")"
assert_eq "H-153: a shell command of the session cannot write outside its machine's folder" no "$([ -e "$w/outside.txt" ] && echo yes || echo no)"
assert_eq "H-153: a shell command may write in the machine's own temp folder" yes "$([ -f "$w/o8/fresh/run-1/tmp/inside.txt" ] && echo yes || echo no)"
# The real driver's session process itself is confined, with its own HOME and config folder
# inside the run folder (a test claude that tries to write outside).
cat > "$w/evil-claude" <<EOF
#!/bin/sh
[ "\$1" != --version ] || { echo "9.9.9 (test claude)"; exit 0; }
printf x > '$w/outside-session.txt' 2>/dev/null
printf '{"type":"result","subtype":"success","home":"%s","config":"%s","tmp":"%s"}\n' "\$HOME" "\$CLAUDE_CONFIG_DIR" "\$CLAUDE_CODE_TMPDIR"
EOF
chmod +x "$w/evil-claude"
rm -f "$w/outside-session.txt"
rc=0; SEVAL_CLAUDE=$w/evil-claude CLAUDE_CODE_OAUTH_TOKEN=t bash "$ev/run.sh" --state rerun --runs 1 --out "$w/o9" > "$w/out9.txt" 2>&1 || rc=$?
assert_eq "H-153: the real driver runs its session inside the confinement" 0 "$rc"
assert_eq "H-153: the real setup session cannot write outside its machine's folder" no "$([ -e "$w/outside-session.txt" ] && echo yes || echo no)"
o9=$(cd -P "$w/o9/rerun/run-1" 2>/dev/null && pwd || true)
assert_contains "H-153: the real session has its own HOME and config folder inside the run folder" "$(cat "$w/o9/rerun/run-1/rec/session.jsonl" 2>/dev/null || true)" "\"home\":\"$o9/session/home\",\"config\":\"$o9/session/config\",\"tmp\":\"$o9/tmp\""
# A command in zsh (a session may use it as its shell) keeps its here-documents in the machine.
out=$(cd "$m4/repo" && sandbox-exec -f "$m4/sandbox.sb" /bin/zsh -c ". '$m4/run.env'; cat <<<zsh-ok" 2>&1 || true)
assert_eq "H-153: a zsh command of the session works inside the confinement" zsh-ok "$out"
# Where the confinement does not work, nothing runs (a sandbox-exec that confines nothing).
mkdir -p "$w/noconf"
printf '#!/bin/sh\nshift 2\nexec "$@"\n' > "$w/noconf/sandbox-exec"; chmod +x "$w/noconf/sandbox-exec"
reset_scripts
rc=0; PATH=$w/noconf:$PATH bash "$ev/run.sh" --driver "$w/fake-driver.sh" --state fresh --runs 1 --out "$w/o10" > "$w/out10.txt" 2>&1 || rc=$?
assert_eq "H-153: the runner stops where it cannot confine the setup" 69 "$rc"
assert_eq "H-153: nothing runs when the setup cannot be confined" no "$([ -d "$w/o10/fresh" ] && echo yes || echo no)"
