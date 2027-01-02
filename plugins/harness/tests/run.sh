#!/usr/bin/env bash
# Harness Orchestrator test runner.
# Re-runs itself once in a scrubbed environment, then runs every tests/t_*.sh
# file in its own process and its own temp folder. Last line of output:
#   harness tests: PASS=<n>  FAIL=<m>
# HO_TEST_JQ=<absolute path> runs the tests against that jq (issue #117): the scrubbed run
# finds it first on PATH, through a one-entry folder. A bad value stops the runner.
# "run.sh t_a.sh t_b.sh" runs only these files. Issue #251: before each file the runner waits for a
# free place on this machine (tests/slot.sh); HO_TEST_WAIT=0, or CI, turns that off.
# Locale: a file runs under C. A file whose first or second line is "# Locales: C en_US.UTF-8" runs
# under each of them. HO_TEST_LANG=<locale> runs every file once, under that one. A locale that this
# system does not have is a failure: bash would use C without a word, and the run would prove nothing.
set -euo pipefail

HO_TESTS_DIR=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HO_PLUGIN_ROOT=$(cd -P "$HO_TESTS_DIR/.." && pwd)

ho_summary_fail() {
  echo "FAIL  runner: $*"
  echo "harness tests: PASS=0  FAIL=1"
  exit 1
}

