# shellcheck shell=bash
: "${HO_TESTS_DIR:?start this file with tests/run.sh t_sessions_headless.sh}"
# Headless sessions (session.mode headless): no terminal at all. Every session runs through the
# runtime's non-interactive command (codex exec), detached, with its output in files. Codex's
# own thread ID comes from the SessionStart hook or, without hooks, from the banner of its error
# output; the transcript is the rollout; a session is resumed with codex exec resume <thread id>
# <prompt>; an instruction to a running turn is queued and goes in as the next turn when the
# turn ends; a TERM to the recorded process ends the runtime too. A runtime with no headless
# data, and a bad session.mode, are config errors (78). The fake codex (tests/fake-bin/codex,
# HO_FAKE_CODEX_EXEC_SESSION=1) acts as codex exec of a real Codex 0.171.0.
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log" HO_FAKE_CODEX_EXEC_SESSION=1
mkdir -p "$CODEX_HOME"
ucfg() { printf '{"schemaVersion": 2, "runtime": {"main": "%s"}, "session": {"mode": "%s"%s}, "terminal": {"enter_delay_seconds": 0}, "delivery": {"wait_seconds": 3}}\n' "$1" "$2" "${3-}" > "$user/config.json"; }
ucfg codex headless
rollout() { ls "$CODEX_HOME"/sessions/*/*/*/rollout-*-"$1".jsonl 2>/dev/null | head -n 1; }
wait_for() { local i=0; while ! "$@" && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done; "$@"; }
ended() { [ -e "$run/sessions/$1.ended" ] || [ -e "$run/sessions/$1.failed" ]; }
hookrsid() { grep -F "\"$1\"" "$run/hooks.jsonl" 2>/dev/null | jq -r 'select(.event == "SessionStart") | .runtime_session_id // empty' | head -n 1; }
argv_of() { logged "$1" "$base/codex.log"; grep -F "$1" "$base/codex.log" | tail -n 1; }
ledger="$run/ledger.jsonl"
n() { jq -s --arg k "$1" --arg a "${2-}" '[.[] | select(.kind == $k and ($a == "" or .after == $a))] | length' "$ledger"; }

# ---- config ----------------------------------------------------------------------------------
ucfg codex sideways
rc=0; out=$(launch hbad 2>&1) || rc=$?
assert_eq "Headless: a session.mode other than terminal or headless is a config error (78)" 78 "$rc"
assert_contains "Headless: the error names the setting" "$out" "session.mode"
ucfg claude-code headless
rc=0; out=$(launch hcc 2>&1) || rc=$?
assert_eq "Headless: a runtime with no headless data is refused (78)" 78 "$rc"
assert_contains "Headless: the refusal names the runtime and the setting" "$out" "runtime claude-code has no headless mode"
assert_eq "Headless: nothing was registered for a refused launch" no "$([ -e "$run/sessions/hcc.json" ] && echo yes || echo no)"
ucfg codex headless

# ---- launch: no terminal, the thread ID from the hook ------------------------------------------
tid1=22222222-aaaa-4bbb-8ccc-000000000001
rc=0; out=$(HO_FAKE_CODEX_TID=$tid1 HO_FAKE_CODEX_EXEC_HOLD=60 HO_FAKE_CODEX_EXEC_UNTIL="$base/end1" launch hw1 2>&1) || rc=$?
assert_eq "Headless: a worker launches on codex (exit 0)" 0 "$rc"
assert_eq "Headless: the record says noninteractive, headless, no terminal" "noninteractive true none null" \
  "$(rec hw1 '.mode + " " + (.headless | tostring) + " " + .backend + " " + (.handle | tostring)')"
