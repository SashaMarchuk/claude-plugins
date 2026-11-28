# A start refused after the run was created, and an owner action that no longer holds
# (pre-release findings, 3a.2 items 4 and 5): the README rule "a refusal after the run was
# created ends that run (start-refused), so it is never resumed" (D32, H-088 resume only an
# unfinished run), and the trust owner action of D37-SESSIONS-7 leaves "run status" once a
# later launch passes the trust check (agent decision under D37).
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
printf '#!/bin/bash\nprintf 200\n' > "$base/bin/curl"
chmod +x "$base/bin/curl"
export PATH="$base/bin:$PATH"
# The project is not trusted in the runtime yet.
printf '{}\n' > "$HOME/.claude.json"
cat > "$proj/.harness/config.json" <<'JSON'
{"schemaVersion": 2,
 "flow": {"use": "basic"}, "requirements": {"format": "none"},
 "autonomy": {"profile": "safe"},
 "terminal": {"app": "tmux", "enter_delay_seconds": 0},
 "session": {"boot_timeout_seconds": 30, "close_timeout_seconds": 5, "boot_grace_seconds": 5, "fatal_hold_seconds": 0},
 "watch": {"service_url": "https://service.invalid/", "internet_url": "https://net.invalid/", "cycle_seconds": 1},
 "limits": {"workers": 1}}
JSON
cat > "$user/config.json" <<'JSON'
{"schemaVersion": 2, "runtime": {"main": "claude-code"},
 "delivery": {"wait_seconds": 2, "message_timeout_seconds": 1}}
JSON
select_config "$proj"
ho_test_cleanup() {
  local f p
  for f in "$HO_FAKE_TERM_DIR"/*.pid "$proj"/.harness/runs/*/sessions/*.json "$proj"/.harness/runs/*/watch/watch.pid; do
    [ -f "$f" ] || continue
    case $f in *.json) p=$(jq -r '.pid // empty' "$f" 2>/dev/null || true) ;; *) p=$(awk '{print $1}' "$f") ;; esac
    case $p in '' | *[!0-9]*) continue ;; esac
    kill "$p" 2>/dev/null || true
  done
}
trap ho_test_cleanup EXIT
runs() { ls "$proj/.harness/runs" 2>/dev/null | wc -l | tr -d ' '; }

# ---- 3a.2 item 4: a start refused at the orchestrator launch ends its run --------------------
rc=0; "$h" run start >"$base/out1" 2>"$base/err1" || rc=$?
assert_eq "3a.2-4: an untrusted project refuses the orchestrator launch (exit 77)" 77 "$rc"
run1="$proj/.harness/runs/$(ls "$proj/.harness/runs" | head -n 1)"
assert_eq "3a.2-4: the refused run ends with run-end start-refused" "start-refused" \
  "$(jq -r 'select(.kind == "run-end") | .reason' "$run1/ledger.jsonl" 2>/dev/null | tail -n 1)"
jq -n --arg p "$proj" '.projects[$p].hasTrustDialogAccepted = true' > "$HOME/.claude.json"
rc=0; "$h" run start >"$base/out2" 2>"$base/err2" || rc=$?
assert_eq "3a.2-4: the next start after the trust starts (exit 0)" 0 "$rc"
assert_eq "3a.2-4 D32: the next start does not resume the refused run" "" "$(grep '^resume ' "$base/out2" || true)"
assert_eq "3a.2-4: the next start creates a new run" 2 "$(runs)"
run2=$(sed -n 's/^run //p' "$base/out2")
assert_eq "3a.2-4: the new run has no owner action" "" \
  "$(HO_SESSION_NAME= "$h" run status "$run2" 2>/dev/null | sed -n '/^owner actions:/,$p' | sed 1d)"
