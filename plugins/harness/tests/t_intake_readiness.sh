: "${HO_TESTS_DIR:?start this file with tests/run.sh t_intake_readiness.sh}"
# Readiness check at every pickup (H-012, H-013; D6 default content, D8 no fixed structure).
# The judge is the main runtime run without a terminal and with no tools, from its runtime profile;
# the fake claude prints the verdict set in HO_FAKE_CLAUDE_STDOUT.
. "$HO_TESTS_DIR/intake-setup.sh"
judge_calls() { grep -c '^-p	' "$HO_FAKE_CLAUDE_LOG" 2>/dev/null || true; }
verdicts() { jq -c --arg t "$1" 'select(.kind == "readiness" and .ticket == $t) | .verdict' "$run/ledger.jsonl" | tr '\n' ' '; }

# H-012 a clear free-form ticket with no headings passes and goes to work (D8).
t1=$(ticket "Free form" "" "Please make the report page export CSV. Done when the export test passes and one CSV file lands in out/.")
label alice "$t1" ready
out=$(HO_FAKE_CLAUDE_ARGS="$base/args.log" tick)
assert_contains "H-012 D8 a clear free-form ticket without headings goes to work" "$out" "start $t1"
assert_eq "H-012 the verdict is recorded in the ledger" '"ready" ' "$(verdicts "$t1")"
args=$(grep '^-p	' "$HO_FAKE_CLAUDE_LOG" | tail -1)
assert_contains "H-012 the judge runs read-only (sandbox flags from the runtime profile)" "$args" "--permission-mode	plan"
prompt=$(cat "$HO_FAKE_CLAUDE_LOG")
assert_contains "H-018 the ticket text reaches the judge inside the untrusted fence" "$prompt" "BEGIN TICKET DATA [id $t1]"
assert_eq "#340: no ticket text is in the judge's arguments, which other processes can read" "0 0" \
  "$([ -s "$base/args.log" ]; echo $?) $(grep -c 'TICKET DATA\|export CSV' "$base/args.log" || true)"
assert_contains "H-013 D6 no content set: the judge gets the default list" "$prompt" "- outcome"
assert_contains "#294: the judge names a criterion that no step can check before the merge" "$prompt" "It can be checked only after the merge, on the pull request or in the released product"
assert_contains "#294: the judge names a criterion that contradicts another text" "$prompt" "It contradicts another criterion, or a requirement in the ticket or in the files after it"
assert_contains "H-013 D6 the default list holds the done-check" "$prompt" "- done-check"

# H-012 a hand-set label on a thin ticket: the check runs, and the ticket does not go to work.
t2=$(ticket "Thin" "" "fix it")
label alice "$t2" ready
n0=$(judge_calls)
out=$(HO_FAKE_CLAUDE_STDOUT='{"ready": false, "questions": ["Which page should change?", "How do we tell it is done?"]}' tick)
assert_eq "H-012 the readiness check ran at the pickup of a hand-labelled ticket" "$((n0 + 1))" "$(judge_calls)"
assert_contains "H-012 a thin ticket does not go to work" "$out" "blocked $t2"
assert_eq "H-012 the not-ready verdict is recorded in the ledger" '"not-ready" ' "$(verdicts "$t2")"
assert_eq "H-012 H-030 the thin ticket carries only blocked" '["harness:blocked"]' "$(labels "$t2")"
q=$(jq -r '.comments[-1].body' "$HO_FAKE_GH_DIR/issues/$t2.json")
assert_contains "H-012 H-032 the open questions are on the ticket, numbered (1)" "$q" "1. Which page should change?"
assert_contains "H-012 H-032 the open questions are on the ticket, numbered (2)" "$q" "2. How do we tell it is done?"

# H-012 every pickup, again after a writer relabels it: a second check and a second verdict.
label alice "$t2" ready
out=$(tick)
assert_contains "H-012 the relabelled ticket is checked again and goes to work" "$out" "start $t2"
assert_eq "H-012 each pickup records its own verdict" '"not-ready" "ready" ' "$(verdicts "$t2")"

