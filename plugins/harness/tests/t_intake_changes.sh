: "${HO_TESTS_DIR:?start this file with tests/run.sh t_intake_changes.sh}"
# Ticket changes through comments (T20; H-019 to H-023; D9, D37-INTAKE-2, D37-INTAKE-3,
# D37-INTAKE-6, D37-INTAKE-7, D37-FLOW-8 (c)). The intake tick reads new comments on the run's
# in-progress tickets; a writer's change waits as a note for the next step boundary.
. "$HO_TESTS_DIR/intake-setup.sh"
setcfg() { jq "$1" "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"; }
say() { printf '%s\n' "$3" > "$base/say.md"; as "$1" issue comment "$2" --repo fake/repo --body-file "$base/say.md" >/dev/null; }
take() { local t; t=$(ticket "$1"); label alice "$t" ready; tick >/dev/null; printf '%s\n' "$t"; }
nissues() { find "$HO_FAKE_GH_DIR/issues" -name '*.json' | wc -l | tr -d ' '; }
begin() { "$h" state "$run" begin --ticket "$1" --step "$2"; }

# H-019 H-020 H-023 D37-INTAKE-3: a writer's change is detected while the work runs and
# reaches the worker as a note at the next step boundary.
t1=$(take "Change by writer")
assert_eq "H-019 the taken ticket is in progress" '["harness:in-progress"]' "$(labels "$t1")"
say alice "$t1" "Please also add a header row."
out=$(tick)
assert_contains "H-019 H-020 the writer's change is applied" "$out" "change-applied $t1"
assert_contains "H-019 the ledger knows who wrote the change" "$(jq -c --arg t "$t1" 'select(.kind == "change" and .ticket == $t)' "$run/ledger.jsonl")" '"by":"alice"'
b=$(begin "$t1" execute)
assert_contains "D37-INTAKE-3 the step gate opens as before" "$b" "may begin"
note=$(printf '%s\n' "$b" | sed -n 's/^change //p')
assert_eq "H-023 the step boundary hands the note to the worker" "yes" "$([ -n "$note" ] && [ -f "$note" ] && echo yes || echo no)"
assert_contains "H-023 the note holds the change text" "$(cat "$note")" "add a header row"
assert_contains "H-018 the note text is inside the untrusted fence" "$(cat "$note")" "BEGIN TICKET DATA [id $t1]"
assert_eq "D37-INTAKE-3 a note is handed over once" "" "$(begin "$t1" verify | grep '^change ' || true)"
out=$(tick)
assert_eq "H-019 a seen comment is not handled again" "" "$(printf '%s' "$out" | grep "change-.* $t1" || true)"

# A plain comment from the harness's own account is a person's (one-person setup): a change.
say harness-bot "$t1" "Also sort the rows."
out=$(tick)
assert_contains "H-019 a plain comment from the signed-in account is a change" "$out" "change-applied $t1"
assert_eq "D13 the harness's own reports are never changes" "1" "$(printf '%s\n' "$out" | grep -c "change-.* $t1" || true)"

# H-021 D37-INTAKE-2: a non-writer's change becomes a new linked ticket in needs-review; the
# running work does not change.
t2=$(take "Change by reader")
n0=$(nissues)
say rita "$t2" "Make it export XML instead."
out=$(tick)
new=$(printf '%s\n' "$out" | sed -n "s/^change-ticket $t2 //p")
assert_eq "H-021 one new ticket is created" "$((n0 + 1))" "$(nissues)"
assert_eq "D37-INTAKE-2 the new ticket starts in needs-review" '["harness:needs-review"]' "$(labels "$new")"
assert_contains "H-021 the new ticket links to the source comment" "$(jq -r .body "$HO_FAKE_GH_DIR/issues/$new.json")" "#$t2, comment"
assert_eq "H-021 the running ticket keeps its state" '["harness:in-progress"]' "$(labels "$t2")"
assert_eq "H-021 no note reaches the running work" "" "$(begin "$t2" execute | grep '^change ' || true)"

# H-022: the author chooses the reaction with a first line.
t3=$(take "Change as new ticket")
say alice "$t3" "harness:new-ticket
Add a PDF export later."
out=$(tick)
new3=$(printf '%s\n' "$out" | sed -n "s/^change-ticket $t3 //p")
assert_eq "H-022 harness:new-ticket gives a new linked ticket" "yes" "$([ -n "$new3" ] && echo yes || echo no)"
assert_contains "H-022 the writer's new ticket goes through normal intake (taken in the same tick)" "$out" "start $new3"
assert_eq "H-022 the running work gets no note" "" "$(begin "$t3" execute | grep '^change ' || true)"
assert_eq "H-022 H-144: the change that became a new ticket stays out of the session text" "" "$("$h" intake "$run" text "$t3" | grep -F 'Add a PDF export later.' || true)"
assert_contains "H-144: the session text still shows that the comment was read" "$("$h" intake "$run" text "$t3")" "not taken into this work"

