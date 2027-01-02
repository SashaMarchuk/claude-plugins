: "${HO_TESTS_DIR:?start this file with tests/run.sh t_sessions_launch.sh}"
# H-100 (interactive terminal sessions by default) and the design "Rebuild" reuse list:
# launcher generation (clean PATH, guarded cd, per-role account, fixed session ID) and one
# registry record per session. S8-27: identity is process ID plus session ID.
. "$HO_TESTS_DIR/sessions-setup.sh"
uuid_re='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'

# ---- a default worker launch is an interactive session in a terminal ----------------
mkdir -p "$base/oldbin"
: > "$base/oldbin/harness-spawn.sh"
out=$(PATH=".:rel/bin:$base/oldbin:$PATH" launch w1)
assert_contains "H-100: launch reports the session" "$out" "name=w1"
assert_contains "H-100: the worker opens in a terminal, not in print mode" "$(calls)" "tmux new-session"
sid=$(rec w1 .session_id)
pid=$(rec w1 .pid)
assert_eq "H-100: the registry records the session as running" "running" "$(rec w1 .status)"
assert_eq "Rebuild launcher: the session ID is a fixed UUID" "yes" "$(printf '%s' "$sid" | grep -Eq "$uuid_re" && echo yes || echo no)"
assert_eq "S8-27: the registry holds the session's live process ID" "yes" "$(alive "$pid" && echo yes || echo no)"
assert_contains "S8-27: the recorded process is the session started with that session ID" "$(ps -o command= -p "$pid")" "$sid"
logged "$sid"
args=$(head -n 1 "$HO_FAKE_CLAUDE_LOG")
assert_contains "Rebuild launcher: the session starts with its fixed session ID" "$args" "--session-id	$sid"
assert_contains "H-100: the prompt file's text reaches the session" "$args" "do the work"
assert_eq "H-100: no print mode flag" "" "$(printf '%s' "$args" | tr '\t' '\n' | grep -x -- '-p' || true)"
assert_eq "Rebuild launcher: the registry record carries this run's ID" "$(basename "$run")" "$(rec w1 .run)"
assert_eq "Rebuild launcher: the registry records the terminal handle for addressing only" "yes" "$([ -n "$(rec w1 .handle)" ] && echo yes || echo no)"
assert_eq "Drop list: no terminal device is recorded as identity" "null" "$(rec w1 .tty)"

