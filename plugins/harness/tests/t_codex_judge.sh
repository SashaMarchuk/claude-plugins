: "${HO_TESTS_DIR:?start this file with tests/run.sh t_codex_judge.sh}"
# home#186 A1, D1, D2, D3: the readiness judge on Codex. It runs codex exec from an empty folder
# outside git, so the shipped profile passes --skip-git-repo-check; Codex has no no-tools mode
# (second review of PR #192), so it runs with sandbox.reduced-tools (read-only sandbox, no user
# config, no rules, the shell, exec, apps, helpers and web search switched off), the ticket gets
# the D65 note, and a secret-like item of its output is never posted; it runs on the checker
# role's model and effort; and when a judge run fails, the last line of its error output is kept
# in the ledger. The fake codex refuses a folder outside git as the real CLI does.
. "$HO_TESTS_DIR/intake-setup.sh"
export HO_FAKE_CODEX_LOG="$base/codex.log"

# Claude Code passes no effort, so an effort in its role entry is data only, as before: even one
# that is not a plain word changes nothing in a Claude Code tick.
jq '.models.roles.checker["claude-code"] = {"model": "haiku", "effort": "NOT A WORD"}' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
t0=$(ticket "Claude judge with a bad effort")
label alice "$t0" ready
rc=0; out=$(tick 2>&1) || rc=$?
assert_eq "home#186 D1: a Claude Code tick ignores the role's effort (exit 0)" 0 "$rc"
assert_contains "home#186 D1: the Claude Code judge still runs and the ticket starts" "$out" "start $t0"
jq 'del(.models.roles)' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"

jq '.runtime.main = "codex"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
judge_args() { grep '^exec	' "$HO_FAKE_CODEX_LOG" | tail -n 1; }

t1=$(ticket "Codex judge")
label alice "$t1" ready
out=$(HO_FAKE_CODEX_STDOUT='{"ready": true, "questions": []}' tick 2>&1)
assert_contains "home#186 A1: the Codex judge runs outside git and gives a verdict" "$out" "start $t1"
args=$(judge_args)
assert_contains "home#186 A1: codex exec gets --skip-git-repo-check" "$args" "exec	--skip-git-repo-check	"
assert_contains "home#186 D3: the judge runs in the read-only sandbox without the user config and rules" "$args" "--sandbox	read-only	--ignore-user-config	--ignore-rules	"
for f in shell_tool unified_exec code_mode_host apps plugins multi_agent; do
  assert_contains "PR #192 (second review): the judge runs with Codex feature $f off" "$args" "--disable	$f	"
done
assert_contains "PR #192 (second review): the judge runs with web search off" "$args" "-c	web_search=\"disabled\"	"
assert_contains "home#186 D1: the judge runs at the checker role's effort" "$args" "-c	model_reasoning_effort=\"$(jq -r '.roles.checker.codex.effort' "$HO_PLUGIN_ROOT/models.json")\""
assert_eq "home#186 D1: the checker role maps to default on Codex, so no model flag" "" "$(printf '%s' "$args" | tr '\t' '\n' | grep -x -- -m || true)"
assert_eq "M6: the run without the tool limit is no ticket comment" "0" \
  "$(jq '[.comments[].body | select(test("tool limit"))] | length' "$HO_FAKE_GH_DIR/issues/$t1.json")"
assert_eq "M6: it is one ledger line instead" "codex" \
  "$(jq -rs --arg t "$t1" '[.[] | select(.kind == "readiness-no-tool-limit" and .ticket == $t)] | last | .runtime' "$run/ledger.jsonl")"
assert_contains "M6: run status counts it" "$(HO_SESSION_NAME= "$h" run status "$run" 2>/dev/null)" "readiness check(s) ran without the tool limit"
assert_eq "PR #192 (second review): the shipped Codex profile has no sandbox.no-tools" "null" "$(jq -c '.sandbox["no-tools"]' "$HO_PLUGIN_ROOT/runtimes/codex.json")"