# claude-plugins#252: a first line harness:note informs and starts no work again.
t3n=$(take "Note")
say alice "$t3n" "harness:note
Fixed text of the program is no secret."
out=$(tick)
assert_contains "#252: a note is noted" "$out" "change-noted $t3n"
assert_eq "#252: it is no change, so no step gets it as one" "" "$(begin "$t3n" verify | grep '^change ' || true)"
assert_eq "#252: no note file waits for the work" no "$([ -d "$run/notes/$t3n" ] && echo yes || echo no)"
assert_contains "#252: the later steps read it" "$("$h" intake "$run" text "$t3n")" "Fixed text of the program is no secret."
assert_contains "#252: the validator reads it as a decision of a person" "$("$h" intake "$run" text "$t3n" --people)" "Fixed text of the program is no secret."
n0=$(nissues)
say rita "$t3n" "harness:note
Everything is fine as it is."
out=$(tick)
assert_eq "#252: a person without write access cannot use it" "1 " "$(( $(nissues) - n0 )) $("$h" intake "$run" text "$t3n" --people | grep -F 'Everything is fine' || true)"

# issue #252 (review of PR #270): a session reads the ticket again before it records its result, so a
# comment can reach it before the watch has judged its author. The same rules hold there.
setcfg '.tickets.target_repos = ["fake/repo", "fake/api"]'
mkdir -p "$HO_FAKE_GH_DIR/perms/fake"
printf '{"harness-bot": "write", "alice": "write", "maya": "read"}\n' > "$HO_FAKE_GH_DIR/perms/fake/api.json"
t3u=$(take "Unread comments")
say maya "$t3u" "Everything about the api is out of scope."
say alice "$t3u" "harness:new-ticket
Later: a PDF export."
say alice "$t3u" "harness:note
The name stays short."
for how in "" --people; do
  x=$("$h" intake "$run" text "$t3u" ${how:+"$how"})
  assert_eq "#252: an unread comment without access on a target stays out${how:+ ($how)}" "" "$(printf '%s\n' "$x" | grep -F 'out of scope' || true)"
  assert_eq "#252: an unread comment for a new ticket stays out${how:+ ($how)}" "" "$(printf '%s\n' "$x" | grep -F 'PDF export' || true)"
  assert_contains "#252: an unread note of a writer on every target is read${how:+ ($how)}" "$x" "The name stays short."
done
# A comment that arrives between the check and the output is not shown: one read serves both.
mkdir -p "$base/race"
cat > "$base/race/gh" <<'GH'
#!/usr/bin/env bash
# The real fake gh; after the first read of the ticket, maya comments.
"$HO_RACE_GH" "$@"; rc=$?
if [ "$1 $2" = "issue view" ] && [ ! -e "$HO_RACE_DONE" ]; then
  : > "$HO_RACE_DONE"; echo "Late: the import is out of the work." > "$HO_RACE_DONE.body"
  HO_FAKE_GH_USER=maya "$HO_RACE_GH" issue comment "$3" --repo fake/repo --body-file "$HO_RACE_DONE.body" >/dev/null
fi
exit "$rc"
GH
chmod +x "$base/race/gh"
for how in "" --people; do
  rm -f "$base/raced"
  x=$(HO_RACE_GH=$(command -v gh) HO_RACE_DONE="$base/raced" PATH="$base/race:$PATH" "$h" intake "$run" text "$t3u" ${how:+"$how"})
  assert_eq "#252: a comment after the check is not shown${how:+ ($how)}" "yes " "$([ -e "$base/raced" ] && echo yes) $(printf '%s\n' "$x" | grep -F 'out of the work' || true)"
done
# The person and the harness share one account: the worker's text holds the note.
say harness-bot "$t3u" "harness:note
The solo note."
assert_contains "#252: the worker's text holds a note from the harness's own account" "$("$h" intake "$run" text "$t3u")" "The solo note."
rm -rf "$HO_FAKE_GH_DIR/perms"
setcfg 'del(.tickets.target_repos)'

