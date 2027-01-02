: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_policy.sh}"
# issue #247: what the project decides once for every ticket: small choices, and packages that may run
# in an isolated environment. The text reaches workers and the validator; the values are those of the
# run's start; an entry of another shape never reaches a prompt.
RUN_STEPS='["execute"]'
RUN_CONFIG_EDIT='.flow.low_risk = "decide" | .flow.approved_packages = ["pip-audit 2.9.0: dependency audit", "evil", "x 1.0: a\nb", 7, "tool latest: any version", "eslint 9: lint", "eslint 9.x: lint", "eslint 9.1.x: lint", "eslint 9.1: lint"]'
. "$HO_TESTS_DIR/run-setup.sh"
p=$(cat "$run/orch/$t/execute.prompt.md")
assert_contains "#247: the worker may decide a small choice" "$p" "## Small choices: decide them yourself"
assert_contains "#247: a choice about access still stops" "$p" "access, permissions, credentials"
assert_contains "#247: the worker sees the approved package" "$p" "- pip-audit 2.9.0: dependency audit"
assert_eq "#247: an entry with no exact version or more than a line is left out" 1 "$(jq '.packages | length' "$run/policy.json")"
assert_eq "#247: the ledger says how many" 8 "$(jq -r 'select(.kind == "approved-packages-left-out") | .count' "$run/ledger.jsonl")"
# A value that is widened while the run works was approved by nobody.
jq '.flow.approved_packages = ["other 1.0: anything"]' "$proj/.harness/config.json" > "$base/c" && cp "$base/c" "$proj/.harness/config.json"
printf 'hello\n' > "$wt/g.txt"; git -C "$wt" add g.txt && git -C "$wt" commit -qm g
pass execute; out=$(tick)
v=$(cat "$run/orch/$t/validator.prompt.md")
assert_contains "#247: the validator knows the rule for small choices" "$v" "## Small choices of the workers"
assert_contains "#247: the validator knows the package" "$v" "- pip-audit 2.9.0: dependency audit"
assert_eq "#247: a package added during the run is not in the prompt" 0 "$(printf '%s\n' "$v" | grep -c 'other 1.0' || true)"
# With neither setting nothing changes.
HO_ROOT=$HO_PLUGIN_ROOT
assert_eq "#247: unset, no text at all" "" "$(HO_RUN_DIR="$base/none"; . "$HO_PLUGIN_ROOT/lib/orch.sh"; ho_orch_policy_text worker)"
# Review of PR #284: the user config counts when the project sets nothing.
jq 'del(.flow.low_risk, .flow.approved_packages)' "$proj/.harness/config.json" > "$base/c" && cp "$base/c" "$proj/.harness/config.json"
jq '.flow.low_risk = "decide"' "$user/config.json" > "$base/c" && cp "$base/c" "$user/config.json"
mkdir -p "$base/frozen"
freeze() { (cd "$proj"; for l in common config select files orch; do . "$HO_PLUGIN_ROOT/lib/$l.sh"; done; HO_RUN_DIR="$base/frozen" ho_orch_policy_freeze; HO_RUN_DIR="$base/frozen" ho_orch_docs_freeze); }
freeze; assert_eq "#247: a value of the user config is read" decide "$(jq -r .low_risk "$base/frozen/policy.json" 2>/dev/null)"
# Security review of PR #284: a start that uses the run again after the setting was taken back.
printf '["docs/"]\n' > "$base/frozen/docs-paths.json"; jq '.flow.low_risk = ["decide"]' "$user/config.json" > "$base/c" && cp "$base/c" "$user/config.json"
freeze; assert_eq "#247: any other value means ask, and the old policy is gone" no "$([ -e "$base/frozen/policy.json" ] && echo yes || echo no)"
assert_eq "#245: and so is a list of planning paths that was taken back" no "$([ -e "$base/frozen/docs-paths.json" ] && echo yes || echo no)"
# Both are ranked, so a new or wider value stops the next run start for a person's yes.
raise() { jq -c --arg k "$1" '.fields[$k] | [.kind, .order, .absent]' "$HO_PLUGIN_ROOT/autonomy/ranking/raises.json"; }
assert_eq "#247: both settings are ranked" '["order",["ask","decide"],"ask"] ["add",null,null]' "$(raise flow.low_risk) $(raise flow.approved_packages)"
