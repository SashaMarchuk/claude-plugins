: "${HO_TESTS_DIR:?start this file with tests/run.sh t_stop_headless_child.sh}"
# #337: the recorded process of a session with no terminal is a wrapper around the runtime. A forced close
# signalled the wrapper alone, so a runtime that ignores TERM lived on in the worktree.
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log"
mkdir -p "$CODEX_HOME"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"
closed_child() { # <name> <ignore TERM: 1 or nothing>: force-close that session; sets $child and $wrap
  HO_FAKE_CODEX_TRAP_TERM=$2 HO_FAKE_CODEX_PIDFILE="$base/$1.child" HO_FAKE_CODEX_SLEEP=120 launch "$1" --read-only >/dev/null 2>&1 || true
  local i=0
  while [ ! -s "$base/$1.child" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
  child=$(cat "$base/$1.child"); wrap=$(rec "$1" .pid)
  echo "$child" >> "$base/extra.pids"
}
# Codex from npm: a parent process (node) with the real one below it. This parent ends with 0 on TERM.
mkdir -p "$base/bin"
cat > "$base/bin/codex" <<SH
#!/bin/bash
[ "\${T_PARENT:-}" = 1 ] && [ "\${1:-}" = exec ] || exec "$HO_TESTS_DIR/fake-bin/codex" "\$@"
trap 'exit 0' TERM
"$HO_TESTS_DIR/fake-bin/codex" "\$@" &
wait "\$!"
SH
chmod +x "$base/bin/codex"
export PATH="$base/bin:$PATH" HO_FAKE_TOOLS_PATH="$base/bin:$PATH"
T_PARENT=1 closed_child below 1
c2=$child
assert_eq "setup: the real runtime runs below its own parent" yes "$([ "$(ps -o ppid= -p "$c2" | tr -d ' ')" != "$wrap" ] && alive "$c2" && echo yes || echo no)"
closed_child deaf 1
assert_eq "setup: the runtime runs below its wrapper" "yes yes" "$(alive "$child" && echo yes || echo no) $([ "$child" != "$wrap" ] && echo yes || echo no)"
c1=$child w1=$wrap
closed_child plain ""
"$h" state "$run" stop --type hard:now >/dev/null 2>&1 || true
# Looked at once: the close itself must have waited for the runtime's end.
assert_eq "#337: a runtime that ignores TERM does not outlive a forced close" "gone gone" "$(alive "$c1" && echo alive || echo gone) $(alive "$w1" && echo alive || echo gone)"
assert_eq "#337: nor does one that ends on TERM" "gone gone" "$(alive "$child" && echo alive || echo gone) $(alive "$wrap" && echo alive || echo gone)"
assert_eq "#337: both records are closed" "closed closed" "$(rec deaf .status) $(rec plain .status)"
assert_eq "#337: nor does a runtime below a parent of its own" gone "$(alive "$c2" && echo alive || echo gone)"
assert_eq "#337: the exit code is the one of the runtime, not of the signal" 0 "$(head -n 1 "$run/sessions/below.exit" 2>/dev/null)"
