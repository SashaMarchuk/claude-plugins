: "${HO_TESTS_DIR:?start this file with tests/run.sh t_codex_skills.sh}"
# home#186 A3: the Codex entry point. The skills live in skills/ (the default folder of every host);
# each skill reads codex/README.md and the Claude Code command file it stands for, so both call
# the same engine verbs. The repository's Codex marketplace lists the plugin.
cm="$HO_PLUGIN_ROOT/.codex-plugin/plugin.json"
assert_eq "home#186 A3: the Codex manifest is valid JSON named harness" harness "$(jq -r .name "$cm" 2>/dev/null)"
assert_eq "home#186 A3: the Codex manifest has the Claude Code manifest's version" \
  "$(jq -r .version "$HO_PLUGIN_ROOT/.claude-plugin/plugin.json")" "$(jq -r .version "$cm")"
sk=$(jq -r '.skills // "skills"' "$cm")
assert_eq "home#186 A3: the Codex skills are in the default skills folder" skills "${sk#./}"
assert_eq "home#186 A3: the manifest's skills folder exists" yes "$([ -d "$HO_PLUGIN_ROOT/$sk" ] && echo yes || echo no)"
mk="$HO_PLUGIN_ROOT/../../.agents/plugins/marketplace.json"
if [ -f "$mk" ]; then
  assert_eq "home#186 A3: the Codex marketplace lists harness at its plugin folder" "./plugins/harness" \
    "$(jq -r '.plugins[] | select(.name == "harness") | .source.path' "$mk")"
else
  ok "home#186 A3: the Codex marketplace is checked only in the repository (not in a copied plugin)"
fi
names=""
for d in "$HO_PLUGIN_ROOT/$sk"/*/; do
  n=$(basename "$d") f="$d/SKILL.md"
  names="$names $n"
  assert_eq "home#186 A3: skill $n names itself in its front matter" "name: $n" "$(sed -n 2p "$f")"
  assert_contains "home#186 A3: skill $n has a description" "$(sed -n 3p "$f")" "description: \""
  assert_contains "home#186 A3: skill $n is hidden from Claude Code's menu (the command fronts it)" "$(cat "$f")" "user-invocable: false"
  assert_contains "home#186 A3: Claude Code never fires skill $n on its own" "$(cat "$f")" "disable-model-invocation: true"
  assert_contains "home#186 A3: skill $n follows the shared Codex rules" "$(cat "$f")" '<plugin-root>/codex/README.md'
  # The plugin root is two folders above SKILL.md: the engine must be there.
  assert_contains "home#186 A3: skill $n says the plugin root is two folders up" "$(cat "$f")" "two folders above this file"
  assert_eq "home#186 A3: two folders above skill $n is the plugin with its engine" yes \
    "$([ -x "$(cd "$d/../.." && pwd)/bin/harness" ] && echo yes || echo no)"
  c=$(grep -o '<plugin-root>/commands/[a-z-]*\.md' "$f" | head -n 1 || true)
  if [ -n "$c" ]; then
    assert_eq "home#186 A3: skill $n names a command file that exists (${c#<plugin-root>/})" yes \
      "$([ -f "$HO_PLUGIN_ROOT/${c#<plugin-root>/}" ] && echo yes || echo no)"
  fi
done
assert_eq "home#186 A3: the nine skills ship" " harness-add harness-ai-ready harness-config harness-doctor harness-feedback harness-resume harness-run harness-status harness-stop" "$names"
r=$(cat "$HO_PLUGIN_ROOT/codex/README.md")
assert_contains "home#186 A3: the Codex rules replace AskUserQuestion with a plain-text question" "$r" "Codex has no AskUserQuestion tool"
assert_contains "home#186 A3: the Codex rules map the plugin root variable" "$r" '"${CLAUDE_PLUGIN_ROOT}"'
cfg=$(cat "$HO_PLUGIN_ROOT/commands/config.md")
assert_eq "home#186 A3: /harness:config no longer says a machine without Claude Code cannot run the harness" "" \
  "$(printf '%s' "$cfg" | grep -n 'Claude Code is missing or logged out cannot run' || true)"
assert_contains "home#186 A3: /harness:config offers Codex for every step" "$cfg" "Codex for every step"
assert_contains "home#186 A3: INSTALL has a Codex only section" "$(cat "$HO_PLUGIN_ROOT/docs/INSTALL.md")" "## Codex only"
# home#234: skills linked by hand from codex/skills/ before 1.0.8 keep working. Each old folder holds
# a short skill with the same name that sends the agent to the moved skill; the plugin (with its
# engine) is three folders above it, as before.
for n in harness-config harness-doctor harness-resume harness-run harness-status harness-stop; do
  old="$HO_PLUGIN_ROOT/codex/skills/$n/SKILL.md"
  assert_eq "home#234: the old path codex/skills/$n still has a SKILL.md" yes "$([ -f "$old" ] && echo yes || echo no)"
  assert_eq "home#234: the old skill $n keeps its name" "name: $n" "$(sed -n 2p "$old" 2>/dev/null)"
  assert_contains "home#234: the old skill $n sends the agent to the moved skill" "$(cat "$old" 2>/dev/null)" "<plugin-root>/skills/$n/SKILL.md"
  assert_eq "home#234: three folders above the old skill $n is the plugin with its engine" yes \
    "$([ -x "$(cd "$HO_PLUGIN_ROOT/codex/skills/$n/../../.." && pwd)/bin/harness" ] && echo yes || echo no)"
  assert_eq "home#234: the moved skill $n exists" yes "$([ -f "$HO_PLUGIN_ROOT/skills/$n/SKILL.md" ] && echo yes || echo no)"
done
# A linked folder resolves the same way: link the old folder, as docs/INSTALL.md once said.
lk="$HOME/linked-skills"; mkdir -p "$lk"; ln -s "$HO_PLUGIN_ROOT/codex/skills/harness-run" "$lk/harness-run"
assert_eq "home#234: an old ln -s of codex/skills/harness-run still reaches the moved skill" yes \
  "$([ -f "$(cd -P "$lk/harness-run/../../.." && pwd)/skills/harness-run/SKILL.md" ] && echo yes || echo no)"
