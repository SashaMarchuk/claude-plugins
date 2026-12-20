# The run wiring when the smoke test fails after the merge (H-051 reaction to a failed smoke test,
# H-045 a ticket is done only after a confirmed merge and its post-merge steps; issue #133 item 3):
# the orchestrator's tick blocks the ticket (lib/orch.sh ho_orch_ship_held), never closes it as
# done, and later ticks neither merge again nor run the smoke test again. Issue #159: a fix made
# after that ships as a new shipment: a new push and a new PR.
# The fake runtime, the fake terminal and the fake gh with a local bare remote.
h="$HO_PLUGIN_ROOT/bin/harness"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
base=$(cd -P "$PWD" && pwd)
git init -q --bare -b main "$base/remote.git"
git clone -q "$base/remote.git" "$base/proj" 2>/dev/null
proj="$base/proj"
user="$base/user"
mkdir -p "$proj/.harness" "$user" "$base/bin"
printf '.harness/\n' >> "$proj/.git/info/exclude"
printf 'base\n' > "$proj/README.txt"
git -C "$proj" add README.txt && git -C "$proj" commit -qm base && git -C "$proj" push -q origin main
export HO_PROJECT_DIR="$proj" HO_USER_DIR="$user" HO_TICKETS_SOURCE=local
export HO_FAKE_GH_DIR="$base/gh" HO_FAKE_GH_REMOTE="$base/remote.git"
mkdir -p "$HO_FAKE_GH_DIR"
export HO_FAKE_TERM_DIR="$base/term" HO_FAKE_CLAUDE_LOG="$base/claude.log" HO_FAKE_CLAUDE_HOLD=exit HO_FAKE_CLAUDE_HOLD_MAX=600 HO_FAKE_CLAUDE_TRANSCRIPT=1 HO_FAKE_CLAUDE_IDLE=1
# The readiness judge (claude -p) answers at once; only launched sessions are held open.
real_claude=$(command -v claude)
cat > "$base/bin/claude" <<SH
#!/bin/bash
for a in "\$@"; do [ "\$a" = -p ] && { unset HO_FAKE_CLAUDE_HOLD; export HO_FAKE_CLAUDE_STDOUT='{"ready": true, "questions": []}'; }; done
exec "$real_claude" "\$@"
SH
# No network: the watch script's outage check reads a fake service that is up.
printf '#!/bin/bash\nprintf 200\n' > "$base/bin/curl"
chmod +x "$base/bin/claude" "$base/bin/curl"
export PATH="$base/bin:$PATH"
jq -n --arg p "$proj" '.projects[$p].hasTrustDialogAccepted = true' > "$HOME/.claude.json"

cat > "$proj/.harness/config.json" <<'JSON'
{"schemaVersion": 2,
 "flow": {"use": "mini"}, "requirements": {"format": "none"},
 "autonomy": {"profile": "full"},
 "terminal": {"app": "tmux"},
 "session": {"boot_timeout_seconds": 30, "close_timeout_seconds": 5, "boot_grace_seconds": 5, "fatal_hold_seconds": 0},
 "watch": {"service_url": "https://service.invalid/", "internet_url": "https://net.invalid/", "cycle_seconds": 1},
 "limits": {"workers": 1}}
JSON
cat > "$user/config.json" <<'JSON'
{"schemaVersion": 2, "runtime": {"main": "claude-code"}, "terminal": {"enter_delay_seconds": 0},
 "delivery": {"wait_seconds": 2, "message_timeout_seconds": 1},
 "gate": {"use": "t", "list": {"t": {"command": "test -f README.txt"}}},
 "smoke": {"use": "s", "on_fail": "fix", "list": {"s": {"command": "exit 3"}}}}
JSON
# An own two-step flow (plan, execute), copied from basic.
"$h" flow copy basic mini >/dev/null 2>&1 || true
f="$proj/.harness/flows/mini/flow.json"
jq '.steps |= map(select(.id == "plan" or .id == "execute"))' "$f" > "$f.t" && mv "$f.t" "$f"
printf '## Outcome\nA greeting file.\n\n## Scope\ngreeting.txt\n\n## Acceptance criteria\ngreeting.txt says hello.\n' > "$base/body.md"

ledger_n() { jq -c "select(.kind == \"$1\")" "$run/ledger.jsonl" 2>/dev/null | wc -l | tr -d ' '; }
# tick: one pass, run the way production runs it: from inside the orchestrator session.
# awk reads the whole list (no early exit): the lister writes one line per session, and a
# reader that left after the first match gave it a broken pipe (exit 141) under pipefail.
orch_name() { "$h" session "$run" list 2>/dev/null | awk '$2 == "orchestrator" && $3 != "closed" && !n { print $1; n = 1 }'; }
# The poll interval is the orchestrator's "run wait"; here each tick finds the poll due.
tick() {
  local o
  [ ! -f "$run/intake/poll.json" ] || touch -t 200001010000 "$run/intake/poll.json"
  o=$(orch_name)
  HO_SESSION_NAME=$o HO_SESSION_ID=$(jq -r '.session_id // ""' "$run/sessions/$o.json" 2>/dev/null) HO_SESSION_ROLE=orchestrator \
    "$h" run tick "$run" 2>>"$base/tick.err" || echo "tick-exit $?"
}
rec() { jq -r "$2" "$run/orch/$1.json"; }
sid_of() { jq -r .session_id "$run/sessions/$1.json"; }
ho_test_cleanup() {
  local f p
  for f in "$HO_FAKE_TERM_DIR"/*.pid "$proj"/.harness/runs/*/sessions/*.json "$proj"/.harness/runs/*/watch/watch.pid; do
    [ -f "$f" ] || continue
    case $f in *.json) p=$(jq -r '.pid // empty' "$f" 2>/dev/null || true) ;; *) p=$(awk '{print $1}' "$f") ;; esac
    case $p in '' | *[!0-9]*) continue ;; esac
    ho_test_kill "$p"
    stopped="${stopped-} $p"
  done
  wait_pids_gone ${stopped-}
}
trap ho_test_cleanup EXIT

