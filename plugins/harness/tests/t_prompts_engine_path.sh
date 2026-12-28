: "${HO_TESTS_DIR:?start this file with tests/run.sh t_prompts_engine_path.sh}"
# home#216: the role prompts call the engine by its absolute path (@HARNESS@, filled by
# ho_orch_prompt and the flow render), never as a bare `harness <verb>`: a session's PATH may
# hold another build's harness, or none. Starts no process.
HO_ROOT=$HO_PLUGIN_ROOT
. "$HO_PLUGIN_ROOT/lib/common.sh"
. "$HO_PLUGIN_ROOT/lib/files.sh"
. "$HO_PLUGIN_ROOT/lib/orch.sh"

# A bare call: `harness <verb>` in backticks, or a line (indented or not) that starts with it.
bare=$(grep -nE '`harness [a-z]|^[[:space:]]*harness [a-z]' "$HO_PLUGIN_ROOT"/prompts/*.md || true)
assert_eq "home#216: no role prompt has a bare harness command" "" "$bare"

for role in orchestrator watcher; do
  ho_orch_prompt "$role" "$PWD/$role.md"
  assert_eq "home#216: the $role prompt is filled with the engine's absolute path" "yes" \
    "$(grep -qF "\"$HO_PLUGIN_ROOT/bin/harness\" run wait" "$PWD/$role.md" && ! grep -q '@HARNESS@' "$PWD/$role.md" && echo yes || echo no)"
done