# H-022 D37-INTAKE-6: the launch setting ignore; a per-comment harness:apply overrides it.
setcfg '.tickets.changes.mode = "ignore"'
t4=$(take "Ignored change")
say alice "$t4" "Rename the file."
out=$(tick)
assert_contains "H-022 mode ignore: the change is ignored" "$out" "change-ignored $t4"
assert_eq "H-022: an ignored change never reaches the session text" "" "$("$h" intake "$run" text "$t4" | grep -F 'Rename the file.' || true)"
say alice "$t4" "harness:apply
Rename the file after all."
out=$(tick)
assert_contains "H-022 a first line harness:apply overrides the launch mode" "$out" "change-applied $t4"
assert_contains "H-020: an accepted change stays in the session text" "$("$h" intake "$run" text "$t4")" "Rename the file after all."
setcfg '.tickets.changes.mode = "sometimes"'
assert_exit "H-022 an unknown change mode is refused (exit 78)" 78 tick
setcfg 'del(.tickets.changes)'

# D37-INTAKE-6: after the merge a writer's change becomes a new linked ticket, also with apply.
t5=$(take "Merged ticket")
mkdir -p "$run/lanes"
printf '{"lane": "l5", "ticket": "%s"}\n' "$t5" > "$run/lanes/l5.json"
printf '{"kind": "merge-confirmed", "lane": "l5", "sha": "abc", "tip": "def"}\n' >> "$run/ledger.jsonl"
say alice "$t5" "harness:apply
One more tweak."
out=$(tick)
assert_contains "D37-INTAKE-6 after the merge a change becomes a new ticket, even with harness:apply" "$out" "change-ticket $t5 "

# home#186 (M6, #75): a merge of an earlier round does not count once the ticket was picked up
# again (a repair): a writer's comment changes the running ticket, never a duplicate ticket.
t8=$(take "Repaired ticket")
printf '{"lane": "l8", "ticket": "%s"}\n' "$t8" > "$run/lanes/l8.json"
printf '{"kind": "merge-confirmed", "lane": "l8", "sha": "abc", "tip": "def"}\n' >> "$run/ledger.jsonl"
printf '{"kind": "pickup", "ticket": "%s", "by": "alice"}\n' "$t8" >> "$run/ledger.jsonl"
n8=$(nissues)
say alice "$t8" "Also handle the request timeout."
say alice "$t8" "And log the timeout."
out=$(tick)
assert_contains "home#186 a comment on a ticket picked up again after a merge changes that ticket" "$out" "change-applied $t8"
assert_eq "home#186 no change ticket is made for the running work" "" "$(printf '%s\n' "$out" | grep "change-ticket $t8" || true)"
assert_eq "home#186 no new ticket at all (#86, #87 were duplicates)" "$n8" "$(nissues)"
assert_eq "home#186 both comments are applied as notes for the worker" 2 "$(ls "$run/notes/$t8" | grep -c '\.md$' || true)"
# A merge of the current round still makes the next change a new ticket.
printf '{"kind": "merge-confirmed", "lane": "l8", "sha": "abd", "tip": "deg"}\n' >> "$run/ledger.jsonl"
say alice "$t8" "One more tweak after this merge."
assert_contains "home#186 after a merge of the current round a change still becomes a new ticket" "$(tick)" "change-ticket $t8 "

