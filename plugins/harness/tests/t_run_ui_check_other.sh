# A/B finding 1, the other side: "no UI change" passes only the UI-check step. On any other
# step it is not a result line, so the step does not pass and the ticket is blocked, as before.
RUN_STEPS='["plan","ui-check"]'
. "$HO_TESTS_DIR/run-setup.sh"
printf 'no UI change\n' > "$run/orch/$t/plan.result"
out=$(tick)
assert_contains "A/B 1: \"no UI change\" from another step does not pass it" "$out" "blocked"
assert_contains "A/B 1: the reason names the step" "$(rec "$t" '.why // ""')" "step plan did not pass"
