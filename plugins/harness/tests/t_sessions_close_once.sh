: "${HO_TESTS_DIR:?start this file with tests/run.sh t_sessions_close_once.sh}"
# One close at a time per session (A/B run 3 of 1.0.1: at the run end two sweeps closed the same
# validators in the same second; both typed the exit command, the input line then held it twice,
# and every later close read that as a person's draft). A close of a session is exclusive: a
# second close while one is under way types nothing and answers "closing" (exit 75); a lock left
# by a closer that died is taken over. An input line that holds only the engine's own exit command
# (once or more, nothing else) is cleared with the runtime's clear key and the exit command is
# typed again; any other text stays a person's draft (D42g, H-135). All screen text is synthetic.
. "$HO_TESTS_DIR/sessions-setup.sh"
set_delay() { jq --argjson d "$1" '.terminal.enter_delay_seconds = $d' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"; }
fin() { printf '%s/%s.in' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
fout() { printf '%s/%s.out' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
shown() { local i=0; while [ ! -s "$(fout "$1")" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done; }
typed_exit() { calls | grep -c -E "send-text $(rec "$1" .handle) /exit$" || true; }
cleared() { calls | grep -c -E "byte $(rec "$1" .handle) 0x15$" || true; }
owner_actions() { jq -c --arg t "close session $1" 'select(.kind == "owner-action" and .title == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
kinds() { jq -r --arg n "$1" --arg k "$2" 'select(.name == $n and .kind == $k) | .kind' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
up() { alive "$1" && echo yes || echo no; }

# ---- two closes of one session at the same time ---------------------------------------------------
# The Enter delay keeps the first close between its typing and its check long enough for the
# second to reach the screen: before the fix both typed the exit command.
set_delay 2
launch c1 >/dev/null; shown c1
p=$(rec c1 .pid)
(rc=0; "$h" session "$run" close c1 > "$base/a.out" 2>&1 || rc=$?; echo "$rc" > "$base/a.rc") &
(rc=0; "$h" session "$run" close c1 > "$base/b.out" 2>&1 || rc=$?; echo "$rc" > "$base/b.rc") &
wait
assert_eq "close once: the exit command is typed exactly once" 1 "$(typed_exit c1)"
assert_eq "close once: the session ends and its record reads closed" "no closed" "$(wait_gone "$p"; up "$p") $(rec c1 .status)"
# The other close answers "closing" (75) while the first runs, or "already closed" (0) if it came
# late on a loaded machine; the lock case below proves the 75 answer on its own.
case $(sort -n "$base/a.rc" "$base/b.rc" | tr '\n' ' ' | sed 's/ $//') in "0 75" | "0 0") ok "close once: one close closes, the other answers closing (75) or finds it closed" ;;
  *) bad "close once: one close closes, the other answers closing (75) or finds it closed" "$(cat "$base/a.rc" "$base/b.rc" | tr '\n' ' ')" ;; esac
assert_eq "close once: no owner action and no held close" "0 0" "$(owner_actions c1) $(kinds c1 session-close-held)"
assert_eq "close once: one close request in the ledger" 1 "$(kinds c1 session-close-request)"
assert_eq "close once: the close lock is gone after the close" no "$([ -e "$run/sessions/c1.close.lock" ] && echo yes || echo no)"
set_delay 0

# ---- a lock held by a live closer: nothing typed, "closing" ----------------------------------------
launch c2 >/dev/null; shown c2
p=$(rec c2 .pid)
sleep 300 & sp=$!
echo "$sp" >> "$base/extra.pids"
mkdir "$run/sessions/c2.close.lock"
printf '%s %s\n' "$sp" "$(LC_ALL=C TZ=UTC ps -o lstart= -p "$sp" | sed 's/^ *//; s/ *$//')" > "$run/sessions/c2.close.lock/pid"
rc=0; out=$("$h" session "$run" close c2 2>&1) || rc=$?
assert_eq "close once: a close under way elsewhere gets exit 75" 75 "$rc"
assert_contains "close once: it answers closing" "$out" "closing"
assert_eq "close once: nothing is typed and the session runs on" "0 yes running" "$(typed_exit c2) $(up "$p") $(rec c2 .status)"
assert_eq "close once: no owner action, no held close, no close request" "0 0 0" "$(owner_actions c2) $(kinds c2 session-close-held) $(kinds c2 session-close-request)"
assert_eq "close once: the other closer's lock stays" "$sp" "$(cut -d' ' -f1 "$run/sessions/c2.close.lock/pid")"
# A lifecycle sweep names such a session as "closing", not as closed or left open.
jq -cn --arg run "$(basename "$run")" '{ts: (now | todate), run: $run, kind: "run-end", reason: "all-done"}' >> "$run/ledger.jsonl"
out=$("$h" lifecycle "$run" check 2>/dev/null) || true
assert_contains "close once: the run-end sweep names the session as closing" "$out" "closing c2"
assert_eq "close once: the sweep typed nothing into it either" 0 "$(typed_exit c2)"
# The run is opened again for the cases below.
jq -cn --arg run "$(basename "$run")" '{ts: (now | todate), run: $run, kind: "resume"}' >> "$run/ledger.jsonl"

# ---- a lock left by a closer that died is taken over ---------------------------------------------
ho_test_kill "$sp"
wait_gone "$sp" || true
assert_exit "close once: a lock whose closer is gone is taken over and the close goes through" 0 "$h" session "$run" close c2
assert_eq "close once: the exit command is typed once and the session ends" "1 no closed" "$(typed_exit c2) $(wait_gone "$p"; up "$p") $(rec c2 .status)"
assert_eq "close once: the takeover is in the ledger" 1 "$(kinds c2 close-lock-taken-over)"
assert_eq "close once: the lock is gone after the close" no "$([ -e "$run/sessions/c2.close.lock" ] && echo yes || echo no)"
# A lock whose PID now names another process (the start time differs) is stale too.
launch c3 >/dev/null; shown c3
p=$(rec c3 .pid)
mkdir "$run/sessions/c3.close.lock"
printf '%s %s\n' "$$" "Thu Jan  1 00:00:00 1970" > "$run/sessions/c3.close.lock/pid"
assert_exit "close once: a lock whose PID was reused by another process is taken over" 0 "$h" session "$run" close c3
assert_eq "close once: that session ends" "no closed" "$(wait_gone "$p"; up "$p") $(rec c3 .status)"

# ---- two run-end sweeps at the same time (the A/B case) --------------------------------------------
set_delay 2
r2=$("$h" run new)
"$h" session "$r2" launch --role validator --name v1 --cwd "$proj/src" --prompt "$base/prompt.md" >/dev/null
fo2="$HO_FAKE_TERM_DIR/$(printf '%s' "$(rec v1 .handle "$r2")" | tr -c 'A-Za-z0-9-' '_').out"
i=0; while [ ! -s "$fo2" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
pv=$(rec v1 .pid "$r2")
jq -cn --arg run "$(basename "$r2")" '{ts: (now | todate), run: $run, kind: "run-end", reason: "only-review"}' >> "$r2/ledger.jsonl"
("$h" lifecycle "$r2" check > "$base/l1.out" 2>&1) &
("$h" lifecycle "$r2" check > "$base/l2.out" 2>&1) &
wait
assert_eq "close once: two sweeps type the exit command once into the validator" 1 \
  "$(calls | grep -c -E "send-text $(rec v1 .handle "$r2") /exit$" || true)"
assert_eq "close once: the validator ends with no owner action" "no closed 0" \
  "$(wait_gone "$pv"; up "$pv") $(rec v1 .status "$r2") $(jq -c 'select(.kind == "owner-action")' "$r2/ledger.jsonl" | wc -l | tr -d ' ')"
assert_eq "close once: one sweep closed it (the other named it closing, or found it closed)" 1 \
  "$(cat "$base/l1.out" "$base/l2.out" | grep -c -E '^closed v1$' || true)"
set_delay 0

# ---- the input line holds only the engine's own exit command ---------------------------------------
for t in "/exit" "/exit/exit" "/exit /exit /exit"; do
  n=e$(printf '%s' "$t" | tr -cd '/' | wc -c | tr -d ' ')
  launch "$n" >/dev/null; shown "$n"
  p=$(rec "$n" .pid)
  printf '%s' "$t" >> "$(fin "$n")"
  rc=0; "$h" session "$run" close "$n" >/dev/null 2>&1 || rc=$?
  assert_eq "own exit text ($t): the close clears the line, types the exit command once and closes (0)" "0 1 1" \
    "$rc $(cleared "$n") $(typed_exit "$n")"
  assert_eq "own exit text ($t): the session ends with no owner action" "no closed 0" "$(wait_gone "$p"; up "$p") $(rec "$n" .status) $(owner_actions "$n")"
  assert_eq "own exit text ($t): the clear is in the ledger" 1 "$(kinds "$n" close-cleared)"
done

# ---- a clear key that does not clear: typed once, then the hold stays quiet -------------------------
launch n1 >/dev/null; shown n1
p=$(rec n1 .pid)
printf '/exit/exit' >> "$(fin n1)"
for i in 1 2 3; do HO_FAKE_TERM_NO_CLEAR=1 "$h" session "$run" close n1 >/dev/null 2>&1 || true; done
assert_eq "clear key with no effect: three closes type the clear key once and the exit command never" "1 0" "$(cleared n1) $(typed_exit n1)"
assert_eq "clear key with no effect: one owner action, the session runs on" "1 yes" "$(owner_actions n1) $(up "$p")"

# ---- any other text stays a person's draft -------------------------------------------------------
for t in "/exit/exitx" "/exit please" "/exi"; do
  n=d$(printf '%s' "$t" | cksum | cut -c1-6)
  launch "$n" >/dev/null; shown "$n"
  p=$(rec "$n" .pid)
  printf '%s' "$t" >> "$(fin "$n")"
  rc=0; out=$("$h" session "$run" close "$n" 2>&1) || rc=$?
  assert_eq "draft ($t): the close is held (1), nothing is cleared or typed" "1 0 0" "$rc $(cleared "$n") $(typed_exit "$n")"
  assert_contains "draft ($t): the refusal names a person's text" "$out" "text typed by a person"
  assert_eq "draft ($t): the session runs on" "yes running" "$(up "$p") $(rec "$n" .status)"
done

# ---- a runtime with no clear key keeps the hold --------------------------------------------------
rt="$user/runtimes"
mkdir -p "$rt"
jq '.clear_input = null' "$HO_PLUGIN_ROOT/runtimes/claude-code.json" > "$rt/claude-code.json"
cp "$HO_PLUGIN_ROOT/runtimes/claude-code.screen.json" "$rt/claude-code.screen.json"
launch k1 >/dev/null; shown k1
p=$(rec k1 .pid)
printf '/exit/exit' >> "$(fin k1)"
rc=0; out=$("$h" session "$run" close k1 2>&1) || rc=$?
assert_eq "own exit text, no clear key: the close is held (1), nothing cleared or typed" "1 0 0" "$rc $(cleared k1) $(typed_exit k1)"
assert_contains "own exit text, no clear key: the refusal names the exit command on the line" "$out" "exit command"
assert_eq "own exit text, no clear key: one owner action, the session runs on" "1 yes" "$(owner_actions k1) $(up "$p")"
rm -rf "$rt"