assert_eq "Headless: no terminal was opened" "" "$(calls)"
argv=$(argv_of "exec	--skip-git-repo-check")
assert_contains "Headless: the session runs codex exec" "$argv" "exec	--skip-git-repo-check"
assert_contains "Headless: the liveness hooks go in as -c values" "$argv" "hooks.SessionStart=[{hooks=[{type=\"command\""
assert_contains "Headless: with the hook review bypassed, as in a terminal" "$argv" "--dangerously-bypass-hook-trust"
assert_eq "Headless: the prompt is the last argument" "do the work" "$(printf '%s' "$argv" | awk -F '\t' '{ print $NF }')"
sid1=$(rec hw1 .session_id)
wait_for test -n "$(hookrsid "$sid1")" || true
assert_eq "Headless: the SessionStart hook of codex exec names Codex's thread ID" "$tid1" "$(hookrsid "$sid1")"
assert_eq "Headless: the session reads working while its turn runs" working "$("$h" session "$run" status hw1 | jq -r .liveness)"
st=$("$h" session "$run" status hw1)
assert_eq "Headless: status names the output file" "$run/sessions/hw1.out.err" "$(printf '%s' "$st" | jq -r .output)"
assert_contains "Headless: the transcript is the rollout of the thread ID" "$("$h" session "$run" read hw1 transcript 2>&1)" "do the work"
assert_contains "Headless: read output shows the error output with the banner" "$("$h" session "$run" read hw1 output 2>&1)" "session id: $tid1"
assert_contains "Headless: read screen of a session with no terminal shows its output" "$("$h" session "$run" read hw1 screen 2>&1)" "BEGIN SESSION output hw1"

# ---- delivery to a running turn: queued, then the next turn ---------------------------------------
rc=0; out=$("$h" session "$run" deliver hw1 --id hlq-one --text "also run the linter" 2>&1) || rc=$?
assert_eq "Headless: an instruction to a running turn is not delivered yet (exit 1)" 1 "$rc"
assert_contains "Headless: it is queued for the next turn" "$out" "queued"
assert_eq "Headless: the queue of the session holds its id" hlq-one "$(cat "$run/queue/$sid1")"
assert_eq "Headless: a queued instruction is not marked sent none (never sent again)" "" \
  "$(jq -r 'select(.kind == "deliver-failed" and .id == "hlq-one") | .sent // ""' "$ledger")"
"$h" session "$run" turns >/dev/null 2>&1 || true
assert_eq "Headless: no turn starts while the turn runs" hlq-one "$(cat "$run/queue/$sid1")"
touch "$base/end1"
wait_for ended hw1 || true
out=$("$h" session "$run" turns 2>&1) || true
assert_contains "Headless: the ended turn gets its next turn with the queued instruction" "$out" "DELIVERED id=hlq-one"
assert_eq "Headless: the queue is empty" "" "$(cat "$run/queue/$sid1")"
assert_contains "Headless: the next turn is codex exec resume of the thread ID, with the instruction as its prompt" \
  "$(argv_of "exec	resume")" "$tid1	New instructions for this session"
assert_eq "Headless: the resume puts the thread ID right before the prompt (every flag first)" "$tid1" \
  "$(argv_of "exec	resume" | awk -F '\t' '{ print $(NF - 1) }')"
assert_contains "Headless: a resume takes the permission flag exec resume knows" "$(argv_of "exec	resume")" "--dangerously-bypass-approvals-and-sandbox"
assert_eq "Headless: the old record is closed" closed "$(rec hw1 .status)"
new=$(jq -r 'select(.kind == "deliver-turn" and .name == "hw1") | .new' "$ledger" | tail -n 1)
assert_eq "Headless: the new turn keeps the session ID and the ticket base name" "$sid1 hw1-r" "$(rec "$new" .session_id) $(printf '%s' "$new" | sed -E 's/[0-9]+$//')"
assert_eq "Headless: the new turn's record knows the thread ID" "$tid1" "$(rec "$new" '.runtime_session_id // ""')"
assert_contains "Headless: proof reads the instruction in the rollout" "$("$h" session "$run" proof "$new" hlq-one 2>&1)" "delivered"
assert_eq "Headless: both turns wrote one rollout file" 1 "$(ls "$CODEX_HOME"/sessions/*/*/*/rollout-*-"$tid1".jsonl | wc -l | tr -d ' ')"

# ---- delivery to an ended turn: the next turn at once -----------------------------------------------
wait_for ended "$new" || true
rc=0; out=$("$h" session "$run" deliver "$new" --id hlq-two --text "say done" 2>&1) || rc=$?
assert_eq "Headless: an instruction to an ended turn starts the next turn and is proven (exit 0)" 0 "$rc"
assert_contains "Headless: by the turn route" "$out" "route=turn"

