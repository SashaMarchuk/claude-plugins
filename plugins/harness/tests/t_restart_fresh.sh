# shellcheck shell=bash
: "${HO_TESTS_DIR:?start this file with tests/run.sh t_restart_fresh.sh}"
# claude-plugins#309: an orchestrator that can only end again is not resumed by its ID. In the Codex
# run a run was opened again after its end; the resumed orchestrator said that it was over and ended
# its turn, seven times. After a turn with no "run tick", and after a run end that the session saw,
# the restart starts a new one from handoff.md. The fake codex acts as codex exec; no model runs.
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log" HO_FAKE_CODEX_EXEC_SESSION=1 HO_TICKETS_SOURCE=local
mkdir -p "$CODEX_HOME"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "session": {"mode": "headless"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"
pcfg="$proj/.harness/config.json"
jq '.watch = {limit_look_seconds: 0, service_url: "", internet_url: ""}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
ended() { [ -e "$run/sessions/$1.ended" ] || [ -e "$run/sessions/$1.failed" ]; }
wait_for() { local i=0; while ! "$@" && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done; "$@"; }
last() { jq -r "select(.kind == \"$1\") | $2" "$run/ledger.jsonl" | tail -n 1; }
resumes() { grep -c '^exec	resume' "$base/codex.log" 2>/dev/null || true; }
start() {
  printf 'you are the orchestrator\n' > "$run/handoff.md"
  HO_FAKE_CODEX_TID=$1 "$h" session "$run" launch --role orchestrator --name orchestrator --cwd "$proj" --prompt "$run/handoff.md" >/dev/null 2>&1 || true
  wait_for ended orchestrator || true
}
# tick <session>: a real "run tick" of that session. A tick of this test's own holds the lock, so the
# engine only takes note of the call and starts nothing.
tick() {
  mkdir -p "$run/orch/.tick.lock"
  printf '%s %s\n' "$$" "$(LC_ALL=C TZ=UTC ps -o lstart= -p "$$" | sed 's/^ *//; s/ *$//')" > "$run/orch/.tick.lock/pid"
  HO_SESSION_NAME=$1 HO_SESSION_ROLE=orchestrator "$h" run tick "$run" 2>&1 || true
  rm -rf "$run/orch/.tick.lock"
}

# ---- a turn that ended with no tick ---------------------------------------------------------------
start 55555555-aaaa-4bbb-8ccc-000000000001
# The new session gets an ID of its own (a system may have no uuidgen for the fake).
export HO_FAKE_CODEX_TID=55555555-aaaa-4bbb-8ccc-000000000003
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "#309: a turn that ended with no tick is not resumed; a new session starts from the handoff" "handoff turn-end 0" \
  "$(last orchestrator-restart '"\(.how) \(.after)"') $(resumes)"
assert_eq "#309: the ledger says why" "its turn ended without a run tick" "$(last orchestrator-resume-skipped .reason)"
o=$(last orchestrator-restart .name)
wait_for ended "$o" || true
assert_contains "setup: the tick only took note" "$(tick "$o")" "tick-busy $$"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "#309: a turn that did tick is continued by its ID as before" "resume turn-end 1" \
  "$(last orchestrator-restart '"\(.how) \(.after)"') $(resumes)"
wait_for ended "$(last orchestrator-restart .name)" || true

# ---- a run that ended and was opened again --------------------------------------------------------
run=$("$h" run new)
start 55555555-aaaa-4bbb-8ccc-000000000002
tick orchestrator >/dev/null
before=$(resumes)
jq -nc --arg r "$(basename "$run")" '{ts: (now | todate), run: $r, actor: "engine", kind: "run-end", reason: "all-done"}' >> "$run/ledger.jsonl"
"$h" state "$run" resume >/dev/null
"$h" recover "$run" reopen >/dev/null 2>&1 || true
assert_eq "#309: the reopen leaves the orchestrator that saw the end to its own restart" "$before" "$(resumes)"
"$h" watch "$run" restart >/dev/null 2>&1 || true
assert_eq "#309: a run opened again after its end gets a new orchestrator from the handoff" "handoff $before" \
  "$(last orchestrator-restart .how) $(resumes)"
assert_eq "#309: the ledger names the end" "the run ended after its launch and was opened again" "$(last orchestrator-resume-skipped .reason)"
wait_for ended "$(last orchestrator-restart .name)" || true
