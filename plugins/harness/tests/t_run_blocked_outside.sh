: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_blocked_outside.sh}"
# home#401 (findings 22, 24 and the operator's 35, 55, 127, 143 of the Codex run of 26.12): a
# ticket that is blocked on the tracker while its lane works starts no further step, corrective
# round or validator; a ticket that cannot be read starts nothing on an empty text; a block the
# tracker did not take is told again.
RUN_STEPS='["plan","execute","code-review"]'
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 3}}'
. "$HO_TESTS_DIR/run-setup.sh"
assert_contains "setup: the first step runs" "$out" "launched $t plan"
hold() { printf 'Reason: a person holds it.\nNext: wait.\n' > "$base/why.md"; (cd "$proj" && "$h" tickets block "$t" "$base/why.md" >/dev/null 2>&1); }
ready() { (cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1); }
state() { "$h" intake "$run" text "$t" 2>/dev/null | sed -n '1s/.*(state: \(.*\))$/\1/p'; }
launches() { ledger_n orch-step-start; }

# ---- a block between two steps ----
hold; n=$(launches)
pass plan; out=$(tick)
assert_contains "finding 22: a ticket blocked on the tracker leaves the run's work" "$out" "blocked $t the ticket was blocked on the tracker"
assert_eq "finding 22: its next step does not start" "$n" "$(launches)"
assert_eq "finding 22: the lane is blocked" blocked "$(rec "$t" .phase)"
assert_eq "finding 22: the tracker keeps the person's block" blocked "$(state)"
out=$(tick)
assert_eq "finding 22: a later tick starts nothing either" "$n" "$(launches)"
ready; out=$(tick)
assert_contains "finding 22: the ready label goes on with the step that was due" "$out" "launched $t execute"

# ---- a block while a step runs that then fails: no corrective round starts ----
hold; n=$(launches)
printf 'fail: the greeting is missing\n' > "$run/orch/$t/execute.result"; out=$(tick)
assert_eq "finding 22: no corrective step starts on a blocked ticket" "$n" "$(launches)"
assert_eq "finding 22: the lane is blocked after the failed step" blocked "$(rec "$t" .phase)"
ready; out=$(tick)
assert_contains "finding 22: the ready label starts the round with the findings" "$out" "launched $t execute"
assert_contains "finding 22: the worker still gets them" "$(cat "$run/orch/$t/execute.prompt.md")" "the greeting is missing"

# ---- the ticket cannot be read: wait, never an empty prompt ----
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
tf=$(find "$proj/.harness/tickets" -type f -name "*.md" | grep -E "/0*$t[-.]" | head -n 1)
[ -n "$tf" ] || bad "test setup: the ticket's file is found" "$(ls -R "$proj/.harness/tickets")"
mv "$tf" "$base/away.md"
n=$(launches)
pass execute; out=$(tick)
assert_contains "finding 35: a ticket that cannot be read makes the step wait" "$out" "wait $t ticket-text"
assert_eq "finding 35: no step starts without the ticket's text" "$n" "$(launches)"
assert_eq "finding 35: the ticket is not blocked for it" step "$(rec "$t" .phase)"
for i in 1 2 3 4 5 6 7 8 9 10; do out=$(tick); done
assert_eq "finding 35: a long wait writes one owner action" 1 \
  "$(jq -c --arg s "ticket $t cannot be read" 'select(.kind == "owner-action" and .title == $s)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
mv "$base/away.md" "$tf"
out=$(tick)
assert_contains "finding 35: once it can be read the step starts" "$out" "launched $t code-review"
assert_contains "finding 35: with the ticket's text" "$(cat "$run/orch/$t/code-review.prompt.md")" "greeting.txt says hello"

# The step record posted while the tracker was away is not lost: execute is not run again below.
assert_eq "finding 35: the step record the tracker did not take is in the ledger" 1 "$(ledger_n orch-step-unsent)"
assert_eq "finding 35: it was told again" null "$(rec "$t" .steps_unsent)"

