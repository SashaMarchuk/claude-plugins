: "${HO_TESTS_DIR:?start this file with tests/run.sh t_runner_slots.sh}"
# issue #251: a test file waits for a free place on the machine, and the runner can run named files.
HO_SLOT_DIR="$PWD/slots"; HO_SLOT_MAX=2; HO_TEST_WAIT=1
. "$HO_TESTS_DIR/slot.sh"
ho_slot_load() { echo "$load"; }
ho_slot_mem() { echo "$mem"; }
load=3 mem=50
ho_slot_take; assert_eq "#251: a free machine gives a place" "$PWD/slots/1" "$HO_SLOT"
HO_SLOT=""; ho_slot_take; assert_eq "#251: and a second one" "$PWD/slots/2" "$HO_SLOT"
HO_SLOT=""; out=$(ho_slot_take; echo "place: $HO_SLOT")
assert_contains "#251: the third waits" "$out" "waiting for a free place"
assert_contains "#251: and in the end runs all the same" "$out" "going on"
# The owner of a place ended without giving it back.
sh -c 'echo $$' > "$PWD/slots/1/pid"
HO_SLOT=""; ho_slot_take; assert_eq "#251: a place of an ended run is free again" "$PWD/slots/1" "$HO_SLOT"
# Review of PR #280: a runner that saw the ended owner a moment ago looks again before it removes.
ho_slot_reclaim "$PWD/slots/1"; assert_eq "#251: a place taken in between stays" "$$" "$(cat slots/1/pid)"
mkdir slots/reclaim; sh -c 'echo $$' > slots/2/pid; ho_slot_reclaim "$PWD/slots/2"
assert_eq "#251: only one runner at a time gives up a place" yes "$([ -e slots/2 ] && echo yes || echo no)"
rmdir slots/reclaim; echo "$$" > slots/2/pid
ho_slot_free; assert_eq "#251: a place is given back" no "$([ -e slots/1 ] && echo yes || echo no)"
load=40; assert_contains "#251: a high load waits" "$(ho_slot_take)" "waiting"
load=3 mem=10; assert_contains "#251: little free memory waits" "$(ho_slot_take)" "waiting"
load="" mem=""; ho_slot_take; assert_eq "#251: a system without these numbers does not wait for them" "$PWD/slots/1" "$HO_SLOT"
ho_slot_free
# Named files only, with the real runner on a copy that holds two small tests.
mkdir -p p/tests; cp "$HO_TESTS_DIR/run.sh" "$HO_TESTS_DIR/slot.sh" "$HO_TESTS_DIR/lib.sh" p/tests/; cp -R "$HO_TESTS_DIR/fake-bin" p/tests/
echo 'ok "one"' > p/tests/t_one.sh; echo 'ok "two"' > p/tests/t_two.sh
run() { env -u HO_TEST_SCRUBBED HO_TEST_WAIT=0 bash p/tests/run.sh "$@" 2>&1; }
out=$(run t_two.sh) || true
assert_contains "#251: a named file runs" "$out" "--- t_two.sh"
assert_eq "#251: and no other" 0 "$(printf '%s\n' "$out" | grep -c 't_one' || true)"
rc=0; out=$(run t_none.sh) || rc=$?
assert_eq "#251: an unknown name fails" 1 "$rc"
assert_contains "#251: with no name every file runs" "$(run | tr '\n' ' ')" "PASS=2  FAIL=0"
# The locales: a test file runs under C, or under each locale that it names.
printf '# Locales: C en_US.UTF-8\nok "lang $LANG"\n' > p/tests/t_two.sh
out=$(run) || true
assert_eq "#325: a file runs under C, one with a list under each of them" "t_one.sh t_two.sh t_two.sh (en_US.UTF-8)" "$(printf '%s\n' "$out" | sed -n 's/^--- //p' | tr '\n' ' ' | sed 's/ $//')"
assert_contains "#325: the file gets that locale" "$out" "lang en_US.UTF-8"
assert_eq "#325: HO_TEST_LANG runs every file once, under that one" "t_one.sh (en_US.UTF-8) t_two.sh (en_US.UTF-8)" \
  "$(HO_TEST_LANG=en_US.UTF-8 run | sed -n 's/^--- //p' | tr '\n' ' ' | sed 's/ $//')"
rc=0; out=$(HO_TEST_LANG=xx_XX.UTF-8 run t_one.sh) || rc=$?
assert_eq "#325: a locale that the system does not have fails" 1 "$rc"
assert_contains "#325: and is named" "$out" "does not have the locale xx_XX.UTF-8"
