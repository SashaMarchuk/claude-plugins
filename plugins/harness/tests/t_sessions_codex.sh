: "${HO_TESTS_DIR:?start this file with tests/run.sh t_sessions_codex.sh}"
# Locales: C en_US.UTF-8
# Codex in a terminal (runtime codex, modes interactive): launch with the liveness hooks as -c
# launch arguments, the Codex session ID learned from the SessionStart hook, the rollout
# transcript, delivery through codex queue and the typed fallback, the screen gate of a screen
# with no input frame (idle proven by the hook log only), close with /quit, and resume by the
# Codex session ID. The fake codex (tests/fake-bin/codex) stands for the terminal UI; the
# screens under fixtures/screens-codex are captures of a real Codex 0.171.0 terminal UI.
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log" HO_FAKE_CODEX_HOLD_MAX=600
mkdir -p "$CODEX_HOME"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}, "delivery": {"wait_seconds": 3}}\n' > "$user/config.json"
cxscreens="$HO_TESTS_DIR/fixtures/screens-codex"
fbase() { printf '%s/%s' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
rollout() { ls "$CODEX_HOME"/sessions/*/*/*/rollout-*-"$1".jsonl 2>/dev/null | head -n 1; }
# wait_for <what> <command...>: up to 30 s.
wait_for() { local i=0; shift; while ! "$@" && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done; "$@"; }
hookline() { grep -F "\"$1\"" "$run/hooks.jsonl" 2>/dev/null | jq -r --arg e "$2" 'select(.event == $e) | .runtime_session_id // empty' | head -n 1; }
has_start() { [ -n "$(hookline "$1" SessionStart)" ]; }

# ---- launch ----------------------------------------------------------------------------------
tid1=11111111-aaaa-4bbb-8ccc-000000000001
rc=0; out=$(HO_FAKE_CODEX_TID=$tid1 launch cx1 2>&1) || rc=$?
assert_eq "home#186 item I: Codex has no pre-trust, and the ledger says why, not a bare exit code" \
  "the runtime profile has no pre-trust data; this runtime takes the project's trust" \
  "$(jq -r 'select(.kind == "pretrust-skipped" and .name == "cx1") | .reason' "$run/ledger.jsonl")"
assert_eq "Codex terminal: a worker launches on codex (exit 0)" "0" "$rc"
sid1=$(rec cx1 .session_id)
assert_eq "Codex terminal: the record says interactive" "codex interactive" "$(rec cx1 '.runtime + " " + .mode')"
logged '--no-alt-screen' "$base/codex.log"
argv=$(grep -- '--no-alt-screen' "$base/codex.log" | head -n 1)
assert_contains "Codex terminal: the UI runs inline, so its screen can be read" "$argv" "--no-alt-screen"
assert_contains "Codex terminal: hooks passed as arguments run without the review dialog" "$argv" "--dangerously-bypass-hook-trust"
assert_contains "Codex terminal: the update dialog is kept off" "$argv" "check_for_update_on_startup=false"
assert_contains "Codex terminal: the SessionStart hook is a -c value" "$argv" "hooks.SessionStart=[{hooks=[{type=\"command\",command=\""
assert_contains "Codex terminal: each hook command carries the harness session ID" "$argv" "run-settings $sid1\""
assert_contains "Codex terminal: the prompt is the last argument" "$argv" "do the work"
wait_for x has_start "$sid1" || true
assert_eq "Codex terminal: the SessionStart hook line names the Codex session ID" "$tid1" "$(hookline "$sid1" SessionStart)"
assert_eq "Codex terminal: the hook line keeps the harness session ID" "" \
  "$(jq -r --arg s "$tid1" 'select(.session_id == $s) | .event' "$run/hooks.jsonl")"
st=$("$h" session "$run" status cx1)
assert_eq "Codex terminal: the session reads working" "working" "$(printf '%s' "$st" | jq -r .liveness)"
assert_contains "Codex terminal: its transcript is the rollout file of the Codex session ID" \
  "$("$h" session "$run" read cx1 transcript 2>&1)" "do the work"

# ---- delivery through codex queue ---------------------------------------------------------------
rc=0; out=$("$h" session "$run" deliver cx1 --id cxqueue-1 --text "say ready" 2>&1) || rc=$?
assert_eq "Codex terminal: codex queue delivers (exit 0)" "0" "$rc"
assert_contains "Codex terminal: the message route proves it in the rollout" "$out" "DELIVERED id=cxqueue-1"
assert_contains "Codex terminal: the route is the message route" "$out" "route=message"
assert_contains "Codex terminal: codex queue runs in the session's own Codex folder" "$(cat "$base/codex.log")" "queue home=$CODEX_HOME"
assert_eq "Codex terminal: the record keeps the Codex session ID" "$tid1" "$(rec cx1 '.runtime_session_id // ""')"
assert_eq "Codex terminal: nothing was typed for a queued message" "" "$(cat "$(fbase cx1).in")"

# ---- typed fallback after a proven failure of codex queue -----------------------------------------
rc=0; out=$(HO_FAKE_CODEX_QUEUE=fail "$h" session "$run" deliver cx1 --id cxqueue-2 --text "say two" 2>&1) || rc=$?
assert_eq "Codex terminal: a failed queue falls back to typing on an idle screen (exit 0)" "0" "$rc"
assert_contains "Codex terminal: the typed instruction is proven in the rollout" "$out" "DELIVERED id=cxqueue-2"
assert_contains "Codex terminal: the typed line reached the input" "$(cat "$(fbase cx1).in")" "cxqueue-2: say two"

# Real Codex screens: nothing is typed unless the screen shows an empty input line, no busy mark
# and no dialog, and the hook log proves idle.
gate() { # <fixture> <id>: deliver with the queue failing, over that screen
  cp "$cxscreens/$1.txt" "$(fbase cx1).out"
  HO_FAKE_CODEX_QUEUE=fail "$h" session "$run" deliver cx1 --id "$2" --text "x" 2>&1 || true
}
in_before=$(cat "$(fbase cx1).in")
assert_contains "Codex screen: a busy turn gets nothing typed" "$(gate busy cxgate-1)" "busy"
assert_contains "Codex screen: a draft gets nothing typed" "$(gate draft cxgate-2)" "typed by the user"
assert_contains "Codex screen: a draft with the warnings badge alone under it is a draft" "$(gate draft-badge cxgate-9)" "typed by the user"
assert_contains "Codex screen: the folder trust dialog gets nothing typed" "$(gate trust cxgate-3)" "no idle input line"
assert_contains "Codex screen: the hook review dialog gets nothing typed" "$(gate hooks-review cxgate-4)" "no idle input line"
assert_contains "Codex screen: the update dialog gets nothing typed" "$(gate update cxgate-5)" "no idle input line"
assert_contains "Codex screen: /quit typed under the command menu is a draft" "$(gate quit-typed cxgate-8)" "typed by the user"
assert_eq "Codex screen: nothing was typed for any of them" "$in_before" "$(cat "$(fbase cx1).in")"
out=$(gate idle cxgate-6)
assert_contains "Codex screen: the real idle screen with earlier prompts above is empty, typing goes" "$out" "DELIVERED id=cxgate-6"
# A turn that has started (the newest hook event is not Stop) is never idle, whatever the screen.
printf '{"t":%s,"ts":"x","event":"PreToolUse","session_id":"%s","tool":"Bash","tool_use_id":"exec-9"}\n' "$(date +%s)" "$sid1" >> "$run/hooks.jsonl"
assert_contains "Codex screen: an idle screen with a turn open in the hook log gets nothing typed" "$(gate idle cxgate-7)" "the session is busy"
printf '{"t":%s,"ts":"x","event":"Stop","session_id":"%s"}\n' "$(date +%s)" "$sid1" >> "$run/hooks.jsonl"

# ---- close with /quit ---------------------------------------------------------------------------
cp "$cxscreens/idle.txt" "$(fbase cx1).out"
pid1=$(rec cx1 .pid)
rc=0; out=$("$h" session "$run" close cx1 2>&1) || rc=$?
assert_eq "Codex terminal: close types /quit on a proven idle session (exit 0)" "0" "$rc"
assert_contains "Codex terminal: the exit command is /quit" "$(cat "$(fbase cx1).in")" "/quit"
wait_gone "$pid1" && ok "Codex terminal: the Codex process has ended" || bad "Codex terminal: the Codex process has ended" "pid $pid1 alive"
assert_eq "Codex terminal: the record reads closed" "closed" "$(rec cx1 .status)"

# ---- resume by the Codex session ID -------------------------------------------------------------
rc=0; out=$("$h" session "$run" launch --role worker --name cx1r --cwd "$proj/src" --runtime codex --resume "$sid1" 2>&1) || rc=$?
assert_eq "Codex terminal: a closed Codex session resumes (exit 0)" "0" "$rc"
assert_contains "Codex terminal: the resume names the Codex session ID" "$(grep -- '--no-alt-screen' "$base/codex.log" | tail -n 1)" "resume	$tid1	"
assert_eq "Codex terminal: the resumed record keeps the harness session ID" "$sid1" "$(rec cx1r .session_id)"
assert_eq "Codex terminal: the resumed record knows the Codex session ID" "$tid1" "$(rec cx1r '.runtime_session_id // ""')"
# Before its first prompt a resumed session has no hook event of its own; the newest line of
# its session ID is the earlier session's SessionEnd, which must not read as an ended session.
assert_eq "Codex terminal: a resumed session before its first prompt reads alive, not ended" "working alive" \
  "$("$h" session "$run" status cx1r 2>/dev/null | jq -r '.liveness + " " + .process')"
rc=0; out=$("$h" session "$run" deliver cx1r --id cxqueue-3 --text "go on" 2>&1) || rc=$?
assert_contains "Codex terminal: the resumed session takes a queued message" "$out" "DELIVERED id=cxqueue-3"

# A session whose Codex ID never came (no SessionStart hook ran) cannot be resumed by it.
rc=0; HO_FAKE_CODEX_NO_HOOKS=1 launch cx2 >/dev/null 2>&1 || rc=$?
assert_eq "Codex terminal: a session with no hook still launches (exit 0)" "0" "$rc"
sid2=$(rec cx2 .session_id)
pid2=$(rec cx2 .pid); ho_test_kill "$pid2"; wait_gone "$pid2" || true
"$h" session "$run" close cx2 >/dev/null 2>&1 || true
rc=0; out=$("$h" session "$run" launch --role worker --name cx2r --cwd "$proj/src" --runtime codex --resume "$sid2" 2>&1) || rc=$?
assert_eq "Codex terminal: a resume with no known Codex session ID is refused (exit 65)" "65" "$rc"
assert_contains "Codex terminal: the refusal says why" "$out" "runtime session ID"
assert_eq "Codex terminal: the session with no hook has no transcript to deliver against" "" \
  "$("$h" session "$run" read cx2 transcript 2>/dev/null | grep -F "do the work" || true)"

# ---- the profile -----------------------------------------------------------------------------
f="$HO_PLUGIN_ROOT/runtimes/codex.json"
assert_eq "Codex terminal: the shipped profile lists both modes" '["interactive","noninteractive"]' "$(jq -c .modes "$f")"
assert_eq "Codex terminal: the screen pattern file is shipped" "ok" "$([ -f "$HO_PLUGIN_ROOT/runtimes/$(jq -r .screen_file "$f")" ] && echo ok)"