# ---- a block before the validator ----
hold
pass code-review; out=$(tick)
assert_eq "finding 22: no validator starts on a blocked ticket" 0 "$(printf '%s\n' "$out" | grep -c "validator v$t" || true)"
# The second read, the comments of people, fails while the first one works (operator finding 198):
# the validator waits. Before, its prompt was empty and the ticket blocked with exit 65.
real_bash=$(command -v bash)
cat > "$base/bin/bash" <<SHIM
#!$real_bash
case " \$* " in *" --people "*) [ ! -e "$base/people-off" ] || exit 5 ;; esac
case " \$* " in *" tickets resume "*) [ ! -e "$base/records-off" ] || exit 5 ;; esac
exec "$real_bash" "\$@"
SHIM
chmod +x "$base/bin/bash"
: > "$base/people-off"
ready; out=$(tick)
assert_contains "finding 198: comments that cannot be read make the validator wait" "$out" "wait $t ticket-text"
assert_eq "finding 198: the ticket is not blocked for it" validate "$(rec "$t" .phase)"
rm -f "$base/people-off"
out=$(tick)
assert_contains "finding 22: the ready label starts the validator" "$out" "launched $t validator"
assert_contains "finding 198: its prompt has the comments' part" "$(cat "$run/orch/$t/people.txt")" "No comment of a person"

# ---- a block of the engine that the tracker did not take is told again ----
chmod a-w "$(dirname "$tf")" # it can be read, but takes no change
vs=$(sid_of "v$t")
printf 'needs a person\n' | HO_SESSION_NAME=v$t HO_SESSION_ID=$vs "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
out=$(tick)
assert_eq "finding 35: the lane is blocked" blocked "$(rec "$t" .phase)"
assert_eq "finding 35: the block the tracker did not take is in the ledger" 1 "$(ledger_n orch-block-unsent)"
chmod u+w "$(dirname "$tf")"
assert_eq "finding 35: the tracker still shows it in progress" in-progress "$(state)"
out=$(tick)
assert_eq "finding 35: the next tick tells the tracker" blocked "$(state)"
out=$(tick)
assert_eq "finding 35: once" 1 "$(ledger_n orch-block-sent)"

# ---- home#460: the step records cannot be read when a ticket comes back ----
# The ticket waits. Before, it started again at its first step and lost the findings.
: > "$base/records-off"; n=$(launches)
ready; out=$(tick)
assert_contains "home#460: records that cannot be read make the ticket wait" "$out" "wait $t ticket-records"
assert_eq "home#460: no step starts on a failed read" "$n" "$(launches)"
rm -f "$base/records-off"
out=$(tick)
assert_contains "home#460: once they can be read the corrective step starts" "$out" "launched $t execute"
assert_eq "home#460: the first step does not run again" "" "$(printf '%s\n' "$out" | grep "launched $t plan" || true)"
assert_eq "home#460: the wait leaves no mark" null "$(rec "$t" '.rearm_due // .rearm_waits')"

# ---- home#460: a worker's question that the tracker did not take is asked again ----
chmod a-w "$(dirname "$tf")"
printf 'blocked: which greeting?\n' > "$run/orch/$t/execute.result"; out=$(tick)
assert_eq "home#460: the lane waits for the answer" blocked "$(rec "$t" .phase)"
assert_eq "home#460: the tracker did not take the question" in-progress "$(state)"
chmod u+w "$(dirname "$tf")"
out=$(tick)
assert_eq "home#460: the next tick asks it" blocked "$(state)"
assert_eq "home#460: the question is on the ticket once" 1 "$(grep -c '1\. which greeting?' "$tf")"
assert_eq "home#460: the worker is the one who asked" "$(rec "$t" .ask_session)" "$(jq -rs '[.[] | select(.kind == "question")] | last | .session // empty' "$run/ledger.jsonl")"
out=$(tick)
assert_eq "home#460: and not again" 1 "$(grep -c '1\. which greeting?' "$tf")"

# ---- home#460 (review of PR #330): the question is on the ticket and only the label failed ----
# The next tick sets the label and posts nothing, so the first question stays the newest one.
sed 's/^status: blocked/status: in-progress/' "$tf" > "$base/t.md" && cat "$base/t.md" > "$tf"
assert_eq "test setup: the ticket reads in progress again" in-progress "$(state)"
jq '.block_unsent = "ask"' "$run/orch/$t.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t.json"
out=$(tick)
assert_eq "home#460: the label is set" blocked "$(state)"
assert_eq "home#460: the question is not posted a second time" 1 "$(grep -c '1\. which greeting?' "$tf")"
