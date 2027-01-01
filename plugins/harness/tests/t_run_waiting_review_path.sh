: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_waiting_review_path.sh}"
# Issue #276, the other wait: a PR held by an always-a-human path (H-047) is in the same phase, but
# the engine tries its merge at each tick. A review bot's open thread starts the same round there.
# Under external_review ask nothing starts. A PR a person merged during a round never swallows the
# new commit in silence.
RUN_STEPS='["plan","execute"]'
RUN_CONFIG_EDIT='.autonomy.always_human_paths = ["greeting.txt"] | .external_review = "ask"'
. "$HO_TESTS_DIR/run-setup.sh"
pf="$HO_FAKE_GH_DIR/prs/1.json"
setpr() { jq "$@" "$pf" > "$pf.t" && mv "$pf.t" "$pf"; }
rounds() { jq -s '[.[] | select(.kind == "orch-corrective")] | length' "$run/ledger.jsonl"; }
work() {
  local i s v vs
  for i in $(seq 1 25); do
    for s in plan execute; do
      if [ "$(rec "$t" '"\(.phase) \(.step)"')" = "step $s" ] && [ -n "$(rec "$t" '.session // ""')" ] && [ ! -f "$run/orch/$t/$s.result" ]; then
        [ "$s" = plan ] || { printf '%s\n' "$1" > "$wt/greeting.txt"; git -C "$wt" add greeting.txt; git -C "$wt" commit -qm "greeting: $1"; }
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
work one
setpr '.statusCheckRollup = [{name: "ci", conclusion: "SUCCESS"}] | .threadNodes = [{id: "a1", isResolved: false, path: "greeting.txt", line: 1,
  comments: {nodes: [{url: "https://github.com/o/r/pull/1#d1", body: "P1: wrong word", author: {__typename: "Bot", login: "review-bot"}}]}}]'
tick >/dev/null
assert_eq "#276 setup: an always-a-human path holds the PR without human_merge" "wait-merge null" "$(rec "$t" '"\(.phase) \(.human_merge)"')"
assert_eq "#276: external_review ask starts no round" 0 "$(rounds)"
assert_contains "#276: but run status names the thread" "$("$h" run status "$run" 2>/dev/null)" "greeting.txt:1"
jq '.external_review = "react"' "$c" > "$c.t" && mv "$c.t" "$c"
tick >/dev/null
assert_eq "home#460: a config changed during the run does not change its external_review" 0 "$(rounds)"
jq '.external_review = "react"' "$run/merge-policy.json" > "$base/mp.json" && mv "$base/mp.json" "$run/merge-policy.json"
out=$(tick)
assert_contains "#276: an open thread on a PR held by a path starts a round" "$out" "corrective $t review round 1 of 3"
assert_eq "#276: the action about the findings stays open: a round that changes no file keeps the same head, and it is written once per head" 1 \
  "$("$h" run status "$run" 2>/dev/null | sed -n '/^owner actions:/,$p' | grep -c 'left findings on PR #1' || true)"
# A person merges the PR while the round runs: the fix is on no open PR, and a person is told.
gh pr merge 1 --merge >/dev/null
work two
assert_eq "#276: a PR merged during the round leaves the ticket to a person" "done" "$(rec "$t" .phase)"
assert_contains "#276: with the reason" "$(rec "$t" .why)" "PR #1 is merged"
assert_eq "#276: the ticket is not recorded as shipped" 0 "$(ledger_n ship-ticket-done)"
