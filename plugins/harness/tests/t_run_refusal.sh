# issue #242: a turn that the provider's content filter ended (the runtime's rollout holds the
# event) is named in the ledger and in run status. The session is continued once with a neutral
# text; a second refusal of the same step blocks the ticket with the reason.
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
told() { grep -cF 'Continue with your step from where you stopped' "$roll" || true; }
# The words alone, in the work of the session, are no refusal.
jq -cn '{type: "response_item", payload: {type: "message", role: "assistant", content: [{type: "output_text", text: "codex_error_info: cyber_policy"}]}}' >> "$roll"
out=$(tick)
assert_eq "#242: text that names the code is no refusal" "" "$(refusals)"
refuse 2026-12-27T04:08:00Z
out=$(tick)
assert_contains "#242: a refused turn is continued" "$out" "working $t execute after a provider refusal"
assert_eq "#242: the ledger names the ticket, step, session and code" "$t execute $w cyber_policy" "$(refusals)"
assert_eq "#242: the session got the continue instruction once" 1 "$(told)"
out=$(tick)
assert_eq "#242: the same event is handled once" "1 1" "$(refusals | wc -l | tr -d ' ') $(told)"
assert_contains "#242: run status shows it" "$("$h" run status "$run")" "provider refusal: ticket $t, execute, session $w, code cyber_policy"
refuse 2026-12-27T04:09:00Z
out=$(tick)
assert_contains "#242: a second refusal of the step blocks the ticket" "$out" "blocked $t"
assert_contains "#242: with the reason" "$(rec "$t" .why)" "the provider's content filter ended the turn of step execute (cyber_policy) again"
assert_eq "#242: and nothing more is sent" 1 "$(told)"

# review of PR #272: a session that goes on with the next step still holds the old event in its file.
# It is no refusal of the next step. (Set as the engine leaves it: the event is seen, a step runs.)
jq '.phase = "step" | .step = "verify" | .session = "'"${w%-r*}"'" | .refusal_seen = .refusal.last | del(.refusal, .why)' "$run/orch/$t.json" > "$base/r" && cp "$base/r" "$run/orch/$t.json"
n=$(refusals | wc -l | tr -d ' ')
out=$(tick)
assert_eq "#242: an event of an earlier step is not one of this step" "$n null" "$(refusals | wc -l | tr -d ' ') $(rec "$t" '.refusal')"
