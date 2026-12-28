: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_launch_order.sh}"
# claude-plugins#293: in one tick, the finished step of a ticket waited for the launch of another one.
# A launch took ten minutes in the Codex run. The tick now takes everything that has finished first,
# and starts sessions after that; the next step still begins in the same tick. Shown by the order
# of the tick's own lines, never by a time.
RUN_STEPS='["plan","execute"]'
RUN_CONFIG_EDIT='.limits.workers = 2'
. "$HO_TESTS_DIR/run-setup.sh"
t2=$(cd "$proj" && "$h" tickets add "Add a farewell" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
out=$(tick)
assert_contains "setup: the second ticket works too" "$out" "launched $t2 plan"
# at <text>: the number of the first line of $out that starts with it; 0 when there is none.
at() { printf '%s\n' "$out" | awk -v x="$1" 'index($0, x) == 1 && !n { n = NR } END { print n + 0 }'; }
# before <name> <text a> <text b>: both lines are there, and a comes first.
before() {
  local a b; a=$(at "$2"); b=$(at "$3")
  if [ "$a" -gt 0 ] && [ "$b" -gt 0 ] && [ "$a" -lt "$b" ]; then ok "$1"; else bad "$1" "[$2] at $a, [$3] at $b in: $out"; fi
}

# The first ticket needs a new session for its next step (its record names no shared one); the
# second goes on in its open session.
jq 'del(.session_key)' "$run/orch/$t.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t.json"
printf 'pass\nplan done\n' | tee "$run/orch/$t/plan.result" > "$run/orch/$t2/plan.result"
out=$(tick)
before "#293: the second ticket's result is taken before the first ticket's launch" "step-done $t2 plan" "launched $t execute"
before "#293: a step in an open session begins before a launch" "continued $t2 execute" "launched $t execute"
assert_eq "#293: both next steps began in that tick, once" "1 1" \
  "$(for x in "$t" "$t2"; do jq -c --arg t "$x" 'select(.kind == "step-begin" and (.ticket | tostring) == $t and .step == "execute")' "$run/ledger.jsonl" | wc -l | tr -d ' '; done | paste -sd ' ' -)"

# The same for validators: both finished steps and both finalize commits come before the first one.
for x in "$t" "$t2"; do
  w=$(rec "$x" .worktree)
  printf 'hello\n' > "$w/f$x.txt"; git -C "$w" add "f$x.txt" && git -C "$w" commit -qm "add f$x"
  printf 'pass\nexecute done\n' > "$run/orch/$x/execute.result"
done
out=$(tick)
before "#293: the second ticket is ready before the first validator starts" "ready $t2 " "launched $t validator"
assert_contains "#293: the second validator starts in that tick too" "$out" "launched $t2 validator"
