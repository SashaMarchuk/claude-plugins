# The screen gate before the exit command (D42g: type only on an idle session with no dialog and
# an empty input line; H-135 / D42d: read the status of the session first; H-089 hook log). A
# close never types over a person's draft, never presses Enter on a dialog and never queues the
# exit command on a busy session: it types nothing, writes one owner-action line, leaves the
# session open and exits 1, as a busy close does. All screen text here is synthetic.
export HO_FAKE_CLAUDE_IDLE=1
. "$HO_TESTS_DIR/sessions-setup.sh"
fin() { printf '%s/%s.in' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
fout() { printf '%s/%s.out' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
# shown <name>: wait until the fake session has drawn its first screen.
shown() { local i=0; while [ ! -s "$(fout "$1")" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done; }
rule="────────────────────"
typed_into() { calls | grep -E "(send-text|key) $(rec "$1" .handle)( |$)" || true; }
held() { jq -c --arg n "$1" 'select(.kind == "session-close-held" and .name == $n)' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
owner_actions() { jq -c --arg t "close session $1" 'select(.kind == "owner-action" and .title == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' '; }

# ---- a draft on the input line (validator probe p_close_draft) ----------------------------------
launch d1 >/dev/null; shown d1
p=$(rec d1 .pid)
printf 'rm -rf the old build and push to prod' >> "$(fin d1)"
rc=0; out=$("$h" session "$run" close d1 2>&1) || rc=$?
assert_eq "D42g: close over a draft types nothing and leaves the session open (exit 1)" 1 "$rc"
assert_eq "D42g: the draft is not submitted with the exit command" "" "$(grep -F 'push to prod/exit' "$(fin d1)" || true)"
assert_eq "D42g: no text and no Enter reach the drafted session" "" "$(typed_into d1)"
assert_eq "D42g: the drafted session keeps running" "yes running" "$(alive "$p" && echo yes || echo no) $(rec d1 .status)"
assert_contains "D42g: the refusal names the draft" "$out" "text typed by a person"
assert_eq "D42g: one owner-action line and one held record" "1 1" "$(owner_actions d1) $(held d1)"
assert_eq "D42g: no close request was recorded" "" "$(jq -c 'select(.kind == "session-close-request" and .name == "d1")' "$run/ledger.jsonl")"
rc=0; "$h" session "$run" close d1 >/dev/null 2>&1 || rc=$?
assert_eq "D42g: a retry on the same draft is held again (exit 1)" 1 "$rc"
assert_eq "D42g: the retry adds no second owner-action line" "1 2" "$(owner_actions d1) $(held d1)"

# ---- a dialog (no idle input line) --------------------------------------------------------------
launch g1 >/dev/null; shown g1
p=$(rec g1 .pid)
printf 'Pick one of these\n  1. First choice\n  2. Second choice\n' > "$(fout g1)"
rc=0; out=$("$h" session "$run" close g1 2>&1) || rc=$?
assert_eq "D42g: close over a dialog types nothing and presses no Enter (exit 1)" "1 " "$rc $(typed_into g1)"
assert_eq "D42g: the session with the dialog keeps running" yes "$(alive "$p" && echo yes || echo no)"
assert_contains "D42g: the refusal says no idle input line shows" "$out" "no idle input line"
assert_eq "D42g: one owner-action line for the dialog" 1 "$(owner_actions g1)"

# ---- a busy session -------------------------------------------------------------------------------
launch b1 >/dev/null; shown b1
p=$(rec b1 .pid)
printf 'Thinking (esc to interrupt)\n%s\n\033[39m> \n%s\n' "$rule" "$rule" > "$(fout b1)"
rc=0; out=$("$h" session "$run" close b1 2>&1) || rc=$?
assert_eq "H-135: close of a busy session types nothing (exit 1)" "1 " "$rc $(typed_into b1)"
assert_eq "H-135: the busy session keeps running" yes "$(alive "$p" && echo yes || echo no)"
assert_contains "H-135: the refusal says the session is busy" "$out" "busy"
# Once idle again, the same close goes through.
printf '%s\n\033[39m> \n%s\n' "$rule" "$rule" > "$(fout b1)"
assert_exit "H-135: the session closes once its screen proves it idle" 0 "$h" session "$run" close b1
assert_eq "H-135: its process has ended" yes "$(wait_gone "$p" && echo yes || echo no)"

# ---- iTerm2: no colour, so idle comes from the hook log -------------------------------------------
jq '.terminal.app = "iterm2"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
# H-142: a fresh session with no hand-written hook line closes through the hook proof alone: the
# fake runtime runs the Stop hook of the run settings file it was given, as the real one would.
launch i0 >/dev/null; shown i0
p=$(rec i0 .pid) s=$(rec i0 .session_id)
i=0; while ! grep -qF "\"$s\"" "$run/hooks.jsonl" 2>/dev/null && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
assert_eq "H-142: the Stop hook of the run settings file wrote the session's Stop line" Stop \
  "$(grep -F "\"$s\"" "$run/hooks.jsonl" 2>/dev/null | jq -r .event | tail -n 1)"
assert_exit "H-142: on iTerm2 the close of a launched session passes with the hook proof via the run settings file" 0 "$h" session "$run" close i0
assert_eq "H-142: its process has ended" yes "$(wait_gone "$p" && echo yes || echo no)"
launch i1 >/dev/null; shown i1
p=$(rec i1 .pid) s=$(rec i1 .session_id)
# A tool call opened after the last Stop: the hook log does not prove idle.
jq -cn --arg s "$s" '(now | floor) as $t | {t: $t, ts: ($t | todate), event: "PreToolUse", session_id: $s, tool: "Bash", tool_use_id: "toolu_1"}' >> "$run/hooks.jsonl"
rc=0; out=$("$h" session "$run" close i1 2>&1) || rc=$?
assert_eq "H-089: with no colour and an open tool call, close types nothing (exit 1)" "1 " "$rc $(typed_into i1)"
assert_contains "H-089: the refusal names the missing proof" "$out" "hook log does not prove"
assert_eq "H-089: the session keeps running" yes "$(alive "$p" && echo yes || echo no)"
# The turn ends: the newest event is Stop and no call is open.
jq -cn --arg s "$s" '(now | floor) as $t | {t: $t, ts: ($t | todate), event: "PostToolUse", session_id: $s, tool: "Bash", tool_use_id: "toolu_1"}' >> "$run/hooks.jsonl"
jq -cn --arg s "$s" '(now | floor) as $t | {t: $t, ts: ($t | todate), event: "Stop", session_id: $s}' >> "$run/hooks.jsonl"
assert_exit "H-089: with no colour, a hook log whose newest event is Stop proves idle and the close goes through" 0 "$h" session "$run" close i1
assert_eq "H-089: its process has ended" yes "$(wait_gone "$p" && echo yes || echo no)"
# A draft still wins over the hook log.
launch i2 >/dev/null; shown i2
p=$(rec i2 .pid)
printf 'half a sentence' >> "$(fin i2)"
printf '%s\n> half a sentence\n%s\n' "$rule" "$rule" > "$(fout i2)"
rc=0; "$h" session "$run" close i2 >/dev/null 2>&1 || rc=$?
assert_eq "D42g: on iTerm2 a draft gets nothing typed even when the hook log shows Stop (exit 1)" "1 " "$rc $(typed_into i2)"
assert_eq "D42g: that session keeps running" yes "$(alive "$p" && echo yes || echo no)"
