: "${HO_TESTS_DIR:?start this file with tests/run.sh t_close_not_death.sh}"
# Night finding 19 (Codex night run, home#346): a session whose process goes away while a close
# of it runs is not a death. The close typed the exit command; it marks the record closed itself.
# A status read in that window leaves the record running, writes no session-dead line and reads
# "unknown". A close lock whose closer is gone (no such process, or a PID with another start time)
# does not hold the record back: the next read marks it dead as before (H-090, D42h).
# shellcheck source=sessions-setup.sh
. "$HO_TESTS_DIR/sessions-setup.sh"
st() { "$h" session "$run" status "$@"; }
deaths() { jq -s --arg n "$1" '[.[] | select(.kind == "session-dead" and .name == $n)] | length' "$run/ledger.jsonl"; }
# take_lock <name> <pid>: the close lock of <name>, taken by the engine's own function for <pid>.
take_lock() {
  HO_RUN_DIR=$run bash -c '. "$1/lib/common.sh"; . "$1/lib/sessions.sh"; . "$1/lib/liveness.sh"; ho_session_close_lock "$2" "$3"' \
    _ "$HO_PLUGIN_ROOT" "$1" "$2"
}
# end_session <name>: the session's process goes away, as after the exit command a close typed.
end_session() {
  local p i=0
  p=$(rec "$1" .pid)
  ho_test_kill "$p"
  wait_gone "$p" || bad "test setup: $1 did not end" "$p"
  while [ "$(st "$1" | jq -r .liveness)" = starting ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
}

# ---- a live closer holds the lock: the end of its close is not a death ----
launch c1 >/dev/null
sleep 600 &
holder=$!
echo "$holder" >> "$base/extra.pids"
take_lock c1 "$holder" || bad "test setup: the close lock of c1 was not taken" "$holder"
end_session c1
out=$(st c1)
assert_eq "Night finding 19: a session gone during a live close reads unknown, not dead" unknown "$(printf '%s' "$out" | jq -r .liveness)"
assert_eq "Night finding 19: its record stays running for the close to mark closed" running "$(rec c1 .status)"
assert_eq "Night finding 19: no session-dead line for a session gone during its close" 0 "$(deaths c1)"
st >/dev/null
assert_eq "Night finding 19: a status read of every session leaves it running too" running "$(rec c1 .status)"

# ---- the closer dies: the lock is stale and the record turns dead, once ----
ho_test_kill "$holder"
wait "$holder" 2>/dev/null || true
wait_gone "$holder" || bad "test setup: the closer did not end" "$holder"
out=$(st c1)
assert_eq "Night finding 19 / H-090: with the closer gone, the session reads dead" dead "$(printf '%s' "$out" | jq -r .liveness)"
assert_eq "Night finding 19 / H-090: with the closer gone, the record turns dead" dead "$(rec c1 .status)"
st c1 >/dev/null
assert_eq "Night finding 19 / H-090: one session-dead line for it" 1 "$(deaths c1)"

# ---- a lock that names a live process with another start time is stale too ----
launch c2 >/dev/null
sleep 600 &
other=$!
echo "$other" >> "$base/extra.pids"
mkdir -p "$run/sessions/c2.close.lock"
printf '%s %s\n' "$other" "Thu Jan  1 00:00:00 1970" > "$run/sessions/c2.close.lock/pid"
end_session c2
out=$(st c2)
assert_eq "Night finding 19: a lock whose PID now names another process does not hold the record back" dead "$(rec c2 .status)"
assert_eq "Night finding 19: that session reads dead" dead "$(printf '%s' "$out" | jq -r .liveness)"
assert_eq "Night finding 19: one session-dead line for it" 1 "$(deaths c2)"

# ---- a lock folder with no closer written yet does not hold the record back ----
launch c3 >/dev/null
mkdir -p "$run/sessions/c3.close.lock"
end_session c3
st c3 >/dev/null
assert_eq "Night finding 19: a lock with no closer named does not hold the record back" dead "$(rec c3 .status)"
