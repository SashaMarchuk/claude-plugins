: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_ui_check_codex.sh}"
# A/B finding 1 on a runtime with no terminal session (D37-RUNTIME-2, H-075): a read-only UI
# check prints its result instead of writing the file. A first line "no UI change" with exit 0
# passes the UI-check step there too.
RUN_STEPS='["plan","ui-check"]'
RUN_FLOW_EDIT='.steps |= map(if .id == "ui-check" then . + {runtime: "codex", kind: "review"} else . end)'
mkdir -p "$PWD/bin"
real_codex=$(command -v codex)
cat > "$PWD/bin/codex" <<SH
#!/bin/bash
"$real_codex" "\$@" || exit \$?
[ "\${1:-}" = exec ] || exit 0
printf 'no UI change\nReason: one helper moved; nothing a user sees.\n'
SH
chmod +x "$PWD/bin/codex"
. "$HO_TESTS_DIR/run-setup.sh"
# One tick takes the result and begins the next step (A/B re-run of 1.0.1).
pass plan; out=$(tick)
assert_contains "setup: the UI-check step starts on codex" "$out" "launched $t ui-check"
i=0; out=""
while [ "$i" -lt 20 ]; do out=$(tick); case $out in *"step-done $t ui-check"* | *"blocked $t"*) break ;; esac; sleep 0.5; i=$((i + 1)); done
assert_contains "A/B 1, D37-RUNTIME-2: a printed \"no UI change\" passes the UI-check step" "$out" "step-done $t ui-check"
