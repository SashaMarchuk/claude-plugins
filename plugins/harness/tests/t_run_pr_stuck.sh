: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_pr_stuck.sh}"
# home#460: a pull request that waiting does not merge. In conflict with its base, and the engine cannot
# prove a merge: one owner action, and the ticket holds no worker place. Closed by a person: the ticket
# leaves the run for a person. Before, both tried the merge at every tick for ever and told nobody.
. "$HO_TESTS_DIR/base-merge-setup.sh"
asked() { jq -s '[.[] | select(.kind == "owner-action" and (.title | startswith("bring PR #2")))] | length' "$run/ledger.jsonl"; }
# The same file on the base: a real conflict.
git clone -q "$base/remote.git" "$base/person" 2>/dev/null
printf 'theirs\n' > "$base/person/other.txt"
git -C "$base/person" add other.txt && git -C "$base/person" commit -qm "the same file" && git -C "$base/person" push -q origin main
set_pr 2 '.mergeable = "CONFLICTING" | .mergeStateStatus = "DIRTY"'
third=$(cd "$proj" && "$h" tickets add "A third one" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
fourth=$(cd "$proj" && "$h" tickets add "A fourth one" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
out=$(tick)
assert_contains "a conflict that the engine cannot solve says so" "$out" "wait $u merge PR #2 needs its base (owner action)"
assert_eq "the ticket waits, and a person is asked" "wait-merge 1" "$(rec "$u" .phase) $(asked)"
out=$(tick); out=$(tick)
assert_eq "a person is asked once" 1 "$(asked)"
assert_eq "it holds no worker place: both free places take a ticket" "step step" "$(rec "$third" .phase) $(rec "$fourth" .phase)"
# GitHub works its state out again after a push to the base: the person is not asked a second time.
set_pr 2 '.mergeable = "UNKNOWN" | .mergeStateStatus = "UNKNOWN"'
tick >/dev/null
set_pr 2 '.mergeable = "CONFLICTING" | .mergeStateStatus = "DIRTY"'
tick >/dev/null
assert_eq "an unknown state in between does not ask again" "1 0" "$(asked) $(jq -s '[.[] | select(.kind == "owner-action-resolved" and (.title | startswith("bring PR #2")))] | length' "$run/ledger.jsonl")"
# Closed and opened again, as one does to start the checks anew: the ticket stays.
set_pr 2 '.state = "CLOSED"'; tick >/dev/null
set_pr 2 '.state = "OPEN"'; tick >/dev/null
assert_eq "a close with a reopen does not end the ticket" wait-merge "$(rec "$u" .phase)"
set_pr 2 '.state = "CLOSED"'
tick >/dev/null; out=$(tick)
assert_contains "a pull request that a person closed leaves the run's work" "$out" "needs-review $u PR #2 was closed without a merge"
assert_eq "its ticket is done for the run" done "$(rec "$u" .phase)"
