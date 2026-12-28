: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_step_attempt_result.sh}"
# A result file is the final attempt's only (D37-RUNTIME-2, H-075; external review): a step on a
# runtime with no terminal runs a model chain; an early model that writes a result file and then
# fails within the boot grace hands over to the next model, and the engine reads the next
# model's outcome, never the file the failed attempt left behind.
RUN_STEPS='["plan","code-review"]'
RUN_FLOW_EDIT='.steps |= map(if .id == "code-review" then . + {runtime: "codex", kind: "review"} else . end)'
RUN_CONFIG_EDIT='.models.worker = "luna|sol"'
export HO_FAKE_CODEX_LOG="$PWD/codex.log"
mkdir -p "$PWD/bin"
real_codex=$(command -v codex)
# The first model (luna) writes a passing result file, then fails at once; the
# second model (sol) prints a failing verdict and exits 0.
cat > "$PWD/bin/codex" <<SH
#!/bin/bash
"$real_codex" "\$@" || exit \$?
[ "\${1:-}" = exec ] || exit 0
case " \$* " in
  *" luna "*) for d in "\$HO_RUN_DIR"/orch/*/; do [ -f "\$d/code-review.prompt.md" ] && printf 'pass\n' > "\$d/code-review.result"; done; exit 3 ;;
esac
printf 'fail: the review found a defect\n'
SH
chmod +x "$PWD/bin/codex"
. "$HO_TESTS_DIR/run-setup.sh"
# One tick takes the result and begins the next step (A/B re-run of 1.0.1).
pass plan; out=$(tick)
assert_contains "setup: the review step starts" "$out" "launched $t code-review w$t-code-review"
i=0; while [ "$(grep -c '^exec' "$HO_FAKE_CODEX_LOG" 2>/dev/null)" -lt 2 ] && [ "$i" -lt 50 ]; do sleep 0.2; i=$((i + 1)); done
assert_eq "setup: the first model failed and the second ran" 2 "$(grep -c '^exec' "$HO_FAKE_CODEX_LOG" 2>/dev/null)"
i=0; out=""
while [ "$i" -lt 20 ]; do out=$(tick); case $out in *"step-done $t code-review"* | *"blocked $t"*) break ;; esac; sleep 0.5; i=$((i + 1)); done
case $out in
  *"step-done $t code-review"*) bad "D37-RUNTIME-2: a failed attempt's result file never passes the step" "$out" ;;
  *) ok "D37-RUNTIME-2: a failed attempt's result file never passes the step" ;;
esac
assert_eq "D37-RUNTIME-2: the result is the final attempt's verdict" "fail: the review found a defect" "$(head -n 1 "$run/orch/$t/code-review.result" 2>/dev/null)"
