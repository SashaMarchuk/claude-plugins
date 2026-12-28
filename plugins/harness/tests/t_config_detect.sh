: "${HO_TESTS_DIR:?start this file with tests/run.sh t_config_detect.sh}"
# H-175 (home#261): harness config detect, the detection of the first setup. It is read-only and
# runs no model: it writes nothing, starts no runtime, and from the runtimes' MCP files it reads
# server names only, never a value. Each fact is one "<topic>: <text>" line.
h="$HO_PLUGIN_ROOT/bin/harness"
base=$(cd -P "$PWD" && pwd)
proj="$base/proj"
export HO_USER_DIR="$base/user"
mkdir -p "$proj" "$HO_USER_DIR"
unset HO_PROJECT_DIR HO_SESSION_ROLE HO_RUN_DIR HO_TICKETS_SOURCE HO_TICKETS_REPO CLAUDE_CONFIG_DIR CODEX_HOME 2>/dev/null || true
git -C "$proj" init -q
git -C "$proj" remote add origin https://github.com/acme/widgets.git
cd "$proj"

# ---- A fresh repository: nothing set up, nothing found, nothing written ----------------------------
snap() { (cd "$base" && find . -path ./work -prune -o -print | LC_ALL=C sort | grep -v '^\./proj/\.git/' | cksum); }
before=$(snap)
rc=0; out=$("$h" config detect 2>&1) || rc=$?
assert_eq "H-175: config detect exits 0" 0 "$rc"
assert_eq "H-175: config detect writes no file" "$before" "$(snap)"
assert_contains "H-175: the first line says it is read-only and ran no model" "$out" "read-only, no model; nothing was written"
assert_contains "H-175: no committed config" "$out" "committed config: none"
assert_contains "H-175: no selection on this machine" "$out" "this machine: no config selected"
assert_contains "H-175: no user default" "$out" "user default: none"
assert_contains "H-175: the tracker a new config gets from a github.com origin" "$out" "tracker: github acme/widgets (from the origin remote, once a config exists)"
assert_contains "H-175: no openspec folder" "$out" "requirements: no openspec/ folder"
assert_contains "H-175: no flow system in use" "$out" "flow systems in use: none found"
assert_contains "H-175: no tracker sign" "$out" "tracker signs (MCP): none found"
assert_eq "H-175: no stderr noise" "" "$("$h" config detect 2>&1 >/dev/null)"
assert_exit "H-175: config detect takes no argument (exit 64)" 64 "$h" config detect --all

# ---- Flow systems, requirements and runtimes --------------------------------------------------------
mkdir -p "$proj/.planning" "$proj/openspec" "$HOME/.claude/gsd-core"
echo 1.2.3 > "$HOME/.claude/gsd-core/VERSION"
out=$("$h" config detect 2>&1)
assert_contains "H-175: a .planning folder is a sign that GSD is in use" "$out" "flow systems in use: gsd (the project has .planning)"
assert_contains "H-175: GSD installed for Claude Code is found from the flow's version paths" "$out" "gsd for claude-code"
assert_contains "H-175: an openspec folder is found" "$out" "requirements: an openspec/ folder"
assert_contains "H-175: the runtimes on PATH are named" "$out" "runtimes on PATH: claude-code, codex"

# ---- MCP tracker signs: names only, never a value ---------------------------------------------------
cat > "$HOME/.claude.json" <<EOF
{"mcpServers": {"my-jira": {"env": {"JIRA_TOKEN": "s3cr3t-jira-value"}}, "pencil": {}, "bad name!": {}},
 "projects": {"$proj": {"mcpServers": {"linear-work": {}}}, "/elsewhere": {"mcpServers": {"asana": {}}}}}
EOF
printf '%s\n' '{"mcpServers": {"github": {"command": "x"}}}' > "$proj/.mcp.json"
mkdir -p "$HOME/.codex"
printf '%s\n' 'model = "x"' '[mcp_servers.clickup]' 'command = "c"' '[mcp_servers.clickup.env]' 'CLICKUP_TOKEN = "s3cr3t-clickup-value"' > "$HOME/.codex/config.toml"
out=$("$h" config detect 2>&1)
assert_contains "H-175: a Jira server in the Claude Code user config is a sign" "$out" "tracker sign (MCP): Jira (MCP server my-jira, claude-code, its user config)"
assert_contains "H-175: a tracker the engine cannot read needs an adapter" "$out" "needs an adapter program"
assert_contains "H-175: a server set for this project in the user config is a sign" "$out" "Linear (MCP server linear-work, claude-code, its user config)"
assert_eq "H-175: a server set for another project is not a sign" "" "$(printf '%s\n' "$out" | grep -i asana || true)"
assert_contains "H-175: a GitHub server in the project's .mcp.json reads as tickets.source github" "$out" "GitHub (MCP server github, claude-code, the project's .mcp.json); the harness reads it as tickets.source github"
assert_contains "H-175: a Codex server table is a sign" "$out" "ClickUp (MCP server clickup, codex, its user config)"
assert_eq "H-175: no secret value is printed" "" "$(printf '%s\n' "$out" | grep -E 's3cr3t|TOKEN' || true)"
assert_eq "H-175: a server that is not a tracker is not named" "" "$(printf '%s\n' "$out" | grep pencil || true)"
assert_eq "H-175: a server name with other characters is skipped" "" "$(printf '%s\n' "$out" | grep 'bad name' || true)"
assert_eq "H-175: each sign is named once" 1 "$(printf '%s\n' "$out" | grep -c 'MCP server my-jira' || true)"
assert_eq "H-175: the home folder is never printed" "" "$(printf '%s\n' "$out" | grep -F "$HOME" || true)"

