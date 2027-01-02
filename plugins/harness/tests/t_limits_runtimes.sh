: "${HO_TESTS_DIR:?start this file with tests/run.sh t_limits_runtimes.sh}"
# #339: two runtimes that share an account label ("default" with no named accounts) have two separate
# limits. Their readings were merged, so one over its threshold held back the workers of the other, and a
# hit limit of one made both wait. The Codex usage is a rollout file built here; no model runs.
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home"
day="$CODEX_HOME/sessions/2026/12/08"; mkdir -p "$day"
c="$proj/.harness/config.json"
jq '.limits.thresholds = {"*": 90} | .limits.resume_margin_seconds = 0 | .watch = {limit_look_seconds: 0, service_url: "", internet_url: ""}' "$c" > "$base/c.json" && mv "$base/c.json" "$c"
later=$(( $(date +%s) + 3600 ))
claude_use() { printf '{"rate_limits": {"seven_day": {"used_percentage": %s, "resets_at": %s}}}' "$1" "$later" | HO_RUN_DIR=$run HO_ACCOUNT=default "$h" limits record; }
codex_use() {
  jq -cn --argjson u "$1" --argjson r "$later" '{timestamp: "2026-12-08T23:12:21.176Z", type: "event_msg", payload: {type: "token_count",
    rate_limits: {limit_id: "codex", primary: {used_percent: $u, window_minutes: 10080, resets_at: $r}, secondary: null}}}' > "$day/rollout-a.jsonl"
}
gate() { local rc=0; "$h" limits "$run" gate worker ${1:+"$1"} >"$base/gate.out" 2>&1 || rc=$?; echo "$rc"; }
ledger="$run/ledger.jsonl"
begins() { jq -s -r '[.[] | select(.kind == "wait-begin" and .reason == "limit") | "\(.account)@\(.runtime // "-")"] | join(" ")' "$ledger"; }

# ---- the threshold ----
claude_use 20; codex_use 95
assert_eq "#339: a runtime over its threshold holds its own worker back" 74 "$(gate codex)"
assert_contains "#339: the refusal names the account and the runtime" "$(cat "$base/gate.out")" "default@codex seven_day 95% >= 90%"
assert_eq "#339: and not a worker of the other runtime with the same account" "0 0" "$(gate claude-code) $(gate)"
claude_use 96; codex_use 10
assert_eq "#339: the same the other way round" "74 0" "$(gate) $(gate codex)"
st=$("$h" limits "$run" status)
assert_contains "#339: the status shows the main runtime under the account alone" "$st" "default	seven_day	96%"
claude_use 20; codex_use 95
rc=0; launch w1 >"$base/w1.err" 2>&1 || rc=$?
assert_eq "#339: a worker of the main runtime starts" 0 "$rc"
assert_eq "#339: with no error line" "" "$(grep -i 'unbound' "$base/w1.err" || true)"
rc=0; launch wc --runtime codex --read-only >"$base/wc.err" 2>&1 || rc=$?
assert_eq "#339: a launch on the runtime over its threshold is refused (exit 74)" 74 "$rc"
claude_use 96; codex_use 10
rc=0; launch wd --runtime codex --read-only >"$base/wd.err" 2>&1 || rc=$?
assert_eq "#339: a launch on it starts while the main runtime is over" 0 "$rc"
claude_use 20

# ---- a reading of a run from before this version ----
rm -f "$run"/limits/*.json
jq -cn --argjson r "$later" --argjson ts "$(date +%s)" '{schemaVersion: 2, account: "default", ts: $ts, windows: {seven_day: {used: 97, resets_at: $r}}}' > "$run/limits/default.json"
codex_use 10
assert_eq "#339: a reading with no runtime in its name is the one of the status line runtime" "74 0" "$(gate claude-code) $(gate codex)"
rm -f "$run/limits/default.json"; claude_use 20

# ---- a wait ----
"$h" limits "$run" wait default@codex --until "$(( $(date +%s) + 2 ))" > "$base/wait.out" 2>&1
assert_contains "#339: a wait can name the runtime" "$(cat "$base/wait.out")" "account default@codex"
printf '{"ts": "2026-12-08T00:00:00Z", "kind": "wait-begin", "reason": "limit", "account": "default", "runtime": "codex", "until": %s}\n' "$later" >> "$ledger"
rc=0; launch w2 >"$base/w2.err" 2>&1 || rc=$?
assert_eq "#339: the wait of one runtime holds back no session of the other" 0 "$rc"
any() { HO_RUN_DIR="$run" bash -c 'set -euo pipefail; HO_ROOT=$1; . "$1/lib/common.sh"; for l in "$1"/lib/*.sh; do . "$l"; done; if u=$(ho_limits_any_wait_active); then echo "waits"; else echo "free"; fi' x "$HO_PLUGIN_ROOT" 2>&1 | tail -n 1; }
assert_eq "#339: and the tick takes tickets on the main runtime" free "$(any)"
printf '{"ts": "2026-12-08T00:00:01Z", "kind": "wait-end", "reason": "limit", "account": "default", "runtime": "codex", "result": "reset"}\n' >> "$ledger"
printf '{"ts": "2026-12-08T00:00:02Z", "kind": "wait-begin", "reason": "limit", "account": "default", "until": %s}\n' "$later" >> "$ledger"
rc=0; launch w3 >"$base/w3.err" 2>&1 || rc=$?
assert_eq "#339: an open wait from before this version holds (exit 74)" 74 "$rc"
assert_eq "#339: and it holds the tick" waits "$(any)"
printf '{"ts": "2026-12-08T00:00:03Z", "kind": "wait-end", "reason": "limit", "account": "default", "result": "reset"}\n' >> "$ledger"

# ---- Claude Code without a terminal at its limit ----
hit() { # <session>: the record Claude Code writes when a turn ends at a usage limit
  mkdir -p "$HOME/.claude/projects/p"
  jq -cn --argjson r "$later" '{type: "assistant", error: "rate_limit", isApiErrorMessage: true, apiErrorStatus: 429,
    message: {role: "assistant", content: [{type: "text", text: "You have hit your session limit"}]},
    quotaLimits: {status: "rejected", resetsAt: $r, rateLimitType: "five_hour"}}' >> "$HOME/.claude/projects/p/$(rec "$1" .session_id).jsonl"
}
end() { local p; p=$(rec "$1" .pid); ho_test_kill "$p"; wait_gone "$p" || true; "$h" session "$run" status "$1" >/dev/null 2>&1 || true; }
n0=$(begins)
hit w1; end w1
assert_eq "#339: the file of a session in a terminal opens no wait: its screen shows the notice" "$n0" "$(begins)"
jq '.mode = "noninteractive"' "$run/sessions/w2.json" > "$base/w2.json" && mv "$base/w2.json" "$run/sessions/w2.json"
hit w2; end w2
assert_eq "#339: a session without a terminal that ends at the limit opens the wait of its runtime" "$n0 default@claude-code" "$(begins)"
assert_eq "#339: until the reset time that its record holds" "$later" "$(jq -s -r '[.[] | select(.kind == "wait-begin")] | last | .until | tostring' "$ledger")"
rc=0; launch w4 >/dev/null 2>&1 || rc=$?
assert_eq "#339: no session of that runtime starts (exit 74)" 74 "$rc"