# An unreadable or failed verdict is unknown, never ready: the ticket does not start.
t3=$(ticket "Judge fails")
label alice "$t3" ready
n0=$(judge_calls)
out=$(HO_FAKE_CLAUDE_STDOUT='I think it is fine' tick)
assert_eq "H-012 an unparsable verdict does not start the ticket" "" "$(printf '%s' "$out" | grep "start $t3" || true)"
assert_eq "H-012 the unparsable verdict is recorded as unknown" '"unknown" ' "$(verdicts "$t3")"
# Item G (build lead decision under D37): an unknown verdict gets one retry of the judge; still
# unknown, the ticket goes to blocked (not needs-review, which D37-INTAKE-5 keeps for write
# access) with one comment and one owner-action line.
assert_eq "G: an unknown verdict runs the judge once more (two runs)" "$((n0 + 2))" "$(judge_calls)"
assert_eq "G: the retry is recorded in the ledger once" "1" "$(jq -c --arg t "$t3" 'select(.kind == "readiness-retry" and .ticket == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
assert_contains "G: unknown twice prints blocked" "$out" "blocked $t3"
assert_eq "G: unknown twice moves the ticket to blocked, not needs-review" '["harness:blocked"]' "$(labels "$t3")"
assert_eq "G: one ticket comment says the check gave no answer twice" "1" \
  "$(jq '[.comments[].body | select(test("gave no answer twice"))] | length' "$HO_FAKE_GH_DIR/issues/$t3.json")"
assert_contains "G: the comment says the ticket waits for a person" "$(jq -r '.comments[-1].body' "$HO_FAKE_GH_DIR/issues/$t3.json")" "waits for a person"
assert_eq "G: one owner-action line names the ticket" "1" \
  "$(jq -c --arg t "ticket $t3: the readiness check gave no answer twice" 'select(.kind == "owner-action" and .title == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
# G: a retry that gives a verdict counts as usual.
mkdir -p "$base/flaky"
real=$(command -v claude)
cat > "$base/flaky/claude" <<SH
#!/bin/bash
for a in "\$@"; do
  if [ "\$a" = -p ]; then
    if [ ! -f "$base/flaky/once" ]; then : > "$base/flaky/once"; export HO_FAKE_CLAUDE_STDOUT='no verdict here'
    else export HO_FAKE_CLAUDE_STDOUT='{"ready": true, "questions": []}'; fi
  fi
done
exec "$real" "\$@"
SH
chmod +x "$base/flaky/claude"
t3b=$(ticket "Judge answers on the retry" "" "Please make the report page export CSV. Done when the export test passes.")
label alice "$t3b" ready
out=$(PATH="$base/flaky:$PATH" tick)
assert_contains "G: a retry that gives a ready verdict starts the ticket" "$out" "start $t3b"
assert_eq "G: the final verdict is recorded once" '"ready" ' "$(verdicts "$t3b")"
t4=$(ticket "Judge exits 1")
label alice "$t4" ready
out=$(HO_FAKE_CLAUDE_EXIT=1 tick)
assert_eq "H-012 a judge that exits non-zero does not start the ticket" "" "$(printf '%s' "$out" | grep "start $t4" || true)"
assert_eq "H-012 the failed judge is recorded as unknown" '"unknown" ' "$(verdicts "$t4")"
t5=$(ticket "Ready with questions")
label alice "$t5" ready
out=$(HO_FAKE_CLAUDE_STDOUT='{"ready": true, "questions": ["Which colour?"]}' tick)
assert_eq "H-012 ready with an open human question is not ready" "" "$(printf '%s' "$out" | grep "start $t5" || true)"
t6=$(ticket "Ready as text")
label alice "$t6" ready
out=$(HO_FAKE_CLAUDE_STDOUT='{"ready": "true", "questions": []}' tick)
assert_eq "H-012 ready given as text is not a verdict" "" "$(printf '%s' "$out" | grep "start $t6" || true)"

# H-013 a project lists its own required content: the judge uses that list.
jq '.tickets.required_content = ["outcome", "a rollback plan"]' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
: > "$HO_FAKE_CLAUDE_LOG"
t7=$(ticket "Own content")
label alice "$t7" ready
tick >/dev/null
prompt=$(cat "$HO_FAKE_CLAUDE_LOG")
assert_contains "H-013 the project's own required content reaches the judge" "$prompt" "- a rollback plan"
assert_eq "H-013 the default list is replaced, not extended" "" "$(printf '%s\n' "$prompt" | grep -x -- '- done-check' || true)"
jq '.tickets.required_content = "outcome"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
t8=$(ticket "Bad content setting")
label alice "$t8" ready
assert_exit "H-013 required content that is not a list of text is refused (exit 78)" 78 "$h" intake "$run" tick

