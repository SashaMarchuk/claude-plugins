: "${HO_TESTS_DIR:?start this file with tests/run.sh t_claude_argv_frozen.sh}"
# home#186 D1: the Codex launch changes (the role's reasoning effort, the hook trust switch, one
# builder for the checks without a terminal) leave the Claude Code command lines byte for byte
# as they were; only the prompt of a tool-less check left the arguments since (#340). fixtures/claude-code-argv.txt was printed by the engine before those changes,
# with the same calls as below; here the new engine gets an effort for every model and the hook
# trust switch on, and must print the same lines.
gen() {
  bash -c '
    set -euo pipefail
    R=$1; HO_ROOT=$R; export HO_ROOT
    . "$R/lib/common.sh"; . "$R/lib/config.sh"; . "$R/lib/sessions.sh" 2>/dev/null; . "$R/lib/runtime.sh"
    p="$R/runtimes/claude-code.json"
    export HO_SL_HOOK_TRUST=1
    models=$(printf "opus\thigh\nsonnet\tmedium\n")
    echo "## new"; ho_session_attempts "$p" SID TITLE bypass 0 "$models"
    echo "## new, default model"; ho_session_attempts "$p" SID TITLE bypass 0 "$(printf "*\tlow")"
    echo "## new, status settings"; HO_SL_FILE=/run/sl.json ho_session_attempts "$p" SID TITLE auto 0 "$models"
    echo "## resume"; ho_session_attempts "$p" SID TITLE bypass 1 "$models"
    echo "## review without a terminal"; HO_SL_MODE=noninteractive HO_SL_READONLY=1 ho_session_attempts "$p" SID TITLE bypass 0 "$models"
    for m in "" haiku; do
      echo "## tool-less judge, model [$m]"
      ho_rt_toolless_argv "$p" SID "$m" high PROMPT 0 | tr "\0" "\n"
    done' _ "$HO_PLUGIN_ROOT"
}
out=$(gen 2>&1) || true
if [ "$out" = "$(cat "$HO_TESTS_DIR/fixtures/claude-code-argv.txt")" ]; then
  ok "home#186 D1: the Claude Code launch, resume, review and tool-less check lines are unchanged byte for byte"
else
  bad "home#186 D1: the Claude Code launch, resume, review and tool-less check lines are unchanged byte for byte" \
    "$(diff <(printf '%s\n' "$out") "$HO_TESTS_DIR/fixtures/claude-code-argv.txt" | head -n 20)"
fi
assert_eq "home#186 D1: the Claude Code profile names no effort or hook trust arguments" "" \
  "$(jq -r '[.argv.effort, .argv.hook_trust, .noninteractive.effort] | map(select(. != null)) | length | select(. > 0)' "$HO_PLUGIN_ROOT/runtimes/claude-code.json")"

# A launch on Claude Code with a role whose effort is not a plain word starts as before.
. "$HO_TESTS_DIR/sessions-setup.sh"
jq '.models.roles.strong["claude-code"] = {"model": "opus", "effort": "NOT A WORD"}' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
rc=0; launch ce1 --model strong >/dev/null 2>&1 || rc=$?
assert_eq "home#186 D1: a Claude Code launch ignores the role's effort (exit 0)" 0 "$rc"
# The launch returns before the fake has written its line: wait for the line, up to 30 s.
i=0; while [ "$i" -lt 300 ] && ! grep -qF -- "--session-id	$(rec ce1 .session_id)" "$HO_FAKE_CLAUDE_LOG" 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
assert_contains "home#186 D1: the Claude Code launch uses the role's model" "$(grep -F -- "--session-id	$(rec ce1 .session_id)" "$HO_FAKE_CLAUDE_LOG" | head -n 1)" "--model	opus"
