# review of PR #272: the continue instruction after a provider refusal may have reached the session
# although its proof did not come. It is never sent again; one owner action says how to check.
RUN_STEPS='["plan","execute"]'
export CODEX_HOME="$PWD/codex-home" HO_FAKE_CODEX_LOG="$PWD/codex.log" HO_FAKE_CODEX_HOLD_MAX=600 HO_FAKE_CODEX_QUEUE=silent
mkdir -p "$CODEX_HOME"
. "$HO_TESTS_DIR/run-setup.sh"
jq '.runtime.main = "codex"' "$user/config.json" > "$user/c" && mv "$user/c" "$user/config.json"
pass plan; out=$(tick)
roll=$(ls "$CODEX_HOME"/sessions/*/*/*/rollout-*.jsonl | tail -n 1)
jq -cn '{timestamp: "2026-12-27T04:08:00Z", type: "event_msg", payload: {type: "task_complete", error: {message: "flagged", codex_error_info: "cyber_policy"}}}' >> "$roll"
out=$(tick)
assert_contains "#242: a delivery with no proof waits" "$out" "wait $t provider-refusal execute"
out=$(tick); out=$(tick)
assert_eq "#242: it is sent once, with an ID the delivery takes" "1 yes" \
  "$(jq -rs '[.[] | select(.kind == "deliver-request" and (.id | startswith("refusal-")))] | "\(length) \(if .[0].id | length <= 40 then "yes" else "no" end)"' "$run/ledger.jsonl")"
assert_eq "#242: one owner action names the check" 1 "$(jq -r 'select(.kind == "owner-action" and (.title | contains("after a provider refusal"))) | .title' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
assert_eq "#242: the ticket is not blocked for it" step "$(rec "$t" .phase)"