select_config "$proj"
t=$(cd "$proj" && "$h" tickets add "Add a greeting" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
out=$("$h" run start 2>"$base/err") || true
run=$(printf '%s\n' "$out" | sed -n 's/^run //p')
assert_eq "H-051: the run starts" yes "$([ -n "$run" ] && [ -f "$run/run.json" ] && echo yes || echo no)"

# drive: run the ticket the way sessions would (step results, the validator's verdict, green CI on
# every PR) until a tick blocks it or ends it done; out holds the last tick's output.
drive() {
local i s v vsid pf
for i in $(seq 1 20); do
  wt=$(rec "$t" '.worktree // ""' 2>/dev/null || true)
  for s in plan execute; do
    if [ -s "$run/orch/$t/$s.prompt.md" ] && [ ! -f "$run/orch/$t/$s.result" ]; then
      [ "$s" = plan ] || { printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt; git -C "$wt" commit -qm "add greeting"; }
      printf 'pass\n' > "$run/orch/$t/$s.result"
    fi
  done
  v=$(rec "$t" '.validator // ""' 2>/dev/null || true)
  if [ -n "$v" ] && [ ! -f "$run/verdicts/t$t/$(rec "$t" .sha).json" ]; then
    vsid=$(sid_of "$v")
    HO_SESSION_NAME=$v HO_SESSION_ID=$vsid "$h" verify "$run" tests "t$t" --total 1 --passed 1 --failed 0 --skipped 0 >/dev/null
    printf 'passed\nRisk: safe\nok\n' | HO_SESSION_NAME=$v HO_SESSION_ID=$vsid "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
  fi
  for pf in "$HO_FAKE_GH_DIR"/prs/*.json; do
    if [ -f "$pf" ] && [ "$(jq -r '.statusCheckRollup // [] | length' "$pf")" = 0 ]; then
      jq '.statusCheckRollup = [{name: "ci", conclusion: "SUCCESS"}]' "$pf" > "$pf.t" && mv "$pf.t" "$pf"
    fi
  done
  out=$(tick)
  case $out in *"blocked $t"* | *"end $t done"*) break ;; esac
done
}
# The merge goes through and the smoke test fails.
drive
assert_contains "H-051: the tick blocks the ticket whose smoke test failed" "$out" "blocked $t the smoke test failed after the merge (reaction fix)"
assert_eq "H-051: the merge reached the base" yes \
  "$(git -C "$base/remote.git" cat-file -e main:greeting.txt 2>/dev/null && echo yes || echo no)"
assert_eq "H-051: the orchestrator record is blocked" blocked "$(rec "$t" .phase)"
assert_eq "H-051: the ticket is blocked, not done" blocked \
  "$( (cd "$proj" && "$h" tickets ids blocked | grep -qx "$t" && echo blocked) || (cd "$proj" && "$h" tickets ids done | grep -qx "$t" && echo done) || echo other)"
assert_eq "H-045: no ticket-done record" 0 "$(ledger_n ship-ticket-done)"
assert_eq "H-051: the smoke test ran once and failed once" "1 1" "$(ledger_n smoke-start) $(ledger_n smoke-failed)"
merges=$(grep -c '^pr	merge' "$HO_FAKE_GH_DIR/calls.log" || true)
left=$(ledger_n orch-ticket-left)
tick >/dev/null || true; tick >/dev/null || true
assert_eq "H-051: later ticks do not merge again" "$merges" "$(grep -c '^pr	merge' "$HO_FAKE_GH_DIR/calls.log" || true)"
assert_eq "H-051: later ticks do not run the smoke test again" 1 "$(ledger_n smoke-start)"
assert_eq "H-051: later ticks do not leave the ticket again" "$left" "$(ledger_n orch-ticket-left)"

# ---- issue #159: the fix after the failed smoke test ships as a new shipment -----------------------
# A person fixes the lane by hand and unblocks the ticket. The rearmed lane gets a new finalize
# commit; the ship step pushes it again, and the new shipment opens a new PR, because PR #1 is
# merged already. The smoke test passes now, so the ticket ends done.
wt=$(rec "$t" .worktree)
printf 'hello again\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "fix greeting"
jq '.smoke.list.s.command = "true"' "$user/config.json" > "$user/config.json.t" && mv "$user/config.json.t" "$user/config.json"
first_sha=$(jq -r .sha "$run/ship/t$t.json")
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
drive
assert_eq "setup (#159): the rearmed lane has a new finalize commit" yes \
  "$([ "$(jq -r .sha "$run/lanes/t$t.json")" != "$first_sha" ] && echo yes || echo no)"
assert_eq "#159: the rearmed lane whose head moved is pushed again" 2 "$(ledger_n ship-pushed)"
assert_eq "#159: the remote branch holds the new finalize commit" "$(jq -r .sha "$run/lanes/t$t.json")" \
  "$(git -C "$base/remote.git" rev-parse -q --verify "refs/heads/$(jq -r .branch "$run/ship/t$t.json")" 2>/dev/null || echo none)"
assert_eq "#159: the new shipment opens a new PR, not the merged PR #1" 2 "$(jq -r '.pr // ""' "$run/ship/t$t.json")"
assert_eq "#159: the fix reached the base" "hello again" "$(git -C "$base/remote.git" show main:greeting.txt 2>/dev/null)"
assert_contains "#159: the ticket ends done after the passing smoke test" "$out" "end $t done"
