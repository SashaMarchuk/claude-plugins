: "${HO_TESTS_DIR:?start this file with tests/run.sh t_resume_new_engine.sh}"
# home#468: a run goes on with a newer version of the plugin. The orchestrator and the context watcher hold
# the path of the old engine from their first prompt; resumed by their ID they went on with it.
RUN_STEPS='["execute"]'
. "$HO_TESTS_DIR/run-setup.sh"
tick >/dev/null
last() { jq -r "select(.kind == \"$1\") | $2" "$run/ledger.jsonl" | tail -n 1; }
resumed() { grep -F -- "--resume" "$HO_FAKE_CLAUDE_LOG" | grep -cF -- "$1" || true; }
watcher() { jq -r 'select(.role == "watcher" and .status != "closed") | .name' "$run"/sessions/*.json | tail -n 1; }
die() { local p; p=$(jq -r .pid "$run/sessions/$1.json"); ho_test_kill -KILL "$p"; wait_pids_gone "$p"; }
wp=$(awk '{ print $1 }' "$run/watch/watch.pid" 2>/dev/null || true)
[ -z "$wp" ] || { ho_test_kill "$wp"; wait_pids_gone "$wp"; }
o=$(orch_name); osid=$(sid_of "$o"); w=$(watcher); wsid=$(sid_of "$w")
assert_contains "setup: the watcher's prompt names the engine" "$(cat "$run/watcher.md")" "$h"

# The same engine: the orchestrator is resumed by its ID, as before.
die "$o"
"$h" watch "$run" restart >/dev/null 2>&1 || true
assert_eq "with the same engine it is resumed by its ID" "resume 1" "$(last orchestrator-restart .how) $(resumed "$osid")"

# Another version: both prompts name the old path.
for f in handoff watcher; do sed 's|'"$h"'|/old/1.0.12/bin/harness|g' "$run/$f.md" > "$base/p" && cp "$base/p" "$run/$f.md"; done
o=$(orch_name); die "$o"; die "$w"
"$h" recover "$run" reopen >/dev/null 2>&1 || true
assert_eq "the reopen resumes neither of the two" "1 0" "$(resumed "$osid") $(resumed "$wsid")"
sleep 1
"$h" watch "$run" restart >/dev/null 2>&1 || true
assert_eq "a new orchestrator starts from the handoff" "handoff 0 1" "$(last orchestrator-restart '"\(.how) \(.rc)"') $(resumed "$osid")"
assert_eq "the ledger says why" "its instructions name another engine version" "$(last orchestrator-resume-skipped .reason)"
assert_contains "the handoff names this engine" "$(cat "$run/handoff.md")" "$h"
assert_contains "the next tick starts a new watcher" "$(tick)" "watcher watcher-r"
assert_eq "its prompt names this engine only" 0 "$(grep -c '/old/1.0.12' "$run/watcher.md" || true)"

# The old watcher is closed, so a second cut-off brings only the new one back.
assert_eq "the replaced watcher is closed" closed "$(jq -r .status "$run/sessions/$w.json")"
w2=$(watcher); die "$w2"
"$h" recover "$run" reopen >/dev/null 2>&1 || true
assert_eq "a second reopen leaves the old watcher closed" 0 "$(resumed "$wsid")"

# A launch that is refused for now leaves the rewritten handoff; the old session is still not resumed.
o=$(orch_name); osid=$(sid_of "$o"); die "$o"
jq -c --arg n "$o" '.old_engine = $n' "$run/watch/state.json" > "$base/s" && cp "$base/s" "$run/watch/state.json"
sleep 1
"$h" watch "$run" restart >/dev/null 2>&1 || true
assert_eq "the session is remembered by its name" "handoff 0" "$(last orchestrator-restart .how) $(resumed "$osid")"
