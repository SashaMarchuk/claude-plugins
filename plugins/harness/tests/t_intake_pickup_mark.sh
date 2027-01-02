: "${HO_TESTS_DIR:?start this file with tests/run.sh t_intake_pickup_mark.sh}"
# #335: the mark of a claim under way is the only trace of a ticket that an ended tick left in progress. An
# intake pass that did not write it never deletes it.
. "$HO_TESTS_DIR/intake-setup.sh"
mark="$run/intake/pickup"
start_of() { LC_ALL=C TZ=UTC ps -o lstart= -p "$1" | sed 's/^ *//; s/ *$//'; }

# A claim that failed after the verdict; then a person sets the ready label on the stuck ticket.
t1=$(ticket "Stray ready label"); label alice "$t1" ready; tick >/dev/null
assert_eq "setup: the ticket is in progress" '["harness:in-progress"]' "$(labels "$t1")"
mkdir -p "$mark"; printf 'ready 1 999999 gone\n' > "$mark/$t1"
label alice "$t1" ready
out=$(tick)
assert_contains "#335: the stray ready label goes" "$out" "kept-in-progress $t1"
assert_eq "#335: and the mark stays for the next tick" "ready 1 999999 gone" "$(cat "$mark/$t1" 2>/dev/null)"

# An intake that outlived its tick holds the ticket.
t2=$(ticket "Held by another intake"); label alice "$t2" ready
held="claimed 0 $$ $(start_of "$$")"
printf '%s\n' "$held" > "$mark/$t2"
out=$(tick)
assert_eq "#335: a ticket that a live intake holds is not claimed twice" '["harness:ready"]' "$(labels "$t2")"
assert_eq "#335: its mark is not touched" "$held" "$(cat "$mark/$t2" 2>/dev/null)"

# The same mark of an intake that is gone holds nothing.
printf 'claimed 0 999999 gone\n' > "$mark/$t2"
assert_contains "#335: the mark of an intake that is gone does not hold a ready ticket" "$(tick)" "start $t2"