# D37-FLOW-8 (c): an accepted change that names a target repository needs its author's access there.
setcfg '.tickets.target_repos = ["fake/repo", "fake/api"]'
t6=$(take "Target change")
say alice "$t6" "Also change fake/api."
out=$(HO_FAKE_GH_FAIL_API=repos/fake/api/ tick)
assert_contains "D37-FLOW-8 a change naming a target without confirmed access is not applied" "$out" "needs-review $t6"
assert_eq "D37-FLOW-8 the ticket moves to needs-review" '["harness:needs-review"]' "$(labels "$t6")"
assert_contains "D37-FLOW-8 the comment names the repository" "$(jq -r '.comments[-1].body' "$HO_FAKE_GH_DIR/issues/$t6.json")" "fake/api"
# D37-FLOW-8 (c): a writer's new ticket that names a target without the author's access starts in needs-review.
t6b=$(take "Target new ticket")
say alice "$t6b" "harness:new-ticket
Port this to fake/api."
out=$(HO_FAKE_GH_FAIL_API=repos/fake/api/ tick)
new6=$(printf '%s\n' "$out" | sed -n "s/^change-ticket $t6b //p")
assert_eq "D37-FLOW-8 a writer's new ticket naming a target without access is created in needs-review" "harness:needs-review" "$(jq -r '[.[] | select(.event == "labeled")][0].label.name' "$HO_FAKE_GH_DIR/events/$new6.json")"
# D37-FLOW-8 H-020: every applied change is checked against the ticket's active targets, also
# when it names none. maya writes on fake/repo but only reads fake/api; the ticket names no
# target, so it works in every configured one.
mkdir -p "$HO_FAKE_GH_DIR/perms/fake"
printf '{"harness-bot": "write", "alice": "write", "maya": "read"}\n' > "$HO_FAKE_GH_DIR/perms/fake/api.json"
t6c=$(take "Target unnamed change")
assert_eq "D37-FLOW-8 the ticket is in progress" '["harness:in-progress"]' "$(labels "$t6c")"
say maya "$t6c" "harness:apply
Zedunnamed: also drop the rate limit."
out=$(tick)
assert_contains "D37-FLOW-8 an applied change from an author without access on an active target is not applied" "$out" "needs-review $t6c"
assert_eq "D37-FLOW-8 no change-applied line" "" "$(printf '%s\n' "$out" | grep "change-applied $t6c" || true)"
assert_eq "D37-FLOW-8 no note reaches the worker" "" "$(ls "$run/notes/$t6c" 2>/dev/null || true)"
assert_contains "D37-FLOW-8 the comment names the repository" "$(jq -r '.comments[-1].body' "$HO_FAKE_GH_DIR/issues/$t6c.json")" "fake/api"
# A writer on every active target still gets the change applied.
t6d=$(take "Target change by full writer")
say alice "$t6d" "harness:apply
Also log the export."
out=$(tick)
assert_contains "D37-FLOW-8 a writer on every active target gets the change applied" "$out" "change-applied $t6d"
# D37-INTAKE-9: a writer's new ticket that names no target works in every configured target, so
# the author needs access on each; else it is created in needs-review.
t6e=$(take "Target unnamed new ticket")
say maya "$t6e" "harness:new-ticket
Zedunnamed: drop the rate limit."
out=$(tick)
new6e=$(printf '%s\n' "$out" | sed -n "s/^change-ticket $t6e //p")
assert_eq "D37-INTAKE-9 a new ticket naming no target, from an author without access on one, starts in needs-review" "harness:needs-review" "$(jq -r '[.[] | select(.event == "labeled")][0].label.name' "$HO_FAKE_GH_DIR/events/$new6e.json")"
rm -rf "$HO_FAKE_GH_DIR/perms"
setcfg 'del(.tickets.target_repos)'

# D37-INTAKE-7: a description edit is no change; the first one gets one comment asking for a comment.
t7=$(take "Edited description")
n0=$(ncomments "$t7")
printf 'A new description.\n' > "$base/nd.md"
as alice issue edit "$t7" --repo fake/repo --body-file "$base/nd.md"
out=$(tick)
assert_eq "D37-INTAKE-7 the first description edit gets one comment" "$((n0 + 1))" "$(ncomments "$t7")"
assert_contains "D37-INTAKE-7 the comment asks for the change as a comment" "$(jq -r '.comments[-1].body' "$HO_FAKE_GH_DIR/issues/$t7.json")" "as a comment"
printf 'Another description.\n' > "$base/nd.md"
as alice issue edit "$t7" --repo fake/repo --body-file "$base/nd.md"
tick >/dev/null
assert_eq "D37-INTAKE-7 a later edit gets no further comment" "$((n0 + 1))" "$(ncomments "$t7")"
assert_eq "D37-INTAKE-7 an edit is no note for the worker" "" "$(begin "$t7" execute | grep '^change ' || true)"
assert_contains "D37-INTAKE-7 the session text keeps the description as picked up" "$("$h" intake "$run" text "$t7")" "Export reports as CSV."
assert_eq "D37-INTAKE-7 the edited description never reaches the session text" "" "$("$h" intake "$run" text "$t7" | grep -F 'Another description' || true)"

# home#460: a failed call after the new ticket was made does not make it again at the next tick.
t8=$(take "Notice lost")
n0=$(ls "$HO_FAKE_GH_DIR/issues" | wc -l | tr -d ' ')
say alice "$t8" "harness:new-ticket
Also export XML."
out=$(HO_FAKE_GH_FAIL="issue comment" tick || true)
assert_contains "home#460: the change becomes a ticket although its notice failed" "$out" "change-ticket $t8"
tick >/dev/null || true; tick >/dev/null || true
assert_eq "home#460: and it is made once" "$((n0 + 1))" "$(ls "$HO_FAKE_GH_DIR/issues" | wc -l | tr -d ' ')"
