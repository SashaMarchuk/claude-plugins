: "${HO_TESTS_DIR:?start this file with tests/run.sh t_terminal_late.sh}"
# claude-plugins#291: on a busy Mac iTerm2 answered after 13 to 49 s. The engine stopped the open after
# 10 s and counted a failed launch. A late answer is a wait now: the open has a limit of its own
# (terminal.open_timeout_seconds). It first asks iTerm2 with a call that changes nothing; with no answer
# nothing is opened, no attempt is counted, and the next try opens exactly one tab.
. "$HO_TESTS_DIR/sessions-setup.sh"
pcfg="$proj/.harness/config.json"
set_open() { jq --argjson n "$1" '.terminal = {app: "iterm2", call_timeout_seconds: 1, open_timeout_seconds: $n}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"; }
count() { jq -c --arg k "$1" 'select(.kind == $k)' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
actions() { jq -c --arg k "$1" 'select(.kind == $k and .title == "the terminal app does not answer")' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
opens() { calls | grep -c '^osascript open' || true; }
real_osa=$(command -v osascript)
mkdir -p "$base/late"
# "away": no answer at all, until the engine stops the call. "slow": every answer comes after the
# limit of an ordinary call.
cat > "$base/late/osascript" <<SH
#!/bin/bash
[ ! -e "$base/away" ] || exec sleep 600
[ ! -e "$base/slow" ] || sleep 2
exec "$real_osa" "\$@"
SH
chmod +x "$base/late/osascript"
export PATH="$base/late:$PATH"

# ---- no answer: a wait ----
set_open 1
: > "$base/away"
for i in 1 2; do
  rc=0; launch w1 >/dev/null 2>"$base/err" || rc=$?
  assert_eq "#291: with no answer from the terminal the launch waits (try $i)" 76 "$rc"
done
assert_contains "#291: the reason is said" "$(cat "$base/err")" "nothing was opened"
assert_eq "#291: nothing was opened" 0 "$(opens)"
assert_eq "#291: no failed launch is recorded" "0 2" "$(count session-launch-failed) $(count session-launch-waits)"
assert_eq "#291: no record and no worker slot stay behind" "no no" \
  "$([ -e "$run/sessions/w1.json" ] && echo yes || echo no) $([ -e "$run/slots/worker/w1.json" ] && echo yes || echo no)"
assert_eq "#291: one owner action, however many tries" 1 "$(actions owner-action)"

# ---- a late answer: the same launch goes through, once ----
rm -f "$base/away"; : > "$base/slow"
set_open 120
rc=0; launch w1 >/dev/null 2>"$base/err" || rc=$?
assert_eq "#291: a late answer opens the session" "0 running" "$rc $(rec w1 .status)"
assert_eq "#291: exactly one tab, in one window" "1 1" "$(opens) $(wc -l < "$HO_FAKE_TERM_DIR/windows" | tr -d ' ')"
assert_eq "#291: the owner action is resolved" 1 "$(actions owner-action-resolved)"
rm -f "$base/slow"
