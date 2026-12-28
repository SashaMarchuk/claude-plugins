: "${HO_TESTS_DIR:?start this file with tests/run.sh t_sessions_close_panel.sh}"
# The exit panel after a close's Enter (H-081 graceful close; D42g, H-135 gate; H-099 no other
# key). A session with background work running may answer the exit command with a panel that
# asks whether to stop that work. The close of an engine-launched session then picks the one
# choice that stops the work and exits, with the key the runtime profile names, and confirms the
# process ended. The choice that moves the work to the background is never picked. Any other
# panel or unknown screen keeps today's behaviour: the close times out and the session stays open.
# The panel text and its patterns are synthetic and built here; no runtime screen file is read.
# shellcheck source=sessions-setup.sh
. "$HO_TESTS_DIR/sessions-setup.sh"
mkdir -p "$user/runtimes"
jq '.screen_file = "synth.screen.json"' "$HO_PLUGIN_ROOT/runtimes/claude-code.json" > "$user/runtimes/synth.json"
cat > "$user/runtimes/synth.screen.json" <<'JSON'
{"frame_start": "^│", "frame_end": "│$", "frame_only": "^[╭╰─╮╯]+$", "input_box": "^> ",
 "shapes": [{"id": "permission", "anchor": "zq may the step zq run\\?", "last_nonblank": true}],
 "exit_panel": {"anchor": "zq work runs in the back zq", "choice": "1\\. zq stop it and leave zq",
                "footer": "zq enter picks · esc leaves zq"}}
