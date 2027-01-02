: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_supersede_local.sh}"
# issue #244: `harness run supersede` on local tickets, with a title and a body of the person's own.
export HO_TICKETS_SOURCE=local
. "$HO_TESTS_DIR/intake-setup.sh"
export HO_TICKETS_SOURCE=local; unset HO_TICKETS_REPO
cd "$proj"
o=$(ticket "Export reports" blocked)
d1=$(ticket "One" ready "$(printf '## Outcome\nx\n\nDepends on: #%s\n\nLast line.' "$o")")
mkdir -p "$run/orch/$o"
printf '{"phase": "blocked", "lane": "t%s", "worktree": "/nonexistent"}\n' "$o" > "$run/orch/$o.json"
printf '## Outcome\nOnly the first half.\n' > "$base/half.md"
before=$("$h" tickets show "$d1")
out=$("$h" run supersede "$run" "#$o" --title "First half" --body-file "$base/half.md" 2>&1) && rc=0 || rc=$?
new=$(jq -r '.superseded_by // ""' "$run/orch/$o.json")
assert_eq "#244 local: it ends well" "0 superseded $o by $new; dependents moved: #$d1" "$rc $(printf '%s\n' "$out" | grep '^superseded')"
x=$("$h" tickets show "$new")
assert_contains "#244 local: the follow-up is ready" "$x" "(state: ready)"
assert_contains "#244 local: with the given title" "$x" "Title: First half"
assert_contains "#244 local: and the given text" "$x" "Only the first half."
assert_eq "#244 local: and not the old text" "" "$(printf '%s\n' "$x" | grep -F 'Export reports as CSV' || true)"
assert_eq "#244 local: only the dependency line of the dependent changes" "$(printf '%s\n' "$before" | sed "s/Depends on: #$o/Depends on: #$new/")" "$("$h" tickets show "$d1")"
assert_contains "#244 local: the old ticket stays blocked, never done" "$("$h" tickets show "$o")" "(state: blocked)"
assert_contains "#244 local: and says what replaced it" "$("$h" tickets show "$o")" "replaced this ticket by #$new"
