#!/usr/bin/env bash
# live-check.sh <run-folder> [<project-dir>]
# Checks the files of one finished Ultra run (the mechanics part of a live run). Reads only.
# Prints one line per failed check and exits 1 when any check fails, 0 otherwise.
# With <project-dir>, also checks that git shows no change outside .planning/ultra/.

set -uo pipefail
run=${1:?usage: live-check.sh <run-folder> [<project-dir>]}
proj=${2:-}
bad=0
no() { bad=1; printf 'live-check: %s\n' "$*"; }

[ -d "$run" ] || { no "no run folder $run"; exit 1; }
cd "$run" || exit 1

[ -z "$(find . -type l)" ] || no "the run folder holds a symbolic link"

for f in brief.md position.md report.md; do [ -s "$f" ] || no "$f missing or empty"; done
for h in Question 'Success criteria' 'Base facts'; do
  grep -qiE "^#+ *$h" brief.md 2>/dev/null || no "brief.md has no heading $h"
done

if ! jq -e . state.json >/dev/null 2>&1; then
  no "state.json missing or not JSON"
  exit 1
fi
jq -e '.ultra | test("^2\\.")' state.json >/dev/null || no "state.json carries no 2.x version"
jq -e '(.plan | any(. == "closing-check")) and (.plan | any(. == "report"))' state.json >/dev/null \
  || no "the plan in state.json lacks the closing check or the report"
jq -e '[.steps[] | select(.status != "done")] | length == 0' state.json >/dev/null || no "a step is not done"
jq -r '.steps[].workers[], (.steps[].missing // [])[]' state.json | grep -E '^/|\.\.' >/dev/null \
  && no "a stored path is absolute or leaves the run folder"

# Base facts of the brief and the council's findings: blind validators must see neither.
facts=$(awk 'tolower($0) ~ /^#+ *base facts/{f=1;next} /^#/{f=0} f' brief.md 2>/dev/null | sed 's/^[-* ]*//' | awk 'length >= 20')
council=$(jq -r '.steps[] | select(.module=="council") | .workers[]' state.json | while read -r w; do
  [ -f "$w" ] && awk 'length >= 30' "$w"; done)

while IFS=$'\t' read -r module w; do
  missing=$(jq -r --arg w "$w" '[.steps[] | (.missing // [])[]] | index($w) != null' state.json)
  [ -s "$w" ] || [ "$missing" = true ] || no "worker file $w missing or empty and not recorded as missing"
  p=${w%.md}.prompt.md
  if [ ! -s "$p" ]; then no "start prompt $p missing"; continue; fi
  head -1 "$p" | grep -qE '^Model level: (fast|strong); model argument: .+' || no "$p does not start with the model line"
  grep -qF 'Worker contract' "$p" || no "$p does not carry the worker contract"
  if [ "$module" = blind ]; then
    while IFS= read -r l; do [ -n "$l" ] && grep -qF -- "$l" "$p" && no "$p holds a base fact or council text: ${l:0:60}"; done \
      <<< "$facts"$'\n'"$council"
  fi
done < <(jq -r '.steps[] | .module as $m | .workers[] | [$m, .] | @tsv' state.json)

if [ -n "$proj" ]; then
  stray=$(git -C "$proj" status --porcelain --untracked-files=all | awk '{print $NF}' | grep -v '^\.planning/ultra/')
  [ -z "$stray" ] || no "the project changed outside .planning/ultra/: $(echo $stray)"
fi

[ "$bad" = 0 ] && echo "live-check: mechanics OK"
exit $bad
