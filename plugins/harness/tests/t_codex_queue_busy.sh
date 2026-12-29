: "${HO_TESTS_DIR:?start this file with tests/run.sh t_codex_queue_busy.sh}"
# Locales: C en_US.UTF-8
# home#186: an instruction to a busy Codex terminal session. codex queue keeps it as a row of
# $CODEX_HOME/queue_1.sqlite until the running turn ends; the rollout shows nothing until then
# (checked on a real Codex 0.171.0). The engine reads that row (message.queue_store in the
# runtime data) as the proof that it is queued: the delivery is accepted (QUEUED, exit 0), sent
# once, nothing is typed, no owner action. proof reads queued, then delivered when the turn ends.
# A row of another session or another id proves nothing. On a screen with no colour (iTerm2),
# the Codex placeholder on an empty input line is not a person's draft.
. "$HO_TESTS_DIR/sessions-setup.sh"
[ -x /usr/bin/sqlite3 ] || { ok "home#186: skipped, no /usr/bin/sqlite3 on this machine"; exit 0; }
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log" HO_FAKE_CODEX_HOLD_MAX=600
mkdir -p "$CODEX_HOME"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}, "delivery": {"wait_seconds": 3}}\n' > "$user/config.json"
cxscreens="$HO_TESTS_DIR/fixtures/screens-codex"
fbase() { printf '%s/%s' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
rollout() { ls "$CODEX_HOME"/sessions/*/*/*/rollout-*-"$1".jsonl 2>/dev/null | head -n 1; }
wait_for() { local i=0; shift; while ! "$@" && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done; "$@"; }
has_start() { grep -F "\"$1\"" "$run/hooks.jsonl" 2>/dev/null | jq -e 'select(.event == "SessionStart")' >/dev/null; }
rows() { /usr/bin/sqlite3 "$CODEX_HOME/queue_1.sqlite" "select count(*) from queued_items where thread_id = '$1'"; }
# turn_end <thread>: what Codex does when the running turn ends: the queued rows leave the store
# and each becomes a user prompt in the rollout.
turn_end() {
  local p
  /usr/bin/sqlite3 "$CODEX_HOME/queue_1.sqlite" "select payload_json from queued_items where thread_id = '$1' order by queue_order" |
    while IFS= read -r p; do
      printf '%s' "$p" | jq -c '{type: "response_item", payload: {type: "message", role: "user",
        content: [.UserInput.content[] | {type: "input_text", text: .text}]}}' >> "$(rollout "$1")"
    done
  /usr/bin/sqlite3 "$CODEX_HOME/queue_1.sqlite" "delete from queued_items where thread_id = '$1'"
}
queue_calls() { grep -c "^queue	--thread	.*	--message	$1: " "$base/codex.log" || true; }
owner_for() { jq -r --arg i "$1" 'select(.kind == "owner-action" and (.title | contains($i))) | .title' "$run/ledger.jsonl" | grep -c . || true; }

tid=22222222-aaaa-4bbb-8ccc-000000000001
rc=0; HO_FAKE_CODEX_TID=$tid launch cq1 >/dev/null 2>&1 || rc=$?
assert_eq "home#186: a Codex worker launches (exit 0)" "0" "$rc"
wait_for x has_start "$(rec cq1 .session_id)" || true
in_before=$(cat "$(fbase cq1).in" 2>/dev/null || true)

# ---- a busy session: the instruction waits in the store, the rollout has nothing ------------
rc=0; out=$(HO_FAKE_CODEX_QUEUE=store "$h" session "$run" deliver cq1 --id cxbusy-1 --text "do step two" 2>&1) || rc=$?
assert_eq "home#186: an instruction proven in the Codex queue is accepted (exit 0)" "0" "$rc"
assert_contains "home#186: the delivery reads queued, proven by the queue store" "$out" "QUEUED id=cxbusy-1 session=cq1 route=message proof=queue-store"
assert_eq "home#186: the store holds one row of the session" "1" "$(rows "$tid")"
assert_eq "home#186: codex queue ran once for the id" "1" "$(queue_calls cxbusy-1)"
assert_eq "home#186: the ledger records it queued" "1" \
  "$(jq -r 'select(.kind == "deliver-queued" and .id == "cxbusy-1") | .proof' "$run/ledger.jsonl" | grep -c queue-store)"
assert_eq "home#186: no failure and no owner action for a queued instruction" "0 0" \
  "$(jq -r 'select(.kind == "deliver-failed" and .id == "cxbusy-1") | .id' "$run/ledger.jsonl" | grep -c . || true) $(owner_for cxbusy-1)"
assert_eq "home#186: nothing was typed for it" "$in_before" "$(cat "$(fbase cq1).in" 2>/dev/null || true)"
rc=0; out=$("$h" session "$run" proof cq1 cxbusy-1 2>&1) || rc=$?
assert_eq "home#186: proof before the turn ends reads queued, not delivered (exit 1)" "1 queued" "$rc ${out%% *}"