# The judge runs past tickets.readiness_timeout_seconds: it is stopped, and the verdict is unknown.
jq '.tickets.required_content = null | .tickets.readiness_timeout_seconds = 10' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
age_poll
"$h" intake "$run" tick >/dev/null 2>&1 || true
t9=$(ticket "Slow judge")
label alice "$t9" ready
start=$(date +%s)
out=$(HO_FAKE_CLAUDE_HOLD=ignore HO_FAKE_CLAUDE_HOLD_MAX=120 tick 2>/dev/null)
el=$(( $(date +%s) - start ))
assert_eq "H-012 G a judge past the time limit is stopped within the limit (twice, with the retry) plus a margin" "yes" "$([ "$el" -le 45 ] && echo yes || echo "no (${el}s)")"
assert_eq "H-012 a timed-out judge gives the verdict unknown" '"unknown" ' "$(verdicts "$t9")"
assert_eq "H-012 a timed-out judge does not start the ticket" "" "$(printf '%s' "$out" | grep "start $t9" || true)"
jq '.tickets.readiness_timeout_seconds = 5' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
assert_exit "H-012 a judge time limit below 10 seconds is refused" 78 "$h" intake "$run" tick

# H-012 H-018 security: ticket text is untrusted, so the judge has nothing to read with. It runs
# with no tools (the runtime profile's sandbox.no-tools flags), from an empty folder outside the
# project, and what it returns is bounded before it reaches the ticket: at most 10 questions of
# at most 300 characters each.
jq '.tickets.readiness_timeout_seconds = 300' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
t10=$(ticket "Isolated judge")
label alice "$t10" ready
: > "$HO_FAKE_CLAUDE_LOG"
out=$(HO_FAKE_CLAUDE_SHOW_ENV=PWD tick)
args=$(grep '^-p	' "$HO_FAKE_CLAUDE_LOG" | tail -1)
assert_contains "H-018 the judge gets no built-in tools" "$args" "--tools		"
assert_contains "H-018 the judge loads no MCP server" "$args" "--strict-mcp-config"
assert_contains "H-018 the judge loads no skill or command" "$args" "--disable-slash-commands"
jcwd=$(sed -n 's/^env PWD=//p' "$HO_FAKE_CLAUDE_LOG" | tail -1)
assert_eq "H-018 the judge does not run in the project folder" "no" "$(case $jcwd in ("$proj" | "$proj"/*) echo yes ;; (*) echo no ;; esac)"
assert_eq "H-018 the judge runs from a folder that is gone afterwards" "no" "$([ -n "$jcwd" ] && [ -e "$jcwd" ] && echo yes || echo no)"
long=$(printf 'x%.0s' $(seq 1 400))
many=$(jq -cn --arg l "$long" '{ready: false, questions: ([$l] + [range(1; 15) | "Question \(.)?"])}')
t11=$(ticket "Many long questions")
label alice "$t11" ready
out=$(HO_FAKE_CLAUDE_STDOUT="$many" tick)
q=$(jq -r '.comments[-1].body' "$HO_FAKE_GH_DIR/issues/$t11.json")
assert_contains "H-032 the judge's questions still reach the ticket" "$q" "2. Question 1?"
assert_eq "H-018 at most 10 questions of the judge are posted" "" "$(printf '%s\n' "$q" | grep -E '^11\. ' || true)"
assert_eq "H-018 a question of the judge is cut to 300 characters" "300" "$(printf '%s\n' "$q" | sed -n 's/^1\. //p' | tr -d '\n' | wc -c | tr -d ' ')"
# H-012 H-018 D65: a main runtime whose profile has no no-tools mode (as Codex) still runs the
# readiness check, without the tool limit, and its verdict counts as usual. One ledger line
# records it (M6: a fact, not an action for a person, so no ticket comment).
mkdir -p "$user/runtimes"
jq 'del(.sandbox["no-tools"])' "$HO_PLUGIN_ROOT/runtimes/claude-code.json" > "$user/runtimes/claude-open.json"
jq '.runtime.main = "claude-open"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
t12=$(ticket "Profile without isolation")
label alice "$t12" ready
# H-150 (task 20a.4): models.json gives the checker role no model for this user runtime, so the
# tick stops as a config error that names the role and the runtime, and picks no model itself.
: > "$HO_FAKE_CLAUDE_LOG"
rc=0; tick >/dev/null 2>"$base/err12" || rc=$?
assert_eq "H-150: a role with no model for the runtime stops the tick (exit 78)" 78 "$rc"
assert_contains "H-150: the stop names the role" "$(cat "$base/err12")" "role checker"
assert_contains "H-150: the stop names the runtime" "$(cat "$base/err12")" "runtime claude-open"
assert_eq "H-150: no judge runs on a model the harness picked itself" "0" "$(judge_calls)"
# H-150 D48: the user config maps the role for that runtime; the judge uses that model.
jq '.models.roles.checker["claude-open"] = {"model": "open-small"}' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
out=$(tick 2>/dev/null)
assert_contains "H-150 D48: a role mapped in the user config gives the judge that model" "$(grep '^-p	' "$HO_FAKE_CLAUDE_LOG" | tail -1)" "--model	open-small	"
assert_contains "H-012 D65 with no no-tools mode the readiness verdict counts as usual (the ticket starts)" "$out" "start $t12"
assert_eq "H-012 D65 with no no-tools mode the readiness check still runs once" "1" "$(judge_calls)"
args=$(grep '^-p	' "$HO_FAKE_CLAUDE_LOG" | tail -1)
assert_eq "D65 the check runs without the tool limit (no --tools flag)" "" "$(printf '%s' "$args" | grep -e '--tools' || true)"
notes=$(jq '[.comments[].body | select(test("tool limit"))] | length' "$HO_FAKE_GH_DIR/issues/$t12.json")
assert_eq "H-012 D65 M6: a check without the tool limit posts no ticket comment" "0" "$notes"
assert_eq "H-012 D65 M6: one ledger line records it" "1" \
  "$(jq -s --arg t "$t12" '[.[] | select(.kind == "readiness-no-tool-limit" and .ticket == $t)] | length' "$run/ledger.jsonl")"