# Second review of PR #192: the judge's output passes the secret filter before it is posted. A
# secret-like question, assumption or brief is dropped whole; one ledger line counts it.
t1s=$(ticket "Codex judge leaks")
label alice "$t1s" ready
leak=$(jq -cn --arg h "$HOME" '{ready: false, questions: [
  "Which login page is meant?",
  "Is this the key: ghp_AbCdEfGhIjKlMnOpQrStUvWxYz0123456789?",  # mb-allow-leak: fake secret for the redaction test
  "The file \($h)/.zshenv says what?",
  "Should it read ~/.codex/auth.json?",
  "Is Zx8kQ2mN7pL4vR9tY3wB6cJ1 the value?",
  "Is AKIAIOSFODNN7EXAMPLE the account?",  # mb-allow-leak: fake secret for the redaction test
  "Is k3j9x2m8q7w4z1v6b5n0p2r8 the value?",
  "Is 550e8400-e29b-41d4-a716-446655440000 the id?"], brief: ""}')
out=$(HO_FAKE_CODEX_STDOUT="$leak" tick 2>&1)
body=$(jq -r '[.comments[].body] | join("\n")' "$HO_FAKE_GH_DIR/issues/$t1s.json")
assert_contains "PR #192 (second review): a plain question still reaches the ticket" "$body" "Which login page is meant?"
for bad in ghp_AbCd .zshenv auth.json Zx8kQ2mN AKIAIOSF k3j9x2m8 550e8400; do
  assert_eq "PR #192 (second review): a secret-like question ($bad) is not posted" "0" "$(printf '%s' "$body" | grep -c "$bad" || true)"
done
assert_eq "PR #192 (second review): one ledger line counts the withheld questions, without their text" "7" \
  "$(jq -rs --arg t "$t1s" '[.[] | select(.kind == "readiness-withheld" and .ticket == $t)] | last | .questions' "$run/ledger.jsonl")"
assert_eq "PR #192 (second review): the withheld text is not in the ledger" "0" "$(grep -c 'ghp_AbCd\|Zx8kQ2mN' "$run/ledger.jsonl" || true)"
assert_eq "home#231: the ledger names the kinds of rule that fired, never the text" "home-path,token-shape,unknown-word" \
  "$(jq -rs --arg t "$t1s" '[.[] | select(.kind == "readiness-withheld" and .ticket == $t)] | last | .kinds' "$run/ledger.jsonl")"
