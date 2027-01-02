: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_refusal_headless.sh}"
# issue #242, from a real run: a step with no terminal was refused by the provider's content filter.
# The session had no transcript on record, and a harmless router error came after the refusal, so the
# ticket named that one. The runtime's own error line names the filter; a quote of it never does.
RUN_STEPS='["plan","execute"]'
. "$HO_TESTS_DIR/run-setup.sh"
. "$HO_PLUGIN_ROOT/lib/common.sh"
for l in config runtime run sessions limits; do . "$HO_PLUGIN_ROOT/lib/$l.sh"; done
HO_ROOT=$HO_PLUGIN_ROOT HO_RUN_DIR=$run
F="ERROR: This content was flagged for possible cybersecurity risk. If this seems wrong, try rephrasing your request."
LAST="2026-12-28T02:50:45.942974Z ERROR codex_core::tools::router: error=write_stdin failed: Unknown process id 63660"
s="$run/sessions/x1"
printf '{"name": "x1", "runtime": "codex", "mode": "noninteractive", "transcript": null}\n' > "$s.json"
# hit <label> <yes|no> <exit code or "" while it runs> <error output lines...>
hit() {
  local label=$1 want=$2 code=$3 got=no; shift 3
  rm -f "$s.ended" "$s.exit"; printf '%s\n' "$@" > "$s.out.err"
  [ -z "$code" ] || { printf '%s\n' "$code" > "$s.exit"; : > "$s.ended"; }
  ho_limits_session_hit x1 refusal >/dev/null && got=yes
  assert_eq "#242 headless: $label" "$want" "$got"
}
hit "the refusal with another error after it" yes 1 "work" "$F" "$F" "$LAST"
hit "the refusal as the last line" yes 1 "work" "$F"
hit "a quote of it inside a line" no 1 "Reason: step execute did not pass: $F" "$LAST"
hit "the words in a session that ended well" no 0 "$F"
hit "the words while the session runs" no "" "$F"
many=(); i=0; while [ "$i" -lt 45 ]; do many+=("line $i"); i=$((i + 1)); done
hit "the words far above the end" no 1 "$F" "${many[@]}"
rm -f "$s".*
# The whole way: the step fails with that reason.
export HO_FAKE_CODEX_EXIT=1 HO_FAKE_CODEX_STDERR="$F
$F
$LAST"
# From here on the workers run with no terminal on the runtime that names the event.
jq '.runtime.main = "codex" | .session.mode = "headless"' "$user/config.json" > "$user/c" && mv "$user/c" "$user/config.json"
pass plan; out=$(tick)
w=$(printf '%s\n' "$out" | sed -n "s/^launched $t execute //p")
assert_eq "setup: the step runs with no terminal" "codex noninteractive" "$(jq -r '"\(.runtime) \(.mode)"' "$run/sessions/$w.json" 2>/dev/null)"
i=0; while [ ! -e "$run/sessions/$w.ended" ] && [ ! -e "$run/sessions/$w.failed" ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i + 1)); done
out=$(tick)
assert_contains "#242 headless: the ticket is blocked with the filter as the reason" "$(rec "$t" .why)" "the provider's content filter ended step execute on runtime codex (cyber_policy, exit 1)"
assert_eq "#242 headless: not with the later error" "" "$(rec "$t" .why | grep -o write_stdin || true)"
assert_eq "#242 headless: one ledger line" "$t execute $w cyber_policy" "$(jq -r 'select(.kind == "provider-refusal") | "\(.ticket) \(.step) \(.session) \(.code)"' "$run/ledger.jsonl")"
