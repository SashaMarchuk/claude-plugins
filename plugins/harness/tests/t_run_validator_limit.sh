: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_validator_limit.sh}"
# #339: a validator that ended at a usage limit judged nothing. It counted as one of the three validators of
# the ticket, so three ends at one limit blocked a ticket that nobody had judged.
RUN_STEPS='["execute"]'
. "$HO_TESTS_DIR/run-setup.sh"
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
assert_contains "setup: the validator starts" "$out" "launched $t validator v$t"
# It ends as a session without a terminal does at the limit: the record of the hit, then the process ends.
at=$(( $(date +%s) + 20 ))
s="$run/sessions/v$t.json"
tr=$(find "$HOME" -name "$(sid_of "v$t").jsonl" | head -n 1)
[ -n "$tr" ] || { mkdir -p "$HOME/.claude/projects/p"; tr="$HOME/.claude/projects/p/$(sid_of "v$t").jsonl"; }
jq '.mode = "noninteractive"' "$s" > "$base/v.json" && mv "$base/v.json" "$s"
jq -cn --argjson r "$at" '{type: "assistant", error: "rate_limit", message: {role: "assistant", content: [{type: "text", text: "limit"}]}, quotaLimits: {resetsAt: $r}}' >> "$tr"
p=$(jq -r .pid "$s"); ho_test_kill -KILL "$p"
i=0; while ps -p "$p" >/dev/null 2>&1 && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
out=$(tick)
assert_contains "#339: a validator that ended at the limit is a wait" "$out" "wait $t limit validator"
left() { rec "$t" '(.validator_runs // 0) - (.validator_base // 0)'; }
assert_eq "#339: it is not counted" 0 "$(left)"
out=$(tick)
assert_eq "#339: no validator starts before the reset" "" "$(printf '%s\n' "$out" | grep "launched $t validator" || true)"
i=0; while [ "$i" -lt 90 ]; do out=$(tick); case $out in *"launched $t validator"*) break ;; esac; sleep 1; i=$((i + 1)); done
assert_contains "#339: a fresh one starts after it" "$out" "launched $t validator"
assert_eq "#339: as the first of three, under a name of its own, with one limit end counted" "1 v$t-2 1" "$(left) $(rec "$t" .validator) $(rec "$t" .validator_limit_ends)"