# ---- The project's own profile: committed configs, the selection and the user default -------------
mkdir -p "$proj/.harness"
printf '%s\n' '{"schemaVersion": 2, "flow": {"use": "basic"}, "requirements": {"format": "none"}, "autonomy": {"profile": "draft-pr"}}' > "$proj/.harness/config.json"
printf '%s\n' '{"schemaVersion": 2, "runtime": {"main": "codex"}}' > "$proj/.harness/config.ana.json"
out=$("$h" config detect 2>&1)
assert_contains "H-176: a committed config is named with its flow, format and autonomy" "$out" "committed config: config (.harness/config.json): flow basic, requirements none, autonomy draft-pr"
assert_contains "H-176: a named config shows the shipped defaults it leaves to them" "$out" "committed config: ana (.harness/config.ana.json): flow gsd (default), requirements openspec (default), autonomy safe (default), runtime codex"
"$h" config select config >/dev/null 2>&1
out=$("$h" config detect 2>&1)
assert_contains "H-176: the selection of this machine is named" "$out" "this machine: uses the committed config config"
"$h" config save-default --flow basic --format none >/dev/null 2>&1
assert_contains "H-175: the user default is named" "$("$h" config detect 2>&1)" "user default: flow basic, requirements none"

# ---- The flow data: project_signs stay inside the project -------------------------------------------
mkdir -p "$base/flows"
cp -R "$HO_PLUGIN_ROOT/flows/gsd" "$base/flows/gsd"
jq '.system.project_signs = ["../outside"]' "$HO_PLUGIN_ROOT/flows/gsd/flow.json" > "$base/flows/gsd/flow.json"
rc=0; err=$(HO_FLOWS_DIR="$base/flows" "$h" flow check gsd 2>&1) || rc=$?
assert_eq "H-175: a project sign outside the project is refused" 1 "$([ "$rc" -ne 0 ] && echo 1 || echo 0)"
assert_contains "H-175: the refusal names project_signs" "$err" "system.project_signs must list paths inside the project"
assert_exit "H-175: the shipped gsd flow with its project sign passes the flow check" 0 "$h" flow check gsd

# ---- Review of home#261: a committed config cannot add lines; its tracker is shown -----------------
printf '%s\n' '{"schemaVersion": 2, "flow": {"use": "basic\ntracker: github evil/x (from config)"}, "tickets": {"source": "github", "repo": "acme/other"}}' > "$proj/.harness/config.json"
out=$("$h" config detect 2>&1)
assert_eq "H-175: a committed value cannot add a line of its own" 0 "$(printf '%s\n' "$out" | grep -c 'evil/x' || true)"
assert_contains "H-175: a value that is not a plain name is named as such" "$out" "flow (not a plain name)"
assert_contains "H-176: the committed config line shows the tracker it sets" "$out" "tracker github acme/other"
rm -f "$proj/.harness/local.json"
out=$("$h" config detect 2>&1)
assert_contains "H-176: an unapproved committed tracker is named with the engine's reason" "$out" "tracker: not usable yet: the committed config .harness/config.json sets the ticket tracker github acme/other, and this machine has not approved it"
# A runtime profile kept only in the user folder is a runtime too.
mkdir -p "$HO_USER_DIR/runtimes" "$base/rtbin"
jq '.command = "myagent"' "$HO_PLUGIN_ROOT/runtimes/claude-code.json" > "$HO_USER_DIR/runtimes/my-agent.json"
printf '#!/bin/sh\nexit 0\n' > "$base/rtbin/myagent"; chmod +x "$base/rtbin/myagent"
assert_contains "H-175: a runtime profile from the user folder is detected" "$(PATH="$base/rtbin:$PATH" "$h" config detect 2>&1)" "my-agent"

# ---- Codex review of PR #218 ------------------------------------------------------------------------
# A value the committed config leaves out comes from the user config, as config get reads it.
printf '%s\n' '{"schemaVersion": 2, "runtime": {"main": "codex"}}' > "$proj/.harness/config.json"
jq '. + {"flow": {"use": "basic"}, "requirements": {"format": "none"}, "autonomy": {"profile": "draft-pr"}}' "$HO_USER_DIR/config.json" > "$base/u.json" && mv "$base/u.json" "$HO_USER_DIR/config.json"
out=$("$h" config detect 2>&1)
assert_contains "PR #218: a value left out comes from the user config" "$out" "committed config: config (.harness/config.json): flow basic (your user config), requirements none (your user config), autonomy draft-pr (your user config), runtime codex"
# A project's own flow with a system and a project sign is detected.
mkdir -p "$proj/.harness/flows" "$proj/.myflow"
cp -R "$HO_PLUGIN_ROOT/flows/gsd" "$proj/.harness/flows/mysys"
jq '.name = "mysys" | .system.project_signs = [".myflow"]' "$HO_PLUGIN_ROOT/flows/gsd/flow.json" > "$proj/.harness/flows/mysys/flow.json"
assert_contains "PR #218: a project flow's sign is detected" "$("$h" config detect 2>&1)" "mysys (the project has .myflow)"