# ---- Stage 1: scrub the environment and re-run under env -i ----------------
if [ "${HO_TEST_SCRUBBED:-}" != 1 ]; then
  tmp_base=${TMPDIR:-/tmp}
  tmp_base=${tmp_base%/}
  path="$HO_TESTS_DIR/fake-bin"
  jq_dir=""
  tools="jq git bash"
  if [ -n "${HO_TEST_JQ:-}" ]; then
    case $HO_TEST_JQ in /*) ;; *) ho_summary_fail "HO_TEST_JQ must be an absolute path: $HO_TEST_JQ" ;; esac
    [ -f "$HO_TEST_JQ" ] && [ -x "$HO_TEST_JQ" ] || ho_summary_fail "HO_TEST_JQ is not an executable file: $HO_TEST_JQ"
    "$HO_TEST_JQ" --version > /dev/null 2>&1 || ho_summary_fail "HO_TEST_JQ does not answer --version: $HO_TEST_JQ"
    jq_dir=$(mktemp -d "$tmp_base/ho-test-jq.XXXXXX") || ho_summary_fail "mktemp failed"
    ln -s "$HO_TEST_JQ" "$jq_dir/jq"
    path="$path:$jq_dir"
    tools="git bash"
  fi
  for tool in $tools; do
    tool_path=$(command -v "$tool" 2>/dev/null) || ho_summary_fail "$tool not found"
    tool_dir=$(dirname "$tool_path")
    case ":$path:" in *":$tool_dir:"*) ;; *) path="$path:$tool_dir" ;; esac
  done
  path="$path:/usr/bin:/bin:/usr/sbin:/sbin"
  bash_bin=$(command -v bash)
  test_home=$(mktemp -d "$tmp_base/ho-test-home.XXXXXX") || ho_summary_fail "mktemp failed"
  rc=0
  env -i HOME="$test_home" TMPDIR="$tmp_base" LANG=C PATH="$path" HO_TEST_LANG="${HO_TEST_LANG:-}" \
    HO_TEST_SCRUBBED=1 HO_TEST_WAIT="${HO_TEST_WAIT:-$([ -n "${CI:-}" ] && echo 0 || echo 1)}" "$bash_bin" "$HO_TESTS_DIR/run.sh" "$@" || rc=$?
  rm -rf "$test_home"
  [ -z "$jq_dir" ] || rm -rf "$jq_dir"
  if [ "$rc" -ge 126 ]; then
    ho_summary_fail "scrubbed runner did not start (exit $rc)"
  fi
  exit "$rc"
fi

# ---- Stage 2: run the tests (scrubbed environment) --------------------------
case $(basename "$HOME") in
  ho-test-home.*) ;;
  *) ho_summary_fail "HOME is not a scrubbed test home" ;;
esac

PASS=0
FAIL=0
HO_SUMMARY_DONE=0
ho_finish() {
  local rc=$?
  ho_slot_free
  if [ "$HO_SUMMARY_DONE" -eq 0 ]; then
    echo "FAIL  runner: stopped early (exit $rc)"
    echo "harness tests: PASS=$PASS  FAIL=$((FAIL + 1))"
    exit 1
  fi
}
. "$HO_TESTS_DIR/slot.sh"
trap ho_finish EXIT

echo "jq: $(jq --version 2>&1) ($(command -v jq))"

HO_TEST_RESULTS="$HOME/results.txt"
: > "$HO_TEST_RESULTS"
export HO_PLUGIN_ROOT HO_TESTS_DIR HO_TEST_RESULTS

# ho_leftovers <dir>: "<pid> <command>" of every process (not this runner) whose command line
# names that folder, by its given or its physical path. A watch loop started by "run start" runs
# in a session of its own, so a test's own process group does not hold it.
ho_leftovers() {
  local d=$1 dp
  dp=$(cd -P "$d" 2>/dev/null && pwd) || dp=$d
  ps -axo pid=,command= 2>/dev/null | awk -v a="$d/" -v b="$dp/" -v me="$$" '
    $1 != me && $2 != "awk" && (index($0, a) || index($0, b)) { print }' || true
}
# ho_sweep_signal <SIG> <pid> <dir>: that signal to that one PID, only while it is a PID above 1
# whose command line still names the folder (read again just before, so a PID that ended and was
# given to another process is left alone). Never a process group: a negative value or 0 is a
# group, and -1 is every process of the user (home#186).
ho_sweep_signal() {
  local sig=$1 p=$2 d=$3 dp cmd
  case $p in '' | *[!0-9]*) return 0 ;; esac
  [ "${#p}" -le 9 ] && [ "$((10#$p))" -gt 1 ] && [ "$p" != "$$" ] || return 0
  dp=$(cd -P "$d" 2>/dev/null && pwd) || dp=$d
  cmd=$(ps -ww -o command= -p "$p" 2>/dev/null) || return 0
  case $cmd in *"$d/"* | *"$dp/"*) ;; *) return 0 ;; esac
  kill -s "$sig" "$((10#$p))" 2>/dev/null || true # kill-guard: checked above
}
# ho_sweep <name> <dir>: after a test file. Processes that name its folder get 5 s to end by
# themselves; any still there is a leak: one FAIL line names it, and it is ended by its exact
# PID (TERM, then KILL). The folder is removed after that; a folder that cannot be removed is
# one FAIL line, never the end of the suite (home#186: a leaked watch loop wrote into a run
# folder while the runner removed it, and the whole suite stopped).
ho_sweep() {
  local name=$1 d=$2 i=0 left p rest
  left=$(ho_leftovers "$d")
  while [ -n "$left" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); left=$(ho_leftovers "$d"); done
  if [ -n "$left" ]; then
    while read -r p rest; do
      echo "FAIL  $name: left a process running: $p ${rest:0:160}"
      echo "FAIL  $name: left a process running" >> "$HO_TEST_RESULTS"
      ho_sweep_signal TERM "$p" "$d"
    done <<EOF_LEFT
$left
EOF_LEFT
    i=0
    while [ -n "$(ho_leftovers "$d")" ] && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
    for p in $(ho_leftovers "$d" | awk '{ print $1 }'); do ho_sweep_signal KILL "$p" "$d"; done
  fi
  rm -rf "$d" 2>/dev/null || { sleep 1; rm -rf "$d" 2>/dev/null; } || {
    echo "FAIL  $name: its work folder could not be removed: $d"
    echo "FAIL  $name: work folder not removed" >> "$HO_TEST_RESULTS"
  }
}

# ho_test_locales <test-file>: the locales it runs under.
ho_test_locales() {
  if [ -n "${HO_TEST_LANG:-}" ]; then echo "$HO_TEST_LANG"; return 0; fi
  local l
  l=$(sed -n '1,2s/^# Locales: //p' "$1")
  echo "${l:-C}"
}
# ho_locale_known <locale>: this system has it (Linux writes UTF-8 as utf8).
ho_locale_known() {
  local l
  l=$(printf '%s' "$1" | sed 's/UTF-8$/utf8/')
  [ "$1" = C ] || locale -a 2>/dev/null | sed 's/UTF-8$/utf8/' | grep -Fx -e "$l" > /dev/null
}

found=0
files=()
if [ $# -gt 0 ]; then
  for name in "$@"; do
    case $name in t_*.sh) ;; *) echo "FAIL  runner: not a test file name: $name"; FAIL=$((FAIL + 1)); continue ;; esac
    [ -f "$HO_TESTS_DIR/$name" ] || { echo "FAIL  runner: no such test file: $name"; FAIL=$((FAIL + 1)); continue; }
    files+=("$HO_TESTS_DIR/$name")
  done
else
  files=("$HO_TESTS_DIR"/t_*.sh)
fi
runs=()
for test_file in ${files[@]+"${files[@]}"}; do
  [ -f "$test_file" ] || continue
  for lang in $(ho_test_locales "$test_file"); do runs+=("$lang $test_file"); done
done
for run in ${runs[@]+"${runs[@]}"}; do
  lang=${run%% *} test_file=${run#* }
  found=1
  name=$(basename "$test_file")
  [ "$lang" = C ] || name="$name ($lang)"
  if ! ho_locale_known "$lang"; then
    echo "FAIL  $name: this system does not have the locale $lang"
    FAIL=$((FAIL + 1))
    continue
  fi
  ho_slot_take
  echo "--- $name"
  work=$(mktemp -d "$HOME/work.XXXXXX")
  before=$(wc -l < "$HO_TEST_RESULTS")
  rc=0
  # A test that starts this runner itself has its place already.
  (cd "$work" && unset HO_TEST_LANG && export HO_TEST_WAIT=0 LANG="$lang" && exec bash -euo pipefail -c '. "$1"; . "$2"' _ "$HO_TESTS_DIR/lib.sh" "$test_file") || rc=$?
  ho_sweep "$name" "$work"
  ho_slot_free
  after=$(wc -l < "$HO_TEST_RESULTS")
  new_pass=$(tail -n "$((after - before))" "$HO_TEST_RESULTS" | grep -c '^PASS' || true)
  new_fail=$(tail -n "$((after - before))" "$HO_TEST_RESULTS" | grep -c '^FAIL' || true)
  [ "$after" -gt "$before" ] || { new_pass=0; new_fail=0; }
  PASS=$((PASS + new_pass))
  FAIL=$((FAIL + new_fail))
  if [ "$rc" -ne 0 ]; then
    echo "FAIL  $name: crashed (exit $rc)"
    FAIL=$((FAIL + 1))
  elif [ "$after" -eq "$before" ]; then
    echo "FAIL  $name: checked zero assertions"
    FAIL=$((FAIL + 1))
  fi
done

if [ "$found" -eq 0 ]; then
  echo "FAIL  runner: no t_*.sh test files found"
  FAIL=$((FAIL + 1))
fi

HO_SUMMARY_DONE=1
echo "------------------------------------------------------------------"
echo "harness tests: PASS=$PASS  FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
