# shellcheck shell=bash
# The Codex limits reader keeps its reading with a long rollout listing (review of PR #192):
# cutting the newest files with head ended the listing with SIGPIPE, and under pipefail the
# paths already read were dropped, so a busy installation read nothing (null).
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex" HO_FAKE_CODEX_LOG="$base/codex.log"
d="$CODEX_HOME/sessions/2026/12/08"
mkdir -p "$d"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"
now=$(date +%s)
line=$(jq -cn --argjson r "$((now + 3600))" '{type: "event_msg", payload: {type: "token_count",
  rate_limits: {limit_id: "codex", primary: {used_percent: 99, window_minutes: 10080, resets_at: $r}, secondary: null}}}')
i=0
while [ "$i" -lt 1500 ]; do printf '%s\n' "$line" > "$d/rollout-$i-a-rather-long-name-to-fill-the-pipe-buffer.jsonl"; i=$((i + 1)); done
assert_eq "PR #192: 1500 recent rollouts still give the reading" "99%" \
  "$("$h" limits "$run" status 2>/dev/null | awk -F '\t' '$2 == "seven_day" { print $3 }')"
