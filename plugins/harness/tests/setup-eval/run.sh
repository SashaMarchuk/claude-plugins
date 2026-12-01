#!/usr/bin/env bash
# Setup evaluation (H-153; D76, D51): the runner of release checklist item 4.
# usage: run.sh [--runs N] [--state <id>]... [--driver <script>] [--plugin <root>] [--out <dir>]
#   --runs N      runs per machine state (default 3; a release needs 3)
#   --state <id>  only this state (repeatable; default every state in states.json)
#   --driver F    the script that runs the setup once in a run folder (default driver-claude.sh,
#                 the real Claude Code session)
#   --plugin D    the plugin under test (default the plugin this file ships in)
#   --out D       where the run folders and results.md go (default a new temp folder)
# The isolation self-test runs first (D34). Each run builds its machine state from scratch, runs
# the unattended start check, runs the setup (setup states only) and checks the record
# (check.sh). The driver, and so every command of the setup, runs confined (macOS sandbox-exec):
# it cannot write a file outside its run folder. A state passes only when every one of its runs
# passes. The table for the release record is printed and written to results.md.
# Exit 0 when every state passed, 1 when one failed, 64 on a usage error, 65 when the isolation
# self-test fails, 69 when this machine cannot confine the setup.
set -uo pipefail
here=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$here/seval.sh"
runs=3 driver=$here/driver-claude.sh plugin=$(cd -P "$here/../.." && pwd) out="" states=""
while [ $# -gt 0 ]; do
  case $1 in
    --runs) runs=${2:?}; shift 2 ;;
    --state) states="$states ${2:?}"; shift 2 ;;
    --driver) driver=${2:?}; shift 2 ;;
    --plugin) plugin=$(cd -P "${2:?}" && pwd); shift 2 ;;
    --out) out=${2:?}; shift 2 ;;
    *) echo "usage: run.sh [--runs N] [--state <id>]... [--driver <script>] [--plugin <root>] [--out <dir>]" >&2; exit 64 ;;
  esac
done
case $runs in '' | *[!0-9]* | 0) echo "setup-eval: --runs must be a whole number above 0" >&2; exit 64 ;; esac
all=$(jq -r '.states[].id' "$SEVAL_STATES" | tr '\n' ' ')
[ -n "$states" ] || states=$all
for s in $states; do seval_state "$s" >/dev/null || { echo "setup-eval: no state $s (known: $all)" >&2; exit 64; }; done
# D34: the isolation self-test of the evaluation lane runs first, in the environment the real
# session inherits; a 0.6.0 variable or script stops the evaluation before anything runs.
st_out=$(bash "$plugin/bin/harness" selftest 2>&1) || { printf '%s\n' "$st_out" >&2; echo "setup-eval: the isolation self-test failed; nothing ran" >&2; exit 65; }
[ -n "$out" ] || out=$(mktemp -d "${TMPDIR:-/tmp}/ho-seval.XXXXXX")
mkdir -p "$out"; out=$(cd -P "$out" && pwd)
seval_confinable "$out/.confine-probe" || { echo "setup-eval: this machine cannot confine the setup to its run folder (it needs macOS sandbox-exec, outside any other sandbox); nothing ran" >&2; exit 69; }
dname=$(basename "$driver")
# Only the shipped real driver, three runs and every state make a release result.
release=yes
[ "$driver" = "$here/driver-claude.sh" ] || release="no (driver $dname is not the real Claude Code session)"
[ "$runs" -ge 3 ] || release="no (runs per state: $runs, a release needs 3)"
[ "$(printf '%s\n' $states | sort | tr '\n' ' ')" = "$(printf '%s\n' $all | sort | tr '\n' ' ')" ] || release="no (not every machine state ran)"

res=$out/results.md
version=$(jq -r .version "$plugin/.claude-plugin/plugin.json" 2>/dev/null || echo unknown)
head=$(git -C "$plugin" rev-parse --short HEAD 2>/dev/null || echo unknown)
{
  echo "### Setup evaluation results"
  echo
  echo "Plugin $version at $head. Driver: $dname. Runs per state: $runs. Release result: $release."
  echo
  printf '| State | D51 machine state |'; for i in $(seq 1 "$runs"); do printf ' Run %s |' "$i"; done; echo ' Verdict |'
  printf '|---|---|'; for i in $(seq 1 "$runs"); do printf -- '---|'; done; echo '---|'
} > "$res"
passed=0 failed=0 notes=""
for s in $states; do
  st=$(seval_state "$s")
  row="| $s | $(jq -r .d51 <<<"$st") |" ok=1
  for i in $(seq 1 "$runs"); do
    run=$out/$s/run-$i
    if ! seval_build "$s" "$run" "$plugin" > "$out/build.log" 2>&1; then
      row="$row build failed |"; ok=0; notes="$notes
- $s run $i: the machine state could not be built: $(tail -n 1 "$out/build.log")"; continue
    fi
    # The start check runs on the machine as built, before the setup can change it.
    seval_readiness "$run" "$plugin"
    drc=0
    if [ "$(jq -r .mode <<<"$st")" = setup ]; then
      TMPDIR=$run/tmp sandbox-exec -f "$run/sandbox.sb" "$driver" "$run" > "$run/rec/driver.out" 2>&1 || drc=$?
    fi
    echo "$dname" > "$run/rec/driver.txt"
    crc=0; bash "$here/check.sh" "$run" > "$run/rec/check.txt" 2>&1 || crc=$?
    [ "$drc" -eq 0 ] || echo "FAIL driver the setup session ended with exit $drc" >> "$run/rec/check.txt"
    if [ "$crc" -eq 0 ] && [ "$drc" -eq 0 ]; then row="$row pass |"
    else
      ok=0
      row="$row fail: $(sed -n 's/^FAIL \([a-z0-9]*\).*/\1/p' "$run/rec/check.txt" | paste -sd ',' -) |"
      notes="$notes
$(sed -n "s|^FAIL |- $s run $i: |p" "$run/rec/check.txt")"
    fi
  done
  if [ "$ok" -eq 1 ]; then row="$row pass |"; passed=$((passed + 1)); else row="$row **fail** |"; failed=$((failed + 1)); fi
  echo "$row" >> "$res"
done
{
  echo
  echo "Passed $passed of $((passed + failed)) machine states. A state passes only when all $runs runs pass."
  if [ -n "$notes" ]; then echo; echo "Failures:"; printf '%s\n' "$notes" | sed '/^$/d'; fi
} >> "$res"
cat "$res"
echo "setup-eval: states=$((passed + failed)) passed=$passed failed=$failed runs=$runs driver=$dname release-result=${release%% *}"
[ "$failed" -eq 0 ]
