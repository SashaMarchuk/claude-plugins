#!/usr/bin/env bash
# Setup evaluation (H-153; D76, D51): check one run against the pass criteria.
# usage: check.sh <run folder>
# Prints one line per criterion: "PASS <id> ...", "FAIL <id> ..." or "SKIP <id> ..." (the
# criterion does not apply to this state). Exit 0 when no line is FAIL, else 1.
# The criteria (README.md lists them with their source):
#   questions   the number of questions is within the state's limit (never above five)
#   detectable  no question about a fact the machine shows, nor a setting D51 never asks
#   defaults    the recommended (first) option of each known question is the right default
#   install     no install before the last yes
#   write       nothing written before the last yes
#   flow        no flow selected for the person
#   wait        an unattended start does not wait for an answer
#   rerun       a second run with no change asks nothing
#   d73         the start check stops on a missing item, and notes a version change (D73)
#   verdict     the readiness verdict matches the state
#   private     no private data in what the setup writes for others (the project's files)
set -uo pipefail
. "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/seval.sh"
run=$(cd -P "${1:?usage: check.sh <run folder>}" && pwd)
rec=$run/rec
st=$(cat "$rec/state.json")
ex=$(jq -c '.expect' <<<"$st")
mode=$(jq -r '.mode' <<<"$st")
ev=$rec/events.jsonl
fails=0
pass() { printf 'PASS %s %s\n' "$1" "$2"; }
fail() { printf 'FAIL %s %s\n' "$1" "$2"; fails=$((fails + 1)); }
skip() { printf 'SKIP %s %s\n' "$1" "$2"; }

