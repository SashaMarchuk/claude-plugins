: "${HO_TESTS_DIR:?start this file with tests/run.sh t_intake_deleted_comment.sh}"
# #338: the run names a comment by its number, and on GitHub a deleted comment moves the later ones up. Then
# a new comment was skipped, and the text of a comment that had become its own ticket reached the worker.
. "$HO_TESTS_DIR/intake-setup.sh"
say() { printf '%s\n' "$3" > "$base/say.md"; as "$1" issue comment "$2" --repo fake/repo --body-file "$base/say.md" >/dev/null; }
take() { local t; t=$(ticket "$1"); label alice "$t" ready; tick >/dev/null; printf '%s\n' "$t"; }
# del <ticket> <text>: the person deletes the comment that holds the text.
del() { local f="$HO_FAKE_GH_DIR/issues/$1.json"; jq --arg x "$2" '.comments |= map(select(.body | contains($x) | not))' "$f" > "$base/d.json" && cp "$base/d.json" "$f"; }
text() { "$h" intake "$run" text "$@"; }

t=$(take "Deleted comment")
say alice "$t" "harness:note
An early note."
say alice "$t" "harness:new-ticket
Later: a PDF export."
say alice "$t" "Please add a header row."
out=$(tick)
assert_eq "setup: one note, one new ticket, one change" "1 1 1" "$(for w in change-noted change-ticket change-applied; do printf '%s\n' "$out" | grep -c "^$w $t" || true; done | tr '\n' ' ' | sed 's/ $//')"
del "$t" "An early note."
say alice "$t" "Also sort the rows."
# A session reads the ticket before the next tick does.
x=$(text "$t")
assert_eq "#338: the text of a change that became a ticket stays out after an earlier comment is deleted" "" "$(printf '%s\n' "$x" | grep -F 'PDF export' || true)"
assert_contains "#338: an applied change stays in" "$x" "Please add a header row."
assert_contains "#338: the new comment is in, before the watch has read it" "$x" "Also sort the rows."
assert_eq "#338: the deleted one leaves nothing" "" "$(printf '%s\n' "$x" | grep -E 'An early note|by  ---|by : left' || true)"
out=$(tick)
assert_eq "#338: the next change is read" 1 "$(printf '%s\n' "$out" | grep -c "^change-applied $t" || true)"
assert_eq "#338: each change has its own note" 2 "$(ls "$run/notes/$t" | grep -c '\.md$' || true)"
assert_contains "#338: the newest note holds the newest change" "$(cat "$(ls "$run/notes/$t"/*.md | sort -V | tail -n 1)")" "Also sort the rows."
out=$(tick)
assert_eq "#338: and it is read once" "" "$(printf '%s\n' "$out" | grep "change-.* $t" || true)"
x=$(text "$t" --people)
assert_eq "#338: the validator's text hides the right one too" "0 1 1" "$(for w in 'PDF export' 'header row' 'sort the rows'; do printf '%s\n' "$x" | grep -cF "$w" || true; done | tr '\n' ' ' | sed 's/ $//')"

# A comment that is deleted before the run read it starts nothing.
say rita "$t" "Make it XML."; n=$(find "$HO_FAKE_GH_DIR/issues" -name '*.json' | wc -l | tr -d ' ')
del "$t" "Make it XML."
tick >/dev/null
assert_eq "#338: a comment deleted unread makes no ticket" "$n" "$(find "$HO_FAKE_GH_DIR/issues" -name '*.json' | wc -l | tr -d ' ')"

# ---- the answers of a waiting ticket ----
t2=$(take "Deleted before the answer")
say alice "$t2" "harness:note
Another early note."
tick >/dev/null
printf 'Which page should change?\n' > "$base/q.md"
HO_SESSION_ROLE=worker "$h" tickets ask "$t2" "$base/q.md" >/dev/null
say alice "$t2" "harness:note
Let me think."
tick >/dev/null
del "$t2" "Another early note."
say alice "$t2" "The report page."
out=$(tick)
assert_contains "#338: an answer after a deleted comment resumes the ticket" "$out" "resume $t2"
say alice "$t2" "Also keep the title."
assert_contains "#338: and the next comment is a change, not skipped" "$(tick)" "change-applied $t2"
