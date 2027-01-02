: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_ui_check.sh}"
# The UI-check step on a change with no UI (A/B finding 1; H-003 cycle, worker Report contract):
# the step prompt says that the result line is exactly `pass` or `fail: <reason>` and that the
# "no UI change" reason goes on a later line. A worker that still writes "no UI change" as its
# result line has passed this step: the engine reads that line from the ui-check step as a pass,
# and from no other step.
RUN_STEPS='["plan","ui-check"]'
. "$HO_TESTS_DIR/run-setup.sh"
for fl in basic gsd; do
  p="$HO_PLUGIN_ROOT/flows/$fl/steps/ui-check.md"
  assert_contains "A/B 1: the $fl UI-check prompt names the exact result line" "$(cat "$p")" 'The result line is exactly `pass`'
  assert_eq "A/B 1: the $fl UI-check prompt no longer says to write the reason and pass" "" "$(grep -F 'with the reason, and pass' "$p" || true)"
done
# One tick takes the result and begins the next step (A/B re-run of 1.0.1).
pass plan; out=$(tick)
assert_contains "setup: the UI-check step starts" "$out" "launched $t ui-check"
printf 'no UI change\n\nReason: the ticket changes one helper; nothing a user sees.\n' > "$run/orch/$t/ui-check.result"
out=$(tick)
assert_contains "A/B 1: a \"no UI change\" result line from the UI-check step passes the step" "$out" "step-done $t ui-check"
assert_eq "A/B 1: the ticket is not blocked" "" "$(rec "$t" '.why // ""')"
