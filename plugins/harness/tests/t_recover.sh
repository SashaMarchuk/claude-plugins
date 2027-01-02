: "${HO_TESTS_DIR:?start this file with tests/run.sh t_recover.sh}"
# Recovery: the fixed order for a dead session, attempts, the wait for a limit reset and the
# reboot case (H-088, H-091, H-092, H-093, H-094, H-114; design D14, D20, D21, D28c, D32,
# D37-LIFECYCLE-1, D37-LIFECYCLE-2, D37-SESSIONS-1, D42h).
# shellcheck source=sessions-setup.sh
. "$HO_TESTS_DIR/sessions-setup.sh"
export HO_TICKETS_DIR="$proj/.harness/tickets" HO_FAKE_CLAUDE_TRANSCRIPT=1
pcfg="$proj/.harness/config.json"
jq '.recovery = {waits_seconds: [0, 0, 0], late_hours: 0}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
printf '## Outcome\nWork.\n## Scope\nAll.\n## Acceptance criteria\nDone.\n' > "$base/body.md"
# ticket <title>: a claimed (in-progress) ticket; prints its id.
ticket() { local id; id=$("$h" tickets add "$1" "$base/body.md" | sed -n "s/.*created ticket \([0-9]*\).*/\1/p"); "$h" tickets claim "$id" > /dev/null; printf '%s\n' "$id"; }
# home#231: a resumed worker gets its continue instruction in one try here (the fake keeps no proof).
export HO_REC_CONTINUE_TRIES=1 HO_REC_CONTINUE_GAP=0
# work <run> <name> <ticket>: a worker session of the ticket in the run. The launch can return before
# the fake has written its transcript, and a session that dies without one is not resumed, by
# design: wait for the file, up to 30 s, where the fake writes one.
work() {
  local i=0 sid
  "$h" session "$1" launch --role worker --name "$2" --cwd "$proj/src" --prompt "$base/prompt.md" --ticket "$3" > /dev/null
  [ "${HO_FAKE_CLAUDE_TRANSCRIPT:-}" = 1 ] || return 0
  sid=$(jq -r .session_id "$1/sessions/$2.json")
  while [ "$i" -lt 300 ] && ! ls "$HOME"/.claude/projects/*/"$sid.jsonl" >/dev/null 2>&1; do sleep 0.1; i=$((i + 1)); done
}
# die <run> <name>: the session's process ends (stopped by its exact PID), then reads dead.
die() {
  local p i=0
  p=$(jq -r .pid "$1/sessions/$2.json")
  ho_test_kill "$p"
  wait_gone "$p" || true
  while [ "$("$h" session "$1" status "$2" | jq -r .liveness)" != dead ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
}
events() { jq -c "select(.kind == \"$2\")" "$1/ledger.jsonl" | wc -l | tr -d ' '; }
args_of() { grep -F -- "$(jq -r .session_id "$1/sessions/$2.json")" "$HO_FAKE_CLAUDE_LOG" | head -n 1; }

# ---- H-092 / D14: resume by ID once, then a new session with the context pack ----
r=$("$h" run new)
t=$(ticket "Recover me")
work "$r" w1 "$t"
sid1=$(jq -r .session_id "$r/sessions/w1.json")
die "$r" w1
out=$("$h" recover "$r" tick)
assert_contains "H-092: a dead session is first resumed by its ID" "$out" "attempt 1 resume"
assert_contains "H-092: the resume runs the runtime's resume by the old session ID" "$(grep -F -- "--resume	$sid1" "$HO_FAKE_CLAUDE_LOG" | head -n 1)" "--resume	$sid1"
assert_eq "H-092: the resumed session is recorded under the ticket" "$t" "$(jq -r .ticket "$r/sessions/w1-r1.json")"
die "$r" w1-r1
out=$("$h" recover "$r" tick)
assert_contains "H-092: after the one resume a new session starts" "$out" "attempt 2 new"
pack="$r/recovery/$t.pack.md"
assert_contains "D14: the context pack holds the ticket text" "$(cat "$pack")" "Recover me"
assert_contains "D14: the context pack names the old session ID" "$(cat "$pack")" "$(jq -r .session_id "$r/sessions/w1-r1.json")"
assert_contains "D14: the context pack names the worktree" "$(cat "$pack")" "Worktree: $proj/src"
case $(args_of "$r" w1-r2) in *--resume*) bad "D14: the new session is not a resume" "it resumed" ;; *) ok "D14: the new session is not a resume" ;; esac
assert_eq "D20: every attempt has one ledger line" 2 "$(events "$r" recover-attempt)"
out=$("$h" recover "$r" tick)
assert_eq "D20: a working session is left alone" 2 "$(events "$r" recover-attempt)"

# ---- H-093 / D20: a human-stop signal prevents the restart ----
r=$("$h" run new)
t=$(ticket "Stopped by a person")
work "$r" w2 "$t"
die "$r" w2
: > "$proj/.harness/STOP"
out=$("$h" recover "$r" tick)
rm -f "$proj/.harness/STOP"
assert_contains "H-093: a STOP file leaves the ticket stopped" "$out" "left stopped (stop)"
assert_eq "H-093: with a STOP file nothing is restarted" 0 "$(events "$r" recover-attempt)"
r=$("$h" run new)
t=$(ticket "Label changed by hand")
work "$r" w3 "$t"
die "$r" w3
"$h" tickets release "$t" > /dev/null
out=$("$h" recover "$r" tick)
assert_contains "H-093: a ticket label changed by hand leaves the ticket stopped" "$out" "left stopped (ticket state ready)"
assert_eq "H-093: after a hand-changed label nothing is restarted" 0 "$(events "$r" recover-attempt)"

# A tracker that does not answer is no person's stop: recovery goes on when it answers again (home#460).
r=$("$h" run new)
t=$(ticket "Tracker away")
work "$r" w3b "$t"
die "$r" w3b
out=$(HO_TICKETS_SOURCE=none-such "$h" recover "$r" tick)
assert_contains "home#460: an unread tracker makes recovery wait" "$out" "the tracker does not answer"
assert_eq "home#460: and it is not saved as a person's stop" watching "$(jq -r .phase "$r/recovery/$t.json")"
"$h" recover "$r" tick > /dev/null
assert_eq "home#460: with the tracker back the session is recovered" 1 "$(events "$r" recover-attempt)"

# ---- H-094 / D21: attempts run out -> blocked with one comment ----
jq '.recovery = {attempts: 1, waits_seconds: [0], late_hours: 0}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
r=$("$h" run new)
t=$(ticket "Keeps dying")
work "$r" w4 "$t"
die "$r" w4
"$h" recover "$r" tick > /dev/null
die "$r" w4-r1
out=$("$h" recover "$r" tick)
assert_contains "H-094: when the attempts run out the ticket is blocked" "$out" "ticket $t blocked"
assert_eq "H-094: the ticket is in blocked" "$t" "$("$h" tickets ids blocked | grep -x "$t")"
"$h" recover "$r" tick > /dev/null
assert_eq "H-094: the block wrote one comment" 1 "$("$h" tickets show "$t" | grep -c 'Recovery attempts ran out')"
assert_eq "D37-SESSIONS-1: with the late attempt off, nothing more is tried" 1 "$(events "$r" recover-attempt)"
jq '.recovery = {waits_seconds: [3600]}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
r=$("$h" run new)
t=$(ticket "Waits first")
work "$r" w5 "$t"
die "$r" w5
out=$("$h" recover "$r" tick)
assert_contains "D21: the configured wait comes before the first attempt" "$out" "waits before attempt 1"
jq '.recovery = {waits_seconds: [0, 0, 0], late_hours: 0}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"

# ---- D37-LIMITS-4 / D21: a launch refused for now is not an attempt; the ticket waits ----
jq '.recovery = {attempts: 1, waits_seconds: [0], late_hours: 0}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
r=$("$h" run new --workers 1)
ta=$(ticket "Waits for a slot")
tb=$(ticket "Holds the slot")
work "$r" wa "$ta"
die "$r" wa
"$h" slot "$r" list > /dev/null
work "$r" wb "$tb"
out=$("$h" recover "$r" tick)
assert_contains "D37-LIMITS-4: with no free slot the restart waits" "$out" "ticket $ta waits: the launch was refused for now (rc 73)"
assert_eq "D37-LIMITS-4: the refused launch counts no attempt" 0 "$(jq -r .attempts "$r/recovery/$ta.json")"
"$h" session "$r" close wb > /dev/null 2>&1
out=$("$h" recover "$r" tick)
assert_contains "D37-LIMITS-4: when the slot is free the stopped task restarts" "$out" "ticket $ta: attempt 1 resume rc 0"
assert_eq "D37-LIMITS-4: the waiting ticket was not blocked" "" "$("$h" tickets ids blocked | grep -x "$ta" || true)"

# ---- D20: a run-level stop is not sticky ----
jq '.recovery = {waits_seconds: [0, 0, 0], late_hours: 0}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
r=$("$h" run new)
t=$(ticket "Stop then resume")
work "$r" ws "$t"
die "$r" ws
"$h" state "$r" stop "pause for a moment" > /dev/null
"$h" recover "$r" tick > /dev/null
"$h" recover "$r" tick > /dev/null
assert_eq "D20: a stop leaves the ticket, with one ledger line" 1 "$(events "$r" recover-left)"
"$h" state "$r" resume > /dev/null
out=$("$h" recover "$r" tick)
assert_contains "D20: after a resume of the run the ticket is recovered" "$out" "attempt 1"

# ---- D37-SESSIONS-1: the late attempt ----
jq '.recovery = {attempts: 1, waits_seconds: [0], late_hours: 12}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
r=$("$h" run new)
t=$(ticket "Late attempt")
work "$r" wl "$t"
die "$r" wl
"$h" recover "$r" tick > /dev/null
die "$r" wl-r1
"$h" recover "$r" tick > /dev/null
assert_eq "D37-SESSIONS-1: the late attempt is due 12 hours after the block" 43200 "$(jq -r '.late_due - .clock' "$r/recovery/$t.json")"
out=$("$h" recover "$r" tick)
assert_eq "D37-SESSIONS-1: before it is due nothing more is tried" 1 "$(events "$r" recover-attempt)"
jq -c '.clock = .late_due' "$r/recovery/$t.json" > "$base/s.json" && mv "$base/s.json" "$r/recovery/$t.json"
out=$("$h" recover "$r" tick)
assert_contains "D37-SESSIONS-1: when due, one late attempt with a new session" "$out" "late attempt for ticket $t"
assert_eq "D37-SESSIONS-1: the late attempt is a new session with the context pack" new "$(jq -r 'select(.kind == "recover-attempt") | .how' "$r/ledger.jsonl" | tail -n 1)"
latest=$(jq -r 'select(.kind == "recover-attempt") | .name' "$r/ledger.jsonl" | tail -n 1)
die "$r" "$latest"
"$h" recover "$r" tick > /dev/null
"$h" recover "$r" tick > /dev/null
assert_eq "D37-SESSIONS-1: a failed late attempt writes one ledger line" 1 "$(events "$r" recover-late-failed)"
assert_eq "D37-SESSIONS-1: and no second comment" 1 "$("$h" tickets show "$t" | grep -c 'Recovery attempts ran out')"
jq '.recovery = {waits_seconds: [0, 0, 0], late_hours: 0}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"

# ---- H-114 / D28c: a hit limit waits for the reset and continues; a STOP ends the wait ----
jq '.limits.wait_slice_seconds = 1 | .limits.resume_margin_seconds = 0' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
r=$("$h" run new)
start=$(date +%s)
rc=0; "$h" limits "$r" wait acct-a --until $((start + 2)) > "$base/wait.out" || rc=$?
assert_eq "H-114: the wait ends at the reset time and the run continues (exit 0)" 0 "$rc"
assert_eq "H-114: the wait lasted until the reset time" yes "$([ $(( $(date +%s) - start )) -ge 2 ] && echo yes || echo no)"
assert_eq "PR-5: one wait is one begin line and one end line" "1 1" "$(events "$r" wait-begin) $(events "$r" wait-end)"
assert_contains "H-114: the wait ends on the reset" "$(jq -c 'select(.kind == "wait-end")' "$r/ledger.jsonl")" '"result":"reset"'
( sleep 1; : > "$proj/.harness/STOP" ) &
rc=0; "$h" limits "$r" wait acct-a --until $(( $(date +%s) + 600 )) > /dev/null || rc=$?
wait
rm -f "$proj/.harness/STOP"
assert_eq "D28c: a STOP during the wait ends it (exit 75)" 75 "$rc"
# D21: the attempt clock stops while a wait is open.
"$h" state "$r" resume > /dev/null
t=$(ticket "Clock stops")
work "$r" w6 "$t"
"$h" recover "$r" tick > /dev/null
jq -c '.last_tick -= 100' "$r/recovery/$t.json" > "$base/s.json" && mv "$base/s.json" "$r/recovery/$t.json"
printf '{"ts":"x","run":"%s","kind":"wait-begin","reason":"outage"}\n' "$(basename "$r")" >> "$r/ledger.jsonl"
"$h" recover "$r" tick > /dev/null
assert_eq "D21: the attempt clock does not run during an open wait" 0 "$(jq -r .clock "$r/recovery/$t.json")"
printf '{"ts":"x","run":"%s","kind":"wait-begin","reason":"limit"}\n{"ts":"x","run":"%s","kind":"wait-end","reason":"outage"}\n' "$(basename "$r")" "$(basename "$r")" >> "$r/ledger.jsonl"
printf '{"ts":"x","run":"%s","kind":"wait-begin","reason":"outage"}\n{"ts":"x","run":"%s","kind":"wait-end","reason":"outage"}\n' "$(basename "$r")" "$(basename "$r")" >> "$r/ledger.jsonl"
jq -c '.last_tick -= 100' "$r/recovery/$t.json" > "$base/s.json" && mv "$base/s.json" "$r/recovery/$t.json"
"$h" recover "$r" tick > /dev/null
assert_eq "D21: an outage that ends inside a limit wait does not start the clock" 0 "$(jq -r .clock "$r/recovery/$t.json")"
# home#460: two writers opened one wait at the same moment; its one end closes it.
for k in 'end","reason":"limit"' 'begin","reason":"limit","account":"acct-z"' 'begin","reason":"limit","account":"acct-z"' 'end","reason":"limit","account":"acct-z"'; do
  printf '{"ts":"x","run":"%s","kind":"wait-%s}\n' "$(basename "$r")" "$k" >> "$r/ledger.jsonl"
done
jq -c '.last_tick -= 100' "$r/recovery/$t.json" > "$base/s.json" && mv "$base/s.json" "$r/recovery/$t.json"
"$h" recover "$r" tick > /dev/null
assert_eq "home#460: a wait opened twice and ended once is over: the clock runs" yes "$([ "$(jq -r .clock "$r/recovery/$t.json")" -ge 100 ] && echo yes || echo no)"

# ---- H-088 / D32 / D37-LIFECYCLE-2: after a reboot nothing starts by itself ----
assert_eq "D32: the plugin installs nothing that starts it at login" "" "$(grep -rIlE 'launchctl|LaunchAgents|crontab|systemctl' "$HO_PLUGIN_ROOT/lib" "$HO_PLUGIN_ROOT/bin" "$HO_PLUGIN_ROOT/hooks" || true)"
r=$("$h" run new)
t=$(ticket "After reboot")
work "$r" w7 "$t"
work "$r" w8 "$t"
sid7=$(jq -r .session_id "$r/sessions/w7.json")
die "$r" w7
assert_eq "D37-LIFECYCLE-2: the next start finds the last unfinished run" "$r" "$(cd "$proj" && "$h" recover last)"
jq '.recovery.ask_first = true' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
assert_exit "H-088: with ask-first on, reopen asks and starts nothing" 77 "$h" recover "$r" reopen
assert_eq "H-088: the ask started nothing" 0 "$(events "$r" reopen)"
out=$("$h" recover "$r" reopen --yes)
assert_contains "D42h: a session whose process is gone is resumed by its recorded ID" "$out" "reopen w7 session $sid7 rc 0"
assert_eq "D42h: a live session is left alone" 0 "$(printf '%s\n' "$out" | grep -c 'reopen w8')"
out=$("$h" recover "$r" reopen --yes)
assert_eq "D42h: a reopened session is not reopened twice" "nothing to reopen" "$out"
# Issue #154: a session that ran on a second runtime is reopened on that runtime, never on the
# main one (its session ID exists only there).
work "$r" w154 "$t"
sid9=$(jq -r .session_id "$r/sessions/w154.json")
die "$r" w154
rsid9=11111111-2222-4333-8444-555555555555
jq --arg r "$rsid9" '.runtime = "codex" | .runtime_session_id = $r | del(.runtime_session_pid)' "$r/sessions/w154.json" > "$base/s.json" && mv "$base/s.json" "$r/sessions/w154.json"
: > "$HO_FAKE_CLAUDE_LOG"
export HO_FAKE_CODEX_LOG="$base/codex.log"
"$h" recover "$r" reopen --yes > /dev/null || true
assert_eq "#154: the reopen does not resume a codex session on the main runtime" 0 "$(grep -cF -- "$sid9" "$HO_FAKE_CLAUDE_LOG" || true)"
assert_contains "#154: the reopen resumes it on its own runtime, by that runtime's ID" "$(cat "$base/codex.log" 2>/dev/null)" "$rsid9"
nr=$(ls "$r"/sessions/w154-o*.json | head -n 1)
assert_eq "#154: the reopened session keeps its runtime" "codex" "$(jq -r .runtime "$nr")"
unset HO_FAKE_CODEX_LOG
# home#231: a hard stop closes a worker in the middle of its step; the resume reopens it. A worker
# that ended by itself, and an orchestrator a hard stop closed, are not reopened here.
hard_closed() { # <name> <role> <closed_reason>
  work "$r" "$1" "$t"
  die "$r" "$1"
  jq --arg role "$2" --arg why "$3" '.role = $role | .status = "closed" | .closed = "2026-01-01T00:00:00Z" | if $why == "" then del(.closed_reason) else .closed_reason = $why end' \
    "$r/sessions/$1.json" > "$base/s.json" && mv "$base/s.json" "$r/sessions/$1.json"
}
step_start() { # <ticket> <step>: the step reached a worker (as the orchestrator records it)
  printf '{"ts":"x","run":"%s","kind":"orch-step-start","ticket":"%s","step":"%s"}\n' "$(basename "$r")" "$1" "$2" >> "$r/ledger.jsonl"
}
step_start "$t" execute
hard_closed w9 worker force-closed
hard_closed w10 worker ""
hard_closed w11 orchestrator force-closed
# A worker whose last step already has its result was not cut off: it stays closed.
t=$(ticket "Step done before the stop")
step_start "$t" classify
mkdir -p "$r/orch/$t" && echo pass > "$r/orch/$t/classify.result"
hard_closed w12 worker force-closed
out=$("$h" recover "$r" reopen --yes)
assert_contains "home#231: a worker a hard stop closed is resumed by its recorded ID" "$out" "reopen w9 session"
assert_eq "home#231: the reopened worker is sent the continue instruction once it is resumed" 1 \
  "$(jq -s '[.[] | select(.kind == "worker-continue" and (.name | startswith("w9-o")))] | length' "$r/ledger.jsonl")"
assert_eq "home#231: the continue instruction is proven delivered" delivered \
  "$(jq -rs '[.[] | select(.kind == "worker-continue" and (.name | startswith("w9-o")))][0].outcome' "$r/ledger.jsonl")"
assert_eq "home#231: a delivered continue leaves no owner action" 0 \
  "$(jq -s '[.[] | select(.kind == "owner-action" and ((.title // "") | test("did not take the continue")))] | length' "$r/ledger.jsonl")"
assert_eq "home#231: a worker that ended by itself stays closed" 0 "$(printf '%s\n' "$out" | grep -c 'reopen w10 ')"
assert_eq "home#231: an orchestrator a hard stop closed is left to its restart" 0 "$(printf '%s\n' "$out" | grep -c 'reopen w11 ')"
assert_eq "home#231: a worker whose step was done before the stop stays closed" 0 "$(printf '%s\n' "$out" | grep -c 'reopen w12 ')"
out=$("$h" recover "$r" reopen --yes)
assert_eq "home#231: the worker is not reopened twice" "nothing to reopen" "$out"

# ---- home#460: a session resumed in a terminal waits at an empty input line until it is told to go on ----
r=$("$h" run new)
t=$(ticket "Reboot with every role")
role_of() { jq --arg role "$2" '.role = $role' "$r/sessions/$1.json" > "$base/s.json" && mv "$base/s.json" "$r/sessions/$1.json"; }
work "$r" o20 "$t"; die "$r" o20; role_of o20 orchestrator
work "$r" v20 "$t"; die "$r" v20; role_of v20 validator
out=$("$h" recover "$r" reopen --yes)
assert_contains "home#460: the orchestrator is reopened" "$out" "reopen o20 session"
assert_eq "home#460: its reopen worked" 0 "$(jq -rs '[.[] | select(.kind == "reopen" and .from == "o20")][0].rc' "$r/ledger.jsonl")"
assert_contains "home#460: the watch script is asked to continue it" "$(jq -r '.continue_pending // ""' "$r/watch/state.json" 2>/dev/null)" "o20-o"
assert_eq "home#460: a reopened validator gets the continue instruction" 1 \
  "$(jq -s '[.[] | select(.kind == "worker-continue" and (.name | startswith("v20-o")))] | length' "$r/ledger.jsonl")"
# A worker whose reopen is refused for now is taken by recovery later. Before, its ticket waited for ever.
r=$("$h" run new)
t=$(ticket "Reopen refused for now")
work "$r" w21 "$t"; die "$r" w21
step_start "$t" execute
printf '{"ts":"x","run":"%s","kind":"outage-begin"}\n' "$(basename "$r")" >> "$r/ledger.jsonl"
out=$("$h" recover "$r" reopen --yes)
assert_contains "home#460: the reopen is refused during an outage" "$out" "rc 76"
printf '{"ts":"x","run":"%s","kind":"outage-end"}\n' "$(basename "$r")" >> "$r/ledger.jsonl"
"$h" recover "$r" tick > /dev/null
assert_eq "home#460: recovery starts that worker again" 0 "$(jq -rs '[.[] | select(.kind == "recover-attempt" and .from == "w21")][0].rc' "$r/ledger.jsonl")"
# One whose step is done is not started again (review of PR #332).
t=$(ticket "Done before the reboot")
work "$r" w22 "$t"; die "$r" w22
step_start "$t" execute; mkdir -p "$r/orch/$t"; echo pass > "$r/orch/$t/execute.result"
printf '{"ts":"x","run":"%s","kind":"outage-begin"}\n' "$(basename "$r")" >> "$r/ledger.jsonl"
"$h" recover "$r" reopen --yes > /dev/null || true
printf '{"ts":"x","run":"%s","kind":"outage-end"}\n' "$(basename "$r")" >> "$r/ledger.jsonl"
"$h" recover "$r" tick > /dev/null
assert_eq "home#460: a worker whose step has its result is not started again" 0 "$(jq -s '[.[] | select(.kind == "recover-attempt" and .from == "w22")] | length' "$r/ledger.jsonl")"
