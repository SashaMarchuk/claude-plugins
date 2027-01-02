# shellcheck shell=bash
: "${HO_TESTS_DIR:?start this file with tests/run.sh t_codex_limits_space.sh}"
# The Codex limits reader keeps whole paths (review of PR #192): a CODEX_HOME with a space in
# its name, and a user folder with a space that holds its own copy of the Codex runtime
# profile, still give a reading. Word splitting of either path list read nothing (null), and
# an unknown reading never blocks a launch, so the thresholds stopped protecting.
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex home" HO_FAKE_CODEX_LOG="$base/codex.log"
mkdir -p "$CODEX_HOME/sessions/2026/12/08"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"
now=$(date +%s)
f="$CODEX_HOME/sessions/2026/12/08/rollout-a.jsonl"
jq -cn --argjson r "$((now + 3600))" '{type: "event_msg", payload: {type: "token_count",
  rate_limits: {limit_id: "codex", primary: {used_percent: 77, window_minutes: 10080, resets_at: $r}, secondary: null}}}' > "$f"
row() { "$h" limits "$run" status 2>/dev/null | awk -F '\t' '$2 == "seven_day" { print $3 }'; }
assert_eq "PR #192: a CODEX_HOME with a space in its name is read whole" "77%" "$(row)"

# A user folder with a space, holding its own copy of the Codex profile.
spaced="$base/user dir"
mkdir -p "$spaced/runtimes"
cp "$user/config.json" "$spaced/config.json"
cp "$HO_PLUGIN_ROOT/runtimes/codex.json" "$spaced/runtimes/codex.json"
[ ! -f "$HO_PLUGIN_ROOT/runtimes/codex.screen.json" ] || cp "$HO_PLUGIN_ROOT/runtimes/codex.screen.json" "$spaced/runtimes/"
assert_eq "PR #192: a runtime profile in a user folder with a space is read whole" "77%" \
  "$(HO_USER_DIR="$spaced" "$h" limits "$run" status 2>/dev/null | awk -F '\t' '$2 == "seven_day" { print $3 }')"
