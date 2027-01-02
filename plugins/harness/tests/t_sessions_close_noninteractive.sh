: "${HO_TESTS_DIR:?start this file with tests/run.sh t_sessions_close_noninteractive.sh}"
# home#186 E3: closing a session that runs without a terminal (mode noninteractive, such as a
# Codex review step through codex exec) never reads a screen and never types an exit command.
# It waits for that exact process to end, then marks it closed; one still running at the close
# time-out is left open with no owner action and no session-close-held line.
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log"
mkdir -p "$CODEX_HOME"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"
held() { jq -r --arg n "$1" 'select((.kind == "session-close-held" and .name == $n) or (.kind == "owner-action" and .title == ("close session " + $n))) | .kind' "$run/ledger.jsonl"; }

# The fake review runs 8 s and the close waits up to 10 s here: the process is still running
# when the close starts, also on a loaded machine, and ends inside the wait.
jq '.session.close_timeout_seconds = 10' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
rc=0; HO_FAKE_CODEX_SLEEP=8 launch ni1 --read-only >/dev/null 2>&1 || rc=$?
assert_eq "home#186 E3: a review on Codex launches without a terminal (exit 0)" 0 "$rc"
assert_eq "home#186 E3: its record says noninteractive" noninteractive "$(rec ni1 .mode)"
rc=0; out=$("$h" session "$run" close ni1 2>&1) || rc=$?
assert_eq "home#186 E3: the close waits for the run to end and succeeds (exit 0)" 0 "$rc"
assert_contains "home#186 E3: the close says it ended without a terminal" "$out" "ended without a terminal"
assert_eq "home#186 E3: the record is closed" closed "$(rec ni1 .status)"
assert_eq "home#186 E3: no held close and no owner action" "" "$(held ni1)"
assert_eq "home#186 E3: nothing was typed into a terminal" "" "$(grep -E 'send-keys.*(/quit|/exit)' "$HO_FAKE_TERM_DIR/calls.log" 2>/dev/null || true)"

# Still running at the time-out: left open, nothing typed, no owner action.
jq '.session.close_timeout_seconds = 1' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
rc=0; HO_FAKE_CODEX_SLEEP=20 launch ni2 --read-only >/dev/null 2>&1 || rc=$?
rc=0; out=$("$h" session "$run" close ni2 2>&1) || rc=$?
assert_eq "home#186 E3: a run still working at the time-out is left open (exit 1)" 1 "$rc"
assert_eq "home#186 E3: the record is not closed" running "$(rec ni2 .status)"
assert_eq "home#186 E3: no held close and no owner action for it" "" "$(held ni2)"
assert_contains "home#186 E3: the ledger says it is still running its task" \
  "$(jq -r 'select(.kind == "session-close-timeout" and .name == "ni2") | .reason' "$run/ledger.jsonl")" "without a terminal"
assert_eq "home#186 E3: the close flag is removed, so its launcher may still finish" no "$([ -e "$run/sessions/ni2.closing" ] && echo yes || echo no)"
