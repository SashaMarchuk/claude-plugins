: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_ship_again.sh}"
# Issue #243: a commit judged after the push. The ship step pushed once: with a ship record in place
# the new judged commit stayed local, the record named the old one, and the merge was held as a moved
# head although a fresh validator had passed the lane. Now the engine pushes the judged commit to the
# same PR when it holds the PR's head; a head it does not hold is still for a person.
RUN_STEPS='["plan","execute"]'
RUN_CONFIG_EDIT='.limits.workers = 2'
. "$HO_TESTS_DIR/run-setup.sh"
pf="$HO_FAKE_GH_DIR/prs/1.json"
merges() { grep -c '^pr	merge' "$HO_FAKE_GH_DIR/calls.log" || true; }
work() { # the sessions' part, until the ticket waits for its merge or leaves the work
  local i s v vs
  for i in $(seq 1 20); do
    for s in plan execute; do
      if [ "$(rec "$t" '"\(.phase) \(.step)"')" = "step $s" ] && [ -n "$(rec "$t" '.session // ""')" ] && [ ! -f "$run/orch/$t/$s.result" ]; then
        [ "$s" = plan ] || { printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt; git -C "$wt" commit -qm greeting; }
        pass "$s"
      fi
    done
    v=$(rec "$t" '.validator // ""')
    if [ -n "$v" ] && [ ! -f "$run/verdicts/t$t/$(rec "$t" .sha).json" ]; then
      vs=$(sid_of "$v")
      HO_SESSION_NAME=$v HO_SESSION_ID=$vs "$h" verify "$run" tests "t$t" --total 1 --passed 1 --failed 0 --skipped 0 >/dev/null
      printf 'passed\nRisk: safe\nok\n' | HO_SESSION_NAME=$v HO_SESSION_ID=$vs "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
    fi
    out=$(tick)
    case $(rec "$t" .phase) in wait-merge | done | blocked) break ;; esac
  done
}
# again: a person sets the ticket ready (needs-review has no verb to ready, so over blocked).
printf 'back to work\n' > "$base/why.md"
again() { (cd "$proj" && "$h" tickets block "$t" "$base/why.md" && "$h" tickets unblock "$t") >/dev/null 2>&1; out=$(tick); work; }
work
sha1=$(rec "$t" .sha); branch=$(jq -r .branch "$run/ship/t$t.json")
remote_head() { git -C "$base/remote.git" rev-parse "refs/heads/$branch"; }
assert_eq "#243 setup: the PR is open at the judged commit" "wait-merge $sha1" "$(rec "$t" .phase) $(remote_head)"

# A second ticket stays at work, so the run does not end while the first one waits for a person.
(cd "$proj" && "$h" tickets add "Another one" "$base/body.md" ready >/dev/null 2>&1); tick >/dev/null
# Somebody pushes a commit to the PR: held, as before (H-055).
git clone -q "$base/remote.git" "$base/x" 2>/dev/null; git -C "$base/x" checkout -q "$branch"
printf 'late\n' > "$base/x/late.txt"; git -C "$base/x" add late.txt; git -C "$base/x" commit -qm late; git -C "$base/x" push -q origin "$branch"
late=$(remote_head)
jq '.statusCheckRollup = [{name: "ci", conclusion: "SUCCESS"}]' "$pf" > "$pf.t" && mv "$pf.t" "$pf"
out=$(tick)
assert_contains "H-055: a moved head is held for a person" "$out" "a new verdict is needed"

# The lane gets a fix without that commit, and a new verdict. The engine never pushes over it.
printf 'hello there\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam fix
again
assert_eq "#243: a judged commit that does not hold the PR head is not pushed" "$late" "$(remote_head)"
assert_eq "#243: a fresh verdict judged the fix" no "$([ "$(rec "$t" .sha)" = "$sha1" ] && echo yes || echo no)"
assert_eq "#243: the ticket waits for a person" done "$(rec "$t" .phase)"
assert_contains "#243: the reason names the head" "$(rec "$t" .why)" "the head of PR #1 is $late, which the judged commit"
n=$(ledger_n orch-ticket-left); tick >/dev/null; tick >/dev/null
assert_eq "#243: and it is no loop" "$n $late" "$(ledger_n orch-ticket-left) $(remote_head)"

# The person brings the commit into the lane. A fresh verdict covers all of it: the engine pushes the
# judged commit to the same PR and merges it with no person.
git -C "$wt" fetch -q "$base/remote.git" "$branch" && git -C "$wt" merge -q --no-edit FETCH_HEAD
again
for i in 1 2 3; do [ "$(rec "$t" .phase)" != done ] || break; tick >/dev/null; done
sha3=$(rec "$t" .sha)
assert_eq "#243: the ship record names the newly judged commit" "$sha3" "$(jq -r .sha "$run/ship/t$t.json")"
assert_eq "#243: the same PR has it as its head" "$sha3 1" "$(remote_head) $(jq -r .pr "$run/ship/t$t.json")"
assert_contains "#243: the PR body shows it" "$(jq -r .body "$pf")" "${sha3:0:7}"
assert_eq "#243: the engine merges it" "1 1" "$(merges) $(ledger_n ship-ticket-done)"
