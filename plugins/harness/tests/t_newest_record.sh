: "${HO_TESTS_DIR:?start this file with tests/run.sh t_newest_record.sh}"
# PR #192 review: .created has whole seconds, so a restart or a next turn started in the same
# second as its predecessor ties with it. The newest record is the one a closed record names as
# its next turn (turn_next); on a tie of .created an open record beats a closed one. The watch
# script's orchestrator record (ho_watch_orch) and the transcript size of a session's newest
# other record (ho_session_transcript_size) follow the rule of the headless drain. Starts no process.
HO_ROOT=$HO_PLUGIN_ROOT
. "$HO_PLUGIN_ROOT/lib/common.sh"
. "$HO_PLUGIN_ROOT/lib/sessions.sh"
. "$HO_PLUGIN_ROOT/lib/watch.sh"
HO_RUN_DIR="$PWD/run"
mkdir -p "$HO_RUN_DIR/sessions"
recw() { # <name> <role> <status> <created> [turn_next]
  jq -n --arg n "$1" --arg r "$2" --arg s "$3" --arg c "$4" --arg t "${5-}" --arg tr "$PWD/$1.jsonl" \
    '{name: $n, role: $r, status: $s, created: $c, session_id: "11111111-2222-4333-8444-555555555555", transcript_root: "x", tr: $tr}
     | if $t != "" then .turn_next = $t else . end' > "$HO_RUN_DIR/sessions/$1.json"
}

# ---- the orchestrator record ----
recw orch-a orchestrator closed 2026-12-10T19:00:05Z
recw orch-b orchestrator running 2026-12-10T19:00:05Z
assert_eq "PR #192: on a tie of .created the open orchestrator record is the newest" "$HO_RUN_DIR/sessions/orch-b.json" "$(ho_watch_orch)"
rm -f "$HO_RUN_DIR"/sessions/*.json
recw orch-a orchestrator closed 2026-12-10T19:00:06Z orch-a-o1
recw orch-a-o1 orchestrator running 2026-12-10T19:00:05Z
assert_eq "PR #192: a record named as the next one is newer, whatever .created says" "$HO_RUN_DIR/sessions/orch-a-o1.json" "$(ho_watch_orch)"
recw orch-c orchestrator running 2026-12-10T19:00:07Z
assert_eq "PR #192: a later .created still wins" "$HO_RUN_DIR/sessions/orch-c.json" "$(ho_watch_orch)"
rm -f "$HO_RUN_DIR"/sessions/*.json

# ---- the transcript of the newest other record of a session ----
ho_live_transcript() { jq -r '.tr' "$1"; }
printf 'aa' > "$PWD/w1-a.jsonl"
printf 'bbbbbbb' > "$PWD/w1-r1.jsonl"
recw w1-a worker closed 2026-12-10T19:00:05Z
recw w1-r1 worker running 2026-12-10T19:00:05Z
recw w1-r2 worker launching 2026-12-10T19:00:09Z
assert_eq "PR #192: the transcript size is read from the open record on a tie of .created" 7 \
  "$(ho_session_transcript_size 11111111-2222-4333-8444-555555555555 "$HO_RUN_DIR/sessions/w1-r2.json")"
assert_eq "PR #192: no other record of the session, no size" "" \
  "$(ho_session_transcript_size 99999999-2222-4333-8444-555555555555 "$HO_RUN_DIR/sessions/w1-r2.json")"
