: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_step_fastexit.sh}"
# A step on a runtime with no terminal session that ends at once, with no result, fails closed
# after one launch (H-075, D37-RUNTIME-2: the proof is the exit result plus the log): the
# engine does not wait for a boot that cannot come, and never launches the step again.
RUN_STEPS='["plan","code-review"]'
RUN_FLOW_EDIT='.steps |= map(if .id == "code-review" then . + {runtime: "codex", kind: "review"} else . end)'
# Without automatic corrective rounds (home#216 item 3), so the failed step blocks at once.
RUN_CONFIG_EDIT='.session.boot_timeout_seconds = 5
  | .autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 0}}'
export HO_FAKE_CODEX_LOG="$PWD/codex.log"
mkdir -p "$PWD/bin"
real_codex=$(command -v codex)
cat > "$PWD/bin/codex" <<SH
#!/bin/bash
"$real_codex" "\$@" || exit \$?
[ "\${1:-}" = exec ] || exit 0
exit 1
SH
chmod +x "$PWD/bin/codex"
. "$HO_TESTS_DIR/run-setup.sh"
# One tick takes the result and begins the next step (A/B re-run of 1.0.1).
pass plan; out=$(tick)
assert_contains "D37-RUNTIME-2: a run that ended at once still counts as launched" "$out" "launched $t code-review"
all=$out
i=0; while [ "$i" -lt 6 ]; do o=$(tick); all="$all
$o"; case $o in *"blocked $t"* | *"left"*) break ;; esac; i=$((i + 1)); done
assert_eq "D37-RUNTIME-2: the step is launched once" 1 "$(grep -c '^exec' "$HO_FAKE_CODEX_LOG" 2>/dev/null || true)"
assert_eq "D37-RUNTIME-2: the step with no result fails closed and the ticket is blocked" blocked "$(rec "$t" .phase)"
assert_contains "D37-RUNTIME-2: the reason names the exit" "$(rec "$t" .why)" "exit 1"
