# shellcheck shell=bash
# Runtime profiles, the per-step launch plan and the start check (H-073, H-075, H-078, H-102;
# tasks 19.1; D30, D31, D37-RUNTIME-1, D37-RUNTIME-2, D37-RUNTIME-3).
#
# A runtime profile is one data file per tool: runtimes/<label>.json. It is read from the
# user folder ($HO_USER_DIR/runtimes) first, then from the plugin's runtimes/ folder, and
# never from a project (D37-FLOW-8: it holds launch lines). Engine code names no runtime; a
# flow step names a label, and a step without one uses config runtime.main.
#
#   "modes"          ["interactive", "noninteractive"]: what the tool can run.
#   "argv"           interactive launch: new, resume, model, title, prompt (lib/sessions.sh)
#   "noninteractive" {"argv": [...], "prompt": [...], "resume": [...]}: launch without a terminal
#   "argv.effort", "noninteractive.effort" optional: how the role's reasoning effort is passed
#                    ({effort}); a profile without them passes none (home#186 D1)
#   "noninteractive.prompt_stdin" optional: the arguments that make the runtime read its prompt from
#                    standard input ([] when it does so with no prompt argument). The checks on
#                    untrusted text use it, so no other process sees the text in an argument list;
#                    a profile without it gets the prompt as an argument (#340)
#   "headless"       optional: the runtime can run with no terminal at all (session.mode
#                    headless): session_id_prefix and header_mark (its own session ID in the
#                    banner of its error output), resume_target (the resumed ID, before the
#                    prompt), resume_permissions and resume_sandbox (flags a resume takes
#                    instead of permissions and sandbox). A runtime without it is refused there.
#   "argv.tier", "noninteractive.tier" optional: how the role's service tier is passed ({tier},
#                    models.roles.<role>.<runtime>.tier in the user config only, D86); a profile
#                    without them passes none
#   "argv.hook_trust" optional: flags after argv.new or argv.resume unless the user config sets
#                    session.bypass_hook_trust to false, or the session's folders hold
#                    project hook files (project_hooks)
#   "sandbox"        {"read-only": [...]}: flags for a review step that runs without a terminal;
#                    "no-tools": [...] runs with no tool at all (the readiness judge, lib/intake.sh;
#                    without it the judge runs without the tool limit and notes that, D65);
#                    "reduced-tools": [...] optional, for a runtime with no no-tools mode: the
#                    flags that cut what tools it can (the judge and the vote still count as
#                    without the tool limit; second review of PR #192)
#   "skill_call", "session_log", "limits", "capabilities": the other D31 fields (data only here)
#   "config_dir"     {"env": "<VAR>", "default": "{home}/..."}: the tool's own folder
#   "check"          {"argv": [...], "expect": "<regex>", "timeout_seconds": n}: present and
#                    logged in when it exits 0 within the time and, if set, prints a match
#   "skill_paths"    path patterns ({config_dir}, {home}, {skill}); "plugin_skill_paths" for a
#                    "plugin:name" skill ({plugin}, {name}). A skill is installed when one matches.
#   "agent_paths"    path patterns ({config_dir}, {home}, {agent}) for an agent a flow names.
#   "install"        the install and login step to print.
#   "install_command" optional argument list that installs the command (D49); run only by
#                    "flow install" after a person's yes, never by the start check.
#
# Mode (D30, H-102): a step runs interactively in a terminal when its runtime can. Otherwise
# it runs without a terminal: a review step (kind "review") runs read-only; any other step is
# the stated exception of D37-RUNTIME-2 and is marked experimental. A profile with
# "review_mode": "noninteractive" runs its review steps without a terminal and
# read-only even though it can run in one, as before it had a terminal mode.
#
# Requires lib/common.sh, lib/config.sh, lib/flow.sh and lib/sessions.sh (account and binary
# guards). Exit codes: 78 config or profile error, 69 the start check found missing items.

HO_EXIT_UNAVAILABLE=69

# ho_rt_file <label>: print the runtime profile file for a label (user folder first).
ho_rt_file() {
  local label=${1-} udir f
  case $label in
    '' | -* | *[!a-z0-9-]*) printf 'harness: bad runtime name [%s]: use a-z, 0-9 and -\n' "$label" >&2; exit "$HO_EXIT_FLOW" ;;
  esac
  udir=$(dirname "$(ho_user_config)")
  for f in "$udir/runtimes/$label.json" "$HO_ROOT/runtimes/$label.json"; do
    [ -f "$f" ] && { printf '%s\n' "$f"; return 0; }
  done
  printf 'harness: runtime profile %s not found (looked in %s/runtimes and %s/runtimes; a project cannot add one)\n' \
    "$label" "$udir" "$HO_ROOT" >&2
  exit "$HO_EXIT_FLOW"
}

