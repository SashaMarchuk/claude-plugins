# F23 of home#253 (claude-plugins#194, home#278): ticket dependencies. A "Depends on: #N" line in
# a ticket's description holds the ready ticket, unclaimed and with no worker slot, until every
# ticket it names is done. A line that names the ticket itself or a ticket that does not exist,
# or a cycle, blocks the ticket with one comment. The run's lifecycle does not count a held
# ticket as work while nothing it waits on moves.
. "$HO_TESTS_DIR/intake-setup.sh"
setbody() { body "$2" > "$base/b.md"; as alice issue edit "$1" --repo fake/repo --body-file "$base/b.md" >/dev/null; }
body() { printf '## Outcome\nExport reports as CSV.\n\n## Acceptance criteria\nA test exports one report.\n\n%s\n' "$1"; }
held_rec() { cat "$run/intake/held/$1" 2>/dev/null | tr '\n' ' '; }
life() { "$h" lifecycle "$run" check 2>/dev/null | head -n 1; }

dep=$(ticket "First part" "" "$(body '')")
t1=$(ticket "Second part" "" "$(body "Depends on: #$dep")")
label alice "$t1" ready
out=$(tick --max 1)
assert_contains "F23: a ticket whose dependency is not done is held" "$out" "held $t1 waits on #$dep"
assert_eq "F23: it is not started" "" "$(printf '%s\n' "$out" | grep "^start $t1" || true)"
assert_eq "F23: it is not claimed: it keeps only the ready label" '["harness:ready"]' "$(labels "$t1")"
assert_eq "F23: its hold names the dependency" "$dep " "$(held_rec "$t1")"
assert_eq "F23: one ledger line records the hold" 1 \
  "$(jq -c --arg t "$t1" 'select(.kind == "dependency-held" and .ticket == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
out=$(tick --max 1)
assert_eq "F23: an unchanged hold adds no ledger line" 1 \
  "$(jq -c --arg t "$t1" 'select(.kind == "dependency-held" and .ticket == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"

# The run's lifecycle: the dependency is in no state yet (nothing moves), so the run is not at
# work on a held ticket alone.
assert_eq "F23: a held ticket alone is not work for the run" wait-blocked "$(life)"
# The dependency is made ready: it moves, so the run works.
label alice "$dep" ready
assert_eq "F23: a held ticket whose dependency is ready keeps the run at work" work "$(life)"

# A held ticket takes no slot: with one free slot, the dependency is taken in the same tick.
out=$(tick --max 1)
assert_contains "F23: the held ticket leaves the slot to another ticket" "$out" "start $dep"
assert_contains "F23: and stays held" "$out" "held $t1"

# The dependency is done: the next tick releases the ticket and starts it.
as alice issue edit "$dep" --repo fake/repo --remove-label harness:in-progress --add-label harness:done >/dev/null
out=$(tick --max 1)
assert_contains "F23: once every dependency is done the ticket starts" "$out" "start $t1"
assert_eq "F23: its hold record is gone" "" "$(held_rec "$t1")"
assert_eq "F23: one ledger line records the release" 1 \
  "$(jq -c --arg t "$t1" 'select(.kind == "dependency-released" and .ticket == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"

# Only an exact line counts: a sentence that mentions dependencies holds nothing.
t2=$(ticket "Prose" "" "$(body "Depends on: the report API of #$dep and more")")
label alice "$t2" ready
out=$(tick --max 1)
assert_contains "F23: a line with other text is no dependency line" "$out" "start $t2"

# A line in a comment is no dependency line: only the description counts.
t3=$(ticket "Comment" "" "$(body '')")
blocker=$(ticket "Not done" "" "$(body '')")
printf 'Depends on: #%s\n' "$blocker" > "$base/c.md"; as alice issue comment "$t3" --repo fake/repo --body-file "$base/c.md" >/dev/null
label alice "$t3" ready
out=$(tick --max 1)
assert_contains "F23: a Depends on line in a comment holds nothing" "$out" "start $t3"

# A dependency on itself, on a ticket that does not exist, and a cycle block the ticket.
t4=$(ticket "Self" "" "$(body 'Depends on: #0')")
setbody "$t4" "Depends on: #$t4"
label alice "$t4" ready
out=$(tick --max 0)
assert_contains "F23: a ticket that depends on itself is blocked" "$out" "blocked $t4 its Depends on line names this ticket itself"
assert_eq "F23: it carries only the blocked label" '["harness:blocked"]' "$(labels "$t4")"
assert_contains "F23: its comment says what a person fixes" "$(jq -r '.comments[-1].body' "$HO_FAKE_GH_DIR/issues/$t4.json")" "Depends on line"

t5=$(ticket "Missing" "" "$(body 'Depends on: #9999')")
label alice "$t5" ready
out=$(tick --max 0)
assert_contains "F23: a dependency that does not exist blocks the ticket" "$out" "blocked $t5 it depends on #9999, which does not exist"

ca=$(ticket "Cycle A" "" "$(body '')")
cb=$(ticket "Cycle B" "" "$(body "Depends on: #$ca")")
setbody "$ca" "Depends on: #$cb"
label alice "$ca" ready
label alice "$cb" ready
out=$(tick --max 0)
assert_contains "F23: a cycle blocks the ticket (A)" "$out" "blocked $ca its dependencies lead back to it"
assert_contains "F23: a cycle blocks the ticket (B)" "$out" "blocked $cb"

# A tracker that cannot read the dependency holds the ticket for this tick (fail closed).
t6=$(ticket "Unreadable" "" "$(body "Depends on: #$dep")")
label alice "$t6" ready
out=$(HO_FAKE_GH_FAIL="issue view" tick --max 1 2>/dev/null || true)
case $out in
  *"start $t6"*) bad "F23: a dependency that cannot be read never lets the ticket start" "$out" ;;
  *) ok "F23: a dependency that cannot be read never lets the ticket start" ;;
esac
