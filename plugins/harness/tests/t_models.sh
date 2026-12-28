: "${HO_TESTS_DIR:?start this file with tests/run.sh t_models.sh}"
# Model roles (H-150, D48; task 20a.4): one shipped data file maps each role to a model and a
# reasoning effort for each runtime. The roles are checker, standard, strong and strongest.
f="$HO_PLUGIN_ROOT/models.json"
assert_eq "H-150 D48: models.json ships and is valid JSON" yes "$(jq -e 'type == "object"' "$f" >/dev/null 2>&1 && echo yes || echo no)"
assert_eq "H-150 D48: it holds exactly the four roles" "checker standard strong strongest" \
  "$(jq -r '.roles | keys_unsorted | join(" ")' "$f" 2>/dev/null)"
for rt in $(cd "$HO_PLUGIN_ROOT/runtimes" && ls *.json | grep -v '\.screen\.json$' | sed 's/\.json$//'); do
  assert_eq "H-150 D48: every role has a model and an effort for runtime $rt" "4" \
    "$(jq --arg r "$rt" '[.roles[] | .[$r] | select(type == "object" and (.model | type == "string" and length > 0) and (.effort | type == "string" and length > 0))] | length' "$f" 2>/dev/null)"
done
assert_eq "D48: on Claude Code the selector is the runtime's own alias" "haiku sonnet opus fable" \
  "$(jq -r '[.roles.checker, .roles.standard, .roles.strong, .roles.strongest] | map(.["claude-code"].model) | join(" ")' "$f" 2>/dev/null)"
assert_eq "D48: on Codex strong is the standard family at a higher effort" yes \
  "$(jq -e '.roles.strong.codex.model == .roles.standard.codex.model and .roles.strong.codex.effort != .roles.standard.codex.effort' "$f" >/dev/null 2>&1 && echo yes || echo no)"