# ---- the banner when no hook runs, and a planted line after it ---------------------------------------
ucfg codex headless ', "bypass_hook_trust": false'
tid2=22222222-aaaa-4bbb-8ccc-000000000002
rc=0; HO_FAKE_CODEX_TID=$tid2 HO_FAKE_CODEX_EXEC_BANNER_ID=33333333-aaaa-4bbb-8ccc-000000000099 launch hw2 >/dev/null 2>&1 || rc=$?
assert_eq "Headless: a launch with the hook review on starts (exit 0)" 0 "$rc"
last=$(grep '^exec	--skip-git-repo-check' "$base/codex.log" | tail -n 1)
case $last in *--dangerously-bypass-hook-trust*) bad "Headless: with the hook review on, no bypass flag goes in" "it did" ;; *) ok "Headless: with the hook review on, no bypass flag goes in" ;; esac
wait_for ended hw2 || true
assert_eq "Headless: so codex exec ran no hook" "" "$(hookrsid "$(rec hw2 .session_id)")"
"$h" session "$run" deliver hw2 --id hlq-three --text "x" >/dev/null 2>&1 || true
new2=$(jq -r 'select(.kind == "deliver-turn" and .name == "hw2") | .new' "$ledger" | tail -n 1)
assert_eq "Headless: without hooks the thread ID is read from the banner, never from a later line" "$tid2" "$(rec "$new2" '.runtime_session_id // ""')"
assert_contains "Headless: the resume names the banner's thread ID" "$(argv_of "exec	resume")" "$tid2	New instructions"
ucfg codex headless

# ---- resume with no prompt: the continue prompt --------------------------------------------------------
tid3=22222222-aaaa-4bbb-8ccc-000000000003
HO_FAKE_CODEX_TID=$tid3 launch hw3 >/dev/null 2>&1 || true
wait_for ended hw3 || true
wait_for test -n "$(hookrsid "$(rec hw3 .session_id)")" || true
"$h" session "$run" close hw3 >/dev/null 2>&1 || true
rc=0; "$h" session "$run" launch --role worker --name hw3-r1 --cwd "$proj/src" --resume "$(rec hw3 .session_id)" >/dev/null 2>&1 || rc=$?
assert_eq "Headless: a resume with no prompt starts (exit 0)" 0 "$rc"
assert_contains "Headless: it is a new turn with the continue prompt" "$(argv_of "exec	resume")" "$tid3	Continue from where you stopped."

# ---- a TERM to the recorded process ends the runtime too (hard stop) --------------------------------------
HO_FAKE_CODEX_EXEC_HOLD=120 HO_FAKE_CODEX_PIDFILE="$base/cx4.pid" launch hw4 >/dev/null 2>&1 || true
wait_for test -s "$base/cx4.pid" || true
wp=$(rec hw4 .pid); cp=$(cat "$base/cx4.pid")
assert_eq "setup: the wrapper and codex are two processes" yes "$([ -n "$wp" ] && [ -n "$cp" ] && [ "$wp" != "$cp" ] && echo yes || echo no)"
ho_test_kill -TERM "$wp"
wait_gone "$cp" || true
assert_eq "Headless: a TERM to the recorded wrapper ends codex too" gone "$(alive "$cp" && echo alive || echo gone)"
wait_gone "$wp" || true
assert_eq "Headless: and the wrapper ends" gone "$(alive "$wp" && echo alive || echo gone)"

# ---- flow plan: every step without a terminal ------------------------------------------------------------
plan=$("$h" flow plan basic --json 2>/dev/null || true)
if [ -n "$plan" ]; then
  assert_eq "Headless: the flow plan runs every step without a terminal" noninteractive \
    "$(printf '%s\n' "$plan" | jq -r .mode | sort -u | paste -sd ' ' -)"
  assert_eq "Headless: and notes each step as headless" headless "$(printf '%s\n' "$plan" | jq -r .note | sort -u | paste -sd ' ' -)"
fi

