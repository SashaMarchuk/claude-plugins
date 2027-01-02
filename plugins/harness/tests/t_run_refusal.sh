: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_refusal.sh}"
# issue #242: a turn that the provider's content filter ended (the runtime's rollout holds the
# event) is named in the ledger and in run status, and blocks the ticket with the reason. Only a
# person starts the step again.
RUN_STEPS='["plan","execute","verify"]'
export CODEX_HOME="$PWD/codex-home" HO_FAKE_CODEX_LOG="$PWD/codex.log" HO_FAKE_CODEX_HOLD_MAX=600
mkdir -p "$CODEX_HOME"
. "$HO_TESTS_DIR/run-setup.sh"
# From here on the workers run on the runtime whose profile names the event.
jq '.runtime.main = "codex"' "$user/config.json" > "$user/c" && mv "$user/c" "$user/config.json"
pass plan; out=$(tick)
w=$(printf '%s\n' "$out" | sed -n "s/^launched $t execute //p")
assert_eq "setup: the step runs on that runtime" "codex interactive" "$(jq -r '"\(.runtime) \(.mode // "interactive")"' "$run/sessions/$w.json" 2>/dev/null)"
sid=$(jq -r '.runtime_session_id // .session_id' "$run/sessions/$w.json")
roll=$(ls "$CODEX_HOME"/sessions/*/*/*/rollout-*.jsonl | tail -n 1)
refuse() { # <timestamp>: the event of a real rollout
  jq -cn --arg t "$1" '{timestamp: $t, type: "event_msg", payload: {type: "task_complete", error: {message: "This content was flagged for possible cybersecurity risk. If this seems wrong, try rephrasing your request.", codex_error_info: "cyber_policy"}}}' >> "$roll"
}
refusals() { jq -r 'select(.kind == "provider-refusal") | "\(.ticket) \(.step) \(.session) \(.code)"' "$run/ledger.jsonl"; }
sent() { jq -r 'select(.kind == "deliver-request") | .id' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
# The words alone, in the work of the session, are no refusal.
jq -cn '{type: "response_item", payload: {type: "message", role: "assistant", content: [{type: "output_text", text: "codex_error_info: cyber_policy"}]}}' >> "$roll"
out=$(tick)
assert_eq "#242: text that names the code is no refusal" "" "$(refusals)"
refuse 2026-12-27T04:08:00Z
n=$(sent); out=$(tick)
assert_contains "#242: a refused turn blocks the ticket" "$out" "blocked $t the provider's content filter ended the turn of step execute (cyber_policy)"
assert_eq "#242: the ledger names the ticket, step, session and code" "$t execute $w cyber_policy" "$(refusals)"
assert_eq "#242: nothing is sent to the session" "$n" "$(sent)"
out=$(tick)
assert_eq "#242: the same event is handled once, and the ticket stays blocked" "1 blocked" "$(refusals | wc -l | tr -d ' ') $(rec "$t" .phase)"
assert_contains "#242: run status shows it" "$("$h" run status "$run")" "provider refusal: ticket $t, execute, session $w, code cyber_policy"
# A person starts the step again.
# (On the first runtime again: the readiness check of the fake one gives no verdict here.)
jq '.runtime.main = "claude-code"' "$user/config.json" > "$user/c" && mv "$user/c" "$user/config.json"
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1); out=$(tick)
assert_contains "#242: a person's ready label runs the step again" "$out" "launched $t execute"
assert_eq "#242: the old event is not read again" "1 step" "$(refusals | wc -l | tr -d ' ') $(rec "$t" .phase)"

# A session that goes on with the next step still holds the old event in its file. It is no refusal
# of the next step. (Set as the engine leaves it: the event is seen, a step runs.)
jq '.phase = "step" | .step = "verify" | .session = "'"${w%-r*}"'" | del(.why)' "$run/orch/$t.json" > "$base/r" && cp "$base/r" "$run/orch/$t.json"
out=$(tick)
assert_eq "#242: an event of an earlier step is not one of this step" 1 "$(refusals | wc -l | tr -d ' ')"