# ---- the launcher itself ---------------------------------------------------------
launcher=$(rec w1 .launcher)
path_line=$(grep '^export PATH=' "$launcher")
assert_eq "Rebuild launcher: PATH has no relative or empty entry" "" "$(printf '%s' "${path_line#export PATH=}" | tr -d "'" | tr ':' '\n' | grep -v '^/' || true)"
assert_eq "Rebuild launcher: PATH drops a folder that holds a 0.6.0 engine script" "" "$(printf '%s' "$path_line" | grep -F "$base/oldbin" || true)"
assert_contains "Rebuild launcher: the cd is guarded and stops the launch on failure" "$(grep '^cd ' "$launcher")" "|| ho_fatal"
assert_contains "Rebuild launcher: 0.6.0 variables are removed" "$(cat "$launcher")" "unset HARNESS_PROJECT"
assert_exit "Rebuild launcher: the generated launcher is valid bash" 0 bash -n "$launcher"
# Issue #129 item 1: the user config folder the run was started with reaches every session, so
# a "run tick" inside a session reads the same gate, accounts, limits and channels.
assert_eq "#129: the launcher passes the resolved user config folder to the session" "export HO_USER_DIR=$user" \
  "$(grep '^export HO_USER_DIR=' "$launcher" | tr -d "'")"
assert_eq "#129: the run records the user config folder it was started with" "$user" "$(jq -r '.userDir // ""' "$run/run.json")"
assert_eq "#129: the session record names it too" "$user" "$(rec w1 '.user_dir // ""')"

# ---- H-142 (H-089, D37-SESSIONS-2): the run settings file carries the liveness hooks ------------
# A launched session may not have the plugin installed, so the hooks ride in the settings file the
# engine passes to every session, next to the status line, built from hooks/hooks.json.
sl="$run/status-line-settings.json"
seven_sorted="Notification PostToolUse PostToolUseFailure PreToolUse SessionEnd SessionStart Stop StopFailure"
assert_contains "H-089: the session starts with the run settings file" "$args" "--settings	$sl"
assert_contains "D28: the run settings file keeps the status line record command" "$(jq -r '.statusLine.command // ""' "$sl")" "limits record"
assert_eq "H-089 (H-142): the run settings file declares the eight hook events" "$seven_sorted" \
  "$(jq -r '.hooks // {} | keys | join(" ")' "$sl")"
assert_eq "H-089 (D42l): every hook in the run settings file has a 2 s limit" "2" \
  "$(jq -r '[.hooks // {} | .[][].hooks[].timeout] | unique | map(tostring) | join(",")' "$sl")"
assert_eq "H-089 (H-142): each event calls the plugin's own hook script by absolute path with its name" "8" \
  "$(jq -r --arg s "'$HO_PLUGIN_ROOT/hooks/liveness-hook.sh'" '.hooks // {} | to_entries
    | map(.key as $k | select(.value | length == 1 and (.[0].hooks | length == 1) and .[0].hooks[0].type == "command"
      and .[0].hooks[0].command == ($s + " " + $k + " run-settings"))) | length' "$sl")"
assert_eq "H-089 (H-142): no plugin-root token is left in the run settings file" "" "$(grep -F 'CLAUDE_PLUGIN_ROOT' "$sl" || true)"
assert_eq "H-142: the launcher marks that the hooks come from the run settings file" "export HO_HOOK_VIA=settings" \
  "$(grep '^export HO_HOOK_VIA=' "$launcher" | tr -d "'")"
# Running the configured command the way the runtime would writes a hook line.
hl="$run/hooks.jsonl"
# The fake session writes one line of its own; count only after it is there.
logged "$sid" "$hl"
n0=$(wc -l < "$hl" 2>/dev/null | tr -d ' ' || echo 0)
cmd=$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$sl")
printf '{"session_id":"%s","tool_name":"Bash","tool_use_id":"toolu_launch"}' "$sid" \
  | HO_HOOK_LOG="$hl" HO_HOOK_VIA=settings /bin/sh -c "$cmd"
assert_eq "H-142: the hook command from the run settings file writes one hook line" "PreToolUse toolu_launch" \
  "$(grep -F toolu_launch "$hl" | jq -r '"\(.event) \(.tool_use_id)"')"
assert_eq "H-142: one line only" "$((n0 + 1))" "$(wc -l < "$hl" | tr -d ' ')"
# A plugin copy whose hooks file is missing still launches: no run settings hooks and no mark,
# so an installed plugin copy keeps logging (agent decision, D37).
hp="$base/hplug"; mkdir -p "$hp"
cp -R "$HO_PLUGIN_ROOT/bin" "$HO_PLUGIN_ROOT/lib" "$HO_PLUGIN_ROOT/runtimes" "$HO_PLUGIN_ROOT/.claude-plugin" "$hp/"
r2=$("$h" run new)
rc=0; out=$("$hp/bin/harness" session "$r2" launch --role worker --name wnh --cwd "$proj/src" --prompt "$base/prompt.md" 2>&1) || rc=$?
assert_eq "H-142: a missing hooks file does not stop the launch" 0 "$rc"
assert_contains "H-142: the launch says it starts without the run settings hooks" "$out" "starts without the run settings hooks"
assert_eq "H-142: then the run settings file holds no hooks" "null" "$(jq -c '.hooks' "$r2/status-line-settings.json")"
assert_eq "H-142: and the launcher sets no mark" "export HO_HOOK_VIA=" "$(grep '^export HO_HOOK_VIA=' "$(rec wnh .launcher "$r2")" | tr -d "'")"
assert_eq "H-142: the skip is in the run ledger" 1 "$(jq -c 'select(.kind == "session-hooks-skipped" and .name == "wnh")' "$r2/ledger.jsonl" | wc -l | tr -d ' ')"
mkdir -p "$base/other-user" && cp "$user/config.json" "$base/other-user/config.json"
out=$(HO_USER_DIR="$base/other-user" launch wx 2>&1) && rc=0 || rc=$?
assert_eq "#129: a launch from another user config folder than the run's is refused (exit 65)" 65 "$rc"
assert_contains "#129: the refusal names the run's user config folder" "$out" "$user"
assert_eq "#129: the refused launch registered nothing" no "$([ -f "$run/sessions/wx.json" ] && echo yes || echo no)"
assert_exit "#129: run tick from another user config folder is refused too (exit 65)" 65 env HO_USER_DIR="$base/other-user" "$h" run tick "$run"

# ---- one registry record per session, each with process ID and session ID ------------
launch w2 >/dev/null
launch w3 >/dev/null
n=0 bad_recs="" pids="" sids=""
for f in "$run"/sessions/*.json; do
  n=$((n + 1))
  p=$(jq -r .pid "$f") s=$(jq -r .session_id "$f")
  if ! alive "$p" || ! printf '%s' "$s" | grep -Eq "$uuid_re" || ! ps -o command= -p "$p" | grep -qF -- "$s"; then
    bad_recs="$bad_recs $(basename "$f")"
  fi
  pids="$pids $p" sids="$sids $s"
done
assert_eq "S8-27: three launches give three registry records" "3" "$n"
assert_eq "S8-27: every record holds a live process ID and its own session ID" "" "$bad_recs"
assert_eq "S8-27: process IDs are distinct" "3" "$(printf '%s\n' $pids | sort -u | wc -l | tr -d ' ')"
assert_eq "S8-27: session IDs are distinct" "3" "$(printf '%s\n' $sids | sort -u | wc -l | tr -d ' ')"
assert_exit "Rebuild launcher: a second launch under a registered name is refused" 65 launch w1
assert_eq "Rebuild launcher: the refused duplicate leaves the record unchanged" "$sid" "$(rec w1 .session_id)"

# ---- a session named like the iTerm2 window map is an ordinary session ---------------------
jq '.terminal.app = "iterm2"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
launch windows >/dev/null
launch windows-b >/dev/null
assert_contains "Rebuild launcher: a session named windows is listed" "$("$h" session "$run" list)" "windows	worker	running"
assert_eq "Rebuild launcher: its record is a session record" "windows" "$(rec windows .name)"
jq '.terminal.app = "tmux"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"

# ---- resume by ID keeps the given session ID ----------------------------------------
rid=0b9e4e1c-5d4f-4a8e-9a43-0123456789ab
"$h" session "$run" launch --role worker --name w4 --cwd "$proj/src" --resume "$rid" >/dev/null
assert_eq "Rebuild launcher: a resume launch records the given session ID" "$rid" "$(rec w4 .session_id)"
assert_contains "Rebuild launcher: a resume launch starts the runtime's resume form" "$(grep -F "$rid" "$HO_FAKE_CLAUDE_LOG" | head -n 1)" "--resume	$rid"
assert_eq "home#231: a resume in a terminal with no prompt is marked resumed_idle" true "$(rec w4 '.resumed_idle // false')"
assert_eq "home#231: a launch with a prompt is not marked resumed_idle" false "$(rec w1 '.resumed_idle // false' 2>/dev/null || echo false)"
assert_exit "Rebuild launcher: a resume ID that is not a UUID is refused" 65 "$h" session "$run" launch --role worker --name w5 --cwd "$proj/src" --resume 'x;y'

# ---- the session's account folder is the caller's, never the terminal's (issue #119) --------
# An iTerm2 tab starts a fresh login shell, and a tmux server keeps the environment of its
# first start. So the launcher sets the runtime's account variables (account_env in the
# runtime data) to the caller's values, or removes them when the caller has none.
ax="$base/acct-x"
mkdir -p "$ax"
jq -n --arg p "$proj" '.projects[$p].hasTrustDialogAccepted = true' > "$ax/.claude.json"
# envlog <name>: what the session process saw (the fake claude logs it right after its argv).
envlog() { grep -A1 -F -- "--session-id	$(rec "$1" .session_id)" "$HO_FAKE_CLAUDE_LOG" | grep -m1 '^env CLAUDE_CONFIG_DIR=' || true; }
CLAUDE_CONFIG_DIR=$ax HO_FAKE_TERM_ENV="CLAUDE_CONFIG_DIR=$base/acct-term" HO_FAKE_CLAUDE_SHOW_ENV=CLAUDE_CONFIG_DIR launch e1 >/dev/null
assert_eq "#119: the session gets the caller's account folder, not the terminal's other one" "env CLAUDE_CONFIG_DIR=$ax" "$(envlog e1)"
assert_eq "#119: transcript_root is the caller's account folder" "$ax" "$(rec e1 .transcript_root)"
assert_contains "#119: the launcher sets the account folder itself" "$(cat "$(rec e1 .launcher)")" "export CLAUDE_CONFIG_DIR='$ax'"
CLAUDE_CONFIG_DIR=$ax HO_FAKE_TERM_ENV="-CLAUDE_CONFIG_DIR" HO_FAKE_CLAUDE_SHOW_ENV=CLAUDE_CONFIG_DIR launch e2 >/dev/null
assert_eq "#119: the session gets the caller's account folder when the terminal has none" "env CLAUDE_CONFIG_DIR=$ax" "$(envlog e2)"
assert_eq "#119: transcript_root follows it" "$ax" "$(rec e2 .transcript_root)"
HO_FAKE_TERM_ENV="CLAUDE_CONFIG_DIR=$base/acct-stale" HO_FAKE_CLAUDE_SHOW_ENV=CLAUDE_CONFIG_DIR launch e3 >/dev/null
assert_eq "#119: a caller with no account folder: the terminal's stale one is removed" "env CLAUDE_CONFIG_DIR=" "$(envlog e3)"
assert_eq "#119: transcript_root is then the runtime's default folder" "$HOME/.claude" "$(rec e3 .transcript_root)"
assert_contains "#119: the launcher removes the variable" "$(cat "$(rec e3 .launcher)")" "unset CLAUDE_CONFIG_DIR"
cp "$user/config.json" "$base/user.keep.json"
# home#186 (item I): the launch pre-trusts in each account's own folder; the project is trusted there.
for d in "$base/acct-a" "$base/acct-home" "$HOME/.claude-work" "$HOME/.cw"; do trust_in "$d"; done
jq --arg c "echo CLAUDE_CONFIG_DIR=$base/acct-a" '.accounts = {roles: {default: "acc"}, list: {acc: {env_command: $c}}}' "$base/user.keep.json" > "$user/config.json"
CLAUDE_CONFIG_DIR=$ax HO_FAKE_TERM_ENV="CLAUDE_CONFIG_DIR=$base/acct-term" HO_FAKE_CLAUDE_SHOW_ENV=CLAUDE_CONFIG_DIR launch e4 >/dev/null
assert_eq "#119: the role's account command still wins over the caller's folder" "env CLAUDE_CONFIG_DIR=$base/acct-a" "$(envlog e4)"
assert_eq "#119: transcript_root is the account command's folder" "$base/acct-a" "$(rec e4 .transcript_root)"
jq --arg c "echo HOME=$base/acct-home" '.accounts = {roles: {default: "acc"}, list: {acc: {env_command: $c}}}' "$base/user.keep.json" > "$user/config.json"
CLAUDE_CONFIG_DIR=$ax HO_FAKE_TERM_ENV="CLAUDE_CONFIG_DIR=$base/acct-term" HO_FAKE_CLAUDE_SHOW_ENV=CLAUDE_CONFIG_DIR launch e5 >/dev/null
assert_eq "#119: an account that sets only HOME gets no folder from the caller or the terminal" "env CLAUDE_CONFIG_DIR=" "$(envlog e5)"
assert_eq "#119: transcript_root is then the default folder under the account's HOME" "$base/acct-home/.claude" "$(rec e5 .transcript_root)"
jq '.accounts = {roles: {default: "acc"}, list: {acc: {env_command: "echo \"CLAUDE_CONFIG_DIR=${CLAUDE_CONFIG_DIR:-$HOME/.claude-work}\""}}}' "$base/user.keep.json" > "$user/config.json"
CLAUDE_CONFIG_DIR=$ax HO_FAKE_TERM_ENV="CLAUDE_CONFIG_DIR=$base/acct-term" HO_FAKE_CLAUDE_SHOW_ENV=CLAUDE_CONFIG_DIR launch e9 >/dev/null
assert_eq "#119: an account command that falls back on the variable gets its own folder in the launcher" "env CLAUDE_CONFIG_DIR=$HOME/.claude-work" "$(envlog e9)"
cp "$base/user.keep.json" "$user/config.json"
bad_dir="$base/a
b"
assert_exit "#119: an account folder with a line break is refused" 65 env CLAUDE_CONFIG_DIR="$bad_dir" "$h" session "$run" launch --role worker --name e6 --cwd "$proj/src" --prompt "$base/prompt.md"
assert_exit "#119: a relative account folder is refused" 65 env CLAUDE_CONFIG_DIR=rel/dir "$h" session "$run" launch --role worker --name e7 --cwd "$proj/src" --prompt "$base/prompt.md"
assert_eq "#119: the refusal never prints the value" "" "$(env CLAUDE_CONFIG_DIR=rel/secret-x "$h" session "$run" launch --role worker --name e8 --cwd "$proj/src" --prompt "$base/prompt.md" 2>&1 | grep -F secret-x || true)"
assert_eq "#119: the record keeps the caller's account folder" "$ax" "$(rec e1 '.account_env.CLAUDE_CONFIG_DIR')"
assert_eq "#119: the record shows a caller with none as null" "true" "$(rec e3 '.account_env | has("CLAUDE_CONFIG_DIR") and .CLAUDE_CONFIG_DIR == null')"
assert_eq "#119: with an account the record keeps no caller folder" "null" "$(rec e4 '.account_env')"
# A profile without account_env falls back to config_dir.env and transcript.root_env.
printf '%s\n' '{"config_dir": {"env": "FAKE_HOME_X"}, "transcript": {"root_env": "FAKE_ROOT_Y"}}' > "$base/rt-noaenv.json"
assert_eq "#119: without account_env the folder variables of the profile are used" "FAKE_HOME_X	/x FAKE_ROOT_Y " "$(FAKE_HOME_X=/x bash -c '. "$1/lib/sessions.sh" 2>/dev/null; ho_session_account_env "$2"' _ "$HO_PLUGIN_ROOT" "$base/rt-noaenv.json" | tr '\n' ' ')"

# ---- issue #119 follow-ups ----------------------------------------------------------------
# envof <name> <VAR>: what the session process saw for VAR.
envof() { grep -A6 -F -- "--session-id	$(rec "$1" .session_id)" "$HO_FAKE_CLAUDE_LOG" | grep -m1 "^env $2=" || true; }
# (1) Credential variables never reach a launcher file, and a terminal's stale one never chooses
# the account: the launcher removes them; only the role's account command may set them.
canary="cred""canary-""Zq81"
ANTHROPIC_API_KEY=$canary CLAUDE_CODE_OAUTH_TOKEN=$canary HO_FAKE_TERM_ENV="ANTHROPIC_API_KEY=stale-term-key
ANTHROPIC_AUTH_TOKEN=stale-term-token" HO_FAKE_CLAUDE_SHOW_ENV="ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN" launch c1 >/dev/null
assert_eq "#119: a terminal's stale API key does not reach the session" "env ANTHROPIC_API_KEY=" "$(envof c1 ANTHROPIC_API_KEY)"
assert_eq "#119: a terminal's stale auth token does not reach the session" "env ANTHROPIC_AUTH_TOKEN=" "$(envof c1 ANTHROPIC_AUTH_TOKEN)"
assert_contains "#119: the launcher removes the credential variables" "$(cat "$(rec c1 .launcher)")" "unset ANTHROPIC_API_KEY"
assert_eq "#119: no credential value is written to the launcher, the record, the ledger or the launcher log" "" \
  "$(grep -rlF -- "$canary" "$run" 2>/dev/null || true)"
printf 'acct-key-value-9\n' > "$base/keyfile"
jq --arg c "printf 'ANTHROPIC_API_KEY=%s\\n' \"\$(cat $base/keyfile)\"; echo \"SEEN=\${ANTHROPIC_API_KEY:-none}\"" \
  '.accounts = {roles: {default: "acc"}, list: {acc: {env_command: $c}}}' "$base/user.keep.json" > "$user/config.json"
ANTHROPIC_API_KEY=$canary HO_FAKE_TERM_ENV="ANTHROPIC_API_KEY=stale-term-key" HO_FAKE_CLAUDE_SHOW_ENV="ANTHROPIC_API_KEY SEEN" launch c2 >/dev/null
assert_eq "#119: a key named by the role's account command reaches the session" "env ANTHROPIC_API_KEY=acct-key-value-9" "$(envof c2 ANTHROPIC_API_KEY)"
assert_eq "#119: the account command sees no terminal credential (as in the start check)" "env SEEN=none" "$(envof c2 SEEN)"
assert_eq "#119: the account's key is not written to any run file" "" "$(grep -rlF -- acct-key-value-9 "$run" 2>/dev/null || true)"
cp "$base/user.keep.json" "$user/config.json"
# (2) With no account HOME setting, the session gets the caller's HOME, not the terminal's.
HO_FAKE_TERM_ENV="HOME=$base/term-home" HO_FAKE_CLAUDE_SHOW_ENV=HOME launch c3 >/dev/null
assert_eq "#119: with no account the session gets the caller's HOME, not the terminal's" "env HOME=$HOME" "$(envof c3 HOME)"
jq --arg c "echo HOME=$base/acct-home" '.accounts = {roles: {default: "acc"}, list: {acc: {env_command: $c}}}' "$base/user.keep.json" > "$user/config.json"
HO_FAKE_TERM_ENV="HOME=$base/term-home" HO_FAKE_CLAUDE_SHOW_ENV=HOME launch c4 >/dev/null
assert_eq "#119: an account that sets HOME still wins" "env HOME=$base/acct-home" "$(envof c4 HOME)"
cp "$base/user.keep.json" "$user/config.json"
# (3) Mixed runtimes: the account command runs without the account variables of every runtime,
# in the start check and in the launcher alike.
jq '.accounts = {roles: {default: "acc"}, list: {acc: {env_command: "echo \"CLAUDE_CONFIG_DIR=${CODEX_HOME:-$HOME/.cw}\""}}}' "$base/user.keep.json" > "$user/config.json"
CODEX_HOME=$base/codex-caller HO_FAKE_TERM_ENV="CODEX_HOME=$base/codex-term" HO_FAKE_CLAUDE_SHOW_ENV=CLAUDE_CONFIG_DIR launch c5 >/dev/null
assert_eq "#119: the account command in the launcher does not see another runtime's account variable" "env CLAUDE_CONFIG_DIR=$HOME/.cw" "$(envof c5 CLAUDE_CONFIG_DIR)"
cp "$base/user.keep.json" "$user/config.json"
assert_eq "#119: the account command check removes every runtime's account and credential variables" "unset unset unset" \
  "$(CODEX_HOME=/x ANTHROPIC_API_KEY=k CLAUDE_CONFIG_DIR=/y bash -c '. "$1/lib/common.sh"; . "$1/lib/config.sh"; . "$1/lib/sessions.sh"; HO_ROOT=$1; ho_session_account_cmd "$1/runtimes/claude-code.json" "echo \${CODEX_HOME-unset} \${ANTHROPIC_API_KEY-unset} \${CLAUDE_CONFIG_DIR-unset}"' _ "$HO_PLUGIN_ROOT" 2>/dev/null)"
# (4) The record's account_env is read back: a resume must run on the account folder the
# session ran on, so a resume from a caller with another folder is refused.
mkdir -p "$base/acct-other"; cp "$ax/.claude.json" "$base/acct-other/.claude.json"
CLAUDE_CONFIG_DIR=$ax launch c6 >/dev/null
c6sid=$(rec c6 .session_id)
"$h" session "$run" close c6 >/dev/null 2>&1 || true
assert_exit "#119: a resume from a caller with another account folder is refused" 65 env CLAUDE_CONFIG_DIR="$base/acct-other" "$h" session "$run" launch --role worker --name c6r --cwd "$proj/src" --resume "$c6sid"
assert_contains "#119: the refusal names the variable" "$(env CLAUDE_CONFIG_DIR="$base/acct-other" "$h" session "$run" launch --role worker --name c6s --cwd "$proj/src" --resume "$c6sid" 2>&1 || true)" "CLAUDE_CONFIG_DIR"
assert_exit "#119: a resume from a caller with no account folder is refused too" 65 env -u CLAUDE_CONFIG_DIR "$h" session "$run" launch --role worker --name c6t --cwd "$proj/src" --resume "$c6sid"
CLAUDE_CONFIG_DIR=$ax "$h" session "$run" launch --role worker --name c6u --cwd "$proj/src" --resume "$c6sid" >/dev/null
assert_eq "#119: a resume from the same account folder starts" "$c6sid" "$(rec c6u .session_id)"

# ---- model chain a|b: a start failure falls through, the PID is the one that runs ------
jq '.models.worker = "m-bad | m-good"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
HO_FAKE_CLAUDE_FAIL_MODEL=m-bad launch w6 >/dev/null
assert_contains "Rebuild model chain: the first model is tried first" "$(grep -F "$(rec w6 .session_id)" "$HO_FAKE_CLAUDE_LOG" | head -n 1)" "--model	m-bad"
assert_contains "Rebuild model chain: a start failure falls through to the next model" "$(grep -F "$(rec w6 .session_id)" "$HO_FAKE_CLAUDE_LOG" | tail -n 1)" "--model	m-good"
w6pid=$(awk '{print $1}' "$run/sessions/w6.pid")
assert_contains "S8-27: after a fallback the launcher reports the running process" "$(ps -o command= -p "$w6pid")" "m-good"
# Codex review of #90 (P2): the first model passes the boot check, then fails within the
# grace time; list shows the process that runs now, not the first one.
HO_FAKE_CLAUDE_FAIL_MODEL=m-bad HO_FAKE_CLAUDE_FAIL_AFTER=2 launch w11 >/dev/null
first=$(rec w11 .pid)
i=0; now=$first
while [ "$now" = "$first" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); now=$(awk '{print $1}' "$run/sessions/w11.pid"); done
assert_eq "S8-27: after a late fallback the launcher reports a new process" "yes" "$([ "$now" != "$first" ] && alive "$now" && echo yes || echo no)"
assert_contains "S8-27: session list shows the process that runs now" "$("$h" session "$run" list | grep '^w11	')" "	running	$now	"
assert_eq "S8-27: after list the registry holds the process that runs now" "$now" "$(rec w11 .pid)"
# H-165: a session that took a later step of its ticket (the run wiring marks it <name>.shared)
# never starts the next model with its first step's prompt when its process ends early.
HO_FAKE_CLAUDE_FAIL_MODEL=m-bad HO_FAKE_CLAUDE_FAIL_AFTER=2 launch w13s >/dev/null
: > "$run/sessions/w13s.shared"
first=$(rec w13s .pid)
i=0; while alive "$first" && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
sleep 1
assert_eq "H-165: a shared session's launcher starts no other model" 0 \
  "$(grep -F "$(rec w13s .session_id)" "$HO_FAKE_CLAUDE_LOG" | grep -c -- "--model	m-good" || true)"
# home#216 item 9: a session ended by a stop signal (TERM, rc 143) inside the start grace is a
# normal end, not a model failure: no next model, no FATAL, an .ended note. A crash signal
# (SEGV, rc 139) still falls through to the next model.
HO_FAKE_CLAUDE_FAIL_MODEL=m-bad HO_FAKE_CLAUDE_FAIL_AFTER=2 HO_FAKE_CLAUDE_FAIL_RC=143 launch w14s >/dev/null
i=0; while [ ! -e "$run/sessions/w14s.ended" ] && [ ! -e "$run/sessions/w14s.failed" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
sleep 0.5
assert_eq "home#216: a stop signal inside the grace starts no other model and writes .ended, not .failed" "0 yes no" \
  "$(grep -F "$(rec w14s .session_id)" "$HO_FAKE_CLAUDE_LOG" | grep -c -- "--model	m-good" || true) $([ -e "$run/sessions/w14s.ended" ] && echo yes || echo no) $([ -e "$run/sessions/w14s.failed" ] && echo yes || echo no)"
assert_contains "home#216: the launcher log names the signal and says no model fallback" \
  "$(grep -F ' w14s]' "$run/logs/launcher.log")" "session ended by signal TERM (rc 143); no model fallback"
assert_eq "home#216: and has no start-failed or FATAL line" 0 \
  "$(grep -F ' w14s]' "$run/logs/launcher.log" | grep -c -e 'trying the next model' -e 'FATAL' || true)"
HO_FAKE_CLAUDE_FAIL_MODEL=m-bad HO_FAKE_CLAUDE_FAIL_AFTER=2 HO_FAKE_CLAUDE_FAIL_RC=139 launch w15s >/dev/null
i=0; while [ "$(grep -F "$(rec w15s .session_id)" "$HO_FAKE_CLAUDE_LOG" | grep -c -- "--model	m-good" || true)" = 0 ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
assert_eq "home#216: a crash signal (rc 139) inside the grace still tries the next model" 1 \
  "$(grep -F "$(rec w15s .session_id)" "$HO_FAKE_CLAUDE_LOG" | grep -c -- "--model	m-good" || true)"
jq '.session.boot_timeout_seconds = 3' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
assert_exit "Rebuild model chain: a launch where every model fails to start reports it" 69 env HO_FAKE_CLAUDE_FAIL_MODEL=m-only "$h" session "$run" launch --role worker --name w10 --cwd "$proj/src" --prompt "$base/prompt.md" --model m-only
assert_eq "Rebuild model chain: the failed launch is recorded as boot-failed" "boot-failed" "$(rec w10 .status)"
assert_eq "H-105: a boot-failed launch stops its launcher from starting the session later" yes "$([ -f "$run/sessions/w10.closing" ] && echo yes)"
assert_contains "Rebuild model chain: the launcher leaves a start-failed note that list shows" "$("$h" session "$run" list)" "start failed"
assert_exit "Rebuild model chain: an empty chain is refused" 65 launch w7 --model ' | '
assert_exit "Rebuild model chain: a model name with shell characters is refused" 65 launch w8 --model 'a;b'
# H-150 D48 (task 20a.4): a chain entry that names a role takes the role's model for the
# session's runtime from models.json; any other entry is a model name, as before.
launch w12 --model 'strong' >/dev/null
assert_contains "H-150 D48: a chain entry that names a role launches the role's model" "$(grep -F "$(rec w12 .session_id)" "$HO_FAKE_CLAUDE_LOG" | head -n 1)" "--model	$(jq -r '.roles.strong["claude-code"].model' "$HO_PLUGIN_ROOT/models.json")	"

# ---- the session record keeps the ticket the session works on (H-086, D25a) ---------------
# A soft:ticket stop decides from the record's ticket whether this session's work may go on.
launch wt --ticket 07 >/dev/null
assert_eq "H-086: the running session's record keeps its ticket" "running 7" "$(rec wt '"\(.status) \(.ticket)"')"
assert_eq "H-086: a session launched with no ticket records none" "null" "$(rec w1 .ticket)"
"$h" session "$run" close wt >/dev/null 2>&1 || true

# ---- a stopped run launches nothing -------------------------------------------------
"$h" state "$run" stop "test" >/dev/null
before=$(calls | wc -l)
assert_exit "Rebuild launcher: a launch during a stop is refused" 75 launch w9
assert_eq "Rebuild launcher: a refused launch opens no terminal" "$before" "$(calls | wc -l)"

# ---- a model name never becomes a command-line flag (PR #90 review, D37-FLOW-8) --------
# Checked on the parser itself: by this point the run above is stopped, so a launch would
# end at the STOP check before it reads the model.
for bad in "--dangerously-skip-permissions" "-p" "m-good|--permission-mode"; do
  rc=0; bash -c '. "$1/lib/sessions.sh" 2>/dev/null; ho_model_chain "$2"' _ "$HO_PLUGIN_ROOT" "$bad" >/dev/null 2>&1 || rc=$?
  assert_eq "Rebuild model chain: a model in [$bad] that starts with - is refused (exit 65)" "65" "$rc"
done
assert_eq "Rebuild model chain: a normal chain still parses" "m-a m-b " "$(bash -c '. "$1/lib/sessions.sh" 2>/dev/null; ho_model_chain "m-a|m-b"' _ "$HO_PLUGIN_ROOT" | tr '\n' ' ')"
