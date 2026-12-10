# shellcheck shell=bash
# Test helpers, sourced into every t_*.sh file by tests/run.sh.
# Each result is printed and appended to $HO_TEST_RESULTS, which the runner counts.
# Every helper returns 0, so a failed check never stops the test file.

ok() {
  set -- "$(printf '%s' "$1" | tr '\n' ' ')"
  printf 'PASS  %s\n' "$1"
  printf 'PASS\t%s\n' "$1" >> "$HO_TEST_RESULTS"
}

bad() {
  set -- "$(printf '%s' "$1" | tr '\n' ' ')" "${2:-}"
  printf 'FAIL  %s: %s\n' "$1" "${2:-}"
  printf 'FAIL\t%s\n' "$1" >> "$HO_TEST_RESULTS"
  return 0
}

# The test's own work folder (the runner starts each test file in a new one).
HO_TEST_WORK=$(cd -P "$PWD" && pwd)
# ho_test_kill <pid>: SIGTERM to that PID only while it is still a process of this test: its
# command line names the test's work folder or a session ID recorded under it, or it runs in a
# folder inside the test's work folder. A PID read from a record or a PID file may name a process that
# ended long ago; by then the system may have given the number to another process, such as a
# test of another suite run at the same time (home#186: t_codex_limits ended by SIGTERM in the
# middle of a check). Always returns 0.
ho_test_kill() {
  local p=${1-} cmd w=$HO_TEST_WORK sid cwd f
  case $p in '' | *[!0-9]*) return 0 ;; esac
  cmd=$(ps -ww -o command= -p "$p" 2>/dev/null) || return 0
  case $cmd in
    *"$w"* | *"${w#/private}"*) kill "$p" 2>/dev/null || true; return 0 ;;
  esac
  # One file at a time: a test may write a broken record on purpose, and one bad file must not
  # hide the IDs of the others. Every read here may fail under "set -e -o pipefail" (this runs in
  # the EXIT trap too), so each one ends in "|| true".
  for sid in $(for f in "$w"/proj/.harness/runs/*/sessions/*.json; do jq -r 'objects | .session_id // empty' "$f" 2>/dev/null || true; done); do
    case $cmd in *"$sid"*) kill "$p" 2>/dev/null || true; return 0 ;; esac
  done
  # A runtime whose command line names neither (a new Codex session) runs in a folder of the test.
  [ -x /usr/sbin/lsof ] || return 0
  cwd=$( { /usr/sbin/lsof -a -p "$p" -d cwd -Fn 2>/dev/null || true; } | sed -n 's/^n//p' | head -n 1) || cwd=""
  case $cwd in
    "$w" | "$w"/* | "${w#/private}" | "${w#/private}"/*) kill "$p" 2>/dev/null || true ;;
  esac
  return 0
}

# assert_eq <name> <expected> <actual>
assert_eq() {
  if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected [$2], got [$3]"; fi
}

# assert_contains <name> <haystack> <needle>
assert_contains() {
  case $2 in
    *"$3"*) ok "$1" ;;
    *) bad "$1" "[$3] not found in [$2]" ;;
  esac
}

# assert_exit <name> <code> <cmd...>
assert_exit() {
  local name=$1 want=$2 rc=0
  shift 2
  "$@" >/dev/null 2>&1 || rc=$?
  if [ "$rc" -eq "$want" ]; then ok "$name"; else bad "$name" "expected exit $want, got $rc"; fi
}

# sleep_marks <dir>: make <dir>/sleep, a stand-in for sleep that appends its argument as one line
# to the file named by T_SLEEP_MARK (when set), then sleeps. A command run with <dir> first on
# PATH and T_SLEEP_MARK set leaves one line per sleep, so a test waits until a poll loop really
# waits (its sleep after a failed try) instead of sleeping a fixed time (issue #109).
sleep_marks() {
  mkdir -p "$1"
  printf '#!/bin/sh\n[ -z "${T_SLEEP_MARK:-}" ] || printf "%%s\\n" "$*" >> "$T_SLEEP_MARK"\nexec %s "$@"\n' "$(command -v sleep)" > "$1/sleep"
  chmod +x "$1/sleep"
}

# wait_mark <file> <arg> [count] [tenths]: wait until the mark file holds at least <count>
# (default 1) lines equal to <arg>; a generous cap (default 60 s), not a timing check.
wait_mark() {
  local i=0 n
  while :; do
    n=$(grep -cxF -- "$2" "$1" 2>/dev/null) || true
    [ "${n:-0}" -lt "${3:-1}" ] || return 0
    [ "$i" -lt "${4:-600}" ] || return 1
    sleep 0.1
    i=$((i + 1))
  done
}

# select_config <project-dir> [name]: the person's confirmation on this machine (H-072,
# D37-FLOW-8 (b)): select a committed config (default .harness/config.json) and record its
# approved profile, so a run may start there. Select again after a test raises a recorded field.
select_config() {
  HO_PROJECT_DIR="$1" "$HO_PLUGIN_ROOT/bin/harness" config select "${2:-config}" >/dev/null
}

# wait_pids_gone <pid>...: after a cleanup has stopped those processes, wait (at most 5 s in all)
# until they are gone, so a process that ends a moment later (the detached watch script, C2)
# writes nothing into the test folder while the runner removes it.
wait_pids_gone() {
  local p i=0
  for p in "$@"; do
    while kill -0 "$p" 2>/dev/null && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  done
}
