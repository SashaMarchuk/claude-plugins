# Issue #251: a free place for one test file. Test suites and live runs share the machine: several
# suites at once once pushed the load to 81, and a live run could no longer reach its terminal.
# At most two test files run at a time over all suites of this user, and none starts while the
# one-minute load is 25 or more or less than 20% of the memory is free. A value that this system
# does not give is no reason to wait. After HO_SLOT_MAX seconds the file runs anyway, with a line
# that says so: a busy machine delays a suite and never skips a test.
HO_SLOT_DIR=${HO_SLOT_DIR:-/tmp/harness-test-slots.$(id -u)}
HO_SLOT_MAX=${HO_SLOT_MAX:-1800}
HO_SLOT=""

ho_slot_load() { sysctl -n vm.loadavg 2>/dev/null | awk '{ print int($2) }' || true; }
ho_slot_mem() { memory_pressure -Q 2>/dev/null | awk '/free percentage/ { print int($NF) }' || true; }

# ho_slot_calm: 0 when the machine has room for one more test file.
ho_slot_calm() {
  local l m
  l=$(ho_slot_load); m=$(ho_slot_mem)
  [ "${l:-0}" -lt 25 ] && [ "${m:-100}" -ge 20 ]
}

# ho_slot_try: take one of the two places. A place whose owner has ended is given up.
ho_slot_try() {
  local i d p
  for i in 1 2; do
    d="$HO_SLOT_DIR/$i"
    if mkdir "$d" 2>/dev/null; then echo "$$" > "$d/pid"; HO_SLOT=$d; return 0; fi
    p=$(cat "$d/pid" 2>/dev/null) || p=""
    if [ -n "$p" ]; then ps -p "$p" > /dev/null 2>&1 || rm -rf "$d"
    elif [ -n "$(find "$d" -prune -mmin +1 2>/dev/null)" ]; then rm -rf "$d"; fi
  done
  return 1
}

ho_slot_take() {
  local t0=$SECONDS said=""
  [ "${HO_TEST_WAIT:-1}" != 0 ] || return 0
  mkdir -m 700 "$HO_SLOT_DIR" 2>/dev/null || true; [ -d "$HO_SLOT_DIR" ] && [ -O "$HO_SLOT_DIR" ] || return 0
  until ho_slot_calm && ho_slot_try; do
    [ $((SECONDS - t0)) -lt "$HO_SLOT_MAX" ] || { echo "runner: no free place after $HO_SLOT_MAX s; going on"; return 0; }
    [ -n "$said" ] || { said=1; echo "runner: waiting for a free place (two test files at a time, load under 25, 20% memory free)"; }
    sleep 1
  done
}

ho_slot_free() { [ -z "$HO_SLOT" ] || rm -rf "$HO_SLOT"; HO_SLOT=""; }