# ---- the turn ends: the session takes it, proof reads delivered ------------------------------
turn_end "$tid"
rc=0; out=$("$h" session "$run" proof cq1 cxbusy-1 2>&1) || rc=$?
assert_eq "home#186: after the turn proof reads delivered (exit 0)" "0" "$rc"
assert_contains "home#186: the proof is the user turn in the rollout" "$out" "delivered user-turn"
assert_eq "home#186: still one codex queue call for the id" "1" "$(queue_calls cxbusy-1)"

# ---- a row of another session or another id proves nothing -----------------------------------
/usr/bin/sqlite3 "$CODEX_HOME/queue_1.sqlite" "insert into queued_items values ('x1', '99999999-aaaa-4bbb-8ccc-000000000009',
  '{\"UserInput\":{\"content\":[{\"type\":\"text\",\"text\":\"cxbusy-2: other session\"}]}}', 0, 0, 0),
  ('x2', '$tid', '{\"UserInput\":{\"content\":[{\"type\":\"text\",\"text\":\"cxbusy-20: longer id\"}]}}', 0, 0, 0)"
rc=0; out=$(HO_FAKE_CODEX_QUEUE=silent "$h" session "$run" deliver cq1 --id cxbusy-2 --text "x" 2>&1) || rc=$?
assert_eq "home#186: a row of another session or a longer id is no proof (exit 1)" "1" "$rc"
assert_contains "home#186: the outcome stays unknown, not sent again" "$out" "unknown, not sent again"
assert_eq "home#186: one owner action for the unknown outcome" "1" "$(owner_for cxbusy-2)"
/usr/bin/sqlite3 "$CODEX_HOME/queue_1.sqlite" "delete from queued_items where id in ('x1', 'x2')"

# ---- no store at all: exit 0 with no proof stays unknown, as before ---------------------------
mv "$CODEX_HOME/queue_1.sqlite" "$CODEX_HOME/queue_1.sqlite.off"
rc=0; out=$(HO_FAKE_CODEX_QUEUE=silent "$h" session "$run" deliver cq1 --id cxbusy-3 --text "x" 2>&1) || rc=$?
assert_eq "home#186: with no queue store a silent queue stays unknown (exit 1)" "1" "$rc"
assert_eq "home#186: its owner action is written once" "1" "$(owner_for cxbusy-3)"
mv "$CODEX_HOME/queue_1.sqlite.off" "$CODEX_HOME/queue_1.sqlite"
assert_eq "home#186: nothing was typed in any of these cases" "$in_before" "$(cat "$(fbase cq1).in" 2>/dev/null || true)"

# ---- the placeholder on a screen with no colour (iTerm2 keeps none) ----------------------------
plain() { LC_ALL=C sed -E "s/$(printf '\033')\\[[0-?]*[ -\\/]*[@-~]//g" "$cxscreens/$1.txt" > "$(fbase cq1).out"; }
plain idle
rc=0; out=$(HO_FAKE_CODEX_QUEUE=fail "$h" session "$run" deliver cq1 --id cxplain-1 --text "x" 2>&1) || rc=$?
assert_eq "home#186: a plain idle screen with the placeholder is empty, typing goes (exit 0)" "0" "$rc"
assert_contains "home#186: the typed instruction is proven" "$out" "route=typed"
plain draft
out=$(HO_FAKE_CODEX_QUEUE=fail "$h" session "$run" deliver cq1 --id cxplain-2 --text "x" 2>&1 || true)
assert_contains "home#186: a plain screen with typed text is still a draft" "$out" "typed by the user"
# Narrow terminals (captures at 45 and 35 columns): Codex cuts the folder with … and drops
# "· ? for shortcuts"; the status area still reads as one, styled and plain.
styled() { cp "$cxscreens/$1.txt" "$(fbase cq1).out"; }
n=0
for f in idle-45 idle-35; do
  for how in styled plain; do
    n=$((n + 1))
    "$how" "$f"
    rc=0; out=$(HO_FAKE_CODEX_QUEUE=fail "$h" session "$run" deliver cq1 --id "cxnarrow-$n" --text "x" 2>&1) || rc=$?
    assert_eq "home#186: the $how idle screen at ${f#idle-} columns is empty, typing goes (exit 0)" "0" "$rc"
  done
done
styled busy-queued-45
out=$(HO_FAKE_CODEX_QUEUE=fail "$h" session "$run" deliver cq1 --id cxnarrow-9 --text "x" 2>&1 || true)
assert_contains "home#186: a busy narrow screen with a queued message reads busy, not a draft" "$out" "busy"
# The screen of a finished session in a narrow iTerm2 tab (M5 run): no colour, folder cut, no
# "? for shortcuts". Synthetic copy of its four last lines.
printf '%s\n' "  Worked for 20m 0s • 11:30 PM " "" "› Ask Codex to do anything " "" \
  "  GPT-6.2-Astra high fast · ~/Work/harnes…" "  ← for agents  ⚠ 4 warnings · f2 to view " > "$(fbase cq1).out"
pid=$(rec cq1 .pid)
rc=0; out=$("$h" session "$run" close cq1 2>&1) || rc=$?
assert_eq "home#186: close on the narrow plain idle screen types /quit (exit 0)" "0" "$rc"
wait_gone "$pid" && ok "home#186: the Codex process has ended" || bad "home#186: the Codex process has ended" "pid $pid alive"
