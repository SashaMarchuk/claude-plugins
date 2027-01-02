: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_ui_check_other.sh}"
# A/B finding 1, the other side: "no UI change" passes only the UI-check step. On any other
# step it is not a result line, so the step does not pass and the ticket is blocked, as before.
RUN_STEPS='["plan","ui-check"]'
# Without automatic corrective rounds (home#216 item 3), so the failed step blocks at once.
RUN_CONFIG_EDIT='.autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 0}}'
. "$HO_TESTS_DIR/run-setup.sh"
printf 'no UI change\n' > "$run/orch/$t/plan.result"
out=$(tick)
assert_contains "A/B 1: \"no UI change\" from another step does not pass it" "$out" "blocked"
assert_contains "A/B 1: the reason names the step" "$(rec "$t" '.why // ""')" "step plan did not pass"
