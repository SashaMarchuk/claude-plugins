: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_moving_base.sh}"
# home#401: what cost repeated rounds with many lanes at once. (operator 9) A finished step moves on
# before the intake of the waiting tickets; a verdict still waits for the intake, which may bring a
# change of the ticket.
RUN_STEPS='["plan","execute"]'
RUN_CONFIG_EDIT='.limits.workers = 2'
. "$HO_TESTS_DIR/run-setup.sh"
line_of() { printf '%s\n' "$out" | grep -n -F -- "$1" | head -n 1 | cut -d: -f1; }
t2=$(cd "$proj" && "$h" tickets add "Add a farewell" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
printf 'pass\ndone\n' > "$run/orch/$t/plan.result"
out=$(tick)
a=$(line_of "$t execute"); b=$(line_of "start $t2")
assert_eq "operator 9: setup: both happened in one tick" yes "$([ -n "$a" ] && [ -n "$b" ] && echo yes || echo "no: $out")"
[ "${a:-9}" -lt "${b:-0}" ] && ok "operator 9: the finished step goes on before the intake" || bad "operator 9: the finished step goes on before the intake" "lines $a and $b"
assert_contains "operator 9: the new ticket still starts in this tick" "$out" "launched $t2 plan"
assert_eq "operator 9: no ticket moves twice in a tick" 1 "$(printf '%s\n' "$out" | grep -c "$t execute" || true)"
