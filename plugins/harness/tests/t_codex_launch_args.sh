: "${HO_TESTS_DIR:?start this file with tests/run.sh t_codex_launch_args.sh}"
# home#186 D1 and the hook trust switch: a Codex session launches with its role's reasoning
# effort (-c model_reasoning_effort="<effort>", Codex has no effort flag), and with
# --dangerously-bypass-hook-trust unless the user config turns that off. The path vote's
# judges get their own roles' efforts through the same builder as the readiness judge.
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log" HO_FAKE_CODEX_HOLD_MAX=600
mkdir -p "$CODEX_HOME"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"
# The fake runtime logs its arguments a moment after the launch returns: wait for that line.
ui_n() { grep -c -- '--no-alt-screen' "$HO_FAKE_CODEX_LOG" 2>/dev/null || true; }
eval "ho_t_$(declare -f launch)"
launch() {
  local n rc=0 i=0
  n=$(ui_n)
  ho_t_launch "$@" || rc=$?
  while [ "$rc" -eq 0 ] && [ "$(ui_n)" = "$n" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
  return "$rc"
}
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
assert_contains "home#186 D1: a strong voter runs at the strong effort, outside git, with the reduced-tools flags" \
  "$(vote_argv strong)" "codex exec --skip-git-repo-check -c model_reasoning_effort=\"$(effort_of strong)\" --sandbox read-only --ignore-user-config --ignore-rules -c web_search=\"disabled\" --disable shell_tool "
assert_contains "PR #192 (second review): a voter switches the listed features off, right before the prompt" "$(vote_argv strong)" '--disable hooks PROMPT '
assert_contains "home#186 D1: a checker voter runs at the checker effort" "$(vote_argv checker)" "model_reasoning_effort=\"$(effort_of checker)\""

# D86: an optional per-role service tier, from the user config only. The shipped models.json sets
# none, so with no user tier no service_tier is passed and Codex's own config decides.
assert_eq "D86: the shipped models.json sets no tier" "" "$(jq -r '[.roles[][]? | objects | .tier // empty] | join(",")' "$HO_PLUGIN_ROOT/models.json")"
assert_eq "D86: with no user tier the launch passes no service_tier" "" "$(grep -o service_tier "$(rec cxe1 .launcher)" || true)"
jq --arg e "$(effort_of strong)" '.models.roles.strong.codex = {model: "default", effort: $e, tier: "default"}' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
rc=0; launch cxt1 --model strong >/dev/null 2>&1 || rc=$?
assert_eq "D86: a worker on a role with a tier launches (exit 0)" 0 "$rc"
assert_contains "D86: the role's tier is passed as a -c value" "$(lastui)" "-c	service_tier=\"default\""
assert_contains "D86: the effort is still passed next to the tier" "$(lastui)" "model_reasoning_effort=\"$(effort_of strong)\""
rc=0; launch cxt2 --model 'checker|strong' >/dev/null 2>&1 || rc=$?
assert_eq "D86: in a chain only the role with a tier gets one (one line of two)" 1 "$(grep -c 'service_tier' "$(rec cxt2 .launcher)" || true)"
jq '.session.mode = "headless"' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
export HO_FAKE_CODEX_EXEC_SESSION=1
rc=0; launch cxt3 --model strong >/dev/null 2>&1 || rc=$?
assert_contains "D86: a headless (codex exec) launch passes the tier too" "$(grep 'service_tier' "$(rec cxt3 .launcher)" || true)" 'service_tier="default"'
# The next headless turn is a resume launched from the record's chain (the role name), so it keeps
# the role's tier and effort.
k=0; while [ ! -e "$run/sessions/cxt3.ended" ] && [ ! -e "$run/sessions/cxt3.failed" ] && [ "$k" -lt 300 ]; do sleep 0.1; k=$((k + 1)); done
"$h" session "$run" deliver cxt3 --id tier-turn --text "say done" >/dev/null 2>&1 || true
rargv=$(grep "^exec	resume" "$HO_FAKE_CODEX_LOG" | tail -n 1)
assert_contains "D86: the headless resume turn passes the tier" "$rargv" 'service_tier="default"'
assert_contains "D86: and the role's effort" "$rargv" "model_reasoning_effort=\"$(effort_of strong)\""
unset HO_FAKE_CODEX_EXEC_SESSION
jq 'del(.session)' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
assert_contains "D86: a voter on a role with a tier runs with it" "$(bash -c 'R=$1; HO_ROOT=$R; export HO_ROOT HO_USER_DIR=$2
    . "$R/lib/common.sh"; . "$R/lib/config.sh"; . "$R/lib/sessions.sh" 2>/dev/null; . "$R/lib/runtime.sh"
    t=$(ho_tier_resolve strong codex | head -n 1); [ "$t" != - ] || t=""
    ho_rt_toolless_argv "$R/runtimes/codex.json" SID "" "" PROMPT 0 "$t" | tr "\0" " "' _ "$HO_PLUGIN_ROOT" "$user")" '-c service_tier="default" --sandbox'
jq '.models.roles.strong.codex.tier = "Fast!"' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
rc=0; launch cxt4 --model strong >/dev/null 2>"$base/errt" || rc=$?
assert_eq "D86: a tier that is not one lowercase word is refused (exit 65)" 65 "$rc"
assert_contains "D86: the refusal names the tier" "$(cat "$base/errt")" "tier of role strong"
jq 'del(.models)' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
