: "${HO_TESTS_DIR:?start this file with tests/run.sh t_term_panes.sh}"
# home#446: sessions of a run share an iTerm2 tab as panes (terminal.sessions_per_tab, default 3).
HO_ROOT=$HO_PLUGIN_ROOT
for l in common files config run term; do . "$HO_PLUGIN_ROOT/lib/$l.sh"; done
base=$(cd -P "$PWD" && pwd)
proj="$base/proj"
mkdir -p "$proj/.harness" "$base/user"
export HO_PROJECT_DIR="$proj" HO_USER_DIR="$base/user"
printf '{"schemaVersion":2}\n' > "$base/user/config.json"
set_per() { # set_per <number, or nothing for the default>
  jq -n --arg n "${1-}" '{schemaVersion: 2, terminal: ({app: "iterm2"} + (if $n == "" then {} else {sessions_per_tab: ($n | tonumber)} end))}' > "$proj/.harness/config.json"
}
set_per ""
select_config "$proj"
HO_RUN_DIR=$("$HO_PLUGIN_ROOT/bin/harness" run new) HO_RUN_ID=$(basename "$HO_RUN_DIR")
launcher="$base/l.sh"
printf '#!/bin/bash\necho ready\nsleep 60\n' > "$launcher"
cleanup() { local f; for f in "$base"/term-*/*.pid; do [ -f "$f" ] && ho_test_kill "$(cat "$f" 2>/dev/null || true)"; done; return 0; }
trap cleanup EXIT
uid() { printf '%08d-0000-4000-8000-%012d\n' "$1" "$1"; }
it_file() { printf '%s/%s' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$1" | tr -c 'A-Za-z0-9-' '_')"; }
fresh() { export HO_FAKE_TERM_DIR="$base/term-$1"; rm -f "$HO_RUN_DIR/terminal/windows.json"; H=(); }
# open_n <count> [group]: open sessions; H[i] is the handle of the i-th one, with owner and ID uid i.
open_n() { local c=$1 i; while [ "$c" -gt 0 ]; do i=${#H[@]}; H[i]=$(ho_term_open "${2:-work}" "ho-w-$i" "$launcher" "$(uid "$i")" "$(uid "$i")"); c=$((c - 1)); done; }
# tabs: the number of live sessions in each tab, in the order the tabs opened ("3 3 2").
tabs() {
  local h
  while IFS= read -r h; do [ -f "$(it_file "$h").closed" ] || cat "$(it_file "$h").tab"; done < "$HO_FAKE_TERM_DIR/order" \
    | awk '!($0 in n) { o[++k] = $0 } { n[$0]++ } END { for (i = 1; i <= k; i++) printf "%s%d", (i > 1 ? " " : ""), n[o[i]] }'
}
splits() { sed -n 's/^osascript split .* \([a-z]*\)$/\1/p' "$HO_FAKE_TERM_DIR/calls.log" | tr '\n' ' ' | sed 's/ $//'; }

fresh default; open_n 8
assert_eq "home#446: by default three sessions share a tab: eight open as 3+3+2" "3 3 2" "$(tabs)"
assert_eq "home#446: and in one window" "1" "$(wc -l < "$HO_FAKE_TERM_DIR/windows" | tr -d ' ')"
assert_eq "home#446: three panes of a tab stand side by side" "vertically vertically vertically vertically vertically" "$(splits)"

# Closing one session leaves its neighbours open, and its place is taken by the next one.
ho_term_close "${H[1]}" "$(uid 1)" "$(uid 1)"
assert_eq "home#446: a close ends that pane only" "1 ${H[1]}" \
  "$(cd "$HO_FAKE_TERM_DIR" && ls -- *.closed | wc -l | tr -d ' ') $(cd "$HO_FAKE_TERM_DIR" && ls -- *.closed | sed 's/\.closed$//')"
assert_eq "home#446: the neighbours are still open and answer" "ready ready" \
  "$(ho_term_capture "${H[0]}" "$(uid 0)" "$(uid 0)" 1) $(ho_term_capture "${H[2]}" "$(uid 2)" "$(uid 2)" 1)"
ho_term_send "${H[2]}" "$(uid 2)" "$(uid 2)" "/exit"
assert_eq "home#446: text for one pane does not reach its neighbour" "/exit|" "$(cat "$(it_file "${H[2]}").in")|$(cat "$(it_file "${H[0]}").in")"
open_n 1
assert_eq "home#446: the place of the closed session is used first" "3 3 2" "$(tabs)"

# A tab with a pane that is not of this run gets no session.
fresh person; open_n 1
p=$(it_file PERSON-1)
printf 'PERSON-1\n' >> "$HO_FAKE_TERM_DIR/order"
cat "$(it_file "${H[0]}").window" > "$p.window"; cat "$(it_file "${H[0]}").tab" > "$p.tab"; : > "$p.in"; printf 'my shell\n' > "$p.out"
sleep 60 & printf '%s\n' "$!" > "$p.pid"
open_n 2
assert_eq "home#446: a tab that holds a pane of a person gets no session of the run" "2 2" "$(tabs)"
assert_eq "home#446: the pane of the person is not tagged" "" "$(ls "$p".var.* 2>/dev/null || true)"

fresh nosplit; open_n 1
H[1]=$(HO_FAKE_ITERM_SPLIT=none ho_term_open work ho-w-1 "$launcher" "$(uid 1)" "$(uid 1)")
assert_eq "home#446: when the split makes no pane, the session opens as a tab" "1 1 yes" "$(tabs) $([ -n "${H[1]}" ] && echo yes || echo no)"
# A split with no answer may still come true later, so nothing else may start the same launcher.
opens=$(grep -c 'osascript open' "$HO_FAKE_TERM_DIR/calls.log")
rc=0; err=$(HO_FAKE_ITERM_SPLIT=late ho_term_open work ho-w-2 "$launcher" "$(uid 2)" "$(uid 2)" 2>&1) || rc=$?
assert_eq "home#446: a split with no answer fails the open and opens no tab" "70 $opens" "$rc $(grep -c 'osascript open' "$HO_FAKE_TERM_DIR/calls.log")"
assert_contains "home#446: and the reason is said" "$err" "did not confirm the new pane"

fresh small; HO_FAKE_ITERM_COLS=80 open_n 2
assert_eq "home#446: a window too narrow for two readable panes gets tabs" "1 1" "$(tabs)"

# Every tab is full, and the window changes while the script looks for a place.
fresh walk; open_n 3
H[3]=$(HO_FAKE_ITERM_WALK_OPEN=1 ho_term_open work ho-w-3 "$launcher" "$(uid 3)" "$(uid 3)")
x=$(sed -n 's/^osascript insert \([^ ]*\) .*/\1/p' "$HO_FAKE_TERM_DIR/calls.log")
assert_eq "home#446: a tab that a person opens meanwhile is not taken for ours" "yes " \
  "$([ -n "$x" ] && [ "$x" != "${H[3]}" ] && echo yes || echo no) $(ls "$(it_file "$x")".var.* 2>/dev/null || true)"
i=0; while ! grep -q ready "$(it_file "${H[3]}").out" && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
assert_eq "home#446: and the session runs its launcher in a tab of its own" "ready" "$(ho_term_capture "${H[3]}" "$(uid 3)" "$(uid 3)" 1)"
fresh walkclose; open_n 3
H[3]=$(HO_FAKE_ITERM_WALK_CLOSE=${H[0]} ho_term_open work ho-w-3 "$launcher" "$(uid 3)" "$(uid 3)")
assert_eq "home#446: a pane that closes meanwhile does not fail the open" "2 1" "$(tabs)"

fresh groups; open_n 2 control; open_n 2
assert_eq "home#446: the control sessions and the workers keep their own windows" "2 2 2" "$(tabs) $(wc -l < "$HO_FAKE_TERM_DIR/windows" | tr -d ' ')"

set_per 1; fresh one; open_n 3
assert_eq "home#446: with 1 each session has a tab of its own, as before" "1 1 1|" "$(tabs)|$(splits)"
set_per 8; fresh eight; open_n 9
assert_eq "home#446: with 8 the ninth session starts a new tab" "8 1" "$(tabs)"
assert_eq "home#446: with 8 the panes make four columns in two rows" "vertically vertically vertically horizontally horizontally horizontally horizontally" "$(splits)"
set_per 0
assert_eq "home#446: 0 counts as 1" "1" "$(ho_term_sessions_per_tab)"
set_per 30
assert_eq "home#446: more than 8 is read as 8, with one line" "8 1" "$(ho_term_sessions_per_tab 2>"$base/e") $(wc -l < "$base/e" | tr -d ' ')"
