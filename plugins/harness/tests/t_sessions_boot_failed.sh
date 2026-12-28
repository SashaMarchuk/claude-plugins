: "${HO_TESTS_DIR:?start this file with tests/run.sh t_sessions_boot_failed.sh}"
# claude-plugins#291: a launch whose launcher has recorded its end (every model failed to start)
# still waited for the whole boot time, and the tick or the restart that called it waited too. Now the
# launch ends with the launcher. Shown with no real time: once the end is recorded, a clock that is
# read many more times jumps past the boot time and leaves a mark.
. "$HO_TESTS_DIR/sessions-setup.sh"
jq '.session.boot_timeout_seconds = 600' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
real_date=$(command -v date)
mkdir -p "$base/clock"
cat > "$base/clock/date" <<SH
#!/bin/bash
if [ "\${1-}" = +%s ] && [ -e "$run/sessions/f1.failed" ]; then
  printf x >> "$base/reads"
  if [ "\$(wc -c < "$base/reads")" -gt 40 ]; then : > "$base/jumped"; echo \$(( \$("$real_date" +%s) + 1000000 )); exit 0; fi
fi
exec "$real_date" "\$@"
SH
chmod +x "$base/clock/date"
rc=0; PATH="$base/clock:$PATH" HO_FAKE_CLAUDE_FAIL_MODEL=m-only launch f1 --model m-only >/dev/null 2>&1 || rc=$?
assert_eq "#291: a launch whose every model failed is a failed boot" "69 boot-failed" "$rc $(rec f1 .status)"
assert_eq "#291: it ends with its launcher, not with the boot time" no "$([ -e "$base/jumped" ] && echo yes || echo no)"
assert_eq "#291: its launcher can start nothing later" yes "$([ -e "$run/sessions/f1.closing" ] && echo yes || echo no)"
assert_eq "#291: its worker slot is free again" no "$([ -e "$run/slots/worker/f1.json" ] && echo yes || echo no)"
