: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_merge_job.sh}"
# home#401 (finding 23 of the Codex run of 26.12): the merge and its gate run as a job of their own,
# so a long gate holds no other lane. The gate here waits for a file, never for a time.
export HO_ORCH_MERGE_INLINE=1
RUN_STEPS='["execute"]'
RUN_CONFIG_EDIT='.limits.workers = 2 | .autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 0}}'
. "$HO_TESTS_DIR/run-setup.sh"
jq --arg c "touch '$base/gate-on'; while [ ! -e '$base/go' ]; do sleep 0.1; done; rm -f '$base/gate-on'; test -f README.txt" '.gate.list.t.command = $c' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
tip() { jq -r .tip "$run/integration.json"; }
branch_at() { git -C "$proj" rev-parse "refs/heads/$(jq -r .branch "$run/integration.json")"; }
# work <ticket> <file>: the ticket's execution step makes that file and passes; then its verdict.
work() {
  local w; w=$(rec "$1" .worktree)
  printf 'hello\n' > "$w/$2"; git -C "$w" add "$2" && git -C "$w" commit -qm "add $2"
  printf 'pass\ndone\n' > "$run/orch/$1/execute.result"
  out=$(tick)
  printf 'passed\nRisk: safe\n' | HO_SESSION_NAME=v$1 HO_SESSION_ID=$(sid_of "v$1") "$h" loop "$run" verdict "t$1" --sha "$(rec "$1" .sha)" >/dev/null
}
until_file() { local i=0; while [ ! -e "$1" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done; [ -e "$1" ]; }

work "$t" greeting.txt
# home#460: the check whether the profile merges fails. Before, that read as "the profile does not merge",
# and the validated ticket ended as done with no merge.
aj="$run/autonomy.json"; [ -f "$aj" ] || bad "test setup: the run's autonomy file" "$(ls "$run")"
cp "$aj" "$base/autonomy.keep"; printf 'broken\n' > "$aj"
out=$(tick); [ "$(rec "$t" .phase)" != merge ] || out=$(tick)
assert_eq "home#460: a merge check that fails blocks the ticket and does not end it" blocked "$(rec "$t" .phase)"
cp "$base/autonomy.keep" "$aj"
jq '.phase = "merge" | del(.why)' "$run/orch/$t.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t.json"
(cd "$proj" && "$h" tickets unblock "$t" && "$h" tickets claim "$t") >/dev/null 2>&1
before=$(tip)
out=$(tick)
assert_contains "finding 23: a gate that runs on leaves the tick" "$out" "merging $t t$t"
until_file "$base/gate-on" && ok "finding 23: the gate runs" || bad "finding 23: the gate runs" "no gate"
assert_eq "finding 23: the merge is not confirmed yet" "$before" "$(tip)"
# Added only now, so that its lane starts while the merge is not confirmed.
t2=$(cd "$proj" && "$h" tickets add "Add a farewell" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
# The gate's code names the unconfirmed merge as the confirmed tip: the new lane must not take it.
cp "$run/integration.json" "$base/integration.keep"
jq --arg s "$(branch_at)" '.tip = $s' "$run/integration.json" > "$base/i.json" && cp "$base/i.json" "$run/integration.json"
second=$(tick)
cp "$base/integration.keep" "$run/integration.json"
assert_contains "finding 23: another ticket starts while the gate runs" "$second" "launched $t2 execute"
[ "$(branch_at)" != "$before" ] && ok "finding 23: the branch holds the unconfirmed merge meanwhile" || bad "finding 23: the branch holds the unconfirmed merge meanwhile" "it does not"
assert_eq "finding 23: the new lane starts from the confirmed commit" "$before" "$(rec "$t2" .base_sha)"
assert_eq "finding 23: one job for the merge, whatever the number of ticks" 1 "$(awk 'NF' "$run/orch/$t/merge.pid" | wc -l | tr -d ' ')"
# The gate runs code of the ticket: a result file it writes itself is no result.
# Nor are a PID file that names an ended process and a ledger line of its own.
cp "$run/orch/$t/merge.pid" "$base/real.pid"
sleep 0 & dead=$!; wait "$dead"
cp "$run/ledger.jsonl" "$base/ledger.keep"
echo 0 > "$run/orch/$t/merge.rc"; printf '%s x\n' "$dead" > "$run/orch/$t/merge.pid"
jq -cn --arg l "t$t" --arg s "$(rec "$t" .sha)" '{kind: "merge-confirmed", lane: $l, sha: $s}' >> "$run/ledger.jsonl"
out=$(tick)
assert_contains "PR #253 security review: a result file written while the gate runs is not taken" "$out" "merging $t t$t"
assert_eq "PR #253 security review: the ticket does not go on to ship" merge "$(rec "$t" .phase)"
rm -f "$run/orch/$t/merge.rc"; cp "$base/real.pid" "$run/orch/$t/merge.pid"; cp "$base/ledger.keep" "$run/ledger.jsonl"
# Nor is a ticket record that says the merge is behind it.
for ph in ship wait-merge; do
  jq --arg p "$ph" '.phase = $p | del(.merge_job)' "$run/orch/$t.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t.json"
  out=$(tick)
  assert_contains "PR #253 security review: a record set to $ph while the gate runs is put back" "$out" "merging $t t$t"
  assert_eq "PR #253 security review: nothing is pushed ($ph)" "" "$(ls "$run"/ship/t$t.json 2>/dev/null || true)"
done
: > "$base/go"
until_file "$run/orch/$t/merge.rc" || true
assert_eq "finding 23: the wait ends when the job has ended" due "$("$h" run wait "$run" 60)"
out=$(tick)
assert_contains "finding 23: the next tick takes the result" "$out" "merged $t t$t"
[ "$(tip)" != "$before" ] && ok "finding 23: the merge is confirmed" || bad "finding 23: the merge is confirmed" "the tip did not move"

# A hard stop ends the job by its PID; the merge is undone.
rm -f "$base/go" "$base/gate-on"
work "$t2" farewell.txt
confirmed=$(tip)
out=$(tick)
assert_contains "finding 23: the second lane merges in a job too" "$out" "merging $t2 t$t2"
until_file "$base/gate-on" || true
jp=$(cut -d' ' -f1 "$run/orch/$t2/merge.pid")
"$h" run stop "$run" --type hard:now >/dev/null 2>&1 || true
until_file "$run/orch/$t2/merge.rc" || true
assert_eq "finding 23: a hard stop ends the merge job (exit 75)" 75 "$(cat "$run/orch/$t2/merge.rc" 2>/dev/null)"
wait_pids_gone "$jp"
assert_eq "finding 23: its process is gone" "" "$(ps -o pid= -p "$jp" 2>/dev/null)"
assert_eq "finding 23: the unconfirmed merge is undone" "$confirmed" "$(branch_at)"

# A success code with no confirmed merge behind it blocks the ticket.
"$h" run resume "$run" >/dev/null 2>&1 || true
jq '.phase = "merge" | .merge_job = "1"' "$run/orch/$t2.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t2.json"
# Its process has ended and nobody reaped it (review of PR #253): that is an ended job.
perl -e 'my $p = fork; exit 0 unless $p; $| = 1; print "$p\n"; sleep 40' > "$base/zombie" &
i=0; while [ ! -s "$base/zombie" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
z=$(cat "$base/zombie")
i=0; while ! ps -o stat= -p "$z" | grep -q Z && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
printf '%s %s\n' "$z" "$(LC_ALL=C TZ=UTC ps -o lstart= -p "$z" | sed 's/^ *//; s/ *$//')" > "$run/orch/$t2/merge.pid"
echo 0 > "$run/orch/$t2/merge.rc"
out=$(tick)
assert_eq "PR #253 review: a job that ended and was not reaped is not still merging" "" "$(printf '%s\n' "$out" | grep "merging $t2" || true)"
assert_eq "PR #253 security review: a success with no confirmed merge is refused" 1 "$(ledger_n merge-job-unconfirmed)"
assert_eq "PR #253 security review: the ticket does not ship" "" "$(printf '%s\n' "$out" | grep "merged $t2" || true)"
# With no job left, a record that says "ship" without a confirmed merge does not ship either.
jq '.phase = "ship" | del(.merge_job)' "$run/orch/$t2.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t2.json"
rm -f "$base/go"
out=$(tick)
assert_eq "PR #253 security review: ship without a confirmed merge goes back to the merge" "" "$(printf '%s\n' "$out" | grep "pushed $t2" || true)"
assert_eq "PR #253 security review: and nothing is pushed" "" "$(ls "$run"/ship/t$t2.json 2>/dev/null || true)"
: > "$base/go"
