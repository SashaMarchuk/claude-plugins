: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_remarks_human.sh}"
# home#460: "passed with remarks" under a profile that gives remarks to a person. The ticket goes to
# needs-review once; the ready label starts a corrective round, and the new commit can pass and merge.
# The run keeps the profile, external_review and the always-a-human paths it started with.
RUN_STEPS='["execute"]'
RUN_CONFIG_EDIT='.limits.workers = 2 | .autonomy = {always_human_paths: ["secret/*"], profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "human", allow_zero_tests: true, corrective_rounds: 0}}'
. "$HO_TESTS_DIR/run-setup.sh"
# The gate leaves a process behind, as a test server would.
jq --arg c "sleep 300 & echo \$! > '$base/left.pid'; test -f README.txt" '.gate.list.t.command = $c' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
verdict() { printf '%b' "$2" | HO_SESSION_NAME=$1 HO_SESSION_ID=$(sid_of "$1") "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null; }
assert_eq "the run keeps its merge settings in a file of its own" 'react ["secret/*"]' "$(jq -r '"\(.external_review) \(.always_human_paths | tojson)"' "$run/merge-policy.json")"

# Another ticket stays at work, or the run would end with its only one.
(cd "$proj" && "$h" tickets add "Another one" "$base/body.md" ready >/dev/null 2>&1); tick >/dev/null
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
v=$(rec "$t" .validator); first=$(rec "$t" .sha)
verdict "$v" 'passed with remarks\nRisk: safe\n1. a full stop is missing.\n'
out=$(tick)
assert_eq "setup: the remarks hand the ticket to a person" "done yes" "$(rec "$t" .phase) $([ -e "$run/verify/t$t.handed" ] && echo yes || echo no)"
# The person's ready label, as it is set on a local ticket: in its file.
tf=$(find "$proj/.harness" -name "$t-*.md" -path '*tickets*' | head -n 1)
assert_contains "setup: the ticket waits in needs-review" "$(grep '^status:' "$tf")" needs-review
sed 's/^status: .*/status: ready/' "$tf" > "$base/tf" && cat "$base/tf" > "$tf"
out=$(tick)
assert_eq "the ready label starts a corrective round" "1 step execute" "$(ledger_n orch-corrective) $(rec "$t" '"\(.phase) \(.step)"')"
assert_contains "with the remarks as its findings" "$(cat "$run/orch/$t/findings.md" 2>/dev/null)" "a full stop is missing"
printf 'hello.\n' > "$wt/greeting.txt"; git -C "$wt" commit -qam "full stop"

# A config pulled meanwhile: no merge any more, no review wait, no always-a-human path.
jq '.autonomy.custom.merge = "never" | .autonomy.always_human_paths = [] | .external_review = "ignore"' "$c" > "$c.t" && mv "$c.t" "$c"
paths=$( . "$HO_PLUGIN_ROOT/lib/common.sh"; cd "$proj"; for l in config select files autonomy; do . "$HO_PLUGIN_ROOT/lib/$l.sh"; done; HO_RUN_DIR=$run; ho_au_always_human )
assert_eq "a dropped always-a-human path still counts in this run" "secret/*" "$paths"
pass execute
for i in 1 2 3 4; do [ "$(rec "$t" .phase)" != validate ] || [ -z "$(rec "$t" .validator)" ] || break; out=$(tick); done
v2=$(rec "$t" .validator)
[ "$v2" != "$v" ] && [ "$(rec "$t" .sha)" != "$first" ] && ok "a fresh validator judges the new commit" || bad "a fresh validator judges the new commit" "$v $v2"
verdict "$v2" 'passed\nRisk: safe\n'
for i in 1 2 3 4 5 6; do out=$(tick); [ "$(ledger_n merge-confirmed)" -eq 0 ] || [ ! -f "$run/ship/t$t.json" ] || break; done
assert_eq "the new commit merges: the hand-over is lifted" 1 "$(ledger_n merge-confirmed)"
left=$(cat "$base/left.pid" 2>/dev/null)
[ -n "$left" ] && [ -z "$(ps -o pid= -p "$left")" ] && ok "a process the gate left behind is ended" || bad "a process the gate left behind is ended" "pid ${left:-none}"
for i in 1 2 3; do tick >/dev/null; done
# With the config of today (merge never) the ticket ended as done with an open PR.
[ "$(rec "$t" .phase)" != done ] || [ -n "$(jq -r '.merged // ""' "$run/ship/t$t.json")" ] && ok "the run keeps the profile it started with" \
  || bad "the run keeps the profile it started with" "done with no merge"
