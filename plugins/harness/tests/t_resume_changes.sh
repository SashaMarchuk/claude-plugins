: "${HO_TESTS_DIR:?start this file with tests/run.sh t_resume_changes.sh}"
# A resume names what changed since the run started (S1, S5, L10 of the home#231 night): the
# engine version, the main runtime and the selected config. Nothing is refused.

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
out=$("$h" run start 2>"$base/err") || true
run=$(printf '%s\n' "$out" | sed -n 's/^run //p')
assert_eq "the run starts" yes "$([ -n "$run" ] && [ -f "$run/run.json" ] && echo yes || echo no)"
assert_eq "S1: the run records what it started with" \
  "$(jq -r .version "$HO_PLUGIN_ROOT/.claude-plugin/plugin.json") claude-code .harness/config.json" \
  "$(jq -r '.startedWith | "\(.version) \(.runtime) \(.config)"' "$run/run.json")"

resume() {
  local rc=0
  "$h" run stop "$run" --type soft "test" >/dev/null 2>&1 || true
  "$h" run resume "$run" 2>&1 >/dev/null || rc=$?
  echo "$rc" > "$base/resume.rc"
}
changed_n() { jq -c 'select(.kind == "resume-changed")' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
err=$(resume)
assert_eq "S1: a resume with nothing changed names no change" "" "$(printf '%s\n' "$err" | grep 'started with' || true)"
assert_eq "S1: and writes no resume-changed line" 0 "$(changed_n)"

# The engine and the runtime changed since the start (as after an update and a switched config).
jq '.startedWith.version = "0.0.1" | .startedWith.runtime = "codex"' "$run/run.json" > "$run/run.t" && mv "$run/run.t" "$run/run.json"
err=$(resume)
assert_contains "S1: the resume names the engine change" "$err" "started with version 0.0.1; it is $(jq -r .version "$HO_PLUGIN_ROOT/.claude-plugin/plugin.json") now"
assert_contains "S1: the resume names the runtime change" "$err" "started with runtime codex; it is claude-code now"
assert_contains "S5, L10: it says the run keeps what it started with" "$err" "keeps its sessions and the autonomy, limits and standby it started with"
assert_eq "S1: one ledger line per change" 2 "$(changed_n)"
assert_eq "S1: the resume still goes on" 0 "$(cat "$base/resume.rc")"

# A value that was empty at the start keeps its place (PR #226 review: a tab separator collapsed it).
jq '.startedWith.version = "'"$(jq -r .version "$HO_PLUGIN_ROOT/.claude-plugin/plugin.json")"'" | .startedWith.runtime = "claude-code" | .startedWith.config = ""' "$run/run.json" > "$run/run.t" && mv "$run/run.t" "$run/run.json"
err=$(resume)
assert_contains "S1: a config chosen after a start with none is named in order" "$err" "started with config (none); it is .harness/config.json now"
assert_eq "S1: its ledger line keeps the empty start value" '"" .harness/config.json' \
  "$(jq -r 'select(.kind == "resume-changed" and .field == "config") | "\(.was | tojson) \(.now)"' "$run/ledger.jsonl" | tail -n 1)"

# A run made before this record is not compared.
jq 'del(.startedWith)' "$run/run.json" > "$run/run.t" && mv "$run/run.t" "$run/run.json"
err=$(resume)
assert_eq "S1: a run with no record names no change" "" "$(printf '%s\n' "$err" | grep 'started with' || true)"
