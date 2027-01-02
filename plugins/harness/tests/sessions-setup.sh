# shellcheck shell=bash
: "${HO_TESTS_DIR:?start this file with tests/run.sh t_<name>.sh}"
# Shared setup for the session tests (sourced by t_sessions_*.sh; not a test file).
# A project with a tmux-fake terminal, a worker cap high enough for every session a test starts, the fake claude held open until it reads "/exit",
# short timeouts, and one stamped run in $run. Every process a test starts is stopped at
# the end by its exact process ID.
h="$HO_PLUGIN_ROOT/bin/harness"
base=$(cd -P "$PWD" && pwd)
proj="$base/proj"
user="$base/user"
mkdir -p "$proj/.harness" "$proj/src" "$user"
cat > "$proj/.harness/config.json" <<'JSON'
{"schemaVersion": 2,
 "terminal": {"app": "tmux"},
 "session": {"boot_timeout_seconds": 30, "close_timeout_seconds": 5, "boot_grace_seconds": 5, "fatal_hold_seconds": 0},
 "limits": {"workers": 50}}
JSON
cat > "$user/config.json" <<'JSON'
{"schemaVersion": 2, "runtime": {"main": "claude-code"}, "terminal": {"enter_delay_seconds": 0}}
JSON
export HO_PROJECT_DIR="$proj" HO_USER_DIR="$user"
# A slow or briefly sleeping machine must not end a held fake session before its check:
# hold up to 10 min (cleanup stops every process by its exact PID anyway) and allow a
# 30 s boot. Tests that need a boot failure set their own short timeout.
export HO_FAKE_TERM_DIR="$base/term" HO_FAKE_CLAUDE_LOG="$base/claude.log" HO_FAKE_CLAUDE_HOLD=exit HO_FAKE_CLAUDE_HOLD_MAX=600
# A held fake session shows a proven-idle screen and logs a Stop hook event, so a close may type
# its exit command (D42g screen gate; on iTerm2 the hook log proves idle). A test that needs
# another screen writes its own; a test that counts hook records sets HO_FAKE_CLAUDE_STOP_HOOK=0.
export HO_FAKE_CLAUDE_IDLE=1 HO_FAKE_CLAUDE_STOP_HOOK=${HO_FAKE_CLAUDE_STOP_HOOK:-1}
# trust_root: the person has trusted the project folder once in the runtime (the runtime's
# own state file in the scratch HOME). Pre-trust of a working folder needs that consent.
trust_root() { jq -n --arg p "$proj" '.projects[$p].hasTrustDialogAccepted = true' > "$HOME/.claude.json"; }
# trust_in <folder>: the project is trusted in the state file of an account's folder, as a person
# does once per account; the launch pre-trusts there (home#186, item I).
trust_in() { mkdir -p "$1" && jq -n --arg p "$proj" '.projects[$p].hasTrustDialogAccepted = true' > "$1/.claude.json"; }
trust_root
select_config "$proj"
run=$("$h" run new)
printf 'do the work\n' > "$base/prompt.md"

# launch <name> [args...]: launch a worker in $proj/src with the shared prompt.
launch() {
  local name=$1
  shift
  "$h" session "$run" launch --role worker --name "$name" --cwd "$proj/src" --prompt "$base/prompt.md" "$@"
}
# rec <name> <jq>: read a field from a registry record.
rec() { jq -r "$2" "${3:-$run}/sessions/$1.json"; }
alive() { ps -o pid= -p "$1" >/dev/null 2>&1; }
calls() { cat "$HO_FAKE_TERM_DIR/calls.log" 2>/dev/null || true; }
# logged <text> [log]: until the fake's log holds the text, up to 30 s. A launch returns once the
# session's process is recorded, which can be before the fake has written its first line.
logged() {
  local i=0
  while ! grep -qF -- "$1" "${2:-$HO_FAKE_CLAUDE_LOG}" 2>/dev/null && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
}
# wait_gone <pid>: until the process is gone, up to 30 s (a generous cap, issue #109).
wait_gone() {
  local i=0
  while alive "$1" && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
  ! alive "$1"
}
ho_test_cleanup() {
  local f p
  # A run tick (or a restart) starts the run's watch loop in a session of its own; its PID file
  # holds "<pid> <start time>", so only the first word is a PID (home#186: leaked watch loops).
  for f in "$HO_FAKE_TERM_DIR"/*.pid "$base"/proj/.harness/runs/*/sessions/*.json "$base"/extra.pids "$base"/proj/.harness/runs/*/watch/guard.pid "$base"/proj/.harness/runs/*/watch/watch.pid; do
    [ -f "$f" ] || continue
    case $f in
      */watch/*.pid) p=$(awk 'NR == 1 { print $1 }' "$f" 2>/dev/null || true) ;;
      *.json) p=$(jq -r '.pid // empty' "$f" 2>/dev/null || true) ;;
      *) p=$(cat "$f") ;;
    esac
    for p in $p; do
      case $p in '' | *[!0-9]*) continue ;; esac
      ho_test_kill "$p"
    done
  done
}
trap ho_test_cleanup EXIT
