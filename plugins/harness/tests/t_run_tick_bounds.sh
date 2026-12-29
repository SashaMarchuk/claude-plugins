: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_tick_bounds.sh}"
# claude-plugins#293: a verdict is taken after the intake, and the launches of all finished steps came
# before the intake, so a verdict waited for each of them. At most one new session starts before it now;
# the others start after it, in the same tick. Shown by the order of the tick's own lines, never by a time.
RUN_STEPS='["plan","execute"]'
# Places for the sessions of the first step too, which stay open.
RUN_CONFIG_EDIT='.limits.workers = 6'
. "$HO_TESTS_DIR/run-setup.sh"
add() { (cd "$proj" && "$h" tickets add "$1" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p'); }
t2=$(add "Add a farewell") t3=$(add "Add a smile")
out=$(tick)
assert_eq "setup: three tickets are at work" "step step step" "$(rec "$t" .phase) $(rec "$t2" .phase) $(rec "$t3" .phase)"
# at <text>: the number of the first line of $out that starts with it; 0 when there is none.
at() { printf '%s\n' "$out" | awk -v x="$1" 'index($0, x) == 1 && !n { n = NR } END { print n + 0 }'; }
set_rec() { jq "$2" "$run/orch/$1.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$1.json"; }
# order <name> <a> <b> <c>: the three lines are there, in this order.
order() {
  local a b d; a=$(at "$2") b=$(at "$3") d=$(at "$4")
  if [ "$a" -gt 0 ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$d" ]; then ok "$1"; else bad "$1" "lines $a, $b, $d in: $out"; fi
}
judged() { set_rec "$t" ".phase = \"validate\" | .sha = \"$sha\" | .validator = \"\""; }

# Two finished steps need a new session each (their kept ones are gone), and a third ticket has its verdict.
sha=$(git -C "$wt" rev-parse HEAD)
mkdir -p "$run/verdicts/t$t"
printf '{"text": "passed\\nRisk: safe"}\n' > "$run/verdicts/t$t/$sha.json"
judged
for x in "$t2" "$t3"; do set_rec "$x" '.step = "execute" | .session = "" | .keep = "gone" | .keep_waits = 0'; done
out=$(tick)
order "#293: a verdict waits for one launch only, also when kept sessions are replaced" "launched $t2 execute" "verdict $t passed" "launched $t3 execute"

# The same for the validators of two finished tickets.
judged
for x in "$t2" "$t3"; do
  w=$(rec "$x" .worktree)
  printf 'hello\n' > "$w/f$x.txt"; git -C "$w" add "f$x.txt" && git -C "$w" commit -qm "add f$x"
  printf 'pass\nexecute done\n' > "$run/orch/$x/execute.result"
done
out=$(tick)
order "#293: and for one validator only" "launched $t2 validator" "verdict $t passed" "launched $t3 validator"
