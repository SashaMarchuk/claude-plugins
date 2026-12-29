: "${HO_TESTS_DIR:?start this file with tests/run.sh t_deliver_iterm.sh}"
# Locales: C en_US.UTF-8
# The typed fallback on iTerm2 (owner decision 2026-11-29): H-101 "The session runs in iTerm2"
# and "Typed but not sent", H-099 "Idle on iTerm2", design D37-SESSIONS-6 and D42g. The message
# route goes first. Only a proven failure of the message falls back to typing. iTerm2 keeps no
# colours, so idle is proven from the session's hook log (Stop is the newest event, no open
# tool call) plus an empty input line in the screen text. A draft, a turn in progress or a hook
# log that proves nothing gets 0 bytes. Typed text counts only with a transcript entry that
# carries its id. All screen text here is synthetic.
. "$HO_TESTS_DIR/sessions-setup.sh"
# The Enter delay is a user-config setting (build lead item E).
set_delay() { jq --argjson d "$1" '.terminal.enter_delay_seconds = $d' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"; }
run=$("$h" run new --workers 50)

# A copy of the plugin with a test runtime whose message command is the fake sender.
plug="$base/plugin"
mkdir -p "$plug"
cp -R "$HO_PLUGIN_ROOT/bin" "$HO_PLUGIN_ROOT/lib" "$HO_PLUGIN_ROOT/runtimes" "$HO_PLUGIN_ROOT/hooks" "$HO_PLUGIN_ROOT/.claude-plugin" "$plug/"
jq --arg m "$HO_TESTS_DIR/fake-bin/fake-msg" '.message.argv = [$m, "{session_id}", "{instruction_id}", "{text_file}"]' \
  "$plug/runtimes/claude-code.json" > "$plug/runtimes/claude-msg.json"
h="$plug/bin/harness"
export HO_FAKE_CLAUDE_TRANSCRIPT=1 HO_FAKE_MSG_LOG="$base/msg.log" HO_FAKE_TOOLS_PATH="$PATH"
printf '{"schemaVersion": 2, "runtime": {"main": "claude-msg"}, "delivery": {"wait_seconds": 2, "message_timeout_seconds": 5, "message_kill_grace_seconds": 1} }\n' > "$user/config.json"
jq '.terminal.app = "iterm2"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"

fin() { printf '%s/%s.in' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
fout() { printf '%s/%s.out' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
inbytes() { if [ -f "$(fin "$1")" ]; then wc -c < "$(fin "$1")" | tr -d ' '; else echo 0; fi; }
inlines() { grep -c . "$(fin "$1")" 2>/dev/null || true; }
enters() { calls | grep -c -E "osascript key $(rec "$1" .handle) Enter" || true; }
trof() { ls "$HOME"/.claude/projects/*/"$(rec "$1" .session_id).jsonl" 2>/dev/null | head -n 1; }
rule="────────────────────"
idle_screen() { printf '%s\n> \n%s\n' "$rule" "$rule" > "$(fout "$1")"; }
draft_screen() { printf '%s\n> half a sentence\n%s\n' "$rule" "$rule" > "$(fout "$1")"; }
hook() { # <name> <event> [tool_use_id]
  jq -cn --arg s "$(rec "$1" .session_id)" --arg e "$2" --arg u "${3-}" '(now | floor) as $t
    | {t: $t, ts: ($t | todate), event: $e, session_id: $s} + (if $u == "" then {} else {tool: "Bash", tool_use_id: $u} end)' >> "$run/hooks.jsonl"
}
has_stop() { grep -F "\"$(rec "$1" .session_id)\"" "$run/hooks.jsonl" 2>/dev/null | jq -r .event | grep -qx Stop; }
# start <name>: launch on iTerm2, wait for the transcript and (unless the Stop hook is off) the
# session's own Stop line, so no case races the fake's first screen.
start() {
  local i=0
  launch "$1" >/dev/null
  while { [ -z "$(trof "$1")" ] || { [ "${HO_FAKE_CLAUDE_STOP_HOOK:-1}" = 1 ] && ! has_stop "$1"; }; } && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
  [ -n "$(trof "$1")" ] || bad "test setup: session $1 opened no transcript" ""
  [ "$(rec "$1" .backend)" = iterm2 ] || bad "test setup: session $1 is not on the iTerm2 backend" "$(rec "$1" .backend)"
}
deliver() { local n=$1; shift; "$h" session "$run" deliver "$n" "$@"; }
idof() { printf '%s' "$1" | sed -n 's/.*id=\(ho-[0-9a-f]*\).*/\1/p' | head -n 1; }
owner_for() { jq -r --arg i "$1" 'select(.kind == "owner-action" and (.title | contains($i))) | .title' "$run/ledger.jsonl" | grep -c . || true; }

# ---- H-101: the message is delivered: nothing is typed -------------------------------------
start a1
idle_screen a1
out=$(HO_FAKE_MSG_MODE=deliver deliver a1 --text "run the unit tests" 2>&1) && rc=0 || rc=$?
assert_eq "H-101: on iTerm2 a delivered message is proven by the message route (exit 0)" 0 "$rc"
assert_contains "H-101: the delivery names the message route" "$out" "route=message"
assert_eq "H-101: on iTerm2 after a delivered message nothing is typed (0 bytes, no Enter)" "0 0" "$(inbytes a1) $(enters a1)"

# ---- D37-SESSIONS-6: the message fails with proof, the session is proven idle: typed --------
start b1
idle_screen b1
out=$(HO_FAKE_MSG_MODE=fail deliver b1 --text "run the unit tests" 2>&1) && rc=0 || rc=$?
id=$(idof "$out")
assert_eq "D37-SESSIONS-6: on iTerm2 a proven message failure on a proven idle session is typed and proven (exit 0)" 0 "$rc"
assert_contains "H-101: the typed delivery names the typed route and the transcript proof" "$out" "route=typed proof=user-turn"
assert_eq "S8-24: the typed line carries the instruction id, typed once with one Enter" "$id: run the unit tests 1 1" "$(head -n 1 "$(fin b1)") $(inlines b1) $(enters b1)"
assert_eq "D37-SESSIONS-6: the delivered instruction writes no owner-action line" 0 "$(owner_for "$id")"

# ---- D42g: the message fails and the input line holds a draft: nothing typed ----------------
start c1
draft_screen c1
out=$(HO_FAKE_MSG_MODE=fail deliver c1 --text "run the unit tests" 2>&1) && rc=0 || rc=$?
id=$(idof "$out")
assert_eq "D42g: on iTerm2 a draft gets 0 bytes and no Enter, and the delivery stops (exit 1)" "1 0 0" "$rc $(inbytes c1) $(enters c1)"
assert_contains "D42g: the draft is reported as not delivered" "$out" "NOT-DELIVERED"
assert_eq "D37-SESSIONS-6: the draft writes one owner-action line for the instruction" 1 "$(owner_for "$id")"
assert_eq "H-099: the draft text never reaches the ledger" "" "$(grep -F 'half a sentence' "$run/ledger.jsonl" || true)"

# ---- H-099: the message fails and the session is not idle: nothing typed ---------------------
# An open tool call after the last Stop.
start d1
idle_screen d1
hook d1 PreToolUse toolu_d1
out=$(HO_FAKE_MSG_MODE=fail deliver d1 --text "run the unit tests" 2>&1) && rc=0 || rc=$?
assert_eq "H-099: on iTerm2 an open tool call gets 0 bytes and no Enter (exit 1)" "1 0 0" "$rc $(inbytes d1) $(enters d1)"
assert_contains "D42g: the turn in progress is reported as busy, the instruction waits" "$out" "busy"
# The newest event is not Stop (a tool call that ended, the turn goes on).
start d2
idle_screen d2
hook d2 PreToolUse toolu_d2
hook d2 PostToolUse toolu_d2
out=$(HO_FAKE_MSG_MODE=fail deliver d2 --text "run the unit tests" 2>&1) && rc=0 || rc=$?
assert_eq "H-099: on iTerm2 a newest hook event other than Stop gets 0 bytes and no Enter (exit 1)" "1 0 0" "$rc $(inbytes d2) $(enters d2)"
# home#231: a session resumed in a terminal takes no prompt and logs no Stop until told
# something; its record says resumed_idle, and its own start proves it idle. Without the field,
# or with a SessionStart long after the launch (a compaction), it stays busy.
resumed() { # <name> <resumed_idle json> <seconds from the launch to its SessionStart>
  local r="$run/sessions/$1.json" st
  st=$(jq -rn --argjson d "$3" '(now | floor) - $d | todate')
  jq --argjson ri "$2" --arg st "$st" '.started = $st | if $ri then .resumed_idle = true else del(.resumed_idle) end' "$r" > "$base/r.json" && mv "$base/r.json" "$r"
  hook "$1" SessionEnd
  hook "$1" SessionStart
}
start r1
idle_screen r1
resumed r1 true 0
out=$(HO_FAKE_MSG_MODE=fail deliver r1 --text "continue the run" 2>&1) && rc=0 || rc=$?
assert_eq "home#231: a resumed session waiting after its own start takes the instruction (exit 0)" 0 "$rc"
start r2
idle_screen r2
resumed r2 false 0
out=$(HO_FAKE_MSG_MODE=fail deliver r2 --text "continue the run" 2>&1) && rc=0 || rc=$?
assert_eq "home#231: a SessionStart without resumed_idle proves nothing (0 bytes, exit 1)" "1 0" "$rc $(inbytes r2)"
start r3
idle_screen r3
resumed r3 true 600
out=$(HO_FAKE_MSG_MODE=fail deliver r3 --text "continue the run" 2>&1) && rc=0 || rc=$?
assert_eq "home#231: a SessionStart ten minutes after the launch proves nothing (0 bytes, exit 1)" "1 0" "$rc $(inbytes r3)"
start r4
idle_screen r4
resumed r4 true 0
hook r4 PreToolUse toolu_r4
out=$(HO_FAKE_MSG_MODE=fail deliver r4 --text "continue the run" 2>&1) && rc=0 || rc=$?
assert_eq "home#231: a resumed session with a call open stays busy (0 bytes, exit 1)" "1 0" "$rc $(inbytes r4)"
# No hook line of the session at all: idle is not proven, and the owner is told.
HO_FAKE_CLAUDE_STOP_HOOK=0 start d3
idle_screen d3
out=$(HO_FAKE_MSG_MODE=fail deliver d3 --text "run the unit tests" 2>&1) && rc=0 || rc=$?
id=$(idof "$out")
assert_eq "H-099: on iTerm2 with no hook line of the session nothing is typed (exit 1, 0 bytes)" "1 0" "$rc $(inbytes d3)"
assert_contains "D37-SESSIONS-6: the report says the hook log does not prove idle" "$out" "hook log does not prove the session idle"
assert_eq "D37-SESSIONS-6: neither route can deliver: one owner-action line" 1 "$(owner_for "$id")"

# ---- D37-SESSIONS-6: typed but not sent: not delivered, nothing more typed -------------------
HO_FAKE_CLAUDE_DEAF=1 start e1
idle_screen e1
out=$(HO_FAKE_MSG_MODE=fail deliver e1 --text "run the unit tests" 2>&1) && rc=0 || rc=$?
id=$(idof "$out")
assert_eq "D37-SESSIONS-6: on iTerm2 typed text with no transcript entry is not delivered (exit 1)" 1 "$rc"
assert_contains "H-101: the reason names the missing transcript entry" "$out" "no transcript entry carries the instruction id"
assert_eq "D37-SESSIONS-6: the line was typed once and not typed again" 1 "$(inlines e1)"
assert_eq "D37-SESSIONS-6: typed but not sent writes one owner-action line" 1 "$(owner_for "$id")"

# ---- D37-SESSIONS-6: a turn that starts between the typing and Enter gets no Enter ----------
cp "$proj/.harness/config.json" "$base/c.bak"
set_delay 2
start f1
idle_screen f1
HO_FAKE_MSG_MODE=fail "$h" session "$run" deliver f1 --text "run the unit tests" > "$base/f1.out" 2>&1 &
dp=$!
i=0; while [ ! -s "$(fin f1)" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
hook f1 PreToolUse toolu_f1
rc=0; wait "$dp" || rc=$?
assert_eq "D37-SESSIONS-6: a hook event that ends the idle proof before Enter gets no Enter (exit 1)" "1 1 0" "$rc $(inlines f1) $(enters f1)"
assert_contains "D42g: the owner is told the typed text waits on the input line" \
  "$(jq -r 'select(.kind == "owner-action") | .title' "$run/ledger.jsonl")" "typed text waits on the input line of session f1"
# The same race on a forced stop delivery (--force-send, as a hard stop sends): losing the hook
# proof still gets no Enter, because a forced send may pass a busy screen mark, not a lost proof.
start f2
idle_screen f2
HO_FAKE_MSG_MODE=fail "$h" session "$run" deliver f2 --force-send --text "stop after this step" > "$base/f2.out" 2>&1 &
dp=$!
i=0; while [ ! -s "$(fin f2)" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
hook f2 PreToolUse toolu_f2
rc=0; wait "$dp" || rc=$?
assert_eq "D37-SESSIONS-6: with --force-send, a lost hook proof before Enter still gets no Enter (exit 1)" "1 1 0" "$rc $(inlines f2) $(enters f2)"
assert_contains "D42g: the forced delivery tells the owner the typed text waits on the input line" \
  "$(jq -r 'select(.kind == "owner-action") | .title' "$run/ledger.jsonl")" "typed text waits on the input line of session f2"
cp "$base/c.bak" "$proj/.harness/config.json"; set_delay 0
