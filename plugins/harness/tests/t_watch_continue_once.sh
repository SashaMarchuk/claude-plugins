: "${HO_TESTS_DIR:?start this file with tests/run.sh t_watch_continue_once.sh}"
# PR #192 review: the watch script's continue instruction to a resumed orchestrator is sent again
# only when delivery proved it was not sent. Each try has its own instruction ID; an unknown
# outcome (a started message command, no proof) ends the tries with one owner action, so the
# orchestrator never gets the instruction twice. Delivery is stubbed; starts no process.
HO_ROOT=$HO_PLUGIN_ROOT
. "$HO_PLUGIN_ROOT/lib/common.sh"
. "$HO_PLUGIN_ROOT/lib/files.sh"
. "$HO_PLUGIN_ROOT/lib/run.sh"
. "$HO_PLUGIN_ROOT/lib/limits.sh"
. "$HO_PLUGIN_ROOT/lib/sessions.sh"
. "$HO_PLUGIN_ROOT/lib/watch.sh"
HO_RUN_DIR="$PWD/run" HO_RUN_ID=test-run
mkdir -p "$HO_RUN_DIR/sessions" "$HO_RUN_DIR/watch"
: > "$HO_RUN_DIR/ledger.jsonl"
printf '{"name": "orch-o1", "role": "orchestrator", "status": "running"}\n' > "$HO_RUN_DIR/sessions/orch-o1.json"
calls="$PWD/calls"
# The stub: DELIVER=unknown writes the deliver-request line of the given --id and fails, as a
# message command with an unknown outcome does; DELIVER=none fails before any request.
ho_watch_h() {
  local id="" a
  for a in "$@"; do [ "${prev-}" = --id ] && id=$a; prev=$a; done
  printf '%s\n' "${id:-NO-ID}" >> "$calls"
  [ "$DELIVER" = unknown ] && ho_ledger_append deliver-request id "$id" name orch-o1
  return 1
}
pending() { ho_watch_save "$(ho_watch_state | jq -c '.continue_pending = "orch-o1" | del(.continue_tries)')"; }

# ---- an unknown outcome: one try, never again ----
pending; : > "$calls"
DELIVER=unknown
for i in 1 2 3; do ho_watch_continue_pending >/dev/null 2>&1 || true; done
assert_eq "PR #192: a continue with an unknown outcome is sent once" "1" "$(wc -l < "$calls" | tr -d ' ')"
assert_eq "PR #192: each try carries its own instruction ID" "yes" "$(grep -q '^ho-cont-' "$calls" && echo yes || echo no)"
assert_eq "PR #192: and one owner action names it" "1" \
  "$(jq -s '[.[] | select(.kind == "owner-action" and (.title | startswith("orchestrator orch-o1 did not confirm")))] | length' "$HO_RUN_DIR/ledger.jsonl")"

# ---- proved not sent: tried again, up to the limit ----
pending; : > "$calls"
DELIVER=none
for i in 1 2 3; do HO_WATCH_CONTINUE_TRIES=2 ho_watch_continue_pending >/dev/null 2>&1 || true; done
assert_eq "PR #192: a continue proved not sent is tried again, within the limit" "2" "$(wc -l < "$calls" | tr -d ' ')"
assert_eq "PR #192: with a new ID each time" "2" "$(sort -u "$calls" | wc -l | tr -d ' ')"
assert_eq "home#231: tries used up on a busy session leave one owner action" "1" \
  "$(jq -s '[.[] | select(.kind == "owner-action" and (.title | startswith("orchestrator orch-o1 never took")))] | length' "$HO_RUN_DIR/ledger.jsonl")"
