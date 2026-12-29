: "${HO_TESTS_DIR:?start this file with tests/run.sh t_sessions_close_gate.sh}"
# Locales: C en_US.UTF-8
# The screen gate before the exit command (D42g: type only on an idle session with no dialog and
# an empty input line; H-135 / D42d: read the status of the session first; H-089 hook log). A
# close never types over a person's draft, never presses Enter on a dialog and never queues the
# exit command on a busy session: it types nothing, writes one owner-action line, leaves the
# session open and exits 1, as a busy close does. All screen text here is synthetic.
export HO_FAKE_CLAUDE_IDLE=1
. "$HO_TESTS_DIR/sessions-setup.sh"
# The Enter delay is a user-config setting (build lead item E).
set_delay() { jq --argjson d "$1" '.terminal.enter_delay_seconds = $d' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"; }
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
assert_contains "home#231: a held close keeps the screen it judged" "$(cat "$run/screen/d1.close-judged.txt" 2>/dev/null)" "push to prod"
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
# 3a.2 finding O (agent decision under D37, as for the trust owner action): the owner action
# "close session b1" that the held close wrote no longer holds once b1 closes normally. One
# owner-action-resolved line records that, and "run status" stops listing it; the ledger keeps
# the owner action. Another session's held close stays listed.
resolved() { jq -c --arg t "close session $1" 'select(.kind == "owner-action-resolved" and .title == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
oa_listed() { "$h" run status "$run" 2>/dev/null | sed -n '/^owner actions:/,$p' | grep -c "close session $1:" || true; }
assert_eq "3a.2 O: the normal close resolves the held close's owner action; the ledger keeps both" "1 1" "$(owner_actions b1) $(resolved b1)"
assert_eq "3a.2 O: run status no longer lists close session b1" 0 "$(oa_listed b1)"
assert_eq "3a.2 O: the still-held close of another session stays listed" 1 "$(oa_listed d1)"
assert_eq "3a.2 O: a held close writes no resolved line" "0 0" "$(resolved d1) $(resolved g1)"
assert_exit "3a.2 O: closing the closed session again is a no-op" 0 "$h" session "$run" close b1
assert_eq "3a.2 O: and adds no second resolved line" 1 "$(resolved b1)"
# A held session whose process ended by itself (closed by hand) is marked closed on the next
# close: its owner action no longer holds either.
pg=$(rec g1 .pid)
ho_test_kill "$pg"
assert_eq "3a.2 O: the dialog session's process is gone" yes "$(wait_gone "$pg" && echo yes || echo no)"
assert_exit "3a.2 O: the close marks the gone session closed" 0 "$h" session "$run" close g1
assert_eq "3a.2 O: a process-gone close resolves the owner action too" "1 1 0" "$(owner_actions g1) $(resolved g1) $(oa_listed g1)"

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

# ---- issue #133 item 1: the exit command is typed, the screen is read again, then Enter ----------
# As delivery does (D42g): Enter goes only when the input line holds exactly the typed exit
# command and no hold or busy mark appeared; otherwise no Enter, one owner-action line, and the
# session stays open.
sent_exit() { calls | grep -cE "send-text $(rec "$1" .handle) /exit$" || true; }
enter_to() { calls | grep -E "key $(rec "$1" .handle) Enter" || true; }
jq '.terminal.app = "tmux"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
launch e1 >/dev/null; shown e1
p=$(rec e1 .pid)
rc=0; out=$(HO_FAKE_TERM_ECHO_EXTRA=x "$h" session "$run" close e1 2>&1) || rc=$?
assert_eq "D42g: a key that lands next to the typed exit command gets no Enter (exit 1)" "1 " "$rc $(enter_to e1)"
assert_eq "D42g: the exit command was typed once, without its Enter" 1 "$(sent_exit e1)"
assert_eq "D42g: that session keeps running and stays open" "yes running" "$(alive "$p" && echo yes || echo no) $(rec e1 .status)"
assert_contains "D42g: the refusal says no Enter was sent" "$out" "no Enter was sent"
assert_eq "D42g: one owner-action line and one held record" "1 1" "$(owner_actions e1) $(held e1)"
assert_eq "D42g: the closing flag is removed" no "$([ -e "$run/sessions/e1.closing" ] && echo yes || echo no)"
# A retry while the person's key still sits next to the typed exit command: that is a draft, so
# nothing is cleared or typed again, and the owner already has the line that tells them so.
rc=0; HO_FAKE_TERM_ECHO_EXTRA=x "$h" session "$run" close e1 >/dev/null 2>&1 || rc=$?
assert_eq "D42g: a retry over the typed exit command and a person's key types nothing (exit 1)" "1 1 " "$rc $(sent_exit e1) $(enter_to e1)"
assert_eq "D42g: the retry adds no second owner-action line" 1 "$(owner_actions e1)"
assert_eq "I: a held close writes no re-read line" 0 "$(jq -c 'select(.kind == "session-close-reread" and .name == "e1")' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
# Close once (A/B run 3 of 1.0.1): a retry that finds only the engine's own exit command there
# clears it with the runtime's clear key, types the exit command again and closes.
rc=0; "$h" session "$run" close e1 >/dev/null 2>&1 || rc=$?
assert_eq "close once: a retry over only the typed exit command clears it and closes (0)" "0 2 closed" "$rc $(sent_exit e1) $(rec e1 .status)"
assert_eq "close once: that session's process has ended" yes "$(wait_gone "$p" && echo yes || echo no)"

# A busy mark that appears during the Enter delay gets no Enter.
cp "$proj/.harness/config.json" "$base/c133.bak"
set_delay 2
launch e2 >/dev/null; shown e2
p=$(rec e2 .pid)
"$h" session "$run" close e2 > "$base/e2.out" 2>&1 &
cp2=$!
i=0; while [ ! -s "$(fin e2)" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
printf 'Thinking (esc to interrupt)\n%s\n\033[39m> \n%s\n' "$rule" "$rule" > "$(fout e2)"
rc=0; wait "$cp2" || rc=$?
cp "$base/c133.bak" "$proj/.harness/config.json"; set_delay 0
assert_eq "D42g: a busy mark during the Enter delay gets no Enter (exit 1)" "1 " "$rc $(enter_to e2)"
assert_eq "D42g: that session keeps running" yes "$(alive "$p" && echo yes || echo no)"
assert_eq "D42g: one owner-action line for it" 1 "$(owner_actions e2)"
assert_eq "D42g: no ledger line holds screen text" "" "$(grep -F e2 "$run/ledger.jsonl" | grep -F 'Thinking' || true)"

# The normal case: the line holds exactly the exit command, so Enter goes and the session ends.
launch e3 >/dev/null; shown e3
p=$(rec e3 .pid)
assert_exit "D42g: on an exact input line the close sends Enter and goes through" 0 "$h" session "$run" close e3
ops=$(calls | awk -v h="$(rec e3 .handle)" '$3 == h && ($2 == "send-text" || $2 == "capture" || $2 == "key") { print $2 }' | sed -n '/send-text/,$p' | uniq | paste -sd ' ' -)
assert_eq "D42g: the text and the Enter are separate calls, with a screen read between them" "send-text capture key" "$ops"
assert_eq "D42g: its process has ended" yes "$(wait_gone "$p" && echo yes || echo no)"
# Item I (build lead, from the real iTerm2 check): a screen re-read that passes writes one ledger
# line with a fixed phrase and no screen text; a held close writes none.
reread() { jq -c --arg n "$1" 'select(.kind == "session-close-reread" and .name == $n)' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
assert_eq "I: the passed re-read before Enter writes one ledger line" 1 "$(reread e3)"
assert_contains "I: the line holds the fixed phrase" "$(jq -r 'select(.kind == "session-close-reread" and .name == "e3") | .result' "$run/ledger.jsonl")" "the input line held exactly the exit command"
assert_eq "I: the line holds the session ID and no screen text" "yes" \
  "$(jq -e --arg s "$(rec e3 .session_id)" 'select(.kind == "session-close-reread" and .name == "e3") | .session_id == $s and (keys - ["ts", "run", "kind", "actor", "name", "session_id", "result"] | length == 0)' "$run/ledger.jsonl" >/dev/null && echo yes || echo no)"
assert_eq "I: a held close writes no re-read line" 0 "$(reread e2)"
# home#257 (F20 of home#253): a screen that settles after a moment (the first read after typing
# shows one key more) is read again, as delivery does; the next read is exact, so Enter goes.
launch e4 >/dev/null; shown e4
p=$(rec e4 .pid)
rc=0; HO_FAKE_TERM_ECHO_EXTRA=x HO_FAKE_TERM_ECHO_EXTRA_READS=1 "$h" session "$run" close e4 >/dev/null 2>&1 || rc=$?
assert_eq "F20: a settling screen is read again and the close goes through (0)" "0 closed" "$rc $(rec e4 .status)"
assert_eq "F20: the exit command was typed once" 1 "$(sent_exit e4)"
assert_eq "F20: its process has ended" yes "$(wait_gone "$p" && echo yes || echo no)"
assert_eq "F20: no owner action for it" 0 "$(owner_actions e4)"
# home#257 (F24 of home#253): the typed exit command opens the runtime's command menu under the
# box. Its rows are not the status area while the input line holds a command, so Enter goes.
printf '%s\n\033[39m> /exit\n%s\n  \342\235\257 /exit                Exit the CLI\n    /context             Show what fills the context\n    /gsd:x (MCP)         GSD command: x\n' "$rule" "$rule" > "$base/menu-typed.txt"
launch e5 >/dev/null; shown e5
p=$(rec e5 .pid)
rc=0; HO_FAKE_TERM_TYPED_SCREEN="$base/menu-typed.txt" "$h" session "$run" close e5 >/dev/null 2>&1 || rc=$?
assert_eq "F24: with the command menu open under the box the close goes through (0)" "0 closed" "$rc $(rec e5 .status)"
assert_eq "F24: its process has ended" yes "$(wait_gone "$p" && echo yes || echo no)"
# The same rows under an empty input line are no status area: the close holds.
launch e6 >/dev/null; shown e6
printf '%s\n\033[39m> \n%s\n    /context             Show what fills the context\n' "$rule" "$rule" > "$(fout e6)"
rc=0; "$h" session "$run" close e6 >/dev/null 2>&1 || rc=$?
assert_eq "F24: menu rows under an empty input line still hold the close (1)" "1 " "$rc $(typed_into e6)"

# ---- A/B finding 4: dim suggested text on the idle input line (tmux) ---------------------------
# Delivery reads dim suggested text in the runtime's suggestion style as an empty input line
# (H-099); the close gate reads the screen the same way, so a suggestion never holds a close.
screens="$HO_TESTS_DIR/fixtures/screens"
launch s1 >/dev/null; shown s1
p=$(rec s1 .pid)
cat "$screens/suggestion.txt" > "$(fout s1)"
rc=0; out=$("$h" session "$run" close s1 2>&1) || rc=$?
assert_eq "D42g, H-099: dim suggested text on tmux is no draft; the close goes through (exit 0)" 0 "$rc"
assert_eq "D42g, H-099: no owner-action line for the suggestion" 0 "$(owner_actions s1)"
assert_eq "D42g, H-099: the process has ended" yes "$(wait_gone "$p" && echo yes || echo no)"
# ---- run end: the engine's own orchestrator or watcher with an unknown screen ----------------------
# Field report (A/B of 1.0.0-beta.1): at run end the watcher's close was held twice with "no idle
# input line", 8 s after its Stop, and a person had to type the exit command. Agent decision
# (under D37, pending the spec text): for this run's orchestrator or watcher after the run end,
# an unknown read of a box that was found, closed and empty (a line under it that is not the
# status area, or a prompt not in the idle colour) may close when the hook log proves idle
# (H-089: newest event Stop, no open tool call). A draft, a hold, a busy mark, a screen with no
# input line, an open tool call, a worker, or a run that has not ended still hold (D42g, H-135).
odd="  zq unknown footer 7"
lw() { "$h" session "$run" launch --role "$1" --name "$2" --cwd "$proj/src" --prompt "$base/prompt.md"; }
hp() { jq -c --arg n "$1" 'select(.kind == "session-close-hook-proof" and .name == $n)' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
for n in k1 k2 k3 k4 k6 k7; do lw watcher "$n" >/dev/null; shown "$n"; done
lw worker k5 >/dev/null; shown k5
for n in k1 k2 k4 k5; do printf 'done\n\n%s\n\033[39m> \n%s\n%s\n' "$rule" "$rule" "$odd" > "$(fout "$n")"; done
printf 'done\n\n%s\n\033[39m> half a plan\n%s\n%s\n' "$rule" "$rule" "$odd" > "$(fout k3)"
printf 'Pick one of these\n  1. First choice\n  2. Second choice\n' > "$(fout k6)"
k1p=$(rec k1 .pid)
rc=0; out=$("$h" session "$run" close k1 2>&1) || rc=$?
assert_eq "D42g: before the run end, the watcher's unknown screen is held and nothing is typed (exit 1)" "1 " "$rc $(typed_into k1)"
assert_contains "D42g: the refusal says no idle input line shows" "$out" "no idle input line"
jq -cn '{ts: (now | todate), run: "x", kind: "run-end", reason: "stop"}' | jq -c --arg r "$(basename "$run")" '.run = $r' >> "$run/ledger.jsonl"
assert_exit "run end: the watcher with a line under its box that is not the status area closes on the hook-log proof" 0 "$h" session "$run" close k1
assert_eq "run end: its process has ended" yes "$(wait_gone "$k1p" && echo yes || echo no)"
assert_eq "run end: one hook-proof ledger line, with fixed fields and no screen text" "1 yes" \
  "$(hp k1) $(jq -e 'select(.kind == "session-close-hook-proof" and .name == "k1") | (keys - ["ts", "run", "kind", "actor", "name", "session_id", "result"] | length == 0) and (tostring | contains("zq") | not)' "$run/ledger.jsonl" >/dev/null && echo yes || echo no)"
assert_eq "run end: the exit command was typed with its Enter after the re-read" "1 yes" \
  "$(calls | grep -cE "send-text $(rec k1 .handle) /exit$") $([ -n "$(calls | grep -E "key $(rec k1 .handle) Enter")" ] && echo yes || echo no)"
# An open tool call: the hook log does not prove idle.
jq -cn --arg s "$(rec k2 .session_id)" '(now | floor) as $t | {t: $t, ts: ($t | todate), event: "PreToolUse", session_id: $s, tool: "Bash", tool_use_id: "toolu_k2"}' >> "$run/hooks.jsonl"
rc=0; "$h" session "$run" close k2 >/dev/null 2>&1 || rc=$?
assert_eq "H-089: at run end, an unknown screen with an open tool call is held and nothing is typed (exit 1)" "1 0" "$rc $(hp k2)"
assert_eq "H-089: nothing reached that session" "" "$(typed_into k2)"
# A draft in the box still wins over the hook log.
rc=0; out=$("$h" session "$run" close k3 2>&1) || rc=$?
assert_eq "D42g: at run end, a draft above an odd line is held and nothing is typed (exit 1)" "1 " "$rc $(typed_into k3)"
assert_contains "D42g: the refusal names the draft" "$out" "text typed by a person"
# A worker never gets the fallback.
rc=0; "$h" session "$run" close k5 >/dev/null 2>&1 || rc=$?
assert_eq "D42g: at run end, a worker's unknown screen is held and nothing is typed (exit 1)" "1  0" "$rc $(typed_into k5) $(hp k5)"
# No input line at all (a dialog): nothing is typed into it.
rc=0; "$h" session "$run" close k6 >/dev/null 2>&1 || rc=$?
assert_eq "D42g: at run end, a watcher showing a dialog is held and nothing is typed (exit 1)" "1  0" "$rc $(typed_into k6) $(hp k6)"
# A prompt in another colour than the idle one, the box empty: the hook log proves idle.
k4p=$(rec k4 .pid)
printf 'done\n\n%s\n\033[36m> \n%s\n' "$rule" "$rule" > "$(fout k4)"
assert_exit "run end: a watcher whose prompt is not in the idle colour closes on the hook-log proof" 0 "$h" session "$run" close k4
assert_eq "run end: that process has ended" yes "$(wait_gone "$k4p" && echo yes || echo no)"
# The busy colour of the prompt still holds, also with the hook-log proof.
k2s=$(rec k2 .session_id)
jq -cn --arg s "$k2s" '(now | floor) as $t | {t: $t, ts: ($t | todate), event: "PostToolUse", session_id: $s, tool: "Bash", tool_use_id: "toolu_k2"}, {t: $t, ts: ($t | todate), event: "Stop", session_id: $s}' >> "$run/hooks.jsonl"
printf 'done\n\n%s\n\033[38;5;246m> \n%s\n%s\n' "$rule" "$rule" "$odd" > "$(fout k2)"
rc=0; out=$("$h" session "$run" close k2 2>&1) || rc=$?
assert_eq "H-135: at run end, a prompt in the busy colour is held and nothing is typed (exit 1)" "1  0" "$rc $(typed_into k2) $(hp k2)"
assert_contains "H-135: the refusal says the session is busy" "$out" "busy"
# A tool call that opens after the exit command is typed and before Enter: the hook log no longer
# proves idle, so no Enter is sent (external review P2 on #164).
printf 'done\n\n%s\n\033[39m> \n%s\n%s\n' "$rule" "$rule" "$odd" > "$(fout k7)"
set_delay 2
"$h" session "$run" close k7 > "$base/k7.out" 2>&1 &
k7c=$!
i=0; while ! calls | grep -qE "send-text $(rec k7 .handle) /exit$" && [ "$i" -lt 80 ]; do sleep 0.1; i=$((i + 1)); done
jq -cn --arg s "$(rec k7 .session_id)" '(now | floor) as $t | {t: $t, ts: ($t | todate), event: "PreToolUse", session_id: $s, tool: "Bash", tool_use_id: "toolu_k7"}' >> "$run/hooks.jsonl"
rc=0; wait "$k7c" || rc=$?
set_delay 0
assert_eq "H-089: a tool call opened before Enter: no Enter is sent and the close is held (exit 1)" "1 no" \
  "$rc $([ -n "$(calls | grep -E "key $(rec k7 .handle) Enter")" ] && echo yes || echo no)"
assert_contains "H-089: the owner is told the hook log no longer proves idle" \
  "$(jq -r 'select(.kind == "owner-action") | .why' "$run/ledger.jsonl")" "hook log no longer proves idle"

# ---- the held line names the check that failed (build lead, after the run-end field report) ------
# A close held on an unknown screen writes the fixed sub-reason of the screen reader in the field
# "screen" of its session-close-held line, so the next real hold shows its cause. Fixed phrases
# only: never screen text. Other holds (a draft, a busy session) carry no such field.
hscreen() { jq -r --arg n "$1" 'select(.kind == "session-close-held" and .name == $n) | .screen // "none"' "$run/ledger.jsonl" | tail -n 1; }
assert_eq "held line: a dialog names the missing input line" \
  "no idle input line of the runtime is shown (a dialog, a notice or an unknown screen)" "$(hscreen k6)"
assert_contains "held line: a line under the box names the status area check" "$(hscreen k5)" "a line under the input box is not the runtime's status area"
assert_eq "held line: the sub-reason holds no screen text" "" \
  "$(jq -c 'select(.kind == "session-close-held" and (.name == "k5" or .name == "k6"))' "$run/ledger.jsonl" | grep -E 'zq|Pick one|choice' || true)"
assert_eq "held line: a draft and a busy hold carry no sub-reason" "none none" "$(hscreen k3) $(hscreen k2)"

# ---- A/B re-run of the 1.0.1 candidate: a link wrapper on the screen -------------------------------
# Field report: at run end the watcher's close was held every time with "the screen holds escape
# codes that cannot be read", the hook log proving it idle. A real capture showed the cause: after a
# turn that names a file, the styled capture wraps the file name in a terminal link (OSC 8: ESC ]
# 8 ; params ; URI ESC \, closed by ESC ] 8 ; ; ESC \), which the CSI strip leaves. Agent decision
# (under D37): the runtime data names its link OSC number (screen.link_osc); only that complete,
# single-line, printable form is stripped, and any other escape still reads as unknown (fail-closed,
# PR #95 review round 7). The link text and URI here are synthetic.
E=$(printf '\033')
lnk="${E}]8;id=7;file:///x/y.z${E}\\y.z${E}]8;;${E}\\"
# The run above has ended; these sessions start in a run of their own.
run=$("$h" run new)
held_esc() { jq -r --arg n "$1" 'select(.kind == "session-close-held" and .name == $n) | .screen // ""' "$run/ledger.jsonl" | tail -n 1; }
for n in o1 o2 o3 o4 o5 o6 o7; do launch "$n" >/dev/null; shown "$n"; done
o1p=$(rec o1 .pid)
printf 'Wrote %s\n\n%s\n\033[39m> \033[2mrun the tests\033[0m\n%s\n' "$lnk" "$rule" "$rule" > "$(fout o1)"
rc=0; out=$("$h" session "$run" close o1 2>&1) || rc=$?
assert_eq "D42g: a link wrapper above an empty box with a dim suggestion does not hold the close (exit 0)" 0 "$rc"
assert_eq "D42g: no owner-action line for the link wrapper" 0 "$(owner_actions o1)"
assert_eq "D42g: the session with the link wrapper has ended" yes "$(wait_gone "$o1p" && echo yes || echo no)"
# Another OSC number, an open link, a control byte in the URI and a non-CSI escape stay unknown.
printf 'Wrote %s]0;title%s\\\n\n%s\n\033[39m> \n%s\n' "$E" "$E" "$rule" "$rule" > "$(fout o2)"
printf 'Wrote %s]8;;file:///x/y.z\n\n%s\n\033[39m> \n%s\n' "$E" "$rule" "$rule" > "$(fout o3)"
printf 'Wrote %s]8;;file:///x/\001y.z%s\\y.z%s]8;;%s\\\n\n%s\n\033[39m> \n%s\n' "$E" "$E" "$E" "$E" "$rule" "$rule" > "$(fout o4)"
printf 'Wrote %sPq%s\\\n\n%s\n\033[39m> \n%s\n' "$E" "$E" "$rule" "$rule" > "$(fout o5)"
for n in o2 o3 o4 o5; do
  rc=0; "$h" session "$run" close "$n" >/dev/null 2>&1 || rc=$?
  assert_eq "fail-closed: an escape that is not the runtime's link form ($n) still holds the close and types nothing" \
    "1 the screen holds escape codes that cannot be read" "$rc $(held_esc "$n")$(typed_into "$n")"
done
# A link inside the box is text typed by a person; a link above a busy session is still busy.
printf 'done\n\n%s\n\033[39m> see %s\n%s\n' "$rule" "$lnk" "$rule" > "$(fout o6)"
rc=0; out=$("$h" session "$run" close o6 2>&1) || rc=$?
assert_eq "D42g: a link on the input line is a draft; nothing is typed (exit 1)" "1 " "$rc $(typed_into o6)"
assert_contains "D42g: the refusal names the draft" "$out" "text typed by a person"
printf 'Wrote %s\nThinking (esc to interrupt)\n%s\n\033[39m> \n%s\n' "$lnk" "$rule" "$rule" > "$(fout o7)"
rc=0; out=$("$h" session "$run" close o7 2>&1) || rc=$?
assert_eq "H-135: a link above a busy session: the close types nothing (exit 1)" "1 " "$rc $(typed_into o7)"
assert_contains "H-135: the refusal says the session is busy" "$out" "busy"

# home#231 (PR #207 review): a close whose read cannot judge the screen keeps nothing, so an
# earlier close's screen is never shown as its evidence.
launch e1 >/dev/null; shown e1
printf 'stale evidence\n' > "$run/screen/e1.close-judged.txt"
printf '\033c' >> "$(fout e1)"
rc=0; "$h" session "$run" close e1 >/dev/null 2>&1 || rc=$?
assert_eq "home#231: the close over an unreadable screen is held (exit 1)" 1 "$rc"
assert_eq "home#231: an unreadable close leaves no earlier screen as its evidence" "" "$(cat "$run/screen/e1.close-judged.txt" 2>/dev/null)"