# ho_rt_check <file>: exit 78 unless the file is a whole runtime profile.
ho_rt_check() {
  local f=$1 why
  why=$(jq -rs '
    def strs: type == "array" and all(type == "string" and (test("[[:cntrl:]]") | not));
    def line: type == "string" and length > 0 and (test("[[:cntrl:]]") | not);
    if length != 1 then "the file must hold exactly one JSON object" else .[0] |
    if type != "object" then "not a JSON object"
    elif .schemaVersion != 2 then "schemaVersion must be 2"
    elif (.command | line | not) then "command must be one line of text"
    elif (.modes | type) != "array" or (.modes | length) == 0 or (.modes | any(IN("interactive", "noninteractive") | not)) then
      "modes must list interactive and/or noninteractive"
    elif (.modes | index("interactive")) != null and ((.argv.new | strs | not) or (.argv.prompt | strs | not)) then
      "an interactive runtime needs argv.new and argv.prompt"
    elif (.modes | index("noninteractive")) != null and ((.noninteractive.argv | strs | not) or (.noninteractive.prompt | strs | not)) then
      "a non-interactive runtime needs noninteractive.argv and noninteractive.prompt"
    elif [.argv.effort, .argv.hook_trust, .noninteractive.effort, .argv.tier, .noninteractive.tier, .noninteractive.prompt_stdin] | any(. != null and (strs | not)) then
      "argv.effort, argv.hook_trust, noninteractive.effort, argv.tier, noninteractive.tier and noninteractive.prompt_stdin must be argument lists"
    elif has("sandbox") and ((.sandbox | type) != "object" or (.sandbox | to_entries | any(.value | strs | not))) then
      "sandbox must map names to argument lists"
    elif has("sandbox_features") and ((.sandbox_features | type) != "object"
      or ([.sandbox_features.list, .sandbox_features.flag, .sandbox_features.off] | any(strs | not))
      or (.sandbox_features.required != null and (.sandbox_features.required | strs | not))) then
      "sandbox_features needs list, flag and off as argument lists, and required as a list of names"
    elif has("headless") and ((.headless | type) != "object"
      or ([.headless.session_id_prefix, .headless.header_mark] | any(. != null and (line | not)))
      or (.headless.resume_target != null and (.headless.resume_target | strs | not))
      or ([.headless.resume_permissions, .headless.resume_sandbox] | any(. != null and ((type != "object") or (to_entries | any(.value | strs | not)))))
      or ((.modes | index("noninteractive")) == null) or (.noninteractive.resume | strs | not)) then
      "headless must be an object (session_id_prefix and header_mark one line each, resume_target an argument list, resume_permissions and resume_sandbox maps of argument lists) on a runtime with noninteractive.resume"
    elif ([.skill_call, .session_log, .limits, .install] | any(line | not)) then
      "skill_call, session_log, limits and install must be one line of text each"
    elif has("install_command") and ((.install_command | strs | not) or (.install_command | length) == 0 or (.install_command[0] == "")) then
      "install_command must be a non-empty list of arguments (D49)"
    elif (.capabilities | type) != "object" then "capabilities must be an object"
    elif (.config_dir.default | line | not)
      or ((.config_dir | has("env")) and (.config_dir.env | (type != "string") or (test("\\A[A-Z_][A-Z0-9_]*\\z") | not))) then
      "config_dir needs a default and, if set, an env variable name"
    elif has("account_env") and ((.account_env | type) != "array" or (.account_env | any((type != "string") or (test("\\A[A-Z_][A-Z0-9_]*\\z") | not)))) then
      "account_env must list variable names"
    elif (.check.argv | strs | not) or ((.check | has("expect")) and (.check.expect | line | not)) then
      "check needs argv, and an optional expect"
    elif (.check | has("timeout_seconds")) and ((.check.timeout_seconds | type) != "number"
      or .check.timeout_seconds != (.check.timeout_seconds | floor) or .check.timeout_seconds < 1 or .check.timeout_seconds > 600) then
      "check.timeout_seconds must be a whole number of seconds from 1 to 600, not \(.check.timeout_seconds | tojson)"
    elif (.skill_paths | strs | not) or (.skill_paths | length) == 0 then "skill_paths must list at least one path pattern"
    elif has("plugin_skill_paths") and (.plugin_skill_paths | strs | not) then "plugin_skill_paths must be a list of path patterns"
    elif has("agent_paths") and ((.agent_paths | strs | not) or (.agent_paths | length) == 0) then "agent_paths must list at least one path pattern"
    else "" end end' "$f" 2>/dev/null) || why="not readable JSON"
  [ -z "$why" ] || { printf 'harness: runtime profile %s is not valid: %s\n' "$f" "$why" >&2; exit "$HO_EXIT_FLOW"; }
}

# ho_rt_feature_flags <profile>: the feature switches of sandbox.reduced-tools as a JSON list of
# arguments (second review of PR #192). A profile without sandbox_features gives []. The
# runtime's own feature list (the command, then sandbox_features.list; the first word of each
# line) is read once per run, with a 30 s limit, and kept in <run>/runtime-features/<label>.txt;
# an empty or failed read is not kept, so the next call reads again. Each name of
# sandbox_features.off that the runtime lists becomes sandbox_features.flag with {feature}; an
# unknown name is left out, because the runtime refuses one. Exit 3, with HO_RT_FEAT_MISSING
# (space-separated names), when a name of sandbox_features.required is not listed: then nothing
# that needs those switches may run (fail closed).
ho_rt_feature_flags() {
  local prof=$1 label cache="" known="" tmp i=0 f miss=""
  HO_RT_FEAT_MISSING=""
  jq -e '.sandbox_features | type == "object"' "$prof" >/dev/null 2>&1 || { echo '[]'; return 0; }
  label=$(basename "$prof" .json)
  [ -z "${HO_RUN_DIR-}" ] || cache="$HO_RUN_DIR/runtime-features/$label.txt"
  if [ -n "$cache" ] && [ -s "$cache" ]; then
    known=$(cat "$cache")
  else
    tmp=$(mktemp "${TMPDIR:-/tmp}/ho-features.XXXXXX") || return 3
    local -a cmd=()
    while IFS= read -r -d '' f; do cmd+=("$f"); done < <(jq -j '[.command] + .sandbox_features.list | .[] | ., "\u0000"' "$prof")
    ( ho_group_start "${cmd[@]}" < /dev/null > "$tmp" 2>/dev/null
      pid=$HO_GROUP_PID
      while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 150 ]; do sleep 0.2; i=$((i + 1)); done
      if kill -0 "$pid" 2>/dev/null; then ho_group_stop "$pid"; exit 124; fi
      wait "$pid" ) && known=$(LC_ALL=C sed -n 's/^\([a-z0-9_][a-z0-9_.]*\)[[:space:]].*/\1/p' "$tmp")
    rm -f "$tmp"
    if [ -n "$known" ] && [ -n "$cache" ]; then
      { mkdir -p "$(dirname "$cache")" && printf '%s\n' "$known" | ho_atomic_write "$cache"; } || true
    fi
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    printf '%s\n' "$known" | grep -qxF -- "$f" || miss="$miss $f"
  done < <(jq -r '.sandbox_features.required // [] | .[] | strings' "$prof")
  if [ -n "$miss" ]; then HO_RT_FEAT_MISSING=${miss# }; return 3; fi
  jq -c --arg k "$known" '($k | split("\n")) as $ks | .sandbox_features.flag as $fl
    | [.sandbox_features.off[] | strings | . as $f | select($ks | index([$f]) != null) | $fl[] | gsub("\\{feature\\}"; $f)]' "$prof"
}

# ho_rt_toolless_argv <profile> <session-id> <model> <effort> <prompt> <none 0|1>: the command
# line of a check that runs without a terminal and on untrusted text (the readiness judge, the
# path vote, the permission-prompt analysis), NUL-separated: the command, noninteractive.argv,
# the model (noninteractive.model, else argv.model; none for an empty model), the effort
# (noninteractive.effort; none for an empty effort or a profile without the key, home#186 D1),
# sandbox.no-tools (with <none> 1 or none in the profile: sandbox.reduced-tools, else nothing),
# and the prompt (with noninteractive.prompt_stdin it is not in the arguments: ho_rt_toolless_stdin gives
# it on standard input). One builder for all three (home#186 D2).
# [tier]: the role's service tier (noninteractive.tier, D86); none when empty or not in the profile.
# With the reduced tools of a profile that has sandbox_features, the feature switches the
# installed runtime knows (ho_rt_feature_flags) follow them; a required one it does not know
# gives no command line at all (exit 3, fail closed).
ho_rt_toolless_argv() {
  local feat='[]' p=$5
  ! ho_rt_prompt_on_stdin "$1" || p=""
  if [ "$6" = 1 ] || ! jq -e '.sandbox["no-tools"] | type == "array"' "$1" >/dev/null 2>&1; then
    feat=$(ho_rt_feature_flags "$1") || return 3
  fi
  jq -j --arg sid "$2" --arg m "$3" --arg e "$4" --arg p "$p" --arg none "$6" --arg t "${7-}" --argjson feat "$feat" '
    [.command] + (.noninteractive.argv | map(gsub("\\{session_id\\}"; $sid)))
    + (if $m == "" then [] else ((.noninteractive.model // .argv.model // []) | map(if . == "{model}" then $m else . end)) end)
    + (if $e == "" then [] else ((.noninteractive.effort // []) | map(gsub("\\{effort\\}"; $e))) end)
    + (if $t == "" then [] else ((.noninteractive.tier // []) | map(gsub("\\{tier\\}"; $t))) end)
    + (if $none == "1" or (.sandbox["no-tools"] | type) != "array" then (.sandbox["reduced-tools"] // []) + $feat else .sandbox["no-tools"] end) + (.noninteractive.prompt_stdin // (.noninteractive.prompt | map(if . == "{prompt}" then $p else . end)))
    | .[] | ., "\u0000"' "$1"
}

ho_rt_prompt_on_stdin() { jq -e '.noninteractive.prompt_stdin | type == "array"' "$1" >/dev/null 2>&1; }
# ho_rt_toolless_stdin <profile> <prompt>: the standard input of that check: the prompt, or nothing.
ho_rt_toolless_stdin() { ! ho_rt_prompt_on_stdin "$1" || printf '%s\n' "$2"; }

# ho_rt_err_tail <file>: the last non-empty line of a check's error output, for the ledger
# (home#186 A1): control characters removed, the home folder path written as ~, e-mail
# addresses removed, cut to 200 characters. Only that one line is kept: the error output of a
# run on untrusted text also echoes the prompt and the run's own work, and a failed start
# (a refused folder, a login, a limit) says why on its last line.
ho_rt_err_tail() {
  [ -s "${1-}" ] || return 0
  LC_ALL=C tr -d '\r' < "$1" | grep -v '^[[:space:]]*$' | tail -n 1 \
    | jq -Rr --arg home "${HOME:-}" 'gsub("[[:cntrl:]]"; " ")
        | (if ($home | length) > 1 then split($home) | join("~") else . end)
        | gsub("[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+"; "[address removed]")
        | .[:200]' 2>/dev/null || true
}

# ho_flow_plan_rows <flow>: after ho_flow_load, one JSON line per step that is on:
# {n, id, when, title, runtime, file, mode, owner, note, launch, kind, skills, agents}.
ho_flow_plan_rows() {
  local main row rt f n=0 errf
  main=$(ho_cfg '.runtime.main' '') || exit $?
  local smode
  smode=$(ho_session_mode_setting) || exit 78
  errf=$(mktemp "${TMPDIR:-/tmp}/ho-plan-err.XXXXXX") || ho_die "mktemp failed"
  # shellcheck disable=SC2064
  trap "rm -f '$errf'" EXIT
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    n=$((n + 1))
    rt=$(printf '%s' "$row" | jq -r --arg main "$main" '.runtime // $main')
    if [ -z "$rt" ]; then
      printf 'harness: flow %s: step %s names no runtime and config runtime.main is not set\n' \
        "$HO_FLOW_NAME" "$(printf '%s' "$row" | jq -r .id)" >&2
      exit "$HO_EXIT_FLOW"
    fi
    f=$(ho_rt_file "$rt") || exit $?
    ho_rt_check "$f"
    # session.mode headless: every step runs without a terminal, on a runtime that can (78).
    if [ "$smode" = headless ]; then ho_session_headless_ok "$f" || exit 78; fi
    printf '%s' "$row" | jq -c --arg n "$n" --arg rt "$rt" --arg f "$f" --arg hl "$smode" --slurpfile p "$f" '
      $p[0] as $p
      | (if $hl != "headless" and ($p.modes | index("interactive")) != null
           and (.kind != "review" or $p.review_mode != "noninteractive" or ($p.modes | index("noninteractive")) == null)
         then "interactive" else "noninteractive" end) as $mode
      | (if $mode == "interactive" then [$p.command] + $p.argv.new + ($p.argv.hook_trust // []) + $p.argv.prompt
         else [$p.command] + $p.noninteractive.argv
           + (if .kind == "review" then ($p.sandbox["read-only"] // null) else [] end)
           + $p.noninteractive.prompt end) as $launch
      | if $mode == "noninteractive" and .kind == "review" and (($p.sandbox["read-only"] | type) != "array") then
          error("review step \(.id) runs without a terminal on runtime \($rt), so it must run read-only, and the profile has no sandbox.read-only")
        else {n: ($n | tonumber), id, when, title, runtime: $rt, file: $f, mode: $mode, owner, kind: (.kind // ""),
              skills: (.skills // []), agents: (.agents // []), model: (.model // ""),
              note: (if $hl == "headless" then "headless" elif $mode == "noninteractive" and .kind != "review" then "experimental" else "-" end),
              launch: ($launch | join(" "))} end' 2>"$errf" || {
      printf 'harness: flow %s: cannot plan step %s: %s\n' "$HO_FLOW_NAME" "$(printf '%s' "$row" | jq -r .id)" \
        "$(sed -e 's/^jq: error (at <stdin>:[0-9]*): //' "$errf")" >&2
      exit "$HO_EXIT_FLOW"
    }
  done <<EOF_ROWS
$(jq -c '(.system.steps // []) as $own | .steps[] | select(.enabled != false)
  | . + {owner: (if (.id | IN($own[])) then "system" else "harness" end)}' "$HO_FLOW_JSON")
EOF_ROWS
}

# harness flow plan <flow>: the flow's steps with runtime, mode, owner, note and launch line.
ho_flow_plan() {
  local rows
  ho_flow_load "$1"
  HO_FLOW_NAME=$1
  rows=$(ho_flow_plan_rows "$1") || exit $?
  # --json: the rows as the engine uses them (the orchestrator launches each step from them).
  [ "${2-}" != --json ] || { printf '%s\n' "$rows"; return 0; }
  printf '%s\n' "$rows" | jq -r '"\(.n)\t\(.id)\t\(.when)\t\(.title)\t\(.runtime)\t\(.mode)\t\(.owner)\t\(.note)\t\(.launch)"'
}

# ho_rt_probe <seconds> <outfile> <cmd...>: run cmd with stdin from /dev/null and a time limit.
# Returns its exit code, or 124 when it did not answer in time; then the process group it was
# started in is stopped, so a child it left behind goes too (H-103: by exact ID, never by name).
ho_rt_probe() {
  local t=$1 out=$2 pid i=0 rc=0
  shift 2
  ho_group_start "$@" < /dev/null > "$out" 2>&1
  pid=$HO_GROUP_PID
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$i" -ge $((t * 10)) ]; then
      ho_group_stop "$pid"
      return 124
    fi
    sleep 0.1
    i=$((i + 1))
  done
  wait "$pid" || rc=$?
  return "$rc"
}

# ho_rt_home <account-pairs>: the HOME a launched session gets. The launcher exports the
# caller's HOME (issue #119), then the account's variables on top (lib/sessions.sh), so the
# account's HOME wins over the caller's, and the terminal's own HOME is never used.
ho_rt_home() {
  local h
  h=$(printf '%s\n' "$1" | awk -F '\t' '$1 == "HOME" { v = $2 } END { print v }')
  [ -n "$h" ] || h=${HOME-}
  printf '%s\n' "$h"
}

# ho_rt_config_dir <profile> <account-pairs>: the tool's own folder, as a launched session gets
# it (issue #119): from the account's variables; with no account, from the caller's environment;
# then the profile default under the session's HOME. With an account the launcher removes the
# account variables of every runtime (ho_session_scrub_names) before the account command, so the
# caller's value of such a variable is not used here either.
ho_rt_config_dir() {
  local f=$1 pairs=$2 var dir=""
  var=$(jq -r '.config_dir.env // ""' "$f")
  if [ -n "$var" ]; then
    dir=$(printf '%s\n' "$pairs" | awk -F '\t' -v k="$var" '$1 == k { v = $2 } END { print v }')
    if [ -z "$dir" ] && { [ -z "$pairs" ] || ! ho_session_scrub_names account | grep -qxF "$var"; }; then
      dir=$(printenv "$var" || true)
    fi
  fi
  [ -n "$dir" ] || dir=$(jq -r --arg home "$(ho_rt_home "$pairs")" '.config_dir.default | gsub("\\{home\\}"; $home)' "$f")
  printf '%s\n' "$dir"
}

# harness flow preflight <flow>: the start check of D37-RUNTIME-3. Every runtime a step uses
# must be on PATH (outside the project) and logged in; every skill a step names (and, for a
# system's steps, the system's skills) must be installed for that step's runtime. The whole
# check runs first; then every missing item is printed in one list with its install step, and
# the exit is 69. Nothing is installed. Install text from a project flow is printed marked as
# not checked, because anyone who can write to the repository can change it.
ho_flow_preflight() {
  local flow=$1 rows proj acct="" pairs="" missing="" tmpd rt f cmd cmdpath t rc expect out tmo
  local -a envs=() argv=()
  local a
  ho_flow_load "$flow"
  HO_FLOW_NAME=$flow
  # harness doctor checks an unsaved plan (the first setup, H-152) in the project it names.
  proj=$(ho_project_root 2>/dev/null) || proj=${HO_DOCTOR_PROJECT:-}
  [ -n "$proj" ] || { echo "harness: the start check needs a project (a folder with .harness/config.json)" >&2; exit "$HO_EXIT_FLOW"; }
  HO_PROJECT_DIR=$proj
  rows=$(ho_flow_plan_rows "$flow") || exit $?
  tmpd=$(mktemp -d "${TMPDIR:-/tmp}/ho-preflight.XXXXXX") || ho_die "mktemp failed"
  # shellcheck disable=SC2064
  trap "rm -rf '$tmpd'" EXIT
  # The checks run with the account of the worker role, as the steps will (D37-SESSIONS-5).
  # ho_session_account runs the account command once and keeps what it printed; it is not run
  # again here.
  HO_SESSION_ACCOUNT_ENV=""
  # It runs as in the launcher, with the account variables of the runtime sessions launch on
  # (runtime.main) removed (issue #119).
  local mainprof
  mainprof=$(ho_runtime_profile 2>/dev/null) || mainprof=""
  # harness doctor (H-154) also checks the login of another role's account (HO_PREFLIGHT_ROLE).
  ho_session_account "${HO_PREFLIGHT_ROLE:-worker}" "" "$mainprof" > "$tmpd/acct" || exit $?
  acct=$(cat "$tmpd/acct")
  # An account on the normal login (normal_login: true) has no variables: the checks run as the
  # caller's own login, like its sessions.
  if [ -n "$acct" ] && [ -n "$HO_SESSION_ACCOUNT_ENV" ]; then
    pairs=$(printf '%s\n' "$HO_SESSION_ACCOUNT_ENV" | ho_account_env_parse) || {
      echo "harness: the account command of the worker role printed no usable KEY=VALUE line" >&2; exit "$HO_EXIT_DATA"; }
    while IFS= read -r t; do [ -n "$t" ] && envs+=("${t%%"$(printf '\t')"*}=${t#*"$(printf '\t')"}"); done <<EOF_ENV
$pairs
EOF_ENV
  fi
  add() { missing="$missing- $1
"; }
  # D49: each missing item that an install could fix is also written to the offer list, with
  # where its install command comes from: the user config (setup.install_commands, key
  # <kind>:<name>), a runtime profile (install_command; a project cannot add one), the project
  # flow (not checked, never run) or nowhere. Only "flow install" reads the list.
  local offers="${HO_FLOW_OFFER_FILE:-$tmpd/offers}" ucfg
  ucfg=$(ho_user_config)
  : > "$offers"
  offer() { # <key> [<runtime profile>]
    local key=$1 prof=${2-} argv
    argv=$( { [ ! -f "$ucfg" ] || jq -c --arg k "$key" '.setup.install_commands[$k] // empty' "$ucfg" 2>/dev/null; } | head -n 1)
    if [ -n "$argv" ]; then printf '%s\tuser config\t%s\n' "$key" "$argv" >> "$offers"; return; fi
    if [ -n "$prof" ]; then
      argv=$(jq -c '.install_command // empty' "$prof")
      [ -z "$argv" ] || { printf '%s\truntime profile %s\t%s\n' "$key" "$prof" "$argv" >> "$offers"; return; }
    fi
    if [ "$HO_FLOW_ORIGIN" = project ]; then printf '%s\tproject\t\n' "$key" >> "$offers"
    else printf '%s\tnone\t\n' "$key" >> "$offers"; fi
  }
  local src_note=""
  [ "$HO_FLOW_ORIGIN" != project ] || src_note=" (from the project flow $HO_FLOW_JSON, not checked)"

  # Runtimes, each once, in step order. With HO_PREFLIGHT_LOGIN_ONLY (harness doctor, for a role
  # other than the worker) only the main runtime's login is checked: that role runs no flow step.
  local rts
  rts=$(printf '%s\n' "$rows" | jq -r '.runtime' | awk '!seen[$0]++')
  [ -z "${HO_PREFLIGHT_LOGIN_ONLY:-}" ] || rts=$(ho_cfg '.runtime.main' '')
  for rt in $rts; do
    f=$(ho_rt_file "$rt")
    cmd=$(jq -r .command "$f")
    t=$(jq -r '.install' "$f")
    # Look the command up on the same clean PATH a launched session gets.
    cmdpath=$(PATH=$(ho_session_clean_path) command -v "$cmd" 2>/dev/null || true)
    case $cmdpath in
      /*) ;;
      *) add "runtime $rt: command $cmd not found. Install step: $t"; offer "runtime:$rt" "$f"; continue ;;
    esac
    if ! ho_session_runtime_path_ok "$cmdpath" 2>/dev/null; then
      add "runtime $rt: command $cmd resolves to $cmdpath, inside the project; it is never run. Install step: $t"
      continue
    fi
    # A whole number (ho_rt_check); floor prints 1.0 or 2e1 the way shell arithmetic reads it.
    tmo=$(jq -r '(.check.timeout_seconds // 20) | floor' "$f")
    argv=()
    # The login check runs as the launcher runs a session (issue #119): never with a credential
    # variable of the caller (the launcher removes them; only the account command may set one),
    # and with an account also without the account variables of every runtime; the account's
    # own come after.
    local -a unsets=()
    while IFS= read -r a; do [ -n "$a" ] && unsets+=(-u "$a"); done <<EOF_UNSET
$(ho_session_scrub_names credential)
$([ -z "$pairs" ] || ho_session_scrub_names account)
EOF_UNSET
    while IFS= read -r a; do [ -n "$a" ] && argv+=("$a"); done <<EOF_ARGV
$(jq -r '.check.argv[]' "$f")
EOF_ARGV
    rc=0
    ho_rt_probe "$tmo" "$tmpd/check.out" \
      /usr/bin/env ${unsets[@]+"${unsets[@]}"} PATH="$(ho_session_clean_path)" ${envs[@]+"${envs[@]}"} "$cmdpath" ${argv[@]+"${argv[@]}"} || rc=$?
    expect=$(jq -r '.check.expect // ""' "$f")
    if [ "$rc" -eq 124 ]; then
      add "runtime $rt: the login check did not answer within $tmo s. Install step: $t"
    elif [ "$rc" -ne 0 ]; then
      add "runtime $rt: not logged in (the login check exited $rc). Install step: $t"
    elif [ -n "$expect" ] && ! jq -Rse --arg re "$expect" 'test($re)' "$tmpd/check.out" >/dev/null 2>&1; then
      add "runtime $rt: not logged in (the login check output does not show a login). Install step: $t"
    fi
    # harness doctor (H-154, D68) asks for the facts it adds, read in the same environment as the
    # login check: the version, the runtime's own check and the runtime's folder.
    if [ -n "${HO_PREFLIGHT_FACTS:-}" ]; then
      ho_rt_facts "$HO_PREFLIGHT_FACTS" "$rt" "$f" "$cmdpath" "$pairs" \
        /usr/bin/env ${unsets[@]+"${unsets[@]}"} PATH="$(ho_session_clean_path)" ${envs[@]+"${envs[@]}"}
    fi
  done
  if [ -n "${HO_PREFLIGHT_LOGIN_ONLY:-}" ]; then
    [ -z "$missing" ] || { printf '%s' "$missing"; exit "$HO_EXIT_UNAVAILABLE"; }
    return 0
  fi

  # Skills: (skill, runtime) pairs, each once.
  local need skill dir home pattern found install
  need=$(printf '%s\n' "$rows" | jq -r --slurpfile flow "$HO_FLOW_JSON" '
    ($flow[0].system.skills // []) as $sys
    | (.skills + (if .owner == "system" then $sys else [] end))[] as $s | "\($s)\t\(.runtime)"' | awk '!seen[$0]++')
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    skill=${t%%"$(printf '\t')"*}
    rt=${t#*"$(printf '\t')"}
    f=$(ho_rt_file "$rt")
    home=$(ho_rt_home "$pairs")
    dir=$(ho_rt_config_dir "$f" "$pairs")
    found=0
    while IFS= read -r pattern; do
      [ -n "$pattern" ] || continue
      if compgen -G "$pattern" >/dev/null 2>&1; then found=1; break; fi
    done <<EOF_PAT
$(jq -r --arg d "$dir" --arg home "$home" --arg s "$skill" '
  ($s | split(":")) as $p
  | (if ($p | length) == 2 then (.plugin_skill_paths // []) else .skill_paths end)[]
  | gsub("\\{config_dir\\}"; $d) | gsub("\\{home\\}"; $home) | gsub("\\{skill\\}"; $s)
  | gsub("\\{plugin\\}"; $p[0]) | gsub("\\{name\\}"; ($p[1] // $p[0]))' "$f")
EOF_PAT
    if [ "$found" -eq 0 ]; then
      install=$(jq -r --arg s "$skill" '.install[$s] // (if ((.system.skills // []) | index($s)) != null then .system.install else null end) // ""' "$HO_FLOW_JSON")
      if [ -n "$install" ]; then install="Install step: $install$src_note"; else install="No install step given in the flow."; fi
      add "skill $skill for runtime $rt: not installed in $dir. $install"
      offer "skill:$skill"
    fi
  done <<EOF_NEED
$need
EOF_NEED

  # Agents (H-073: every technology the flow names): (agent, runtime) pairs, each once, as for
  # skills. A runtime whose profile has no agent_paths cannot show an agent, so it counts as missing.
  need=$(printf '%s\n' "$rows" | jq -r --slurpfile flow "$HO_FLOW_JSON" '
    ($flow[0].system.agents // []) as $sys
    | (.agents + (if .owner == "system" then $sys else [] end))[] as $s | "\($s)\t\(.runtime)"' | awk '!seen[$0]++')
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    skill=${t%%"$(printf '\t')"*}
    rt=${t#*"$(printf '\t')"}
    f=$(ho_rt_file "$rt")
    install=$(jq -r --arg s "$skill" '.install[$s] // (if ((.system.agents // []) | index($s)) != null then .system.install else null end) // ""' "$HO_FLOW_JSON")
    if [ -n "$install" ]; then install="Install step: $install$src_note"; else install="No install step given in the flow."; fi
    if [ "$(jq -r 'has("agent_paths")' "$f")" != true ]; then
      add "agent $skill for runtime $rt: cannot be checked, because the runtime profile $f gives no agent_paths. $install"
      continue
    fi
    dir=$(ho_rt_config_dir "$f" "$pairs")
    found=0
    while IFS= read -r pattern; do
      [ -n "$pattern" ] || continue
      if compgen -G "$pattern" >/dev/null 2>&1; then found=1; break; fi
    done <<EOF_APAT
$(jq -r --arg d "$dir" --arg home "$(ho_rt_home "$pairs")" --arg a "$skill" '.agent_paths[]
  | gsub("\\{config_dir\\}"; $d) | gsub("\\{home\\}"; $home) | gsub("\\{agent\\}"; $a)' "$f")
EOF_APAT
    [ "$found" -eq 1 ] || { add "agent $skill for runtime $rt: not installed in $dir. $install"; offer "agent:$skill"; }
  done <<EOF_ANEED
$need
EOF_ANEED

  printf '%s\n' "$rows" | jq -r 'select(.note == "experimental")
    | "experimental, untested: step \(.id) runs on \(.runtime) without a terminal and is not a review step (D37-RUNTIME-2)"'
  if [ -n "$missing" ]; then
    printf 'start check for flow %s: %s missing; nothing was installed:\n%s' "$flow" "$(printf '%s' "$missing" | grep -c '^- ')" "$missing"
    if cut -f2 "$offers" | grep -qv -e '^project$' -e '^none$'; then
      printf 'A person present at the start may set up the items with a trusted install command after a yes: harness flow install %s --yes\n' "$flow"
    fi
    exit "$HO_EXIT_UNAVAILABLE"
  fi
  printf 'start check OK: flow %s, runtimes %s\n' "$flow" "$(printf '%s\n' "$rows" | jq -r '.runtime' | awk '!seen[$0]++' | tr '\n' ' ' | sed 's/ $//')"
}

# harness flow install <flow> --yes [--unattended]: D49 (H-073, closes OPEN-RP-1). An attended
# start may set up what the start check found missing, only after the person's yes (--yes, which
# the /harness:run session passes after it asked) and only while the person is present. An
# unattended start, a restart, a resume and any call from inside a harness run or session never
# install: they stop (exit 73) with an attention notice. Only a trusted install command runs: an
# argument list from a runtime profile (install_command; a shipped or user profile, a project
# cannot add one) or from the user config (setup.install_commands, key <kind>:<name>). An install
# step from a repository file is shown as not checked and never run, and a project config that
# holds install commands is refused (D37-FLOW-8 a). The program is looked up on the clean PATH and
# is never one inside the project (D61); it runs with the clean PATH from a new empty folder. No
# shell reads the command. The whole check runs again
# afterwards, and its exit code is the result.
ho_flow_install() {
  local flow="" yes=0 unatt=0 proj ucfg offers rc key src argv seen=""
  while [ $# -gt 0 ]; do
    case $1 in
      --yes) yes=1 ;;
      --unattended) unatt=1 ;;
      -*) ho_flow_usage; exit "$HO_EXIT_USAGE" ;;
      *) [ -z "$flow" ] || { ho_flow_usage; exit "$HO_EXIT_USAGE"; }; flow=$1 ;;
    esac
    shift
  done
  [ -n "$flow" ] || { ho_flow_usage; exit "$HO_EXIT_USAGE"; }
  ho_install_attended_check "$unatt" "/harness:run"
  [ "$yes" = 1 ] || { echo "harness: flow install runs install commands only after the person's yes (--yes); nothing was installed" >&2; exit "$HO_EXIT_USAGE"; }
  proj=$(ho_project_root 2>/dev/null) || { echo "harness: flow install needs a project (a folder with .harness/config.json)" >&2; exit "$HO_EXIT_FLOW"; }
  # The guards below (ho_session_clean_path, ho_session_runtime_path_ok) read HO_PROJECT_DIR in
  # this process; the start check sets it only in its subshell (D61).
  # shellcheck disable=SC2034
  HO_PROJECT_DIR=$proj
  ho_install_project_config_check "$proj"
  ucfg=$(ho_user_config)
  if [ -f "$ucfg" ] && ! jq -e '(.setup.install_commands // {}) | type == "object" and (to_entries | all(
      (.key | test("\\A(runtime|skill|agent):[a-z0-9][a-z0-9:-]*\\z"))
      and (.value | type == "array" and length > 0 and all(type == "string") and .[0] != ""
           and all(test("[[:cntrl:]]") | not))))' "$ucfg" >/dev/null 2>&1; then
    echo "harness: setup.install_commands in $ucfg must map <runtime|skill|agent>:<name> to a non-empty list of arguments" >&2
    exit "$HO_EXIT_FLOW"
  fi
  offers=$(mktemp "${TMPDIR:-/tmp}/ho-offers.XXXXXX") || ho_die "mktemp failed"
  rc=0
  ( HO_FLOW_OFFER_FILE=$offers ho_flow_preflight "$flow" ) || rc=$?
  if [ "$rc" -ne "$HO_EXIT_UNAVAILABLE" ]; then rm -f "$offers"; exit "$rc"; fi
  while IFS="$(printf '\t')" read -r key src argv; do
    [ -n "$key" ] || continue
    case $src in
      project) echo "not run: $key: its install step comes from the project flow, which is not checked; install it by hand"; continue ;;
      none) echo "not run: $key: no install command in the plugin data or the user config; install it by hand"; continue ;;
    esac
    case " $seen " in *" $argv "*) continue ;; esac
    seen="$seen $argv"
    ho_install_run "$key" "$src" "$argv" || true
  done < "$offers"
  rm -f "$offers"
  echo "checking again:"
  rc=0
  ( ho_flow_preflight "$flow" ) || rc=$?
  exit "$rc"
}

# ho_install_attended_check <unattended 0|1> <command a person runs>: D49. An unattended start, a
# restart, a resume and any call from inside a harness run or session never install: exit 73
# with an attention notice.
ho_install_attended_check() {
  if [ "$1" = 1 ] || [ -n "${HO_SESSION_ROLE:-}" ] || [ -n "${HO_RUN_DIR:-}" ]; then
    echo "harness: attention: an unattended start, a restart or a resume never installs anything. A person runs $2 and says yes to set it up; nothing was installed" >&2
    exit "$HO_EXIT_CONFIRM"
  fi
}

# ho_install_project_config_check <project>: D37-FLOW-8 a. A project config that holds install
# commands is refused (exit 78); an install command never comes from a repository file.
ho_install_project_config_check() {
  local pcfg
  pcfg=$(ho_project_config_file "$1")
  if [ -f "$pcfg" ] && jq -e '(.setup // {}) | has("install_commands")' "$pcfg" >/dev/null 2>&1; then
    echo "harness: the project config $pcfg holds setup.install_commands; an install command comes only from the user config or the plugin's own data (D37-FLOW-8). Move it to the user config; nothing was installed" >&2
    exit "$HO_EXIT_FLOW"
  fi
}

# ho_install_run <key> <source> <argv JSON>: run one trusted install command (D49, D61). The
# program is looked up on the clean PATH and is never one inside the project (HO_PROJECT_DIR);
# it runs with the clean PATH, from a new empty folder outside the project, with no input, and
# no shell reads the command. Prints one result line. 0 installed, 1 failed, 2 not run.
ho_install_run() {
  local key=$1 src=$2 argv=$3 prog path icwd irc a
  local -a args=()
  while IFS= read -r -d '' a; do args+=("$a"); done < <(printf '%s' "$argv" | jq -j '.[] | ., "\u0000"')
  prog=${args[0]}
  path=$(PATH=$(ho_session_clean_path) command -v "$prog" 2>/dev/null || true)
  case $path in /*) ;; *) echo "not run: $key: the install program $prog is not found"; return 2 ;; esac
  if ! ho_session_runtime_path_ok "$path" 2>/dev/null; then
    echo "not run: $key: the install program $path is inside the project; it is never run"; return 2
  fi
  echo "install: $key ($src): $(printf '%s' "$argv" | jq -r 'join(" ")')"
  # It runs with the clean PATH, so a helper it calls by name never comes from the project,
  # and from a new empty folder outside the project (D61).
  icwd=$(mktemp -d "${TMPDIR:-/tmp}/ho-install.XXXXXX") || ho_die "mktemp failed"
  irc=0
  (cd "$icwd" && /usr/bin/env PATH="$(ho_session_clean_path)" "$path" "${args[@]:1}" < /dev/null >&2) || irc=$?
  rm -rf "$icwd"
  if [ "$irc" -eq 0 ]; then echo "installed: $key"; return 0; fi
  echo "install failed: $key (exit $irc)"; return 1
}

# harness config openspec [--yes] [--unattended]: the OpenSpec CLI for /harness:config (H-076 with
# H-073, D49). The install command is fixed plugin data, pinned to one version
# (tools/openspec.json, install_command); a project file never gives it, and the user config
# does not override it (agent decision under D37). Without --yes it prints whether the CLI is on
# the clean PATH and, if not, the exact install command, and installs nothing (exit 69 when
# missing). With --yes, the person's separate yes, it runs that command while the person is
# present, then checks again. Unattended it never installs (exit 73).
ho_config_openspec() {
  local yes=0 unatt=0 data argv cmd proj found irc
  while [ $# -gt 0 ]; do
    case $1 in
      --yes) yes=1 ;;
      --unattended) unatt=1 ;;
      *) ho_config_usage; exit "$HO_EXIT_USAGE" ;;
    esac
    shift
  done
  data="$HO_ROOT/tools/openspec.json"
  argv=$(jq -ce '.install_command | select(type == "array" and length > 0 and all(type == "string" and length > 0))' "$data" 2>/dev/null) \
    || { echo "harness: the plugin data $data has no valid install_command" >&2; exit "$HO_EXIT_FLOW"; }
  cmd=$(printf '%s' "$argv" | jq -r 'join(" ")')
  # The project the guards keep out of PATH: the harness project, else the git checkout, else here.
  proj=$(ho_project_root 2>/dev/null) || proj=$(git rev-parse --show-toplevel 2>/dev/null) || proj=$PWD
  # shellcheck disable=SC2034
  HO_PROJECT_DIR=$proj
  if [ "$yes" = 1 ]; then
    ho_install_attended_check "$unatt" "/harness:config"
    ho_install_project_config_check "$proj"
  fi
  found=$(ho_config_openspec_path)
  if [ -n "$found" ]; then printf 'openspec CLI present: %s\n' "$found"; return 0; fi
  if [ "$yes" != 1 ]; then
    printf 'openspec CLI missing. Install command (plugin data, pinned): %s\n' "$cmd"
    printf 'After the person'"'"'s separate yes to that command: harness config openspec --yes\n'
    exit "$HO_EXIT_UNAVAILABLE"
  fi
  irc=0
  ho_install_run "tool:openspec" "plugin data $data" "$argv" || irc=$?
  found=$(ho_config_openspec_path)
  if [ -n "$found" ]; then printf 'openspec CLI present: %s\n' "$found"; return 0; fi
  printf 'openspec CLI still missing. Install command (plugin data, pinned): %s\n' "$cmd"
  exit "$HO_EXIT_UNAVAILABLE"
}

# ho_config_openspec_path: print the openspec command on the clean PATH, never one inside the
# project (D61); print nothing when there is none.
ho_config_openspec_path() {
  local p
  p=$(PATH=$(ho_session_clean_path) command -v openspec 2>/dev/null || true)
  case $p in /*) ho_session_runtime_path_ok "$p" 2>/dev/null && printf '%s\n' "$p" ;; esac
  return 0
}
