# home#186 D1 and the hook trust switch: a Codex session launches with its role's reasoning
# effort (-c model_reasoning_effort="<effort>", Codex has no effort flag), and with
# --dangerously-bypass-hook-trust unless the user config turns that off. The path vote's
# judges get their own roles' efforts through the same builder as the readiness judge.
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log" HO_FAKE_CODEX_HOLD_MAX=600
mkdir -p "$CODEX_HOME"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"
lastui() { grep -- '--no-alt-screen' "$HO_FAKE_CODEX_LOG" | tail -n 1; }
effort_of() { jq -r --arg r "$1" '.roles[$r].codex.effort' "$HO_PLUGIN_ROOT/models.json"; }

rc=0; launch cxe1 --model strong >/dev/null 2>&1 || rc=$?
assert_eq "home#186 D1: a Codex worker on the strong role launches (exit 0)" 0 "$rc"
argv=$(lastui)
assert_contains "home#186 D1: the strong role's effort is passed as a -c value" "$argv" "-c	model_reasoning_effort=\"$(effort_of strong)\""
assert_eq "home#186 D1: the role maps to default, so no model flag" "" "$(printf '%s' "$argv" | tr '\t' '\n' | grep -x -- -m || true)"
assert_contains "hook trust: by default the hooks passed as arguments need no review" "$argv" "check_for_update_on_startup=false	--dangerously-bypass-hook-trust	"

# A chain of two roles: each attempt carries its own role's effort.
rc=0; launch cxe2 --model 'checker|strong' >/dev/null 2>&1 || rc=$?
lines=$(grep -c 'model_reasoning_effort' "$(rec cxe2 .launcher)" || true)
assert_eq "home#186 D1: a chain of two roles writes one attempt per role, each with an effort" 2 "$lines"
assert_contains "home#186 D1: the first attempt has the checker role's effort" "$(grep -m1 'model_reasoning_effort' "$(rec cxe2 .launcher)")" "model_reasoning_effort=\"$(effort_of checker)\""

# A model name that is not a role has no effort.
rc=0; launch cxe3 --model some-model >/dev/null 2>&1 || rc=$?
assert_eq "home#186 D1: a plain model name passes no effort" "" "$(lastui | grep -o model_reasoning_effort || true)"
assert_contains "home#186 D1: a plain model name is passed with -m" "$(lastui)" "-m	some-model	"

# The user config turns the hook trust bypass off; a value that is not true or false is refused.
jq '.session.bypass_hook_trust = false' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
rc=0; launch cxe4 >/dev/null 2>&1 || rc=$?
assert_eq "hook trust: with the switch off the session still launches (exit 0)" 0 "$rc"
assert_eq "hook trust: with the switch off the bypass flag is not passed" "" "$(lastui | grep -o -- --dangerously-bypass-hook-trust || true)"
# With no --model and no models.<role> chain there is no role, so no effort: Codex uses its own.
assert_eq "home#186 D1: a launch whose chain names no role passes no effort" "" "$(lastui | grep -o model_reasoning_effort || true)"
jq '.session.bypass_hook_trust = "no"' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
rc=0; launch cxe5 >/dev/null 2>"$base/err5" || rc=$?
assert_eq "hook trust: a value that is not true or false is refused (exit 65)" 65 "$rc"
assert_contains "hook trust: the refusal names the setting" "$(cat "$base/err5")" "session.bypass_hook_trust"
jq 'del(.session)' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"

# The path vote's judges: one builder with the readiness judge, each voter at its role's effort.
vote_argv() {
  bash -c 'R=$1; HO_ROOT=$R; export HO_ROOT HO_USER_DIR=$3
    . "$R/lib/common.sh"; . "$R/lib/config.sh"; . "$R/lib/sessions.sh" 2>/dev/null; . "$R/lib/runtime.sh"
    e=$(ho_effort_resolve "$2" codex | head -n 1); [ "$e" != - ] || e=""
    ho_rt_toolless_argv "$R/runtimes/codex.json" SID "" "$e" PROMPT 0 | tr "\0" " "' _ "$HO_PLUGIN_ROOT" "$1" "$user"
}
assert_eq "home#186 D1: a strong voter runs at the strong effort, outside git, with the no-tools flags" \
  "codex exec --skip-git-repo-check -c model_reasoning_effort=\"$(effort_of strong)\" --sandbox read-only --ignore-user-config --ignore-rules PROMPT " \
  "$(vote_argv strong)"
assert_contains "home#186 D1: a checker voter runs at the checker effort" "$(vote_argv checker)" "model_reasoning_effort=\"$(effort_of checker)\""