# ---- PR #192 review 4867593362: a next turn whose launch is refused for now keeps its queue ----------
ucfg codex headless
tid9=22222222-aaaa-4bbb-8ccc-000000000009
HO_FAKE_CODEX_TID=$tid9 HO_FAKE_CODEX_EXEC_HOLD=60 HO_FAKE_CODEX_EXEC_UNTIL="$base/end9" launch hw9 >/dev/null 2>&1 || true
sid9=$(rec hw9 .session_id)
"$h" session "$run" deliver hw9 --id hlq-nine --text "keep this one" >/dev/null 2>&1 || true
touch "$base/end9"
wait_for ended hw9 || true
"$h" state "$run" stop "test stop" >/dev/null 2>&1 || true
"$h" session "$run" turns >/dev/null 2>&1 || true
assert_eq "Headless: a next-turn launch refused for now is recorded" 1 \
  "$(jq -s '[.[] | select(.kind == "deliver-turn-failed" and .name == "hw9")] | length' "$ledger")"
"$h" session "$run" turns >/dev/null 2>&1 || true
assert_eq "Headless: the next drain keeps the queued instruction (not dropped as task end)" "hlq-nine 0" \
  "$(cat "$run/queue/$sid9" 2>/dev/null) $(jq -s '[.[] | select(.kind == "deliver-dropped" and .name == "hw9")] | length' "$ledger")"
"$h" state "$run" resume >/dev/null 2>&1 || true
out=$("$h" session "$run" turns 2>&1) || true
assert_contains "Headless: once launching is allowed the held turn starts with the queued instruction" "$out" "DELIVERED id=hlq-nine"
# home#460: the continue after a limit reset is sent once, so a launch refused for now keeps it queued.
tid9b=22222222-aaaa-4bbb-8ccc-00000000009b
HO_FAKE_CODEX_TID=$tid9b launch hw9b >/dev/null 2>&1 || true
wait_for ended hw9b || true
sid9b=$(rec hw9b .session_id)
"$h" state "$run" stop "test stop" >/dev/null 2>&1 || true
HO_DELIVER_LIMIT_RESET=1 "$h" session "$run" deliver hw9b --id hlq-reset --text "continue" >/dev/null 2>&1 || true
assert_eq "home#460: a continue whose launch is refused for now stays queued" hlq-reset "$(cat "$run/queue/$sid9b" 2>/dev/null)"
"$h" state "$run" resume >/dev/null 2>&1 || true
out=$("$h" session "$run" turns 2>&1) || true
assert_contains "home#460: it goes in once launching is allowed" "$out" "DELIVERED id=hlq-reset"
# A close of the held record by its task's end drops the queue as before.
tid10=22222222-aaaa-4bbb-8ccc-000000000010
HO_FAKE_CODEX_TID=$tid10 HO_FAKE_CODEX_EXEC_HOLD=60 HO_FAKE_CODEX_EXEC_UNTIL="$base/end10" launch hw10 >/dev/null 2>&1 || true
sid10=$(rec hw10 .session_id)
"$h" session "$run" deliver hw10 --id hlq-ten --text "x" >/dev/null 2>&1 || true
touch "$base/end10"
wait_for ended hw10 || true
"$h" state "$run" stop "test stop" >/dev/null 2>&1 || true
"$h" session "$run" turns >/dev/null 2>&1 || true
"$h" session "$run" close hw10 >/dev/null 2>&1 || true
"$h" state "$run" resume >/dev/null 2>&1 || true
"$h" session "$run" turns >/dev/null 2>&1 || true
assert_eq "Headless: a close of the held record ends the hold; the queue is dropped as task end" "1" \
  "$(jq -s '[.[] | select(.kind == "deliver-dropped" and .name == "hw10")] | length' "$ledger")"

# ---- PR #192 review 4871565626: an instruction queued while the next turn starts is kept --------
tid12=22222222-aaaa-4bbb-8ccc-000000000012
HO_FAKE_CODEX_TID=$tid12 HO_FAKE_CODEX_EXEC_HOLD=60 HO_FAKE_CODEX_EXEC_UNTIL="$base/end12" launch hw12 >/dev/null 2>&1 || true
sid12=$(rec hw12 .session_id)
"$h" session "$run" deliver hw12 --id hlq-12a --text "first" >/dev/null 2>&1 || true
touch "$base/end12"
wait_for ended hw12 || true
HO_FAKE_CODEX_EXEC_ON_START_RESUME="printf 'hlq-12late\n' >> '$run/queue/$sid12'" "$h" session "$run" turns >/dev/null 2>&1 || true
assert_eq "PR #192: the turn took its own instruction out of the queue and kept the one queued while it started" "hlq-12late" \
  "$(paste -sd ' ' - < "$run/queue/$sid12" 2>/dev/null)"

