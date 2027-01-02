: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_protected.sh}"
# The run wiring when an earlier ticket of the run touches an always-a-human path (H-047,
# S8-08b, H-045, release review finding): under the full profile a later ticket's branch is cut
# from the run's integration branch, which already holds the earlier ticket merged locally while
# its remote merge waits for a person. The later PR's diff against the remote base therefore
# carries the protected change too, and the merge facts list the changed paths over that whole
# remote PR diff, so the later PR waits for a person as well and the protected change never
# reaches main unreviewed. The fake runtime, the fake terminal and the fake gh with a local
# bare remote.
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
 "autonomy": {"profile": "full", "always_human_paths": ["protected/*"]},
 "terminal": {"app": "tmux"},
 "session": {"boot_timeout_seconds": 30, "close_timeout_seconds": 5, "boot_grace_seconds": 5, "fatal_hold_seconds": 0},
 "watch": {"service_url": "https://service.invalid/", "internet_url": "https://net.invalid/", "cycle_seconds": 1},
 "limits": {"workers": 2}}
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
assert_eq "H-047: the run starts" yes "$([ -n "$run" ] && [ -f "$run/run.json" ] && echo yes || echo no)"

# drive <ticket> <file>: one pass of the sessions' part for a ticket: each step passes, the
# execute step commits <file>, the validator records tests and a pass, and CI on its PR is green.
drive() {
  local t=$1 file=$2 wt s v vsid pr pf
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
    printf 'passed\nRisk: safe\nok\n' | HO_SESSION_NAME=$v HO_SESSION_ID=$vsid "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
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
# The first ticket changes a protected file; its remote merge waits for a person.
for i in $(seq 1 20); do
  drive "$t1" protected/policy
  out=$(tick)
  settled "$t1" && break
done
assert_eq "H-047: the protected change of the first ticket waits for a person" wait-merge "$(rec "$t1" .phase)"
assert_contains "H-047: and says why" "$(cat "$run/orch/$t1/ship.err")" "protected/policy"
# The second ticket, made ready now, changes an ordinary file only; its branch is cut from the
# integration branch, so it holds the first ticket's change.
t2=$(cd "$proj" && "$h" tickets add "Add a greeting" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
for i in $(seq 1 30); do
  drive "$t2" greeting.txt
  out=$(tick)
  settled "$t2" && break
done
assert_eq "H-047 setup: the second ticket's branch holds the first ticket's protected change" yes \
  "$(git -C "$(rec "$t2" .worktree)" cat-file -e "$(rec "$t2" .sha):protected/policy" 2>/dev/null && echo yes || echo no)"
assert_contains "H-047: the merge facts list the paths of the whole remote PR diff" \
  "$(jq -r '.paths | join(" ")' "$run/orch/$t2/facts.json")" "protected/policy"
assert_eq "H-047: the second PR waits for a person too, never merged" wait-merge "$(rec "$t2" .phase)"
assert_contains "H-047: and names the inherited protected path" "$(cat "$run/orch/$t2/ship.err")" "protected/policy"
assert_eq "H-047: the protected change did not reach main" no \
  "$(git -C "$base/remote.git" cat-file -e main:protected/policy 2>/dev/null && echo yes || echo no)"
assert_eq "H-045: no ticket is done" 0 "$(ledger_n ship-ticket-done)"
assert_eq "H-047: gh was never asked to merge" 0 "$(grep -c '^pr	merge' "$HO_FAKE_GH_DIR/calls.log" || true)"

# The changed paths are listed exactly as the files are named (release review findings): git's
# default output quotes a name with non-ASCII characters, and its rename detection lists only the
# new name of a moved file, so a protected file escaped the always-a-human list both ways. A side
# clone of the same remote holds two candidate commits; the path lister and the merge conditions
# are called on each directly.
side="$base/side"
git clone -q "$base/remote.git" "$side" 2>/dev/null
mkdir -p "$side/protected" && printf 'rule\n' > "$side/protected/rule"
git -C "$side" add protected/rule && git -C "$side" commit -qm "a reviewed rule" && git -C "$side" push -q origin HEAD:main
git -C "$side" checkout -qb uni
printf 'x\n' > "$side/protected/$(printf 'caf\303\251').txt"
git -C "$side" add protected && git -C "$side" commit -qm "a non-ASCII name"
sha_uni=$(git -C "$side" rev-parse HEAD)
git -C "$side" checkout -q -b mv main
git -C "$side" mv protected/rule rule && git -C "$side" commit -qm "move the rule out"
sha_mv=$(git -C "$side" rev-parse HEAD)
unit="$base/unit"
mkdir -p "$unit/orch" "$unit/ship"
jq -n --arg w "$side" '{worktree: $w}' > "$unit/orch/s.json"
jq -n --arg r "$base/remote.git" '{remote: $r, base: "main"}' > "$unit/ship/ts.json"
# merge_objections <sha>: the paths the lister gives for <sha>, then what the merge conditions say.
merge_objections() (
  [ "${2:-}" != git-fails ] || { set +o pipefail; git() { case " $* " in *" diff "*) return 1 ;; esac; command git "$@"; }; }
  HO_ROOT=$HO_PLUGIN_ROOT HO_RUN_DIR=$unit
  for l in common isolation tickets files config select run term sessions deliver liveness slots flow loop autonomy runtime screen permission intake ship verify stop lifecycle feedback limits recover resources watch orch; do
    . "$HO_ROOT/lib/$l.sh"
  done
  p=$(ho_orch_pr_paths s ts "$1") || p=null
  jq -n --argjson p "$p" '{validator: "passed", tests: {total: 1, failed: 0}, ci: "green", open_questions: 0, paths: $p, risk: "safe"}' > "$unit/facts.json"
  ho_au_merge_conditions '{"allow_zero_tests": false}' "$unit/facts.json"
)
assert_contains "H-047: a protected file with a non-ASCII name waits for a person" \
  "$(merge_objections "$sha_uni")" "protected/$(printf 'caf\303\251').txt"
assert_contains "H-047: moving a protected file out of its directory waits for a person" \
  "$(merge_objections "$sha_mv")" "protected/rule"
assert_contains "H-047: a git failure leaves the paths unknown, even with no pipefail" \
  "$(merge_objections "$sha_mv" git-fails)" "the changed paths are unknown"
