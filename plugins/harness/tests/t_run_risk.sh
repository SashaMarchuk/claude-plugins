: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_risk.sh}"
# home#173 (owner 07.12, Q9: «Сам вирішує, чи це безпечне злити, чи це щось критичне ... То треба
# чекати для злиття людину. І все решту дальше в потоці робиться на основі цих змін, якщо не
# злито.»): the validator's verdict names the risk. A critical change waits for a person at the
# remote merge; the run's next ticket is cut from the integration branch, so it builds on the
# unmerged change, and its own PR, which carries that change, waits for a person too. Same fakes
# as t_run_protected.sh, with one worker: a ticket that waits for a person to merge holds none.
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
 "gate": {"use": "t", "list": {"t": {"command": "test -f README.txt"}}}}
JSON
# An own two-step flow (plan, execute), copied from basic.
"$h" flow copy basic mini >/dev/null 2>&1 || true
f="$proj/.harness/flows/mini/flow.json"
jq '.steps |= map(select(.id == "plan" or .id == "execute"))' "$f" > "$f.t" && mv "$f.t" "$f"
printf '## Outcome\nA change.\n\n## Scope\nOne file.\n\n## Acceptance criteria\nThe file exists.\n' > "$base/body.md"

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
  for f in "$HO_FAKE_TERM_DIR"/*.pid "$proj"/.harness/runs/*/sessions/*.json "$proj"/.harness/runs/*/watch/guard.pid "$proj"/.harness/runs/*/watch/watch.pid; do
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
t1=$(cd "$proj" && "$h" tickets add "Change the policy" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
out=$("$h" run start 2>"$base/err") || true
run=$(printf '%s\n' "$out" | sed -n 's/^run //p')
assert_eq "setup: the run starts" yes "$([ -n "$run" ] && [ -f "$run/run.json" ] && echo yes || echo no)"

# drive <ticket> <file>: one pass of the sessions' part for a ticket: each step passes, the
# execute step commits <file>, the validator records tests and a pass, and CI on its PR is green.
drive() {
  local t=$1 file=$2 risk=${3:-safe} wt s v vsid pr pf
  [ -f "$run/orch/$t.json" ] || return 0
  wt=$(rec "$t" '.worktree // ""')
  for s in plan execute; do
    if [ -s "$run/orch/$t/$s.prompt.md" ] && [ ! -f "$run/orch/$t/$s.result" ]; then
      [ "$s" = plan ] || { mkdir -p "$wt/$(dirname "$file")"; printf 'x\n' > "$wt/$file"; git -C "$wt" add "$file"; git -C "$wt" commit -qm "add $file"; }
      printf 'pass\n' > "$run/orch/$t/$s.result"
    fi
  done
  v=$(rec "$t" '.validator // ""')
  if [ -n "$v" ] && [ ! -f "$run/verdicts/t$t/$(rec "$t" .sha).json" ]; then
    vsid=$(sid_of "$v")
    HO_SESSION_NAME=$v HO_SESSION_ID=$vsid "$h" verify "$run" tests "t$t" --total 1 --passed 1 --failed 0 --skipped 0 >/dev/null
    printf 'passed\nRisk: %s\nok\n' "$risk" | HO_SESSION_NAME=$v HO_SESSION_ID=$vsid "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
  fi
  pr=$(jq -r '.pr // ""' "$run/ship/t$t.json" 2>/dev/null || true)
  pf="$HO_FAKE_GH_DIR/prs/$pr.json"
  [ -z "$pr" ] || [ ! -f "$pf" ] || { jq '.statusCheckRollup = [{name: "ci", conclusion: "SUCCESS"}]' "$pf" > "$pf.t" && mv "$pf.t" "$pf"; }
}
# settled <ticket>: the ticket is done, or its merge waits for a reason other than CI that has not
# reported yet (drive turns CI green on the next pass).
settled() {
  case $(rec "$1" .phase 2>/dev/null) in
    done) return 0 ;;
    wait-merge) ! grep -q "CI is not green" "$run/orch/$1/ship.err" ;;
    *) return 1 ;;
  esac
}

for i in $(seq 1 20); do
  drive "$t1" policy.txt "critical - it changes the payment rules"
  out=$(tick)
  settled "$t1" && break
done
assert_eq "home#173: a critical change waits for a person at the merge" wait-merge "$(rec "$t1" .phase)"
assert_eq "home#173: the record marks it as a merge for a person" "true critical" "$(rec "$t1" '"\(.human_merge) \(.risk)"')"
assert_contains "home#173: and says why" "$(rec "$t1" .why)" "payment rules"
assert_eq "home#173: one owner action names the PR to merge" 1 \
  "$(jq -c 'select(.kind == "owner-action" and (.title | test("merge PR")))' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
assert_contains "F13: the owner action names the full verdict" \
  "$(jq -r 'select(.kind == "owner-action" and (.title | test("merge PR"))) | .command' "$run/ledger.jsonl")" "$run/orch/$t1/verdict.md"
assert_contains "F13: and keeps the reason whole" \
  "$(jq -r 'select(.kind == "owner-action" and (.title | test("merge PR"))) | .why' "$run/ledger.jsonl")" "critical: it changes the payment rules"
t2=$(cd "$proj" && "$h" tickets add "Add a greeting" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
for i in $(seq 1 30); do
  drive "$t2" greeting.txt safe
  out=$(tick)
  settled "$t2" && break
done
assert_eq "home#173: the next ticket builds on the unmerged critical change" yes \
  "$(git -C "$(rec "$t2" .worktree)" cat-file -e "$(rec "$t2" .sha):policy.txt" 2>/dev/null && echo yes || echo no)"
assert_eq "home#173: its PR carries that change, so it waits for a person too" "wait-merge critical" "$(rec "$t2" '"\(.phase) \(.risk)"')"
assert_eq "home#173: the critical change did not reach main" no \
  "$(git -C "$base/remote.git" cat-file -e main:policy.txt 2>/dev/null && echo yes || echo no)"
assert_eq "home#173: gh was never asked to merge" 0 "$(grep -c '^pr	merge' "$HO_FAKE_GH_DIR/calls.log" || true)"
# A person merges the critical PR with a merge commit. F27 of home#253 (home#278): the remote
# base now holds the critical commit, so it is not part of the later PR, and the ticket built on
# it is judged on its own: the engine merges it. A squash merge, or a base that cannot be read,
# still holds it (the concern of the Codex security review of #187; tests/t_risk_base.sh).
pr1=$(jq -r .pr "$run/ship/$(rec "$t1" .lane).json")
gh pr merge "$pr1" --merge >/dev/null
for i in $(seq 1 10); do
  drive "$t2" greeting.txt safe
  out=$(tick)
  [ "$(rec "$t1" .phase)" = done ] && [ "$(rec "$t2" .phase)" = done ] && break
done
assert_eq "home#173: after a person merges the critical PR, its ticket is done" done "$(rec "$t1" .phase)"
assert_eq "F27: the ticket built on it is no longer held once main holds the critical commit" "done false" "$(rec "$t2" '"\(.phase) \(.human_merge)"')"
assert_eq "F27: the engine merged it (the person merged only the critical PR)" 2 "$(grep -c '^pr	merge' "$HO_FAKE_GH_DIR/calls.log" | tr -d ' ')"
assert_eq "F27: its hold is recorded as ended" 1 "$(grep -c '"critical-hold-ended"' "$run/ledger.jsonl")"