JSON
jq '.runtime.main = "synth"' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
fbase() { printf '%s/%s' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
shown() { local i=0; while [ ! -s "$(fbase "$1").out" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done; }
bgpid() { local i=0; while [ ! -s "$(fbase "$1").bgpid" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  cat "$(fbase "$1").bgpid" | tee -a "$base/extra.pids"; }
typed_after_exit() { calls | grep -E "send-text $(rec "$1" .handle) " | grep -vF " /exit" || true; }
ledger_kind() { jq -c --arg n "$1" --arg k "$2" 'select(.kind == $k and .name == $n)' "$run/ledger.jsonl"; }

# The panels (synthetic text): unboxed with a cursor mark, and drawn in a box.
# The plain one has the real layout: a top rule, two-space indents, one line per running task,
# the cursor mark on the first choice and a footer.
cat > "$base/panel-plain.txt" <<'TXT'
earlier work of the session
────────────────────────────────────
  zq work runs in the back zq

  zq these stop when you leave:
  shell · zq first task zq
  shell · zq second task zq
  shell · zq third task zq

  ❯ 1. zq stop it and leave zq
    2. zq keep it and leave zq
    3. zq stay zq

  zq enter picks · esc leaves zq
TXT
cat > "$base/panel-box.txt" <<'TXT'
╭──────────────────────────────────╮
│ zq work runs in the back zq      │
│                                  │
│ ❯ 1. zq stop it and leave zq     │
│   2. zq keep it and leave zq     │
│   3. zq stay zq                  │
╰──────────────────────────────────╯
TXT
# Another panel: same header, but no choice that stops the work.
cat > "$base/panel-other.txt" <<'TXT'
 zq work runs in the back zq

 ❯ 1. zq keep it and leave zq
   2. zq stay zq
TXT

# ---- the exit panel: the stop choice is picked, the work stops, the session exits -------------
HO_FAKE_CLAUDE_BG_TASK="$base/panel-plain.txt" launch x1 >/dev/null; shown x1
p=$(rec x1 .pid) bg=$(bgpid x1)
rc=0; out=$("$h" session "$run" close x1 2>&1) || rc=$?
assert_eq "H-081: close through the exit panel succeeds (exit 0)" 0 "$rc"
assert_eq "H-081: the session's process has ended" yes "$(wait_gone "$p" && echo yes || echo no)"
assert_eq "H-081: the record is marked closed" closed "$(rec x1 .status)"
assert_eq "H-081: the background work of the session was stopped" yes "$(wait_gone "$bg" && echo yes || echo no)"
assert_eq "H-099: the only key after the exit command is the stop choice the profile names" "tmux send-text $(rec x1 .handle) 1" "$(typed_after_exit x1)"
assert_eq "H-081: the choice that moves the work to the background is never picked" "" "$(calls | grep -F "send-text $(rec x1 .handle) 2" || true)"
assert_eq "H-081: one ledger line records the panel answer" 1 "$(ledger_kind x1 session-close-exit-panel | wc -l | tr -d ' ')"
assert_eq "I2: the ledger holds no screen text" "" "$(grep -F 'zq' "$run/ledger.jsonl" || true)"
assert_contains "H-081: the close is recorded as exited" "$(ledger_kind x1 session-close)" '"result":"exited"'

# ---- the same panel drawn in a box ----------------------------------------------------------------
HO_FAKE_CLAUDE_BG_TASK="$base/panel-box.txt" launch x2 >/dev/null; shown x2
p=$(rec x2 .pid) bg=$(bgpid x2)
assert_exit "H-081: close through a boxed exit panel succeeds" 0 "$h" session "$run" close x2
assert_eq "H-081: the boxed panel's session and its background work have ended" "yes yes" \
  "$(wait_gone "$p" && echo yes || echo no) $(wait_gone "$bg" && echo yes || echo no)"

# ---- another panel: nothing is pressed, today's time-out holds --------------------------------
HO_FAKE_CLAUDE_BG_TASK="$base/panel-other.txt" launch x3 >/dev/null; shown x3
p=$(rec x3 .pid) bg=$(bgpid x3)
rc=0; "$h" session "$run" close x3 >/dev/null 2>&1 || rc=$?
assert_eq "D42g: a panel without the stop choice gets no key; the close times out (exit 1)" "1 " "$rc $(typed_after_exit x3)"
assert_eq "D42g: that session and its work keep running, left open" "yes yes running" \
  "$(alive "$p" && echo yes || echo no) $(alive "$bg" && echo yes || echo no) $(rec x3 .status)"
assert_eq "D42g: no panel answer is recorded" "" "$(ledger_kind x3 session-close-exit-panel)"

# ---- a quoted copy of the panel, then another dialog: nothing is pressed ---------------------------
# A Markdown-quoted copy of the header and the stop choice in the transcript is not the panel, and
# the dialog at the bottom is another one: a "1" typed there would answer it.
cat > "$base/panel-quoted.txt" <<'TXT'
> zq work runs in the back zq
>
> 1. zq stop it and leave zq

 zq may the step zq run?
 ❯ 1. zq yes
   2. zq no
TXT
HO_FAKE_CLAUDE_BG_TASK="$base/panel-quoted.txt" launch x5 >/dev/null; shown x5
p=$(rec x5 .pid) bg=$(bgpid x5)
rc=0; "$h" session "$run" close x5 >/dev/null 2>&1 || rc=$?
assert_eq "H-099: a quoted copy of the panel above another dialog gets no key; the close times out" "1 " "$rc $(typed_after_exit x5)"
assert_eq "H-099: no panel answer is recorded for the quoted copy" "" "$(ledger_kind x5 session-close-exit-panel)"

# ---- the matcher itself (each rule on its own; nothing is launched) -----------------------------
# panel_rc <capture>: the exit code of the panel match against the synthetic screen data.
panel_rc() {
  local rc=0
  bash -c 'HO_ROOT=$1; for f in common config runtime screen; do . "$1/lib/$f.sh"; done
    ho_screen_exit_panel "$2" "$3"' _ "$HO_PLUGIN_ROOT" "$1" "$user/runtimes/synth.json" 2>/dev/null || rc=$?
  echo "$rc"
}
assert_eq "H-081: the real layout (synthetic text) matches" 0 "$(panel_rc "$base/panel-plain.txt")"
assert_eq "H-081: the boxed panel matches" 0 "$(panel_rc "$base/panel-box.txt")"
cat > "$base/panel-quoted-last.txt" <<'TXT'
earlier work of the session
> zq work runs in the back zq
> 1. zq stop it and leave zq
TXT
assert_eq "H-099: a quoted header and stop choice at the bottom do not match" 1 "$(panel_rc "$base/panel-quoted-last.txt")"
cat > "$base/panel-quoted-choice.txt" <<'TXT'
  zq work runs in the back zq
  > 1. zq stop it and leave zq
    2. zq keep it and leave zq
TXT
assert_eq "H-099: a stop choice written as a quote does not match" 1 "$(panel_rc "$base/panel-quoted-choice.txt")"
{ cat "$base/panel-plain.txt"; printf '  zq a line the panel does not have zq\n'; } > "$base/panel-extra.txt"
assert_eq "H-099: a panel with an unknown line below its choices does not match" 1 "$(panel_rc "$base/panel-extra.txt")"
{ sed '$d' "$base/panel-plain.txt"; printf '  > 3. zq stay zq\n'; } > "$base/panel-quoted-below.txt"
assert_eq "H-099: a quoted numbered line below the stop choice does not match" 1 "$(panel_rc "$base/panel-quoted-below.txt")"

# ---- a runtime profile that names no exit panel key: today's behaviour ---------------------------
jq 'del(.exit_panel)' "$user/runtimes/synth.json" > "$base/s.json" && mv "$base/s.json" "$user/runtimes/synth.json"
HO_FAKE_CLAUDE_BG_TASK="$base/panel-plain.txt" launch x4 >/dev/null; shown x4
p=$(rec x4 .pid) bg=$(bgpid x4)
rc=0; "$h" session "$run" close x4 >/dev/null 2>&1 || rc=$?
assert_eq "D37-RUNTIME-1: with no key in the profile nothing is pressed; the close times out" "1  yes" \
  "$rc $(typed_after_exit x4) $(alive "$p" && echo yes || echo no)"

# ---- the shipped profiles (canary of the data, read without printing it) ---------------------------
# The key is one digit, and the shipped stop choice pattern starts with that same digit, so the
# key cannot pick another choice of the panel. The codex profile names no panel.
key=$(jq -r '.exit_panel.choose_key // "" | strings' "$HO_PLUGIN_ROOT/runtimes/claude-code.json")
assert_eq "D37-RUNTIME-1: the shipped claude-code profile names one digit as the exit panel key" yes \
  "$(printf '%s' "$key" | grep -qx '[1-9]' && echo yes || echo no)"
assert_eq "D37-RUNTIME-1: the shipped screen data has the panel header and a stop choice for that key" yes \
  "$(jq -e --arg k "$key" '(.exit_panel.anchor | type == "string" and length > 0)
      and (.exit_panel.choice | type == "string" and startswith($k + "\\."))' \
      "$HO_PLUGIN_ROOT/runtimes/claude-code.screen.json" >/dev/null 2>&1 && echo yes || echo no)"
assert_eq "D37-RUNTIME-1: the codex profile names no exit panel" no \
  "$(jq -e '.exit_panel' "$HO_PLUGIN_ROOT/runtimes/codex.json" >/dev/null 2>&1 && echo yes || echo no)"
assert_eq "H-099: the shipped screen data names the panel footer" yes \
  "$(jq -e '.exit_panel.footer | type == "string" and length > 0' \
      "$HO_PLUGIN_ROOT/runtimes/claude-code.screen.json" >/dev/null 2>&1 && echo yes || echo no)"