# ---- PR #192 review 4878917634: two turns created in the same second; the closed one is not the newest
tid11=22222222-aaaa-4bbb-8ccc-000000000011
HO_FAKE_CODEX_TID=$tid11 HO_FAKE_CODEX_EXEC_HOLD=60 HO_FAKE_CODEX_EXEC_UNTIL="$base/end11" launch hw11-r1 >/dev/null 2>&1 || true
sid11=$(rec hw11-r1 .session_id)
"$h" session "$run" deliver hw11-r1 --id hlq-11a --text "first" >/dev/null 2>&1 || true
touch "$base/end11"
wait_for ended hw11-r1 || true
rm -f "$base/end11"
HO_FAKE_CODEX_EXEC_HOLD=60 HO_FAKE_CODEX_EXEC_UNTIL="$base/end11" "$h" session "$run" turns >/dev/null 2>&1 || true
new11=$(jq -r 'select(.kind == "deliver-turn" and .name == "hw11-r1") | .new' "$ledger" | tail -n 1)
assert_eq "setup: the next turn runs under a later name" "yes" "$([ -n "$new11" ] && [ -f "$run/sessions/$new11.json" ] && echo yes || echo no)"
"$h" session "$run" deliver "$new11" --id hlq-11b --text "second" >/dev/null 2>&1 || true
c=$(jq -r .created "$run/sessions/$new11.json")
jq --arg c "$c" '.created = $c' "$run/sessions/hw11-r1.json" > "$base/r1.json" && mv "$base/r1.json" "$run/sessions/hw11-r1.json"
"$h" session "$run" turns >/dev/null 2>&1 || true
assert_eq "PR #192: with equal .created the drain takes the running turn; its queue is kept" "hlq-11b 0" \
  "$(paste -sd ' ' - < "$run/queue/$sid11" 2>/dev/null) $(jq -s '[.[] | select(.kind == "deliver-dropped" and .session_id == "'"$sid11"'")] | length' "$ledger")"
touch "$base/end11"

# ---- PR #192 review 4881891900: a drain during a turn change keeps the queue ---------------------
# The turn closed the old record and named its next turn (turn_next), whose record does not exist
# yet: the turn is in flight, so a drain at that moment keeps the queue (the turn takes it out, or
# a refused launch holds it). A turn_next left by a caller that died is stale after 2 minutes;
# then the queue is dropped as the task's end, as before.
tid14=22222222-aaaa-4bbb-8ccc-000000000014
HO_FAKE_CODEX_TID=$tid14 HO_FAKE_CODEX_EXEC_HOLD=60 HO_FAKE_CODEX_EXEC_UNTIL="$base/end14" launch hw14 >/dev/null 2>&1 || true
sid14=$(rec hw14 .session_id)
"$h" session "$run" deliver hw14 --id hlq-14 --text "in flight" >/dev/null 2>&1 || true
touch "$base/end14"
wait_for ended hw14 || true
"$h" session "$run" close hw14 >/dev/null 2>&1 || true
jq '.turn_next = "hw14-r999999"' "$run/sessions/hw14.json" > "$base/r14.json" && mv "$base/r14.json" "$run/sessions/hw14.json"
"$h" session "$run" turns >/dev/null 2>&1 || true
assert_eq "PR #192: a drain while the next turn starts keeps the queue (no deliver-dropped)" "hlq-14 0" \
  "$(paste -sd ' ' - < "$run/queue/$sid14" 2>/dev/null) $(jq -s '[.[] | select(.kind == "deliver-dropped" and .name == "hw14")] | length' "$ledger")"
touch -t 202001010000 "$run/sessions/hw14.json"
"$h" session "$run" turns >/dev/null 2>&1 || true
assert_eq "PR #192: a turn_next older than 2 minutes is stale; the queue is dropped as the task's end" "1" \
  "$(jq -s '[.[] | select(.kind == "deliver-dropped" and .name == "hw14")] | length' "$ledger")"
