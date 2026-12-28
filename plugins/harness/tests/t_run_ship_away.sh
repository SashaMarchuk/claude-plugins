: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_ship_away.sh}"
# Issue #287: the network goes away when a ticket ships. In the Codex run a push failed after the
# verdict had passed, and the ticket was blocked for a person. Now it waits and the next tick tries
# again; one owner action comes only after a while. A push that git refuses blocks at once.
RUN_STEPS='["plan","execute"]'
. "$HO_TESTS_DIR/run-setup.sh"
export HO_ORCH_REMOTE_WAITS=3
actions() { jq -c --arg k "$1" 'select(.kind == $k and (.title | contains("git remote cannot be reached")))' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
work() { # the sessions' part, until the tick prints a ship line for the ticket or it leaves the work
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
      mv "$base/remote.git" "$base/away.git" # the network goes away after the verdict
    fi
    out=$(tick)
    case $(rec "$t" .phase) in ship | wait-merge | done | blocked) break ;; esac
  done
}
work
assert_contains "#287: a push with the remote away waits" "$out" "wait $t ship-push remote-away"
assert_eq "#287: the ticket stays in its ship phase" ship "$(rec "$t" .phase)"
out=$(tick)
assert_contains "#287: the next tick tries again" "$out" "wait $t ship-push remote-away"
assert_eq "#287: no owner action yet, and one line in the ledger" "0 1" "$(actions owner-action) $(ledger_n ship-remote-away)"
tick >/dev/null; tick >/dev/null
assert_eq "#287: a remote that stays away gives one owner action" 1 "$(actions owner-action)"

# A refusal is no wait. The remote answers again and does not take the branch.
mv "$base/away.git" "$base/remote.git"
printf '#!/bin/sh\nexit 1\n' > "$base/remote.git/hooks/pre-receive"; chmod +x "$base/remote.git/hooks/pre-receive"
out=$(tick)
assert_contains "#287: a push that git refuses blocks the ticket at once" "$out" "blocked $t ship push failed (exit 70"
assert_eq "#287: the owner action is resolved, for the remote answers" 1 "$(actions owner-action-resolved)"

# The same ticket with a remote that takes the push: it ships with no person.
rm -f "$base/remote.git/hooks/pre-receive"
(cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
for i in 1 2 3 4 5; do
  v=$(rec "$t" '.validator // ""')
  [ "$(rec "$t" '.phase')" != wait-merge ] && [ "$(rec "$t" '.phase')" != done ] || break
  if [ "$(rec "$t" .phase)" = validate ] && [ -n "$v" ] && [ ! -f "$run/verdicts/t$t/$(rec "$t" .sha).json" ]; then
    vs=$(sid_of "$v")
    HO_SESSION_NAME=$v HO_SESSION_ID=$vs "$h" verify "$run" tests "t$t" --total 1 --passed 1 --failed 0 --skipped 0 >/dev/null
    printf 'passed\nRisk: safe\nok\n' | HO_SESSION_NAME=$v HO_SESSION_ID=$vs "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
  fi
  tick >/dev/null
done
assert_eq "#287: once the remote takes the push, the PR is open at the judged commit" "$(rec "$t" .sha) 1" \
  "$(git -C "$base/remote.git" rev-parse -q --verify "refs/heads/$(jq -r '.branch // "none"' "$run/ship/t$t.json" 2>/dev/null)" 2>/dev/null || echo none) $(jq -r '.pr // "none"' "$run/ship/t$t.json" 2>/dev/null)"

# The network goes away while only the text of the PR is left to update: these ticks count too.
jq '.phase = "ship"' "$run/orch/$t.json" > "$base/r" && cp "$base/r" "$run/orch/$t.json"
jq '.body_due = true' "$run/ship/t$t.json" > "$base/r" && cp "$base/r" "$run/ship/t$t.json"
n=$(actions owner-action)
mv "$base/remote.git" "$base/away.git"
export HO_FAKE_GH_FAIL="pr view"
out=$(tick); tick >/dev/null; tick >/dev/null
unset HO_FAKE_GH_FAIL
mv "$base/away.git" "$base/remote.git"
assert_contains "#287: a PR text that is due waits for the remote" "$out" "wait $t ship-push remote-away"
assert_eq "#287: a remote that stays away gives its owner action there too" $((n + 1)) "$(actions owner-action)"