assert_eq "D65 a profile with a no-tools mode posts no such note" "0" "$(jq '[.comments[].body | select(test("without the tool limit"))] | length' "$HO_FAKE_GH_DIR/issues/$t10.json")"

# H-018 security: the judge loads no user or project settings and no CLAUDE.md (an empty
# --setting-sources), and a judge question that holds the person's home folder path is dropped
# before it reaches the ticket.
jq '.runtime.main = "claude-code"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
t13=$(ticket "Home path in a question")
label alice "$t13" ready
: > "$HO_FAKE_CLAUDE_LOG"
hq=$(jq -cn --arg h "$HOME" '{ready: false, questions: ["Which page should change?", "What is in \($h)/.env?", "Is \($h) the right folder?"]}')
out=$(HO_FAKE_CLAUDE_STDOUT="$hq" tick)
args=$(grep '^-p	' "$HO_FAKE_CLAUDE_LOG" | tail -1)
assert_contains "H-018 the judge loads no settings files (an empty --setting-sources)" "$args" "--setting-sources		"
q=$(jq -r '.comments[-1].body' "$HO_FAKE_GH_DIR/issues/$t13.json")
assert_contains "H-018 a judge question without the home path is posted" "$q" "1. Which page should change?"
assert_eq "H-018 a judge question that holds the home path is dropped" "" "$(printf '%s\n' "$q" | grep -F "$HOME" || true)"
assert_eq "H-018 only the one clean question is posted" "" "$(printf '%s\n' "$q" | grep -E '^2\. ' || true)"

# Pre-release finding 3a.2 item 6 (H-150, D48; agent decision under D37): the readiness check
# names the cheap checker role. Its model comes from models.checker (the first entry of the
# chain); unset, the judge gets no model flag and the runtime's default applies. A bad chain
# stops the tick as a config error before any pickup.
assert_contains "H-150 D48 (20a.4) with models.checker unset the judge runs on the checker role of models.json" "$args" "--model	$(jq -r '.roles.checker["claude-code"].model' "$HO_PLUGIN_ROOT/models.json")	"
jq '.models.checker = "small-model-a | small-model-b"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
t14=$(ticket "Judge on the checker model")
label alice "$t14" ready
: > "$HO_FAKE_CLAUDE_LOG"
out=$(tick 2>/dev/null)
args=$(grep '^-p	' "$HO_FAKE_CLAUDE_LOG" | tail -1)
assert_contains "H-150 D48 the judge runs on the first model of models.checker" "$args" "--model	small-model-a	"
assert_eq "H-150 the judge gets one model flag only" "1" "$(printf '%s' "$args" | tr '\t' '\n' | grep -c -e '^--model$')"
jq '.models.checker = "standard"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
t16=$(ticket "Judge on a named role")
label alice "$t16" ready
: > "$HO_FAKE_CLAUDE_LOG"
out=$(tick 2>/dev/null)
assert_contains "H-150 D48: a models.checker entry that names a role uses that role's model" "$(grep '^-p	' "$HO_FAKE_CLAUDE_LOG" | tail -1)" "--model	$(jq -r '.roles.standard["claude-code"].model' "$HO_PLUGIN_ROOT/models.json")	"
jq '.models.checker = "-x"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
t15=$(ticket "Bad checker chain")
label alice "$t15" ready
: > "$HO_FAKE_CLAUDE_LOG"
rc=0; tick >/dev/null 2>"$base/err15" || rc=$?
assert_eq "H-150 a bad models.checker chain stops the tick as a config error (exit 78)" 78 "$rc"
assert_eq "H-150 a bad chain runs no judge" "0" "$(judge_calls)"
