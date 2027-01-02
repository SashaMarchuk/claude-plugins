: "${HO_TESTS_DIR:?start this file with tests/run.sh t_intake_deps.sh}"
# F23 of home#253 (claude-plugins#194, home#278): ticket dependencies. A "Depends on: #N" line in
# a ticket's description holds the ready ticket, unclaimed and with no worker slot, until every
# ticket it names is done. A line that names the ticket itself, a ticket that does not exist or
# more than 20 tickets blocks the ticket with one comment. The run's lifecycle does not count a held
# ticket as work while nothing it waits on moves (a cycle included).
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
out=$(tick --max 1)
assert_contains "F23: tickets that wait on each other are held (A)" "$out" "held $ca waits on #$cb"
assert_contains "F23: tickets that wait on each other are held (B)" "$out" "held $cb waits on #$ca"
for x in $t1 $t2 $t3; do as alice issue edit "$x" --repo fake/repo --remove-label harness:in-progress --add-label harness:done >/dev/null; done
assert_eq "F23: a cycle does not keep the run at work: it waits on a person" wait-blocked "$(life)"

# A failed listing of the done tickets decides nothing (fail closed).
assert_eq "F23: a done listing that fails leaves the lifecycle unknown" unknown \
  "$(HO_FAKE_GH_FAIL="issue list" "$h" lifecycle "$run" check 2>/dev/null | head -n 1)"
for x in $ca $cb; do label alice "$x" blocked; as alice issue edit "$x" --repo fake/repo --remove-label harness:ready >/dev/null; done

# Leading zeros name the same ticket; more than 20 ids block the ticket.
t7=$(ticket "Zeros" "" "$(body '')")
setbody "$t7" "Depends on: #00$dep"
label alice "$t7" ready
out=$(tick --max 1)
assert_contains "F23: #00N names ticket N" "$out" "start $t7"
t8=$(ticket "Many" "" "$(body "Depends on: $(seq 1 21 | paste -sd, -)")")
label alice "$t8" ready
out=$(tick --max 0)
assert_contains "F23: more than 20 ids block the ticket" "$out" "blocked $t8 its Depends on lines name more than 20 tickets"

# A dependency the tracker cannot read holds the ticket for this tick (fail closed).
t6=$(ticket "Unreadable" "" "$(body "Depends on: #$blocker")")
label alice "$t6" ready
out=$(HO_FAKE_GH_FAIL_ISSUE=$blocker tick --max 1)
assert_contains "F23: a dependency that cannot be read holds the ticket" "$out" "held $t6 ticket #$blocker cannot be read"
assert_eq "F23: and the ticket stays ready, unclaimed" '["harness:ready"]' "$(labels "$t6")"

# Finding 25 of the Codex run of 26.12 (home#401): one failed read of the ticket's own text let a
# held ticket go to its pickup, which does not look at the Depends on line again, so it started
# with its dependency still open. The text is read once more by the pickup, so only the first
# read fails here (one failure, then the tracker answers).
mkdir -p "$base/once"
cat > "$base/once/gh" <<SHIM
#!/usr/bin/env bash
# The first read of the text of #$t6 fails (or prints nothing, with T_ONCE=empty); later calls pass.
case " \$* " in *" issue view $t6 "*body*) hit=1 ;; *) hit="" ;; esac
if [ -n "\$hit" ] && [ ! -e "$base/once/used" ]; then
  : > "$base/once/used"
  [ "\${T_ONCE:-}" = empty ] && exit 0
  echo "simulated outage" >&2; exit 1
fi
exec "$HO_TESTS_DIR/fake-bin/gh" "\$@"
SHIM
chmod +x "$base/once/gh"
out=$(tick --max 1)
assert_eq "Codex run finding 25: the ticket has a hold record before the failed read" "$blocker " "$(held_rec "$t6")"
for how in fail empty; do
  rm -f "$base/once/used"
  out=$(T_ONCE=$how PATH="$base/once:$PATH" tick --max 1 2>/dev/null)
  assert_eq "Codex run finding 25: the read of the ticket's text did fail ($how)" yes "$([ -e "$base/once/used" ] && echo yes || echo no)"
  assert_eq "Codex run finding 25: a held ticket whose text cannot be read is not started ($how)" "" "$(printf '%s\n' "$out" | grep "^start $t6" || true)"
  assert_contains "Codex run finding 25: the tick reports the failed read ($how)" "$out" "error $t6"
  assert_eq "Codex run finding 25: it stays ready, unclaimed ($how)" '["harness:ready"]' "$(labels "$t6")"
  assert_eq "Codex run finding 25: its hold record stays ($how)" "$blocker " "$(held_rec "$t6")"
done
assert_contains "Codex run finding 25: the failed read is in the ledger" \
  "$(jq -c --arg t "$t6" 'select(.kind == "pickup-error" and .ticket == $t)' "$run/ledger.jsonl")" '"step":"depends-on"'
out=$(tick --max 1)
assert_contains "Codex run finding 25: the next good read holds it as before" "$out" "held $t6 waits on #$blocker"
as alice issue edit "$blocker" --repo fake/repo --add-label harness:done >/dev/null
out=$(tick --max 1)
assert_contains "Codex run finding 25: once the dependency is done it starts" "$out" "start $t6"

# home#460: on local tickets only the description counts too, not the log below it.
ldeps() { ( export HO_TICKETS_SOURCE=local HO_TICKETS_DIR="$base/local"; cd "$proj"; for l in common config select files run tickets intake; do . "$HO_PLUGIN_ROOT/lib/$l.sh"; done; ho_tk_settings; ho_in_deps "$1" | paste -sd ' ' - ); }
mkdir -p "$base/local"
body 'Depends on: #7' > "$base/b.md"
l1=$(HO_TICKETS_SOURCE=local HO_TICKETS_DIR="$base/local" "$h" tickets add "Local one" "$base/b.md" ready | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
printf 'Reason: see below.\nDepends on: #12\n' > "$base/c.md"
HO_TICKETS_SOURCE=local HO_TICKETS_DIR="$base/local" "$h" tickets comment "$l1" "$base/c.md" >/dev/null
assert_eq "home#460: a line in a local ticket's log is no dependency" 7 "$(ldeps "$l1")"
printf 'Depends on: #9\n' > "$base/b.md"; body '' > "$base/l2.md"
l2=$(HO_TICKETS_SOURCE=local HO_TICKETS_DIR="$base/local" "$h" tickets add "Local two" "$base/l2.md" ready | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
cat "$base/b.md" >> "$(ls "$base/local/$l2"-*.md)"
assert_eq "home#460: a line added by hand under the description counts" 9 "$(ldeps "$l2")"
sed -i.bak '/^body-lines:/d' "$base/local/$l1"-*.md && rm -f "$base/local"/*.bak
assert_eq "home#460: a ticket written by hand keeps its dependencies" "7 12" "$(ldeps "$l1")"
