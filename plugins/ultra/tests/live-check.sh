#!/usr/bin/env bash
# live-check.sh <run-folder> [<project-dir>] [--answer <file>] [--verdict] [--smoke]
# Checks the files of one finished Ultra run. Reads only.
#   mechanics (hard): prints one line per failed check; exit 1 when any fails, else 0.
#   --answer <file>  the run's final answer: its last line must name this run's report.
#   --verdict        the run had --verdict: the report starts with the verdict line, and a missing
#                    voice or one-context mode must give FAIL.
#   --smoke          quality counts for the smoke fixture (printed, never change the exit code).
# With <project-dir>, also checks that git shows no change outside .planning/ultra/.

set -uo pipefail
run='' proj='' answer='' verdict=0 smoke=0
while [ $# -gt 0 ]; do
  case $1 in
    --answer) answer=${2:?--answer needs a file}; shift 2 ;;
    --verdict) verdict=1; shift ;;
    --smoke) smoke=1; shift ;;
    *) if [ -z "$run" ]; then run=$1; else proj=$1; fi; shift ;;
  esac
done
[ -n "$run" ] || { echo "usage: live-check.sh <run-folder> [<project-dir>] [--answer <file>] [--verdict] [--smoke]" >&2; exit 2; }
case $answer in ''|/*) ;; *) answer=$PWD/$answer ;; esac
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
jq -e '.closed == true' state.json >/dev/null || no "state.json is not closed"
[ "$(jq -r '.flags.verdict // false' state.json)" = true ] && verdict=1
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
  first=$(head -1 "$p"); grep -qE '^Model level: (fast|strong); model argument: .+; effort: .+' <<<"$first" || no "$p does not start with the model line"
  grep -qF 'Worker contract' "$p" || no "$p does not carry the worker contract"
  if [ "$module" = blind ]; then
    while IFS= read -r l; do [ -n "$l" ] && grep -qF -- "$l" "$p" && no "$p holds a base fact or council text: ${l:0:60}"; done \
      <<< "$facts"$'\n'"$council"
  fi
done < <(jq -r '.steps[] | .module as $m | .workers[] | [$m, .] | @tsv' state.json)

# The report: sections, no scores, named worker files exist.
for h in Answer 'Evidence counts' 'Confirmed problems' 'Judgment calls' 'Open points' 'Objections and replies' 'Run mode' 'Next steps' 'Run notes'; do
  grep -qE "^## $h\b" report.md 2>/dev/null || no "report.md has no section $h"
done
grep -qiE '[0-9]+ ?/ ?10\b|confidence score|score:' report.md 2>/dev/null && no "report.md shows a score"
for w in $(grep -oE '[0-9]{2}-[a-z]+/[A-Za-z0-9_-]+\.md' report.md 2>/dev/null | sort -u); do
  [ -s "$w" ] || no "report.md names $w, which is missing or empty"
done

if [ "$verdict" = 1 ]; then
  first=$(head -1 report.md 2>/dev/null)
  case $first in 'Verdict: PASS'|'Verdict: FAIL') ;; *) no "report.md does not start with Verdict: PASS or Verdict: FAIL" ;; esac
  degraded=$(jq -r '[.steps[] | select(((.missing // []) | length) > 0 or .mode == "one-context")] | length' state.json)
  [ "$degraded" -gt 0 ] && [ "$first" = 'Verdict: PASS' ] && no "a missing voice or one-context mode must give Verdict: FAIL"
fi

if [ -n "$answer" ]; then
  last=$(awk 'NF{l=$0} END{print l}' "$answer" 2>/dev/null)
  rp=${last#Report: }
  if [ "$last" = "$rp" ] || [ ! "$rp" -ef "$PWD/report.md" ]; then no "the answer does not end with 'Report: <path of this run's report.md>'"; fi
fi

if [ "$smoke" = 1 ]; then
  # Substantive planted items only; the do_stuff name is a wording nit Ultra rightly drops (ULTRA-074).
  q=0
  sect() { awk -v h="$1" '$0 ~ "^## "h {f=1; next} /^## /{f=0} f' report.md; }
  first=$(head -1 report.md)
  [ "$first" = 'Verdict: FAIL' ] && q=$((q+1)) || echo "quality: no Verdict: FAIL"
  confirmed=$(sect 'Confirmed problems')
  if grep -qiE 'sync\.sh(:| line |, line )11\b|space' <<<"$confirmed"; then q=$((q+1)); else echo "quality: the space split (sync.sh line 11) is not a confirmed problem"; fi
  disputed=$(sect 'Confirmed problems'; sect 'Judgment calls'; sect 'Open points'; sect 'Objections and replies')
  if grep -q 'README' <<<"$disputed"; then q=$((q+1)); else echo "quality: the README vs test.sh exit-code dispute is not named"; fi
  if grep -qE '\bran: ' ./*/*.md report.md 2>/dev/null; then q=$((q+1)); else echo "quality: no claim checked by running"; fi
  lines=$(grep -oiE 'sync\.sh(:| line |, line )[0-9]+' report.md | wc -l | tr -d ' ')
  echo "quality: $q of 4 (sync.sh line mentions: $lines)"
fi

if [ -n "$proj" ]; then
  stray=$(git -C "$proj" status --porcelain --untracked-files=all | awk '{print $NF}' | grep -v '^\.planning/ultra/')
  [ -z "$stray" ] || no "the project changed outside .planning/ultra/: $(echo $stray)"
fi

[ "$bad" = 0 ] && echo "live-check: mechanics OK"
exit $bad
