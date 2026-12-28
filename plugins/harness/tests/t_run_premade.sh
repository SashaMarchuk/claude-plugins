: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_premade.sh}"
# home#186 (item H): "run new" then "run start" starts the run that "run new" made: its
# integration branch, its orchestrator and the watch script. Before, the start resumed the
# pre-made run, set up nothing, and the first claim failed with "cannot create the worktree".
RUN_PREMADE=1
RUN_STEPS='["plan","execute"]'
. "$HO_TESTS_DIR/run-setup.sh"
assert_eq "item H: the start uses the run that run new made" "$premade" "$run"
assert_eq "item H: the integration branch exists" yes "$([ -f "$run/integration.json" ] && git -C "$proj" show-ref -q --verify "refs/heads/$(jq -r .branch "$run/integration.json")" && echo yes || echo no)"
assert_contains "item H: the first claim makes its worktree and launches the first step" "$out" "launched $t plan"
assert_eq "item H: the project holds one run" 1 "$(ls -d "$proj"/.harness/runs/*/ | wc -l | tr -d ' ')"
