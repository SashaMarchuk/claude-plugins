# home#186 A3: the Codex entry point. A Codex plugin manifest names the skills in codex/skills;
# each skill reads codex/README.md and the Claude Code command file it stands for, so both call
# the same engine verbs. The repository's Codex marketplace lists the plugin.
cm="$HO_PLUGIN_ROOT/.codex-plugin/plugin.json"
assert_eq "home#186 A3: the Codex manifest is valid JSON named harness" harness "$(jq -r .name "$cm" 2>/dev/null)"
assert_eq "home#186 A3: the Codex manifest has the Claude Code manifest's version" \
  "$(jq -r .version "$HO_PLUGIN_ROOT/.claude-plugin/plugin.json")" "$(jq -r .version "$cm")"
sk=$(jq -r .skills "$cm")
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
  assert_contains "home#186 A3: skill $n follows the shared Codex rules" "$(cat "$f")" '<plugin-root>/codex/README.md'
  # The plugin root is three folders above SKILL.md: the engine must be there.
  assert_eq "home#186 A3: three folders above skill $n is the plugin with its engine" yes \
    "$([ -x "$(cd "$d/../../.." && pwd)/bin/harness" ] && echo yes || echo no)"
  c=$(grep -o '<plugin-root>/commands/[a-z-]*\.md' "$f" | head -n 1 || true)
  if [ -n "$c" ]; then
    assert_eq "home#186 A3: skill $n names a command file that exists (${c#<plugin-root>/})" yes \
      "$([ -f "$HO_PLUGIN_ROOT/${c#<plugin-root>/}" ] && echo yes || echo no)"
  fi
done
assert_eq "home#186 A3: the six Codex skills ship" " harness-config harness-doctor harness-resume harness-run harness-status harness-stop" "$names"
r=$(cat "$HO_PLUGIN_ROOT/codex/README.md")
assert_contains "home#186 A3: the Codex rules replace AskUserQuestion with a plain-text question" "$r" "Codex has no AskUserQuestion tool"
assert_contains "home#186 A3: the Codex rules map the plugin root variable" "$r" '"${CLAUDE_PLUGIN_ROOT}"'
cfg=$(cat "$HO_PLUGIN_ROOT/commands/config.md")
assert_eq "home#186 A3: /harness:config no longer says a machine without Claude Code cannot run the harness" "" \
  "$(printf '%s' "$cfg" | grep -n 'Claude Code is missing or logged out cannot run' || true)"
assert_contains "home#186 A3: /harness:config offers Codex for every step" "$cfg" "Codex for every step"
assert_contains "home#186 A3: INSTALL has a Codex only section" "$(cat "$HO_PLUGIN_ROOT/docs/INSTALL.md")" "## Codex only"
