: "${HO_TESTS_DIR:?start this file with tests/run.sh t_doctor.sh}"
# H-154 (D68): the read-only readiness check "harness doctor": the start check (flow preflight)
# under a public name, one verdict, every missing item with its install step, the layer-1 checks
# the start check lacked (minimum version, terminal backend, remote access, limits account,
# config validity), the runtime's own doctor output as notes, and the flow system's version skew
# between runtimes as a note. H-151 (D73): a version change since the last run start is a note.
# Tests use the fake runtimes, the fake terminal command and the fake gh only.
h="$HO_PLUGIN_ROOT/bin/harness"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
base=$(cd -P "$PWD" && pwd)
proj="$base/proj"
user="$base/user"
mkdir -p "$proj/.harness" "$user" "$base/cc" "$base/cx" "$base/gh"
git -C "$proj" init -q -b main
printf '.harness/local.json\n' >> "$proj/.git/info/exclude"
printf '{"schemaVersion": 2, "runtime": {"main": "claude-code"}, "flow": {"use": "basic"}, "requirements": {"format": "none"}, "autonomy": {"profile": "safe"}, "terminal": {"app": "tmux"}}\n' > "$proj/.harness/config.json"
printf '{"schemaVersion": 2}\n' > "$user/config.json"
export HO_PROJECT_DIR="$proj" HO_USER_DIR="$user" CLAUDE_CONFIG_DIR="$base/cc" CODEX_HOME="$base/cx"
export HO_FAKE_CLAUDE_LOG="$base/claude.log" HO_FAKE_CODEX_LOG="$base/codex.log" HO_FAKE_GH_DIR="$base/gh" HO_FAKE_GH_USER=doc-bot
export HO_FAKE_CLAUDE_VERSION=2.1.300
cd "$proj"
select_config "$proj"
doc() { rc=0; out=$("$h" doctor "$@" 2>&1) || rc=$?; }
digest() { (cd "$base" && find proj user cc cx -name .git -prune -o -type f -print | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$f" "$(cksum < "$f")"; done) | cksum; }

# ---- the verb and a ready machine ----------------------------------------------------------------
assert_contains "H-154: help lists the doctor verb" "$("$h" help)" "  doctor "
before=$(digest)
: > "$HO_FAKE_CLAUDE_LOG"
doc
assert_eq "H-154: a ready machine exits 0" 0 "$rc"
assert_contains "H-154: one verdict line: ready" "$out" "verdict: ready"
assert_eq "H-154: a ready machine shows no notes" "" "$(printf '%s\n' "$out" | grep -iE '^(- )?note\b|notes?:' || true)"
assert_contains "H-154 (D68): it runs the existing start check" "$out" "start check OK: flow basic"
assert_contains "H-154: it names the terminal backend it found" "$out" "terminal: tmux"
assert_eq "H-154 (D68): the runtime's own check ran (claude doctor)" 1 "$(grep -cx 'doctor' "$HO_FAKE_CLAUDE_LOG" || true)"
assert_eq "H-154: the readiness check changes no setting and writes no file" "$before" "$(digest)"

# ---- #340: a profile that merges needs the gate that run start asks for ----------------------------
cp "$proj/.harness/config.json" "$base/safe.json"
jq '.autonomy.profile = "gated"' "$base/safe.json" > "$proj/.harness/config.json"; select_config "$proj"
HO_TICKETS_SOURCE=local doc
assert_contains "#340: a merging profile with no gate is not ready" "$(printf '%s\n' "$out" | grep '^- gate:')" "profile gated merges each ticket"
jq '.gate = {use: "t", list: {t: {command: "true"}}}' "$user/config.json" > "$base/u.json" && cp "$user/config.json" "$base/u.keep" && mv "$base/u.json" "$user/config.json"
HO_TICKETS_SOURCE=local doc
assert_eq "#340: with a gate that item is gone" "" "$(printf '%s\n' "$out" | grep '^- gate:' || true)"
mv "$base/u.keep" "$user/config.json"; cp "$base/safe.json" "$proj/.harness/config.json"; select_config "$proj"

# ---- H-154 scenario: the start check uses the same command; a logged-out runtime stops it --------
HO_FAKE_CLAUDE_LOGGED_OUT=1 doc
assert_eq "H-151: a logged-out runtime is a missing item (exit 69)" 69 "$rc"
assert_contains "H-154: the verdict says not ready" "$out" "verdict: not ready"
assert_contains "H-151: the item names the runtime and its login step" "$out" "runtime claude-code: not logged in"
assert_contains "H-151: the item gives the install and login step" "$out" "claude auth login"

# ---- the runtime's own check: output shown, a failure is a note, never a stop --------------------
HO_FAKE_CLAUDE_STDOUT="own-check-line-one" doc
assert_eq "H-154: the runtime's own output does not change a ready verdict" "0 ready" "$rc $(printf '%s\n' "$out" | sed -n 's/^verdict: \(ready\)$/\1/p')"
assert_contains "H-154: the runtime's own output is shown" "$out" "| own-check-line-one"
HO_FAKE_CLAUDE_EXIT=3 doc
assert_eq "H-154: a failing own check does not stop (exit 0)" 0 "$rc"
assert_contains "H-154: a failing own check is a note" "$out" "note: runtime claude-code: its own check (claude doctor) exited 3"
assert_contains "H-154: the verdict is ready with notes" "$out" "verdict: ready with notes"

# Output that could end the check early never costs the verdict: a long own output (more than a
# pipe holds), an output of blank lines only, and a version that holds no number.
big=$(awk 'BEGIN { for (i = 1; i <= 3000; i++) printf "own-check line %04d %s\n", i, "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" }')
HO_FAKE_CLAUDE_STDOUT=$big doc
assert_eq "H-154: a long own output still ends in a verdict (exit 0)" "0 ready" "$rc $(printf '%s\n' "$out" | sed -n 's/^verdict: \(ready\)$/\1/p')"
assert_eq "H-154: a long own output is cut to its first 12 lines" 12 "$(printf '%s\n' "$out" | grep -c '^  | own-check line' || true)"
HO_FAKE_CLAUDE_STDOUT=$'\n  \n' doc
assert_eq "H-154: an own output of blank lines still ends in a verdict" "0 ready" "$rc $(printf '%s\n' "$out" | sed -n 's/^verdict: \(ready\)$/\1/p')"
HO_FAKE_CLAUDE_VERSION=dev doc
assert_eq "H-154: a version with no number still ends in a verdict" "0 ready" "$rc $(printf '%s\n' "$out" | sed -n 's/^verdict: \(ready\)$/\1/p')"
assert_contains "H-154: a version with no number reads unknown" "$out" "versions: claude-code=unknown"

# ---- config validity ------------------------------------------------------------------------------
cp "$user/config.json" "$base/user.keep"
printf '{"schemaVersion": 1, "workflow": "gsd"}\n' > "$user/config.json"
doc
assert_eq "H-154: an invalid config is a missing item (exit 69), not a crash" 69 "$rc"
assert_contains "H-154: the item names the 0.6.0 config and its one-step fix" "$out" "config.0.6.0.json"
assert_contains "H-154: a config problem still ends in one verdict" "$out" "verdict: not ready"
cp "$base/user.keep" "$user/config.json"
rm -f "$proj/.harness/local.json"
doc
assert_eq "H-154: a plan nothing confirmed on this machine is not ready (exit 69)" 69 "$rc"
assert_contains "H-154: the item names the configuration skill" "$out" "/harness:config"
select_config "$proj"

# ---- terminal backend -----------------------------------------------------------------------------
mkdir -p "$base/noterm"
for t in claude codex gh; do ln -sf "$HO_TESTS_DIR/fake-bin/$t" "$base/noterm/$t"; done
for t in jq git bash; do ln -sf "$(command -v "$t")" "$base/noterm/$t"; done
rc=0; out=$(PATH="$base/noterm:/usr/bin:/bin:/usr/sbin:/sbin" "$h" doctor 2>&1) || rc=$?
assert_eq "H-154: no terminal backend is a missing item (exit 69)" 69 "$rc"
assert_contains "H-154: the item names the backend and how to get one" "$out" "terminal: "
assert_contains "H-154: the install step names tmux" "$out" "install tmux"

# ---- minimum versions (D68: at least what the harness or a named flow system needs) ---------------
mkdir -p "$user/runtimes"
jq '.min_version = "2.2.0"' "$HO_PLUGIN_ROOT/runtimes/claude-code.json" > "$user/runtimes/claude-code.json"
doc
assert_eq "H-154: a runtime below its minimum version is a missing item (exit 69)" 69 "$rc"
assert_contains "H-154: the item names both versions" "$out" "runtime claude-code: version 2.1.300 is below 2.2.0"
HO_FAKE_CLAUDE_VERSION=2.2.1 doc
assert_eq "H-154: a runtime at or above its minimum passes" 0 "$rc"
rm -f "$user/runtimes/claude-code.json"

# ---- remote access enough for the autonomy profile ------------------------------------------------
doc
assert_contains "H-154: a profile that pushes nothing needs no remote access" "$out" "remote access: not needed"
jq '.autonomy.profile = "draft-pr"' "$proj/.harness/config.json" > "$base/c" && mv "$base/c" "$proj/.harness/config.json"
select_config "$proj"
doc
assert_eq "H-154: a pushing profile with no remote is a missing item (exit 69)" 69 "$rc"
assert_contains "H-154: the item names the profile and the remote" "$out" "remote access: profile draft-pr pushes"
git -C "$proj" remote add origin https://github.com/doc-owner/doc-repo.git
printf '{"doc-bot": "read"}\n' > "$base/gh/perms.json"
doc
assert_eq "H-154: read access is not enough for a pushing profile (exit 69)" 69 "$rc"
assert_contains "H-154: the item names the account and the repository" "$out" "doc-bot has read-only access to doc-owner/doc-repo"
printf '{"doc-bot": "write"}\n' > "$base/gh/perms.json"
# A pushing profile also merges each ticket, and every merge needs a gate (#340).
cp "$user/config.json" "$base/u.keep"
jq '.gate = {use: "t", list: {t: {command: "true"}}}' "$base/u.keep" > "$user/config.json"
doc
cp "$base/u.keep" "$user/config.json"
assert_eq "H-154: write access is enough for a pushing profile" 0 "$rc"
assert_contains "H-154: it names the access it found" "$out" "remote access: write (doc-bot on doc-owner/doc-repo)"
assert_contains "F18 of home#253: a note names the answer verb for a person on the harness's account" "$out" \
  "note: tickets: the harness posts as doc-bot; a comment a person writes as doc-bot counts as the harness's own"
jq '.autonomy.profile = "safe"' "$proj/.harness/config.json" > "$base/c" && mv "$base/c" "$proj/.harness/config.json"
select_config "$proj"

# ---- the account whose limits are read is the account the role launches under ---------------------
long=acct-$(printf 'a%.0s' $(seq 1 40))
jq --arg l "$long" '.accounts = {list: {($l): {normal_login: true}}, roles: {worker: $l}}' "$base/user.keep" > "$user/config.json"
doc
assert_eq "H-154: a role whose limits would be read under another account is a missing item (exit 69)" 69 "$rc"
assert_contains "H-154: the item names the role and the account" "$out" "limits: role worker launches under account $long"
# H-154: each account the plan uses: the main runtime's login under the orchestrator's own account.
jq '.accounts = {list: {main: {normal_login: true}}, roles: {default: "main"}}' "$base/user.keep" > "$user/config.json"
doc
assert_eq "H-154: a worker on the normal login (normal_login: true) passes the start check" "0 ready" "$rc $(printf '%s\n' "$out" | sed -n 's/^verdict: \(ready\)$/\1/p')"
mkdir -p "$base/cc2"; : > "$base/cc2/fake-logged-out"
jq --arg d "$base/cc2" '.accounts = {list: {main: {normal_login: true}, other: {env_command: ("echo CLAUDE_CONFIG_DIR=" + $d)}}, roles: {default: "main", orchestrator: "other"}}' "$base/user.keep" > "$user/config.json"
doc
assert_eq "H-154: a role's own account that is logged out is a missing item (exit 69)" 69 "$rc"
assert_contains "H-154: the item names the role, its account and the runtime" "$out" "role orchestrator (account other): runtime claude-code: not logged in"
# H-154: with no user config, the project config's role accounts are still checked (an absent
# optional file must not hide them).
rm -f "$user/config.json"
jq '.accounts = {roles: {orchestrator: "no-such-account"}}' "$proj/.harness/config.json" > "$base/c" && mv "$base/c" "$proj/.harness/config.json"
select_config "$proj"
doc
assert_eq "H-154: no user config, a project role on an undefined account is a missing item (exit 69)" 69 "$rc"
assert_contains "H-154: no user config, the item names the role" "$out" "account of role orchestrator:"
jq 'del(.accounts)' "$proj/.harness/config.json" > "$base/c" && mv "$base/c" "$proj/.harness/config.json"
select_config "$proj"
cp "$base/user.keep" "$user/config.json"
# H-154 scenario "Limits cannot be read": a note, never a stop (H-111).
jq 'del(.status_line)' "$HO_PLUGIN_ROOT/runtimes/claude-code.json" > "$user/runtimes/claude-code.json"
doc
assert_eq "H-111: limits that cannot be read do not stop (exit 0)" 0 "$rc"
assert_contains "H-111: limits that cannot be read are a note" "$out" "note: limits: the limits of runtime claude-code sessions cannot be read"
rm -f "$user/runtimes/claude-code.json"

# ---- H-154 scenarios 1 and 2: GSD on both runtimes, same version and different versions ----------
# A project flow that keeps the GSD system data (flow copy would make it an own flow) and runs
# its code review on codex.
mkdir -p "$proj/.harness/flows"
cp -R "$HO_PLUGIN_ROOT/flows/gsd" "$proj/.harness/flows/g2"
f="$proj/.harness/flows/g2/flow.json"
jq '.name = "g2" | (.steps[] | select(.id == "code-review")) += {runtime: "codex"}' "$f" > "$f.t" && mv "$f.t" "$f"
for s in $(jq -r '.system.skills[]' "$f"); do
  mkdir -p "$base/cc/skills/$s" "$base/cx/skills/$s"
  printf -- '---\nname: %s\n---\n' "$s" > "$base/cc/skills/$s/SKILL.md"; cp "$base/cc/skills/$s/SKILL.md" "$base/cx/skills/$s/SKILL.md"
done
mkdir -p "$base/cc/agents" "$base/cx/agents" "$base/cc/get-shit-done" "$base/cx/get-shit-done"
for a in $(jq -r '.system.agents[]' "$f"); do : > "$base/cc/agents/$a.md"; : > "$base/cx/agents/$a.toml"; done
echo 1.30.0 > "$base/cc/get-shit-done/VERSION"; echo 1.30.0 > "$base/cx/get-shit-done/VERSION"
jq '.flow.use = "g2"' "$proj/.harness/config.json" > "$base/c" && mv "$base/c" "$proj/.harness/config.json"
select_config "$proj"
doc
assert_eq "H-154: GSD on both runtimes at the same version: ready (exit 0)" 0 "$rc"
assert_contains "H-154: GSD on both runtimes at the same version: verdict ready" "$out" "verdict: ready"
assert_eq "H-154: the same version gives no note" "" "$(printf '%s\n' "$out" | grep -iE '^(- )?note\b|notes?:' || true)"
echo 1.28.0 > "$base/cx/get-shit-done/VERSION"
doc
assert_eq "H-154: GSD versions differ: still ready (exit 0)" 0 "$rc"
assert_contains "H-154: GSD versions differ: ready with notes" "$out" "verdict: ready with notes"
assert_contains "H-154: the note names the older runtime" "$out" "codex has the older version 1.28.0"
assert_contains "H-154: the note gives the update step" "$out" "npx @opengsd/gsd-core"
echo dev > "$base/cx/get-shit-done/VERSION"
doc
assert_eq "H-154: a flow system version file with no number still ends in a verdict (exit 0)" 0 "$rc"
assert_contains "H-154: that runtime's flow system version is not listed" "$out" "versions: claude-code=2.1.300 codex=unknown flow-system@claude-code=1.30.0"
echo 1.30.0 > "$base/cx/get-shit-done/VERSION"
# D68: the version a named flow system needs, from its system data.
cp "$f" "$base/g2.keep"
jq '.system.min_versions = {"claude-code": "2.5.0"}' "$base/g2.keep" > "$f"
doc
assert_eq "H-154: a runtime below the flow system's minimum is a missing item (exit 69)" 69 "$rc"
assert_contains "H-154: the item names the flow's minimum" "$out" "runtime claude-code: version 2.1.300 is below 2.5.0"
# A flow file can name version files only under the runtime's own folder (D61: repository data).
assert_exit "H-154: a flow with system.version_paths and system.min_versions passes the flow check" 0 "$h" flow check g2
jq '.system.version_paths = ["/etc/hosts"]' "$base/g2.keep" > "$f"
rc=0; err=$("$h" flow check g2 2>&1) || rc=$?
assert_eq "D61: a flow's version file outside the runtime folder is refused (exit 78)" 78 "$rc"
assert_contains "D61: the refusal names system.version_paths" "$err" "system.version_paths must list paths under {config_dir}/ or {home}/"
jq '.system.min_versions = {"claude-code": "new"}' "$base/g2.keep" > "$f"
rc=0; err=$("$h" flow check g2 2>&1) || rc=$?
assert_contains "H-154: a minimum that is not a version is refused by name" "$rc $err" "78 "
assert_contains "H-154: that refusal names system.min_versions" "$err" "system.min_versions must map runtime names to versions"
cp "$base/g2.keep" "$f"
jq '.flow.use = "basic"' "$proj/.harness/config.json" > "$base/c" && mv "$base/c" "$proj/.harness/config.json"
select_config "$proj"

# ---- H-151 (D73): a version change since the last run start is one note; no stored machine state --
doc
assert_contains "H-151: doctor prints the versions it found" "$out" "versions: claude-code=2.1.300"
mkdir -p "$proj/.harness/runs/20260101-000000-aaaa"
printf '{"schemaVersion": 2}\n' > "$proj/.harness/runs/20260101-000000-aaaa/run.json"
printf '{"kind":"versions","versions":"claude-code=2.1.300"}\n' > "$proj/.harness/runs/20260101-000000-aaaa/ledger.jsonl"
doc
assert_eq "H-151: no version change since the last run start: no note" "" "$(printf '%s\n' "$out" | grep -iE '^(- )?note\b|notes?:' || true)"
HO_FAKE_CLAUDE_VERSION=2.1.301 doc
assert_eq "H-151: a version change that passes does not stop (exit 0)" 0 "$rc"
assert_contains "H-151: the change is one note with both versions" "$out" "note: runtime claude-code: version 2.1.300 at the last run start, 2.1.301 now"
assert_eq "H-151: the change is one line" 1 "$(printf '%s\n' "$out" | grep -c 'at the last run start' || true)"
rm -rf "$proj/.harness/runs"

# ---- the setup's form: an unsaved plan in a project with no harness config ------------------------
fresh="$base/fresh"; mkdir -p "$fresh"; git -C "$fresh" init -q -b main
before=$(cd "$base" && find fresh -type f -not -path '*/.git/*' | wc -l | tr -d ' ')
rc=0; out=$(cd "$fresh" && env -u HO_PROJECT_DIR "$h" doctor --flow basic --runtime claude-code --profile safe 2>&1) || rc=$?
assert_eq "H-154 (D74): the setup checks an unsaved plan (exit 0)" 0 "$rc"
assert_contains "H-154 (D74): the plan check gives a verdict" "$out" "verdict: ready"
assert_eq "H-154 (D74): the plan check writes no file in the new project" "$before 0" \
  "$(cd "$base" && find fresh -type f -not -path '*/.git/*' | wc -l | tr -d ' ') $(ls -d "$fresh/.harness" 2>/dev/null | wc -l | tr -d ' ')"
rc=0; out=$(cd "$fresh" && env -u HO_PROJECT_DIR "$h" doctor --flow basic --runtime claude-code --profile draft-pr 2>&1) || rc=$?
assert_contains "H-152: the plan check reports the remote access the autonomy question needs" "$out" "remote access: "
assert_exit "H-154: an unknown option is a usage error (exit 64)" 64 "$h" doctor --nope

# ---- H-152 (D74): /harness:config is the short, scan-first setup and ends with the readiness check --
# The question cap and the order are prompt text that no tool enforces; the setup evaluation (H-153,
# tests/setup-eval) checks the behaviour. These lines keep the rules the evaluation relies on.
cfg=$(cat "$HO_PLUGIN_ROOT/commands/config.md")
assert_contains "H-152: the setup asks the fewest questions" "$cfg" "**The fewest questions.**"
assert_contains "H-175: the quick setup takes two questions" "$cfg" "the quick setup takes two (\`Setup\` and \`Save\`)"
assert_contains "H-175: the detailed setup takes at most six questions" "$cfg" "the detailed setup takes at most six"
assert_contains "H-176: a committed profile takes one question" "$cfg" "A committed profile takes one question"
assert_contains "H-175: detection runs only after the person's yes" "$cfg" "Detection (step 3) runs only after the person chose a setup that includes it"
assert_contains "H-175: the detection is the read-only engine command" "$cfg" "\`config detect\`"
assert_contains "H-175: model reading goes to the low-cost role, named by role" "$cfg" "low-cost model role (\`checker\`"
assert_contains "H-175: a tracker sign never becomes a setting" "$cfg" "never write \`tickets.source\` or \`tickets.repo\` from a sign"
assert_contains "H-176: the committed config is the first option" "$cfg" '"Use the committed config <name> (Recommended)"'
assert_contains "H-175: the setup can run without detection" "$cfg" '"Detailed setup without detection"'
assert_contains "H-152: the setup reads only small files before the first question" "$cfg" "## 1. Before the first question (small reads)"
assert_contains "H-152: every question has a recommended first option" "$cfg" 'The first option is the recommended one, marked "(Recommended)"'
assert_contains "H-152: nothing is written or installed before the last yes" "$cfg" "Write nothing and install nothing before the person's yes** to the \`Save\` question"
assert_contains "H-152: the offers are choices in the final save question" "$cfg" "Each offer below is a choice in this question"
assert_contains "H-152: the 0.6.0 move waits for the final save" "$cfg" "the move is part of the Save question"
assert_contains "H-152: what the machine shows is not asked" "$cfg" "ask neither about the account nor about the terminal"
assert_contains "H-154 (D74): the setup checks the chosen plan before the save question" "$cfg" 'doctor --flow <flow> --runtime <main runtime> --profile <profile>'
assert_contains "H-154: the setup ends with the readiness verdict" "$cfg" "end with the readiness check: run \`doctor\`"
assert_eq "H-152: the setup uses only the six fixed question headers" "Autonomy Flow Runtime Save Setup Thresholds" \
  "$(printf '%s\n' "$cfg" | sed -n 's/^- \*\*Fixed headers\.\*\* .*topic only: \(.*\)\. Skip .*/\1/p' | tr -d '`,' | tr ' ' '\n' | grep -v '^and$' | grep . | sort | tr '\n' ' ' | sed 's/ $//')"