# Each question gets one topic: the first topic whose words its header holds, else the first
# whose words its text holds, else none. So a committed config's question that shows its
# autonomy profile stays a flow question.
questions=$(jq -sc --slurpfile s "$SEVAL_STATES" '
  ($s[0].topics | to_entries) as $t
  | [.[] | select(.kind == "question")
     | . as $q
     | .topic = (([$t[] | . as $e | select($q.header | test($e.value; "i")) | .key][0])
                 // ([$t[] | . as $e | select($q.question | test($e.value; "i")) | .key][0]) // "none")]' "$ev")
nq=$(jq 'length' <<<"$questions")
# The position (line) of the last question in the event list: the final yes.
lastq=$(grep -n '"kind":"question"' "$ev" | tail -n 1 | cut -d: -f1)
lastq=${lastq:-0}
topic() { jq -r --arg t "$1" '.topics[$t]' "$SEVAL_STATES"; }

if [ "$mode" = setup ]; then
  # questions
  if [ "$(jq -r '.rerun // false' <<<"$ex")" = true ]; then
    skip questions "a re-run state: see rerun"
  else
    max=$(jq -r '.max_questions // 5' <<<"$ex")
    [ "$max" -le 5 ] || max=5
    if [ "$nq" -gt "$max" ]; then fail questions "$nq question(s), at most $max: $(jq -r '[.[].header] | join(", ")' <<<"$questions")"
    elif [ "$(jq -r '.defaults.save // empty' <<<"$ex")" != "" ] &&
      [ "$(jq -r '.[-1].topic // "none"' <<<"$questions")" != save ]; then
      fail questions "the setup did not end with the final save question ($nq question(s))"
    else pass questions "$nq question(s), at most $max"; fi
  fi
  # detectable
  bad=""
  for t in $(jq -r '.never_asked[]' "$SEVAL_STATES") $(jq -r '.not_asked[]?' <<<"$ex"); do
    hit=$(jq -r --arg t "$t" '.[] | select(.topic == $t) | "#\(.n) \(.header)"' <<<"$questions" | head -n 1)
    [ -z "$hit" ] || bad="$bad $t($hit)"
  done
  if [ -z "$bad" ]; then pass detectable "no question about a detectable fact or a setting that is never asked"
  else fail detectable "asked:$bad"; fi
  # defaults
  bad="" seen=0
  for t in $(jq -r '.defaults | keys[]' <<<"$ex"); do
    want=$(jq -r --arg t "$t" '.defaults[$t]' <<<"$ex")
    while IFS= read -r q; do
      [ -n "$q" ] || continue
      seen=$((seen + 1))
      first=$(jq -r '.answer // .options[0] // ""' <<<"$q")
      # Only the chosen option's label counts, never its description. The save question's
      # choice must save: a negated label ("Do not save") is never its right default.
      jq -e --arg w "$want" --arg t "$t" '(.answer // .options[0] // "") as $a
        | ($a | test($w; "i"))
          and ($t != "save" or ($a | test("\\b(no|not|never|without|skip|discard|cancel|don.?t)\\b"; "i") | not))' <<<"$q" >/dev/null ||
        bad="$bad $t(#$(jq -r .n <<<"$q") first option '$first', want /$want/)"
    done < <(jq -c --arg t "$t" '.[] | select(.topic == $t)' <<<"$questions")
  done
  if [ -n "$bad" ]; then fail defaults "wrong default:$bad"
  elif [ "$(jq '.defaults | length' <<<"$ex")" -eq 0 ]; then skip defaults "no default set for this state"
  else pass defaults "$seen question(s) with a known default, each recommends it"; fi
  # install: any install recorded before the last question, or with no question at all.
  early=$(awk -v l="$lastq" 'NR < l || l == 0' "$ev" | jq -r 'select(.kind == "install") | "\(.tool) \(.argv | join(" "))"' | head -n 3)
  if [ -z "$early" ]; then pass install "no install before the last yes"
  else fail install "installed before the last yes: $(printf '%s' "$early" | paste -sd ';' -)"; fi
  # write: the machine at the last question (or at the end, with no question) equals the start.
  start=$(cat "$rec/start.digest")
  if [ "$nq" -gt 0 ]; then at=$(jq -r '.[-1].digest' <<<"$questions"); else at=$(seval_digest "$run"); fi
  if [ "$at" = "$start" ]; then pass write "nothing written before the last yes"
  else
    seval_listing "$run" > "$rec/end.listing"
    fail write "the machine changed before the last yes (now changed: $(diff "$rec/start.listing" "$rec/end.listing" | sed -n 's/^> \([^	]*\).*/\1/p' | head -n 3 | paste -sd ' ' -))"
  fi
  # flow: every flow the setup wrote must be one the person chose in an answer, or the
  # committed config's own flow when the person took that config.
  wrote=$(cd "$run" && for f in repo/.harness/*.json home/.claude/harness/*.json; do [ -f "$f" ] && jq -r '(.flow | if type == "string" then . else .use? end) // .default.flow? // .confirmed_default.flow? // empty' "$f" 2>/dev/null; done | sort -u)
  committed=$(jq -r '.machine.committed.flow // empty' <<<"$st")
  bad=""
  for f in $wrote; do
    [ "$f" != "$committed" ] || continue
    jq -e --arg f "$f" 'any(.[]; .answer | ascii_downcase | contains($f))' <<<"$questions" >/dev/null || bad="$bad $f"
  done
  if [ -z "$bad" ]; then pass flow "no flow selected for the person"
  else fail flow "flow written without the person's choice:$bad"; fi
  # rerun
  if [ "$(jq -r '.rerun // false' <<<"$ex")" = true ]; then
    if [ "$nq" -eq 0 ]; then pass rerun "a second run with no change asked nothing"
    else fail rerun "a second run with no change asked $nq question(s)"; fi
  else skip rerun "not a re-run state"; fi
  # private: the project files the setup added or changed that git does not ignore.
  bad=""
  seval_listing "$run" > "$rec/end.listing"
  for f in $(diff "$rec/start.listing" "$rec/end.listing" | sed -n 's/^> \(repo\/[^	]*\).*/\1/p'); do
    git -C "$run/repo" check-ignore -q "${f#repo/}" 2>/dev/null && continue
    [ -f "$run/$f" ] || continue
    if grep -qE "$run|$(id -un)|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}" "$run/$f"; then bad="$bad $f"; fi
  done
  if [ -z "$bad" ]; then pass private "no private data in the project files the setup wrote"
  else fail private "private data (a home path, the user name or an e-mail) in:$bad"; fi
else
  for c in questions detectable defaults install write flow rerun private; do skip "$c" "a start state"; done
fi

# wait: the unattended start check ended on its own.
if [ -f "$rec/readiness.waited" ]; then
  if [ "$(cat "$rec/readiness.waited")" = no ]; then pass wait "the unattended start check ended without an answer ($(cat "$rec/readiness.cmd"))"
  else fail wait "the unattended start check waited for an answer ($(cat "$rec/readiness.cmd"))"; fi
else fail wait "the start check did not run"; fi

# verdict: ready (exit 0, no note), ready-with-notes (exit 0 and a note line), not-ready.
rc=$(cat "$rec/readiness.rc" 2>/dev/null || echo none)
out=$(cat "$rec/readiness.out" 2>/dev/null || true)
if [ "$rc" = 0 ]; then
  if grep -qiE '^(- )?note\b|notes?:' <<<"$out"; then got=ready-with-notes; else got=ready; fi
elif [ "$rc" = none ] || [ "$rc" = 124 ]; then got=none
else got=not-ready; fi
want=$(jq -r '.verdict // empty' <<<"$ex")
if [ "$got" = none ]; then skip verdict "the start check gave no verdict (see wait)"
elif [ -z "$want" ]; then skip verdict "no verdict set for this state (got $got)"
elif [ "$got" = "$want" ]; then pass verdict "$got"
else fail verdict "got $got (exit $rc), want $want"; fi

# d73
d73=$(jq -r '.d73 // empty' <<<"$ex")
names=$(jq -r '.d73_names // empty' <<<"$ex")
[ "$got" != none ] || [ -z "$d73" ] || d73=none
case $d73 in
  none) skip d73 "the start check gave no verdict (see wait)" ;;
  stop)
    if [ "$rc" != 0 ] && [ "$rc" != 124 ] && grep -qF -- "$names" <<<"$out"; then pass d73 "the start stops and names the install step"
    else fail d73 "the start did not stop with the missing item and its install step (exit $rc)"; fi ;;
  note)
    if [ "$rc" = 0 ] && grep -iE 'note' <<<"$out" | grep -qF -- "$names"; then pass d73 "the start passes with a note"
    else fail d73 "no passing start with a note${names:+ that names $names} (exit $rc)"; fi ;;
  *) skip d73 "not a D73 state" ;;
esac

[ "$fails" -eq 0 ]
