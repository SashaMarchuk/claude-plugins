: "${HO_TESTS_DIR:?start this file with tests/run.sh t_ship_tickets_source.sh}"
# H-027 (task 3.2 of harness-1-0-x): ship, verify and the run-end check read the tracker set in
# config, not only HO_TICKETS_SOURCE / HO_TICKETS_REPO. A local bare remote and the fake gh;
# nothing reaches GitHub.
. "$HO_TESTS_DIR/ship-setup.sh"
unset HO_TICKETS_SOURCE HO_TICKETS_REPO
gh_cfg='{"tickets": {"source": "github", "repo": "fake/repo"}}'

# ---- the PR of a config-only GitHub project links and closes its issue --------------------------
mkrun draft-pr "$gh_cfg"
t=$(issue "fix the export")
assert_eq "H-027: the push succeeds with config github" 0 "$(ship_rc push "$lane" --ticket "$t" --title "Fix the export")"
pass_ok
assert_eq "H-027: the PR opens with config github" 0 "$(ship_rc pr "$lane")"
pr=$(jq -r .pr "$run/ship/$lane.json")
assert_contains "H-027 (S8-07): the PR body closes the GitHub issue, with no variable set" "$(prf "$pr" .body)" "Closes #$t"
assert_contains "H-027: gh gets the configured repo" "$(grep '^pr	create' "$HO_FAKE_GH_DIR/calls.log" || true)" "--repo	fake/repo"
rc=0; "$h" verify "$run" reviews "$lane" >/dev/null 2>&1 || rc=$?
assert_contains "H-027: verify reviews asks gh with the configured repo" "$(grep '^pr	view' "$HO_FAKE_GH_DIR/calls.log" | tail -n 1)" "--repo	fake/repo"

# ---- the run-end check reads GitHub issues, not a missing local folder -------------------------
r=$("$h" run new --workers 5)
printf 'b\n' > "$base/done.md"
"$h" tickets add "already done" "$base/done.md" done >/dev/null
rc=0; o=$("$h" lifecycle "$r" check 2>"$base/check.err") || rc=$?
assert_eq "H-027: the run-end check does not look for a local ticket folder" "" \
  "$(grep 'ticket folder' "$base/check.err" || true)"
assert_eq "H-079 (H-027): the in-progress GitHub issue keeps the run working (not unknown)" "work" "$(printf '%s\n' "$o" | head -n 1)"
