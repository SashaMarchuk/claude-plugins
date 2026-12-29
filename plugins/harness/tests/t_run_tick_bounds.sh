: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_tick_bounds.sh}"
# claude-plugins#293: a verdict is taken after the intake, and the launches of all finished steps came
# before the intake, so a verdict waited for each of them. At most one new session starts before it now;
# the others start after it, in the same tick. Shown by the order of the tick's own lines, never by a time.
RUN_STEPS='["plan","execute"]'
RUN_CONFIG_EDIT='.limits.workers = 3'
. "$HO_TESTS_DIR/run-setup.sh"
add() { (cd "$proj" && "$h" tickets add "$1" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p'); }
t2=$(add "Add a farewell") t3=$(add "Add a smile")
out=$(tick)
assert_eq "setup: three tickets are at work" "step step step" "$(rec "$t" .phase) $(rec "$t2" .phase) $(rec "$t3" .phase)"
# at <text>: the number of the first line of $out that starts with it; 0 when there is none.
at() { printf '%s\n' "$out" | awk -v x="$1" 'index($0, x) == 1 && !n { n = NR } END { print n + 0 }'; }
set_rec() { jq "$2" "$run/orch/$1.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$1.json"; }
finish_plan() { set_rec "$1" 'del(.session_key)'; printf 'pass\nplan done\n' > "$run/orch/$1/plan.result"; }

# Two finished steps need a new session each, and a third ticket has its verdict.
sha=$(git -C "$wt" rev-parse HEAD)
mkdir -p "$run/verdicts/t$t"
printf '{"text": "passed\\nRisk: safe"}\n' > "$run/verdicts/t$t/$sha.json"
set_rec "$t" ".phase = \"validate\" | .sha = \"$sha\" | .validator = \"\""
finish_plan "$t2"; finish_plan "$t3"
out=$(tick)
a=$(at "launched $t2 execute") v=$(at "verdict $t passed") b=$(at "launched $t3 execute")
if [ "$a" -gt 0 ] && [ "$a" -lt "$v" ] && [ "$v" -lt "$b" ]; then ok "#293: a verdict waits for one launch only, and every launch is in that tick"
else bad "#293: a verdict waits for one launch only, and every launch is in that tick" "lines $a, $v, $b in: $out"; fi
assert_eq "#293: each next step began once" "1 1" \
  "$(for x in "$t2" "$t3"; do jq -c --arg t "$x" 'select(.kind == "step-begin" and (.ticket | tostring) == $t and .step == "execute")' "$run/ledger.jsonl" | wc -l | tr -d ' '; done | paste -sd ' ' -)"
