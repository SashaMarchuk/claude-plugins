: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_pickup_cut.sh}"
# #335: a tick that died between the claim of a ticket and its record left the ticket in progress with no
# work, for ever. The next tick goes on with a claim whose readiness check had passed, and blocks any other.
RUN_STEPS='["execute"]'
RUN_CONFIG_EDIT='.limits.workers = 9'
. "$HO_TESTS_DIR/run-setup.sh"
add() { (cd "$proj" && "$h" tickets add "$1" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p'); }
state() { (cd "$proj" && "$h" tickets show "$1") | sed -n '1s/^### Ticket [0-9]* (state: \(.*\))$/\1/p'; }
mark="$run/intake/pickup"
assert_eq "a claim that is complete leaves no mark" "" "$(ls "$mark" 2>/dev/null)"

# ---- cut off in the readiness check: a real tick, killed while the judge runs ----
t2=$(add "Cut in the judge")
cp "$base/bin/claude" "$base/claude.keep"
cat > "$base/bin/claude" <<SH
#!/bin/bash
for a in "\$@"; do [ "\$a" != -p ] || { : > "$base/judging"; i=0; while [ ! -e "$base/judge-go" ] && [ "\$i" -lt 600 ]; do sleep 0.1; i=\$((i + 1)); done; exit 1; }; done
exec "$base/claude.keep" "\$@"
SH
touch -t 200001010000 "$run/intake/poll.json"
HO_ACTOR=engine "$h" run tick "$run" > "$base/cut.out" 2>&1 & cut=$!
i=0; while [ ! -e "$base/judging" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
ip=$(awk '{ print $3 }' "$mark/$t2" 2>/dev/null)
assert_eq "setup: the ticket is in progress and has no record" "in-progress no" "$(state "$t2") $([ -e "$run/orch/$t2.json" ] && echo yes || echo no)"
ho_test_kill -KILL "$cut"; wait "$cut" 2>/dev/null || true
out=$(tick)
assert_eq "#335: while the intake of the ended tick still works, its ticket is left alone" "in-progress" "$(state "$t2")"
ho_test_kill -KILL "$ip"; : > "$base/judge-go"
i=0; while ps -p "$ip" >/dev/null 2>&1 && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
mv "$base/claude.keep" "$base/bin/claude"
out=$(tick)
assert_contains "#335: a pickup cut off in its readiness check is blocked" "$out" "blocked $t2 the harness was cut off while it checked"
assert_eq "#335: also on the ticket, and the mark is gone" "blocked no" "$(state "$t2") $([ -e "$mark/$t2" ] && echo yes || echo no)"
assert_contains "#335: with the reason in a comment" "$(cd "$proj" && "$h" tickets show "$t2")" "cut off while it checked the ticket's readiness"
(cd "$proj" && "$h" tickets unblock "$t2" >/dev/null 2>&1)
out=$(tick)
assert_contains "#335: a person's ready label starts it" "$out" "launched $t2 execute"

# cut <ticket> <claimed|ready>: the state a tick leaves that died after the claim.
cut() { (cd "$proj" && "$h" tickets claim "$1" >/dev/null 2>&1); mkdir -p "$mark"; printf '%s 0 999999 gone\n' "$2" > "$mark/$1"; }

# ---- cut off after the verdict ----
t3=$(add "Cut before the worktree"); cut "$t3" ready
t4=$(add "Cut in the worktree"); cut "$t4" ready
mkdir -p "$run/worktrees/t$t4"; printf 'half\n' > "$run/worktrees/t$t4/README.txt"
t5=$(add "Cut after the worktree"); cut "$t5" ready
git -C "$proj" worktree add -q --no-track -b "harness/$(basename "$run")/t$t5" "$run/worktrees/t$t5" "$(jq -r .branch "$run/integration.json")"
t6=$(add "Blocked by a person"); cut "$t6" ready; printf 'Reason: wait.\nNext: wait.\n' > "$base/why.md"; (cd "$proj" && "$h" tickets block "$t6" "$base/why.md" >/dev/null 2>&1)
out=$(tick)
for x in "$t3" "$t4" "$t5"; do
  assert_contains "#335: a claim cut off after the verdict goes on ($(rec "$x" .title))" "$out" "launched $x execute"
  assert_eq "#335: its worktree is whole, and its mark is gone ($x)" "base  no" "$(cat "$(rec "$x" .worktree)/README.txt") $(git -C "$(rec "$x" .worktree)" status --porcelain) $([ -e "$mark/$x" ] && echo yes || echo no)"
done
assert_eq "#335: a ticket that a person blocked since stays blocked" "blocked no" "$(state "$t6") $([ -e "$mark/$t6" ] || [ -e "$run/orch/$t6.json" ] && echo yes || echo no)"

# ---- a claim that fails each time ----
t7=$(add "No worktree")
mv "$run/worktrees" "$base/worktrees.keep"; : > "$run/worktrees"
out=$(tick)
assert_contains "setup: the claim fails" "$out" "error $t7 claim"
out=$(tick); out=$(tick)
assert_eq "#335: it is tried again at the next ticks" "in-progress" "$(state "$t7")"
out=$(tick)
assert_contains "#335: after three failures the ticket blocks" "$out" "blocked $t7 its worktree and record could not be made at 3 tries"
rm -f "$run/worktrees"; mv "$base/worktrees.keep" "$run/worktrees"
(cd "$proj" && "$h" tickets unblock "$t7" >/dev/null 2>&1)
out=$(tick)
assert_contains "#335: and the ready label starts it once the fault is gone" "$out" "launched $t7 execute"

# ---- a hard stop ended the run while its only ticket was in the readiness check ----
mv "$run/orch" "$base/orch.keep"; mkdir -p "$run/orch"
ended() { HO_PROJECT_DIR="$proj" bash -c 'set -euo pipefail; HO_ROOT=$1; . "$1/lib/common.sh"; for l in "$1"/lib/*.sh; do . "$l"; done; ho_orch_stop_ended' x "$HO_PLUGIN_ROOT" 2>/dev/null || true; }
cp "$run/ledger.jsonl" "$base/ledger.keep"
printf '{"kind": "run-end", "reason": "stop"}\n' >> "$run/ledger.jsonl"
assert_eq "setup: with no record and no mark the ended run has nothing to resume" "" "$(ended)"
printf 'claimed 0 999999 gone\n' > "$mark/$t3"
assert_eq "#335: a run that a stop ended with only a cut-off pickup can be resumed" "$(basename "$run")" "$(basename "$(ended)")"
rm -rf "$run/orch"; mv "$base/orch.keep" "$run/orch"; cp "$base/ledger.keep" "$run/ledger.jsonl"; rm -f "$mark/$t3"
