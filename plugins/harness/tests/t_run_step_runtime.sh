: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_step_runtime.sh}"
# Each worker step launches on its planned runtime (H-075, H-078, task 19.1; D30, D31,
# D37-RUNTIME-1, D37-RUNTIME-2): a review step the flow puts on the second runtime runs there
# without a terminal, read-only, with that runtime's model for the step's role, and the engine
# takes its result from the exit code and its output; the other steps stay on the main runtime.
RUN_STEPS='["plan","code-review"]'
RUN_FLOW_EDIT='.steps |= map(if .id == "code-review" then . + {runtime: "codex", kind: "review"} else . end)'
RUN_CONFIG_EDIT='.models.worker = "standard"'
export HO_FAKE_CODEX_LOG="$PWD/codex.log"
# The second runtime's review answers after a moment, on standard output, in the step result format.
mkdir -p "$PWD/bin"
real_codex=$(command -v codex)
cat > "$PWD/bin/codex" <<SH
#!/bin/bash
"$real_codex" "\$@" || exit \$?
[ "\${1:-}" = exec ] || exit 0
sleep 2
printf 'pass\nthe review found nothing\n'
SH
chmod +x "$PWD/bin/codex"
. "$HO_TESTS_DIR/run-setup.sh"
assert_contains "setup: the first step runs" "$out" "launched $t plan w$t-plan"
assert_eq "H-075: a step with no runtime runs on the main runtime" claude-code "$(jq -r .runtime "$run/sessions/w$t-plan.json")"
assert_contains "H-150: the main-runtime step gets the role's model for that runtime" "$(cat "$base/claude.log")" "sonnet"
nclaude=$(wc -l < "$base/claude.log" | tr -d ' ')
# One tick takes the result and begins the next step (A/B re-run of 1.0.1).
pass plan; out=$(tick)
assert_contains "H-075: the review step starts" "$out" "launched $t code-review w$t-code-review"
assert_eq "H-075: the review step runs on the runtime the flow names" codex "$(jq -r .runtime "$run/sessions/w$t-code-review.json" 2>/dev/null)"
assert_eq "D37-RUNTIME-2: the step on that runtime runs without a terminal session" noninteractive "$(jq -r .mode "$run/sessions/w$t-code-review.json" 2>/dev/null)"
i=0; while ! grep -q '^exec' "$HO_FAKE_CODEX_LOG" 2>/dev/null && [ "$i" -lt 50 ]; do sleep 0.2; i=$((i + 1)); done
line=$(grep "^exec" "$HO_FAKE_CODEX_LOG" 2>/dev/null | head -n 1 || true)
assert_contains "H-075: the second runtime's launcher runs its non-interactive command" "$line" "exec"
assert_contains "D37-RUNTIME-2: a review step on it runs read-only" "$line" "--sandbox	read-only"
case $line in *"-m	"*) bad "home#173: a role mapped to default passes no model flag to Codex" "$line" ;; *) ok "home#173: a role mapped to default passes no model flag to Codex" ;; esac
assert_contains "H-075: it gets the step's prompt" "$line" "step code-review"
assert_eq "H-075: the main runtime gets no launch for that step" "$nclaude" "$(wc -l < "$base/claude.log" | tr -d ' ')"
i=0; out=""
while [ "$i" -lt 20 ]; do out=$(tick); case $out in *"step-done $t code-review"*) break ;; esac; sleep 0.5; i=$((i + 1)); done
assert_contains "D37-RUNTIME-2: the engine takes the step's result from its exit and output" "$out" "step-done $t code-review"
assert_eq "D37-RUNTIME-2: the result is the verdict the step printed" pass "$(head -n 1 "$run/orch/$t/code-review.result" 2>/dev/null)"