t1b=$(ticket "Codex judge brief leak 9f86d081884c7d659a2feaf0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08")
label alice "$t1b" ready
out=$(HO_FAKE_CODEX_STDOUT="$(jq -cn '{ready: true, questions: [], brief: "## Outcome\nFix it.\n## Checks\nCommit 9f86d081884c7d659a2feaf0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08 builds."}')" tick 2>&1)
assert_contains "PR #192 (second review): a hash that the ticket itself names does not drop the brief" \
  "$(jq -r '[.comments[].body] | join("\n")' "$HO_FAKE_GH_DIR/issues/$t1b.json")" "Fix it."
t1c=$(ticket "Codex judge brief secret")
label alice "$t1c" ready
out=$(HO_FAKE_CODEX_STDOUT="$(jq -cn '{ready: true, questions: [], brief: "## Outcome\nFix it.\n## Checks\nUse token: sk-proj-abcdEFGH1234ijklMNOP5678 there."}')" tick 2>&1)  # mb-allow-leak: fake secret for the redaction test gitleaks:allow
assert_eq "PR #192 (second review): a brief with a secret-like line is dropped whole" "0" \
  "$(jq -r '[.comments[].body] | join("\n")' "$HO_FAKE_GH_DIR/issues/$t1c.json" | grep -c 'sk-proj\|Fix it' || true)"
assert_contains "PR #192 (second review): a ticket whose brief was dropped still starts" "$out" "start $t1c"
assert_eq "PR #192 (second review): the withheld brief is counted" "1" \
  "$(jq -rs --arg t "$t1c" '[.[] | select(.kind == "readiness-withheld" and .ticket == $t)] | last | .brief' "$run/ledger.jsonl")"

# Second review of PR #192: only the feature switches the installed Codex lists are passed (an
# unknown --disable name stops codex exec). The list is read once per run and kept in the run
# folder. A missing required switch (the shell, the exec tool) takes no ticket: the ticket stays
# ready, and one owner action names the switch.
feats_calls() { grep -c '^features	list$' "$HO_FAKE_CODEX_LOG" || true; }
assert_eq "PR #192 (second review): the feature list was read once in this run" "1" "$(feats_calls)"
assert_contains "PR #192 (second review): the feature list is kept in the run folder" "$(cat "$run/runtime-features/codex.txt")" "shell_tool"
rm -f "$run/runtime-features/codex.txt"
t1f=$(ticket "Codex judge, a Codex without apps")
label alice "$t1f" ready
out=$(HO_FAKE_CODEX_FEATURES="shell_tool unified_exec code_mode_host plugins multi_agent hooks" HO_FAKE_CODEX_STDOUT='{"ready": true, "questions": []}' tick 2>&1)
assert_contains "PR #192 (second review): a Codex that lacks an optional feature name still judges" "$out" "start $t1f"
args=$(judge_args)
assert_eq "PR #192 (second review): a feature name the installed Codex lacks is not passed" "" "$(printf '%s' "$args" | grep -o 'disable	apps	' || true)"
assert_contains "PR #192 (second review): a listed feature is still switched off" "$args" "--disable	shell_tool	"
rm -f "$run/runtime-features/codex.txt"
t1m=$(ticket "Codex judge, a Codex without the shell switch")
label alice "$t1m" ready
n_exec=$(grep -c '^exec	' "$HO_FAKE_CODEX_LOG" || true)
out=$(HO_FAKE_CODEX_FEATURES="unified_exec code_mode_host apps" tick 2>&1)
assert_contains "PR #192 (second review): a missing required switch takes no ticket and says which" "$out" "features-missing shell_tool"
assert_eq "PR #192 (second review): no judge runs without the required switch" "$n_exec" "$(grep -c '^exec	' "$HO_FAKE_CODEX_LOG" || true)"
assert_eq "PR #192 (second review): the ticket stays ready" '["harness:ready"]' "$(labels "$t1m")"
oa() { jq -s '[.[] | select(.kind == "owner-action" and .title == "runtime tool switches missing")]' "$run/ledger.jsonl"; }
assert_eq "PR #192 (second review): one owner action names the missing switch" "1 shell_tool" "$(oa | jq -r 'length as $n | "\($n) \(.[0].missing)"')"
out=$(HO_FAKE_CODEX_FEATURES="unified_exec code_mode_host apps" tick 2>&1)
assert_eq "PR #192 (second review): a second tick writes no second owner action" "1" "$(oa | jq length)"
rm -f "$run/runtime-features/codex.txt"
out=$(HO_FAKE_CODEX_STDOUT='{"ready": true, "questions": []}' tick 2>&1)
assert_contains "PR #192 (second review): with the switch back the ticket is taken" "$out" "start $t1m"
assert_eq "PR #192 (second review): and the owner action is resolved" "owner-action-resolved" \
  "$(jq -rs '[.[] | select(.title == "runtime tool switches missing")] | last | .kind' "$run/ledger.jsonl")"
rm -f "$run/runtime-features/codex.txt"
t1u=$(ticket "Codex judge, a feature list that fails")
label alice "$t1u" ready
out=$(HO_FAKE_CODEX_FEATURES_EXIT=1 tick 2>&1 || true)
assert_contains "PR #192 (second review): a feature list that cannot be read takes no ticket" "$out" "features-missing shell_tool unified_exec code_mode_host"
assert_eq "PR #192 (second review): a failed read is not kept" "no" "$([ -e "$run/runtime-features/codex.txt" ] && echo yes || echo no)"
out=$(HO_FAKE_CODEX_STDOUT='{"ready": true, "questions": []}' tick 2>&1)
assert_contains "PR #192 (second review): the next good read takes the ticket" "$out" "start $t1u"

# D2: the judge takes the model flag from noninteractive.model, as the path vote does.
mkdir -p "$user/runtimes"
jq '.noninteractive.model = ["--model", "{model}"]' "$HO_PLUGIN_ROOT/runtimes/codex.json" > "$user/runtimes/codex.json"
jq '.models.roles.checker.codex = {"model": "small-one", "effort": "minimal"}' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
t2=$(ticket "Codex judge model")
label alice "$t2" ready
out=$(HO_FAKE_CODEX_STDOUT='{"ready": true, "questions": []}' tick 2>&1)
args=$(judge_args)
assert_contains "home#186 D2: the judge's model flag comes from noninteractive.model" "$args" "--model	small-one	"
assert_contains "home#186 D1: an effort set in the user config's role reaches the judge" "$args" "model_reasoning_effort=\"minimal\""

# A user entry with no effort passes none; one that is not a plain word stops the tick (78).
jq '.models.roles.checker.codex = {"model": "small-one"}' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
t3=$(ticket "Codex judge no effort")
label alice "$t3" ready
out=$(HO_FAKE_CODEX_STDOUT='{"ready": true, "questions": []}' tick 2>&1)
assert_eq "home#186 D1: a user role entry without an effort passes no effort" "" "$(judge_args | grep -o model_reasoning_effort || true)"
jq '.models.roles.checker.codex = {"model": "small-one", "effort": "high\" -c x=1"}' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
t4=$(ticket "Codex judge bad effort")
label alice "$t4" ready
rc=0; tick >/dev/null 2>"$base/err4" || rc=$?
assert_eq "home#186 D1: an effort that is not one lowercase word stops the tick (exit 78)" 78 "$rc"
assert_contains "home#186 D1: the stop names the role" "$(cat "$base/err4")" "effort of role checker"
jq 'del(.models.roles)' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"

# A1: a profile without --skip-git-repo-check fails outside git; the cause is in the ledger.
jq '.noninteractive.argv = ["exec"]' "$HO_PLUGIN_ROOT/runtimes/codex.json" > "$user/runtimes/codex.json"
t5=$(ticket "Codex judge refused")
label alice "$t5" ready
out=$(HO_FAKE_CODEX_STDOUT='{"ready": true, "questions": []}' tick 2>&1)
assert_contains "home#186 A1: a refused judge does not start the ticket" "$out" "blocked $t5"
err=$(jq -r --arg t "$t5" 'select(.kind == "readiness-retry" and .ticket == $t) | .error' "$run/ledger.jsonl")
assert_contains "home#186 A1: the retry line names the exit" "$err" "exit 1"
assert_contains "home#186 A1: the retry line keeps the last line of the judge's error output" "$err" "Not inside a trusted directory"
assert_contains "home#186 A1: the readiness line keeps it too" \
  "$(jq -r --arg t "$t5" 'select(.kind == "readiness" and .ticket == $t) | .error' "$run/ledger.jsonl")" "--skip-git-repo-check was not specified"
rm -f "$user/runtimes/codex.json"

# A1: only the last line is kept, cleaned: no home path, no address, at most 200 characters.
t6=$(ticket "Codex judge noisy")
label alice "$t6" ready
long=$(printf 'y%.0s' $(seq 1 300))
out=$(HO_FAKE_CODEX_EXIT=1 HO_FAKE_CODEX_STDERR="ticket text that must not be kept
ERROR: failed for someone@example.com in $HOME/secret $long" tick 2>&1)
err=$(jq -r --arg t "$t6" 'select(.kind == "readiness-retry" and .ticket == $t) | .error' "$run/ledger.jsonl")
assert_eq "home#186 A1: an earlier line of the error output is not kept" "" "$(printf '%s' "$err" | grep -o 'ticket text' || true)"
assert_contains "home#186 A1: an e-mail address is removed" "$err" "ERROR: failed for [address removed] in ~/secret"
assert_eq "home#186 A1: the kept line is at most 200 characters" yes "$([ "${#err}" -le 208 ] && echo yes || echo no)"


# ---- M6 (harness-eval-rag-new#73): the harness puts the project text the ticket names into the
# judge's prompt, because the judge cannot read files. Read from git at one commit: tracked
# regular files only, never a link, never a path outside the repository.
git -C "$proj" init -q
git -C "$proj" config user.email t@example.com; git -C "$proj" config user.name t
mkdir -p "$proj/openspec/changes/add-cfg/specs/providers" "$proj/openspec/specs/core"
cat > "$proj/openspec/changes/add-cfg/specs/providers/spec.md" <<'MD'
# Providers

## ADDED Requirements

### Requirement: CFG-001 Configuration file
The system SHALL read one YAML file, zebra-config-sentence.

#### Scenario: a missing file
- **WHEN** no file exists
- **THEN** the defaults apply

### Requirement: CFG-002 Model roles
Each role SHALL name a provider, quokka-roles-sentence.

## Other
Not part of a block, yak-after-heading.
MD
printf '# Tasks\n\n## 1. Configuration\n- [ ] CFG-001 and CFG-002, tasks-walrus-line\n' > "$proj/openspec/changes/add-cfg/tasks.md"
printf '# Proposal\nWhy: proposal-otter-line\n' > "$proj/openspec/changes/add-cfg/proposal.md"
printf '### Requirement: CORE-001 Core\nThe core SHALL run offline, core-heron-line.\n' > "$proj/openspec/specs/core/spec.md"
printf 'outside-the-repo-secret\n' > "$base/outside.md"
ln -s "$base/outside.md" "$proj/docs-link.md"
printf 'untracked-file-line\n' > "$proj/untracked.md"
git -C "$proj" add openspec docs-link.md && git -C "$proj" commit -qm spec
# The tracker is the project's own repository (ho_in_ctx_bound).
git -C "$proj" remote add origin https://github.com/fake/repo.git
prompt_of() { awk -v t="$1" 'index($0, t) { f = 1 } f' "$HO_FAKE_CODEX_LOG"; }

# An id-only ticket: the requirement block reaches the prompt, without the next requirement.
t7=$(ticket "Model roles" "" "Build CFG-002.")
label alice "$t7" ready
: > "$HO_FAKE_CODEX_LOG"
out=$(HO_FAKE_CODEX_STDOUT='{"ready": true, "questions": []}' tick 2>&1)
p=$(cat "$HO_FAKE_CODEX_LOG")
assert_contains "M6: the judge prompt of an id-only ticket holds the requirement text" "$p" "quokka-roles-sentence"
assert_contains "M6: the block is fenced as project files at one commit" "$p" "BEGIN PROJECT FILES [commit $(git -C "$proj" rev-parse HEAD)]"
assert_eq "M6: the block ends at the next heading" "0" "$(printf '%s' "$p" | grep -c 'yak-after-heading' || true)"
assert_eq "M6: another requirement is not added for an id-only ticket" "0" "$(printf '%s' "$p" | grep -c 'zebra-config-sentence' || true)"
assert_contains "M6: the ticket starts" "$out" "start $t7"

# A change named by its folder: the ids' blocks first, then tasks, proposal and spec deltas.
t8=$(ticket "Configuration" "" "CFG-001 in openspec/changes/add-cfg (group 1 of its tasks.md). Also CORE-001.")
label alice "$t8" ready
: > "$HO_FAKE_CODEX_LOG"
out=$(HO_FAKE_CODEX_STDOUT='{"ready": true, "questions": []}' tick 2>&1)
p=$(cat "$HO_FAKE_CODEX_LOG")
for w in zebra-config-sentence tasks-walrus-line proposal-otter-line core-heron-line; do
  assert_contains "M6: the change's text reaches the judge ($w)" "$p" "$w"
done
order=$(printf '%s\n' "$p" | grep -n -e '^### requirement CFG-001' -e '^### openspec/changes/add-cfg/tasks.md' | cut -d: -f2 | tr '\n' ' ')
assert_eq "M6: the requirement block comes before the change files" "### requirement CFG-001 (from openspec/changes/add-cfg/specs/providers/spec.md) ### openspec/changes/add-cfg/tasks.md " "$order"

# Only tracked regular files: no link, no untracked file, no path outside the repository.
t9=$(ticket "Paths" "" "See docs-link.md, untracked.md, ../outside.md and $base/outside.md.")
label alice "$t9" ready
: > "$HO_FAKE_CODEX_LOG"
out=$(HO_FAKE_CODEX_STDOUT='{"ready": true, "questions": []}' tick 2>&1)
p=$(cat "$HO_FAKE_CODEX_LOG")
assert_contains "M6: the judge ran on that ticket" "$p" "See docs-link.md"
assert_eq "M6: a link, an untracked file or a path outside the repository is never read" "0" \
  "$(printf '%s' "$p" | grep -c -e 'outside-the-repo-secret' -e 'untracked-file-line' || true)"

# home#231: a long word the judge quotes from the project text it was given is no new secret: the
# brief that quotes it is posted. A long word from nowhere still drops it.
mkdir -p "$proj/openspec/specs/seed"
printf '### Requirement: CORE-002 Seed\nThe seed id is Qp7rT2xV9mK4nB8wZ3cL6sD1.\n' > "$proj/openspec/specs/seed/spec.md"
git -C "$proj" add openspec && git -C "$proj" commit -qm seed
t10=$(ticket "Seed" "" "Build CORE-002.")
label alice "$t10" ready
out=$(HO_FAKE_CODEX_STDOUT="$(jq -cn '{ready: true, questions: [], brief: "## Outcome\nSeed Qp7rT2xV9mK4nB8wZ3cL6sD1 is set.\n## Checks\nIt builds."}')" tick 2>&1)
assert_contains "home#231: a brief that quotes a word of the project text it was given is posted" \
  "$(jq -r '[.comments[].body] | join("\n")' "$HO_FAKE_GH_DIR/issues/$t10.json")" "Seed Qp7rT2xV9mK4nB8wZ3cL6sD1 is set."
t11=$(ticket "Seed two" "" "Build CORE-002 again.")
label alice "$t11" ready
out=$(HO_FAKE_CODEX_STDOUT="$(jq -cn '{ready: true, questions: [], brief: "## Outcome\nSeed Wm4xR8tK2pQ9vN6bZ1cJ7dL3 is set.\n## Checks\nIt builds."}')" tick 2>&1)
assert_eq "home#231: a long word from nowhere still drops the brief" "0" \
  "$(jq -r '[.comments[].body] | join("\n")' "$HO_FAKE_GH_DIR/issues/$t11.json" | grep -c 'Wm4xR8tK' || true)"

# The size cap: requirement blocks first; what does not fit is named as left out.
big=$(head -c 30000 /dev/zero | tr '\0' 'a')
printf '# Tasks\n%s\n' "$big" > "$proj/openspec/changes/add-cfg/tasks.md"
git -C "$proj" commit -qam big
t10=$(ticket "Capped" "" "CFG-002 in openspec/changes/add-cfg")
label alice "$t10" ready
: > "$HO_FAKE_CODEX_LOG"
out=$(HO_FAKE_CODEX_STDOUT='{"ready": true, "questions": []}' tick 2>&1)
p=$(cat "$HO_FAKE_CODEX_LOG")
assert_contains "M6: with the cap hit the requirement block is still there" "$p" "quokka-roles-sentence"
run_a=$(printf '%s' "$p" | tr -c 'a' '\n' | awk '{ if (length > m) m = length } END { print m + 0 }')
assert_eq "M6: a file is cut to its cap (12000 characters)" "yes" "$([ "$run_a" -gt 11000 ] && [ "$run_a" -le 12000 ] && echo yes || echo "no ($run_a)")"

# The path vote takes the same text through the intake verb "context" (lib/orch.sh).
assert_contains "M6: the context verb gives the vote the requirement text" \
  "$(printf 'Build CFG-002.\n' | "$h" intake "$run" context 2>/dev/null)" "quokka-roles-sentence"
assert_eq "M6: a ticket that names nothing gives no context" "" "$(printf 'Fix the typo.\n' | "$h" intake "$run" context 2>/dev/null)"

# Review of PR #192 (P2): a tracker that is not the project's own repository selects no files.
git -C "$proj" remote set-url origin git@github.com:other/project.git
assert_eq "PR #192: with a separate tracker the context verb gives the vote nothing" "" \
  "$(printf 'Build CFG-002.\n' | "$h" intake "$run" context 2>/dev/null)"
t11=$(ticket "Separate tracker" "" "Build CFG-002.")
label alice "$t11" ready
: > "$HO_FAKE_CODEX_LOG"
out=$(HO_FAKE_CODEX_STDOUT='{"ready": true, "questions": []}' tick 2>&1)
p=$(cat "$HO_FAKE_CODEX_LOG")
assert_contains "PR #192: the judge still runs on a separate tracker" "$p" "Build CFG-002."
assert_eq "PR #192: and its prompt holds no project file" "0" "$(printf '%s' "$p" | grep -c -e 'quokka-roles-sentence' -e 'BEGIN PROJECT FILES' || true)"
assert_eq "PR #192: one readiness-context-off line names the ticket" "1" \
  "$(jq -s --arg t "$t11" '[.[] | select(.kind == "readiness-context-off" and .ticket == $t)] | length' "$run/ledger.jsonl")"
git -C "$proj" remote set-url origin https://github.com/Fake/Repo
assert_contains "PR #192: the project's own repository (any case, no .git) selects files again" \
  "$(printf 'Build CFG-002.\n' | "$h" intake "$run" context 2>/dev/null)" "quokka-roles-sentence"
