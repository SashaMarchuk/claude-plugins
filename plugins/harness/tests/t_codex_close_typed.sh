: "${HO_TESTS_DIR:?start this file with tests/run.sh t_codex_close_typed.sh}"
# Locales: C en_US.UTF-8
# home#186: the read-back after the exit command is typed into a Codex session, before Enter. With
# /quit on the input line Codex shows its command popup line ("› /quit  exit Codex") above the
# input line, hides the shortcuts line and, in a narrow terminal, wraps the model line instead of
# cutting it. The typed screens are real captures of Codex 0.171.0 at 200, 60 and 44 columns
# (fixtures/screens-codex/quit-typed-*.txt), styled as tmux gives them and plain as iTerm2 does.
# Each must read as exactly the exit command, so the close sends Enter. Anything else fails closed.
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log" HO_FAKE_CODEX_HOLD_MAX=600
mkdir -p "$CODEX_HOME"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}, "delivery": {"wait_seconds": 3}}\n' > "$user/config.json"
cxscreens="$HO_TESTS_DIR/fixtures/screens-codex"
fbase() { printf '%s/%s' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
has_start() { grep -F "\"$1\"" "$run/hooks.jsonl" 2>/dev/null | jq -e 'select(.event == "SessionStart")' >/dev/null; }
wait_start() { local i=0; while ! has_start "$(rec "$1" .session_id)" && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done; }
strip() { LC_ALL=C sed -E "s/$(printf '\033')\\[[0-?]*[ -\\/]*[@-~]//g" "$1"; }
n=0
# open <idle fixture> <styled|plain>: a new Codex session whose idle screen is that fixture.
open() {
  n=$((n + 1))
  HO_FAKE_CODEX_TID=$(printf '33333333-aaaa-4bbb-8ccc-%012d' "$n") launch "cc$n" >/dev/null 2>&1 || true
  wait_start "cc$n"
  if [ "$2" = plain ]; then strip "$cxscreens/$1.txt" > "$(fbase "cc$n").out"; else cp "$cxscreens/$1.txt" "$(fbase "cc$n").out"; fi
}
# typed <fixture> <styled|plain>: the screen shown while typed text waits.
typed() {
  if [ "$2" = plain ]; then strip "$cxscreens/$1.txt" > "$base/typed.txt"; else cp "$cxscreens/$1.txt" "$base/typed.txt"; fi
  export HO_FAKE_TERM_TYPED_SCREEN="$base/typed.txt"
}

for w in 200 60 44; do
  for how in styled plain; do
    open idle-45 "$how"
    typed "quit-typed-$w" "$how"
    pid=$(rec "cc$n" .pid)
    rc=0; out=$("$h" session "$run" close "cc$n" 2>&1) || rc=$?
    assert_eq "home#186: /quit typed at $w columns ($how) reads as exactly the exit command; close goes (exit 0)" "0" "$rc"
    wait_gone "$pid" && ok "home#186: the Codex process at $w columns ($how) has ended" \
      || bad "home#186: the Codex process at $w columns ($how) has ended" "pid $pid alive: $out"
  done
done

# Fail closed: more on the input line than the exit command.
open idle-45 styled
strip "$cxscreens/quit-typed-44.txt" | sed 's|^› /quit$|› /quit now|' > "$base/typed.txt"
export HO_FAKE_TERM_TYPED_SCREEN="$base/typed.txt"
rc=0; out=$("$h" session "$run" close "cc$n" 2>&1) || rc=$?
assert_eq "home#186: other text after /quit gets no Enter (exit 1)" "1" "$rc"
assert_contains "home#186: it is held as not exactly the exit command" "$out" "did not hold exactly the exit command"
assert_contains "home#231: the held close keeps the screen of the check before Enter" "$(cat "$run/screen/cc$n.close-judged.txt" 2>/dev/null)" "/quit now"
assert_eq "home#231: no second kept screen is left beside it" "" "$(ls "$run/screen" | grep -F '.next' || true)"
assert_eq "home#186: the session with more text is still running" "running" "$(rec "cc$n" .status)"

# Fail closed: more lines under the box than the model line and its two wraps.
open idle-45 styled
{ strip "$cxscreens/quit-typed-44.txt"; printf '  one more line\n  and another\n'; } > "$base/typed.txt"
rc=0; out=$("$h" session "$run" close "cc$n" 2>&1) || rc=$?
assert_eq "home#186: lines past the model line and two wraps get no Enter (exit 1)" "1" "$rc"
assert_eq "home#186: that session is still running" "running" "$(rec "cc$n" .status)"
unset HO_FAKE_TERM_TYPED_SCREEN
