# shellcheck shell=bash
# Sessions: launcher generation, the session registry and graceful close.
# Design "Rebuild" reuse list: launcher generation (clean PATH, guarded cd, per-role account,
# fixed session ID, one registry record per session), the model-chain parser and graceful
# close. S8-27: a session's identity is its process ID plus its session ID, never its
# terminal. H-100: sessions run interactively in a terminal. H-103: a process is stopped
# only through its exact process ID; nothing here matches processes by name.
#
#   <run>/sessions/<name>.json     the registry record, one per session; its term_tag (new for
#                                  each launch) and its session_id are the tags of the
#                                  session's pane or tab
#   <run>/sessions/<name>.pid      "<pid> <run-id> <session-id>", written by the launcher
#   <run>/sessions/<name>.launcher "<pid> <start time>" of the launcher, written by it first
#   <run>/sessions/<name>.ended    written by the launcher when it ends with no session left
#   <run>/sessions/<name>.transcript_root
#                                  the transcript folder, worked out by the launcher in the
#                                  session's own folder and environment; copied into the record
#   <run>/sessions/<name>.transcript_prefix_real
#                                  where the runtime's data folder below it resolved at launch
#                                  (it may be a link); copied into the record
#   <run>/sessions/<name>.closing  present while a close is under way (stops model fallback)
#   <run>/sessions/<name>.close.lock/pid
#                                  the close lock: the PID and start time of the one close
#                                  that runs (ho_session_close)
#   <run>/sessions/<name>.failed   written by the launcher when the session could not start
#   <run>/sessions/<name>.out, .out.err, .exit
#                                  a session without a terminal: its output, error output and
#                                  exit code (session.mode headless, a review step)
#   <run>/logs/<name>.console      a headless launcher's own output (no terminal)
#   <run>/queue/<session-id>       a headless session's queued instruction ids (lib/deliver.sh)
#   <run>/launchers/<name>.sh      the generated launcher
#   <run>/logs/launcher.log        what the launchers report
#
# The launch command comes from the runtime profile named by runtime.main, read from the user
# folder or the plugin's runtimes/ (lib/runtime.sh, D37-RUNTIME-1). Accounts come from the user config only (agent decision, T7).
# Exit codes: 64 usage, 65 refused, 66 not found or another run's session, 69 the session
# did not start, 70 terminal failed, 71 the process facts cannot be read (nothing changed),
# 73 no free worker slot, 75 the run is stopped (close: another close of the session is under
# way), 78 config, 1 close timed out.
#
# Requires lib/files.sh, lib/config.sh, lib/run.sh, lib/term.sh and lib/isolation.sh.

HO_SESSION_ROLES="orchestrator watcher worker validator question"

ho_session_usage() {
  cat >&2 <<'USAGE'
usage: harness session <run-dir> <verb> [args]
  launch --role R --name N --cwd DIR (--prompt FILE | --resume SESSION-ID) [--account A] [--model "a|b"]
         [--slot-wait SECONDS]   a worker waits this long for a worker slot (default 0); exit 73
                                 when the worker cap stays reached
         [--ticket ID]           the ticket the session works on; under a soft:ticket stop only
                                 a session of a ticket begun before the stop starts
         [--runtime NAME]        the runtime profile of the step (default config runtime.main);
                                 a profile with no interactive mode runs its non-interactive
                                 command, its output in <name>.out and its exit code in <name>.exit
         [--read-only]           a review step: the profile's sandbox.read-only replaces the
                                 permission mode (non-interactive runtimes only)
         [--result FILE]         the step's result file (absolute): removed before each model
                                 attempt, so only the final attempt's result counts
                                 session.mode headless (config): no terminal at all; every
                                 session runs the runtime's non-interactive command, detached;
                                 --resume with --prompt is its next turn (without --prompt, the
                                 continue prompt)
  close <name>        ask the session to exit, wait for its exact process to end; never forced
  list                one line per session: name role status pid session-id handle
  deliver <name> (--text T | --file F) [--id ID] [--force-send]
                      send one instruction: message first, typing as a checked fallback
  proof <name> <id>   whether the session's transcript proves that instruction delivered
  status [name | --role R | --all]
                      liveness facts, one JSON line per session (working, starting, dead,
                      closed, unknown); a silent session with a live process reads as working,
                      and its "activity" (idle, busy, unknown) says whether its turn has ended.
                      Without a name: the sessions that are not closed. --role: the newest
                      session of that role, whatever its name is now. --all: the closed ones too,
                      from their records alone
  read <name> transcript|screen|output [--lines N]
                      the tail of the session's transcript, screen (by default the 60 lines
                      delivery and close judge), or output files (a session
                      without a terminal: <name>.out.err and <name>.out; its screen reads as
                      them), fenced as untrusted; reads only, never types
  turns               headless sessions (session.mode headless): start the next turn of each
                      session whose turn has ended and whose queue holds instructions (the
                      watch script does this every cycle)
  hooks-check         the start check: name hooks in the settings sessions load that have no
                      time limit or one above the maximum; never edits them (D42l)
USAGE
}

# Quote one value for the generated launcher (single quotes; safe in every bash version).
ho_q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

ho_session_name_ok() {
  case ${1-} in
    '' | -* | *[!a-z0-9-]*) printf 'harness: session name must use a-z 0-9 - and not start with -: %s\n' "${1-}" >&2; return 65 ;;
  esac
  [ "${#1}" -le 40 ] || { echo "harness: session name is longer than 40 characters" >&2; return 65; }
}

# The role must equal one role of the list; "worker validator" is no role.
ho_session_role_ok() {
  local r
  for r in $HO_SESSION_ROLES; do
    [ "${1-}" = "$r" ] && return 0
  done
  printf 'harness: unknown role %s (roles: %s)\n' "${1-}" "$HO_SESSION_ROLES" >&2
  return 65
}

# ho_model_chain <chain>: the "a|b|c" parser. One model per line, in order; blanks dropped.
ho_model_chain() {
  local chain=${1-} m out="" IFS='|'
  for m in $chain; do
    m=$(printf '%s' "$m" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    [ -n "$m" ] || continue
    case $m in
      *[!A-Za-z0-9._:\[\]-]*) printf 'harness: model %s has characters outside A-Z a-z 0-9 . _ : [ ] -\n' "$m" >&2; return 65 ;;
      -*) printf 'harness: model %s starts with "-"; a model name may not look like a command-line flag\n' "$m" >&2; return 65 ;;
    esac
    out="$out$m
"
  done
  [ -n "$out" ] || { echo "harness: the model chain is empty" >&2; return 65; }
  printf '%s' "$out"
}

# Model roles (H-150, D48; task 20a.4). The shipped data file models.json maps each role to a
# model for each runtime; the user config may override an entry (models.roles.<role>.<runtime>,
# user config only). The engine names no role and no model: role names are the keys of the file.
# ho_model_is_role <entry>: 0 when the entry names a role of the file or of the user override.
ho_model_is_role() {
  jq -e --arg r "$1" '.roles | type == "object" and has($r)' "$HO_ROOT/models.json" >/dev/null 2>&1 && return 0
  [ "$(ho_cfg_user ".models.roles | if type == \"object\" then has(\"$1\") else false end" 2>/dev/null)" = true ]
}

# ho_model_role <role> <runtime>: the role's model on that runtime. A role with no model for the
# runtime is a config error (78) that names both; the harness never picks a model itself.
ho_model_role() {
  local role=$1 rt=$2 m
  m=$(ho_cfg_user '.models.roles' | jq -r --arg r "$role" --arg t "$rt" \
    'if type == "object" then (.[$r][$t].model // empty) else empty end | strings' 2>/dev/null) || m=""
  [ -n "$m" ] || m=$(jq -r --arg r "$role" --arg t "$rt" '.roles[$r][$t].model // empty | strings' "$HO_ROOT/models.json" 2>/dev/null) || m=""
  [ -n "$m" ] || {
    printf 'harness: role %s has no model for runtime %s; map it in models.roles.%s.%s of the user config %s\n' \
      "$role" "$rt" "$role" "$rt" "$(ho_user_config)" >&2
    return 78
  }
  ho_model_chain "$m" >/dev/null || return 78
  printf '%s\n' "$m"
}

# ho_model_resolve <chain> [runtime]: the chain with every role entry replaced by the role's model
# for that runtime (default the main runtime; H-150, H-075); any other entry is a model name, as
# before. One model per line.
ho_model_resolve() {
  local models rt=${2-} m out=""
  models=$(ho_model_chain "$1") || return 65
  [ -n "$rt" ] || rt=$(ho_cfg '.runtime.main' '') || return 78
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    if ho_model_is_role "$m"; then m=$(ho_model_role "$m" "$rt") || return 78; fi
    # home#173: "default" passes no model flag, so the runtime uses its own configured model
    # ("*" is the launcher's mark for that, ho_session_attempts).
    [ "$m" != default ] || m='*'
    out="$out$m
"
  done <<EOF_M
$models
EOF_M
  printf '%s' "$out"
}

# ho_model_role_effort <role> <runtime>: the role's reasoning effort on that runtime, or nothing.
# A user entry models.roles.<role>.<runtime> replaces the shipped one whole, so a user entry with
# no effort gives none. An effort is one lowercase word (low, medium, high, ...): anything else is
# a config error (78), because it goes into a launch argument.
ho_model_role_effort() {
  local role=$1 rt=$2 e
  if [ "$(ho_cfg_user '.models.roles' | jq -r --arg r "$role" --arg t "$rt" \
      'if type == "object" and (.[$r][$t] | type) == "object" then "user" else "" end' 2>/dev/null)" = user ]; then
    e=$(ho_cfg_user '.models.roles' | jq -r --arg r "$role" --arg t "$rt" '.[$r][$t].effort // empty | strings' 2>/dev/null) || e=""
  else
    e=$(jq -r --arg r "$role" --arg t "$rt" '.roles[$r][$t].effort // empty | strings' "$HO_ROOT/models.json" 2>/dev/null) || e=""
  fi
  [ -n "$e" ] || return 0
  case $e in
    *[!a-z]*) printf 'harness: the effort of role %s on runtime %s is not one lowercase word: %s\n' "$role" "$rt" "$e" >&2; return 78 ;;
  esac
  [ "${#e}" -le 20 ] || { printf 'harness: the effort of role %s on runtime %s is too long\n' "$role" "$rt" >&2; return 78; }
  printf '%s\n' "$e"
}

# ho_model_role_tier <role> <runtime>: the role's service tier on that runtime (D86), or nothing.
# Read from the user config only (models.roles.<role>.<runtime>.tier): the shipped models.json
# sets none, so the runtime's own config decides unless the person chooses (home#183). A tier is
# one lowercase word; anything else is a config error (78),
# because it goes into a launch argument.
ho_model_role_tier() {
  local role=$1 rt=$2 t
  t=$(ho_cfg_user '.models.roles' | jq -r --arg r "$role" --arg t "$rt" \
    'if type == "object" and (.[$r][$t] | type) == "object" then (.[$r][$t].tier // empty) else empty end | strings' 2>/dev/null) || t=""
  [ -n "$t" ] || return 0
  case $t in
    *[!a-z]*) printf 'harness: the tier of role %s on runtime %s is not one lowercase word: %s\n' "$role" "$rt" "$t" >&2; return 78 ;;
  esac
  [ "${#t}" -le 20 ] || { printf 'harness: the tier of role %s on runtime %s is too long\n' "$role" "$rt" >&2; return 78; }
  printf '%s\n' "$t"
}

# ho_tier_resolve <chain> [runtime]: one line per chain entry, as ho_effort_resolve: the role's
# tier for a role entry, "-" for a model name or a role with no tier.
ho_tier_resolve() {
  local models rt=${2-} m t out=""
  models=$(ho_model_chain "$1") || return 65
  [ -n "$rt" ] || rt=$(ho_cfg '.runtime.main' '') || return 78
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    t=""
    if ho_model_is_role "$m"; then t=$(ho_model_role_tier "$m" "$rt") || return 78; fi
    out="$out${t:--}
"
  done <<EOF_T
$models
EOF_T
  printf '%s' "$out"
}

# ho_effort_resolve <chain> [runtime]: one line per chain entry, in the order of
# ho_model_resolve: the role's effort for a role entry, "-" for a model name or a role with no
# effort (home#186 D1). The runtime passes it only when its profile names where (argv.effort,
# noninteractive.effort), so a runtime without those keys launches exactly as before.
ho_effort_resolve() {
  local models rt=${2-} m e out=""
  models=$(ho_model_chain "$1") || return 65
  [ -n "$rt" ] || rt=$(ho_cfg '.runtime.main' '') || return 78
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    e=""
    if ho_model_is_role "$m"; then e=$(ho_model_role_effort "$m" "$rt") || return 78; fi
    out="$out${e:--}
"
  done <<EOF_E
$models
EOF_E
  printf '%s' "$out"
}

# ho_model_effort_pairs <models> <efforts> [tiers]: the lists side by side, "model<TAB>effort"
# per line, or "model<TAB>effort<TAB>tier" with a tier list (D86), for ho_session_attempts.
ho_model_effort_pairs() {
  local m e t
  if [ $# -ge 3 ]; then
    while IFS= read -r m && IFS= read -r e <&3 && IFS= read -r t <&4; do
      [ -n "$m" ] || continue
      printf '%s\t%s\t%s\n' "$m" "$e" "$t"
    done <<EOF_M3 3<<EOF_F3 4<<EOF_T3
$1
EOF_M3
$2
EOF_F3
$3
EOF_T3
    return 0
  fi
  while IFS= read -r m && IFS= read -r e <&3; do
    [ -n "$m" ] || continue
    printf '%s\t%s\n' "$m" "$e"
  done <<EOF_M 3<<EOF_F
$1
EOF_M
$2
EOF_F
}

# ho_runtime_profile [name]: print the runtime data file named by config runtime.main, or the
# named one (a step's runtime, H-075). No fallback. A profile with no interactive mode passes
# the runtime profile check (lib/runtime.sh) and must give its permission modes.
ho_runtime_profile() {
  local name=${1-} f
  [ -n "$name" ] || name=$(ho_cfg '.runtime.main' '')
  [ -n "$name" ] || { echo "harness: config runtime.main is not set; set it to a file name in runtimes/ (without .json)" >&2; return 78; }
  case $name in *[!a-z0-9-]*) printf 'harness: runtime %s is not a runtime name\n' "$name" >&2; return 78 ;; esac
  f=$(ho_rt_file "$name") || return 78
  if ! jq -e '(.modes // ["interactive"]) | index("interactive") != null' "$f" >/dev/null 2>&1; then
    ( ho_rt_check "$f" ) || return 78
    jq -e '(.permissions | type == "object") and (.noninteractive | type == "object")
      and ([.noninteractive.argv, .noninteractive.prompt, (.noninteractive.model // [])] | all(type == "array" and all(type == "string" and (test("\n") | not))))' "$f" >/dev/null 2>&1 || {
      printf 'harness: runtime file %s is not a valid non-interactive runtime\n' "$f" >&2
      return 78
    }
    printf '%s\n' "$f"
    return 0
  fi
  jq -e 'type == "object" and .schemaVersion == 2
    and (.command | type == "string" and length > 0)
    and ([.argv.new, .argv.resume, .argv.model, .argv.title, .argv.prompt] | all(type == "array" and all(type == "string" and (test("\n") | not))))
    and (.permissions | type == "object")
    and (.exit_command | type == "string" and length > 0 and (test("\n") | not))
    and ((.account_env // []) | type == "array" and all(type == "string" and test("\\A[A-Z_][A-Z0-9_]*\\z")))
    and ((.credential_env // []) | type == "array" and all(type == "string" and test("\\A[A-Z_][A-Z0-9_]*\\z")))
    and ((has("hooks_argv") | not) or ((.hooks_argv.each | type == "array" and length > 0 and all(type == "string" and (test("\n") | not)))
      and (.hooks_argv.events | type == "array" and length > 0 and all(type == "string" and test("\\A[A-Za-z]+\\z")))))' "$f" >/dev/null 2>&1 || {
    printf 'harness: runtime file %s is not a valid schemaVersion 2 runtime\n' "$f" >&2
    return 78
  }
  printf '%s\n' "$f"
}

# ho_session_account_env <profile>: the runtime's account variables with the caller's values
# (issue #119). The names come from the runtime data: account_env, or else config_dir.env and
# transcript.root_env. One line per name: "NAME<tab>VALUE", or "NAME" alone when the caller has
# no value (an empty value counts as none). The launcher sets each one, or removes it, so a
# session's account never depends on what the terminal inherited: an iTerm2 tab starts a fresh
# login shell, and a tmux server keeps the environment of its first start. These variables
# hold folders, never secrets: a value must be one absolute path, or the launch is refused (65).
# ho_session_account_env_names <profile>: those names, one per line (the start check uses them too).
ho_session_account_env_names() {
  jq -r '(.account_env // [.config_dir.env, .transcript.root_env]) | map(strings) | unique | .[]' "$1"
}

# ho_session_runtime_files: every runtime profile the engine can use, user folder first, one
# per line (the screen data files beside them are not profiles).
ho_session_runtime_files() {
  local udir f n seen=" "
  udir=$(dirname "$(ho_user_config)")
  for f in "$udir"/runtimes/*.json "$HO_ROOT"/runtimes/*.json; do
    [ -f "$f" ] || continue
    n=$(basename "$f" .json)
    case $n in '' | *[!a-z0-9-]*) continue ;; esac
    case $seen in *" $n "*) continue ;; esac
    seen="$seen$n "
    printf '%s\n' "$f"
  done
}

# ho_session_scrub_names [account|credential]: the variable names of every runtime profile
# (issue #119): with "account", the account variables (ho_session_account_env_names); with
# "credential", credential_env (variables that hold a login credential); with neither, both.
# A mixed-runtime flow then removes the same names in the start check and in every launcher,
# whatever runtime a step uses. Only names the harness may set are printed.
ho_session_scrub_names() {
  local kind=${1-} f
  ho_session_runtime_files | while IFS= read -r f; do
    [ "$kind" = credential ] || ho_session_account_env_names "$f" 2>/dev/null
    [ "$kind" = account ] || jq -r '.credential_env // [] | .[]? | strings' "$f" 2>/dev/null
  done | grep -E '^[A-Z_][A-Z0-9_]*$' | grep -vE '^(PATH|HOME|HO_.*)$' | LC_ALL=C sort -u
}

# ho_session_account_cmd <profile> <command>: run an account command as the launcher runs it,
# with the account and credential variables of every runtime removed (the launcher unsets
# them first), so a command that reads one of them gets the same answer in the launch check,
# the start check and the launcher, whatever runtime the step uses (issue #119). The profile
# argument is kept for the callers; the names do not depend on it.
ho_session_account_cmd() {
  local -a u=()
  local v
  for v in $(ho_session_scrub_names); do u+=(-u "$v"); done
  # home#186 (item I): a launch runs its check in the session's working folder, as the launcher
  # does, so a command that builds a folder from $PWD gives the pre-trust the session's folder.
  if [ -n "${HO_SESSION_ACCOUNT_CWD:-}" ]; then
    ( cd "$HO_SESSION_ACCOUNT_CWD" && /usr/bin/env ${u[@]+"${u[@]}"} /bin/bash -c "$2" )
    return
  fi
  /usr/bin/env ${u[@]+"${u[@]}"} /bin/bash -c "$2"
}

ho_session_account_env() {
  local profile=$1 var val
  for var in $(ho_session_account_env_names "$profile"); do
    case $var in [!A-Z_]* | *[!A-Z0-9_]* | PATH | HO_*)
      printf 'harness: account_env name %s in runtime %s is not a variable the harness may set\n' "$var" "$profile" >&2; return 65 ;;
    esac
    val=$(printenv "$var" 2>/dev/null; printf x) || val=x
    val=${val%x}
    val=${val%$'\n'}
    if [ -z "$val" ]; then printf '%s\n' "$var"; continue; fi
    case $val in
      *$'\n'* | *$'\t'*) printf 'harness: %s has a line break or a tab; the session was not launched\n' "$var" >&2; return 65 ;;
      /*) ;;
      *) printf 'harness: %s must be an absolute folder path; the session was not launched\n' "$var" >&2; return 65 ;;
    esac
    printf '%s\t%s\n' "$var" "$val"
  done
}

# ho_session_account_env_lines <account-env> <account>: the launcher lines for them (issue #119).
#   - HOME is the caller's, so the session and the start check agree on it; an account command
#     that sets HOME still wins, because it runs later in the launcher.
#   - Credential variables (credential_env of every runtime) are always removed: their value is
#     never written to a launcher, and a stale one in the terminal never chooses the account.
#     Only the role's account command may set them again.
#   - With an account command the account variables of every runtime are removed, and the
#     command sets what it sets: the caller's folder belongs to the caller's account, not the
#     role's. With none, each account variable of the runtime gets the caller's value, or is
#     removed when the caller has none.
# The launch compares the launcher's export and unset lines with this output.
ho_session_account_env_lines() {
  local line v
  case ${HOME-} in /*) printf 'export HOME=%s\n' "$(ho_q "$HOME")" ;; esac
  for v in $(ho_session_scrub_names credential); do printf 'unset %s\n' "$v"; done
  if [ -n "$2" ]; then
    for v in $(ho_session_scrub_names account); do printf 'unset %s\n' "$v"; done
    return 0
  fi
  printf '%s\n' "$1" | while IFS= read -r line; do
    [ -n "$line" ] || continue
    case $line in
      *$'\t'*) printf 'export %s=%s\n' "${line%%$'\t'*}" "$(ho_q "${line#*$'\t'}")" ;;
      *) printf 'unset %s\n' "$line" ;;
    esac
  done
}

# ho_session_names_of <sid>: the names (the record files' names, which hold no space) of this run's
# records with that session ID, one per line, in the order of the names.
ho_session_names_of() {
  ho_sess_q 'select(type == "object" and .session_id == $sid) | input_filename | sub(".*/"; "") | sub("\\.json$"; "")' --arg sid "$1" \
    | LC_ALL=C grep -Ex '[A-Za-z0-9._-]+' || true
}

# ho_session_resume_account <sid> <account> <account-env>: the reader of the record's account and
# account_env fields (issue #119). A resume must run on the account folder the session ran on,
# or the runtime does not find its transcript. Every earlier record of this run with that
# session ID must name the same account, and with no account the same account variables, as
# this launch; else the launch is refused (65). The record only checks: the values a launcher
# gets still come from the caller or the account command, never from a run file.
ho_session_resume_account() {
  local sid=$1 acct=$2 aenv=$3 f now bad
  now=$(printf '%s\n' "$aenv" | jq -Rn '[inputs | select(length > 0) | split("\t") | {key: .[0], value: .[1]}] | from_entries')
  for f in $(ho_session_names_of "$sid"); do
    f="$HO_RUN_DIR/sessions/$f.json"
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    bad=$(jq -r --arg sid "$sid" --arg acct "$acct" --argjson now "$now" '
      select(type == "object" and .session_id == $sid and has("account_env"))
      | if (.account // "") != $acct then "the account (\(.account // "none") at launch)"
        elif $acct != "" then empty
        elif (.account_env | type) != "object" then empty
        else [.account_env | to_entries[] | select(.value != $now[.key]) | .key] | select(length > 0) | join(", ")
        end' "$f" 2>/dev/null) || continue
    [ -z "$bad" ] || {
      printf 'harness: session %s ran on another account folder; this launch differs in %s. Resume it from a caller with the same account settings.\n' "$sid" "$bad" >&2
      return 65
    }
  done
  return 0
}

# ho_session_resume_rsid <sid>: the runtime's own session ID of the earlier sessions of this run
# with that session ID (ho_live_runtime_sid). Fails with a message when none knows it (the
# runtime tells it only once the session has taken its first prompt) or when they differ.
ho_session_resume_rsid() {
  local sid=$1 f r found=""
  for f in $(ho_session_names_of "$sid"); do
    f="$HO_RUN_DIR/sessions/$f.json"
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    r=$(ho_live_runtime_sid "$f")
    [ -n "$r" ] || continue
    if [ -n "$found" ] && [ "$r" != "$found" ]; then
      printf 'harness: the sessions of session ID %s name different runtime session IDs; nothing was resumed\n' "$sid" >&2
      return 65
    fi
    found=$r
  done
  [ -n "$found" ] || {
    printf 'harness: the runtime session ID of session %s is not known (the runtime tells it with its SessionStart hook, at the first prompt); it cannot be resumed\n' "$sid" >&2
    return 65
  }
  printf '%s\n' "$found"
}

# ho_account_env_parse: read an account command's output on stdin; print "KEY<tab>VALUE" lines.
# Only KEY=VALUE lines (an "export " prefix and one pair of quotes are allowed). Keys are
# upper case; PATH and HO_* cannot be set. Fails on any other line, or when there is none.
# This one function also runs inside every generated launcher, so both sides agree.
ho_account_env_parse() {
  local l k v n=0 tab
  tab=$(printf '\t')
  while IFS= read -r l || [ -n "$l" ]; do
    l=${l%"$(printf '\r')"}
    [ -n "$l" ] || continue
    l=${l#export }
    case $l in *=*) ;; *) return 1 ;; esac
    k=${l%%=*}
    v=${l#*=}
    case $k in '' | [0123456789]* | *[!ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_]* | PATH | HO_*) return 1 ;; esac
    case $v in *"$tab"*) return 1 ;; esac
    case $v in
      \"*\") v=${v#\"}; v=${v%\"} ;;
      \'*\') v=${v#\'}; v=${v%\'} ;;
    esac
    printf '%s\t%s\n' "$k" "$v"
    n=$((n + 1))
  done
  [ "$n" -gt 0 ]
}

# ho_cfg_user <jq-path>: a value from the user config only (compact JSON; null when unset).
ho_cfg_user() {
  local f
  f=$(ho_user_config)
  ho_config_file_check "$f"
  [ -f "$f" ] || { echo null; return 0; }
  # No "// null" here: that would turn a real false into "unset" (PR #90 re-check).
  jq -c "$1" "$f"
}

# ho_session_account_name <role>: the account label the role maps to, or nothing (issue #129).
# Same lookup order as ho_session_account (#89): project roles.<role>, user roles.<role>,
# project roles.default, user roles.default; first non-empty value. Not checked here: only a
# key for callers that list each account once; ho_session_account refuses a bad value.
ho_session_account_name() {
  local pf uf
  pf=$(ho_project_config_file "$HO_PROJECT_DIR")
  uf=$(ho_user_config)
  ho_config_file_check "$uf"
  { ho_session_cfg_jq "$pf" -c --arg r "$1" 'try (.accounts.roles[$r]) catch null'
    ho_session_cfg_jq "$uf" -c --arg r "$1" 'try (.accounts.roles[$r]) catch null'
    ho_session_cfg_jq "$pf" -c 'try (.accounts.roles.default) catch null'
    ho_session_cfg_jq "$uf" -c 'try (.accounts.roles.default) catch null'
  } 2>/dev/null | jq -rs 'map(select(. != null and . != "")) | first // "" | tostring'
}

# ho_session_account <role> <requested> [profile]: print "<label>\t<env-command>", or nothing when no
# account is configured (D37-SESSIONS-5, issue #89). The project config may name a label per role
# (accounts.roles.<role>: "<label>"); the command for a label lives in the user config only
# (accounts.list.<label>.env_command), or the entry says normal_login: true (no command, the
# label is still recorded). Role lookup, first non-empty value wins: project roles.<role>, user
# roles.<role>, project roles.default, user roles.default. A label is only a lookup key: a-z 0-9 -,
# never put into a shell string. Refuses (65): a command or a list in the project config, a bad
# label, an unknown label, an entry with both or neither, a mismatch with --account, a command
# that fails or prints anything but KEY=VALUE lines.
ho_session_account() {
  local role=$1 want=$2 profile=${3-} pf uf label="" src="" v spec where key entry cmd nl out rc
  pf=$(ho_project_config_file "$HO_PROJECT_DIR")
  uf=$(ho_user_config)
  rc=0
  ho_session_cfg_jq "$pf" -e '(.accounts // {}) as $a
    | ([$a | .. | objects | .env_command? | select(type == "string" and length > 0)] | length > 0)
      or ((($a | if type == "object" then .list else null end) // null) as $l | $l != null and $l != {} and $l != [] and $l != "")' \
    >/dev/null 2>&1 || rc=$?
  case $rc in
    0) printf 'harness: the project config %s holds an account command or an accounts.list; move the command to the user config under accounts.list.<label>.env_command, and keep only accounts.roles.<role>: "<label>" in the project config\n' "$pf" >&2
       return 65 ;;
    1) ;;
    *) printf 'harness: cannot read the accounts of the project config %s\n' "$pf" >&2; return 65 ;;
  esac
  for spec in "project:$role" "user:$role" "project:default" "user:default"; do
    where=${spec%%:*}; key=${spec#*:}
    if [ "$where" = project ]; then f=$pf; else f=$uf; fi
    # No "// null": a role value false is refused, not skipped (#89 rule 2).
    v=$(ho_session_cfg_jq "$f" -c --arg r "$key" 'try (.accounts.roles[$r]) catch "!bad"' 2>/dev/null) || v='"!bad"'
    case $v in null | '""') continue ;; esac
    label=$(printf '%s' "$v" | jq -r 'strings' 2>/dev/null) || label=""
    if [ -z "$label" ] || ! printf '%s' "$label" | grep -Eqx '[a-z0-9][a-z0-9-]*'; then
      printf 'harness: accounts.roles.%s in the %s config must be a label of a-z 0-9 - that does not start with -, not %s\n' "$key" "$where" "$v" >&2
      return 65
    fi
    src="$where config accounts.roles.$key"
    break
  done
  local f
  if [ -z "$label" ]; then
    [ -z "$want" ] && return 0
    printf 'harness: --account %s given, but no account is configured for role %s\n' "$want" "$role" >&2
    return 65
  fi
  if [ -n "$want" ] && [ "$want" != "$label" ]; then
    printf 'harness: role %s runs on account %s, not %s\n' "$role" "$label" "$want" >&2
    return 65
  fi
  entry=$(ho_session_cfg_jq "$uf" -c --arg l "$label" 'try (.accounts.list[$l]) catch null | . // null' 2>/dev/null) || entry=null
  if [ "$entry" = null ]; then
    printf 'harness: account %s (role %s, named by the %s) has no entry in the user config; fill in accounts.list.%s.env_command (or accounts.list.%s.normal_login: true) in %s\n' \
      "$label" "$role" "$src" "$label" "$label" "$(ho_user_config)" >&2
    return 65
  fi
  cmd=$(printf '%s' "$entry" | jq -r 'if type == "object" then (.env_command | strings) // "" else "" end')
  nl=$(printf '%s' "$entry" | jq -r 'if type == "object" and .normal_login == true then "yes" else "no" end')
  if [ -n "$cmd" ] && [ "$nl" = yes ]; then
    printf 'harness: account %s in the user config has both an env_command and normal_login: true; keep one\n' "$label" >&2; return 65
  fi
  if [ -z "$cmd" ] && [ "$nl" != yes ]; then
    printf 'harness: account %s (role %s) needs accounts.list.%s.env_command or normal_login: true in the user config\n' "$label" "$role" "$label" >&2; return 65
  fi
  HO_SESSION_ACCOUNT_ENV=""
  if [ -n "$cmd" ]; then
    # The command's own error text is never logged: only its exit code and a fixed line (#89).
    rc=0; out=$(ho_session_account_cmd "$profile" "$cmd" 2>/dev/null) || rc=$?
    if [ "$rc" -ne 0 ]; then
      ho_session_launcher_log "the env_command of account $label failed with exit $rc; its output is not logged"
      printf 'harness: the env_command of account %s failed (exit %s)\n' "$label" "$rc" >&2
      return 65
    fi
    printf '%s\n' "$out" | ho_account_env_parse >/dev/null || {
      ho_session_launcher_log "the env_command of account $label printed a line that is not KEY=VALUE; its output is not logged"
      printf 'harness: the env_command of account %s must print KEY=VALUE lines only\n' "$label" >&2
      return 65
    }
    # The variables as printed, for a caller that must not run the command a second time.
    HO_SESSION_ACCOUNT_ENV=$out
  fi
  printf '%s\t%s\n' "$label" "$cmd"
}

# ho_session_cfg_jq <file> <jq args...>: jq over a config file; a missing or empty file reads as
# {} (jq on empty input prints nothing, which no caller here may take for a value).
ho_session_cfg_jq() {
  local f=$1; shift
  if [ -s "$f" ]; then jq "$@" "$f"; else printf '{}\n' | jq "$@"; fi
}

# ho_session_launcher_log <text>: one fixed line in <run>/logs/launcher.log.
ho_session_launcher_log() {
  [ -n "${HO_RUN_DIR-}" ] || return 0
  mkdir -p "$HO_RUN_DIR/logs" 2>/dev/null || return 0
  printf '%s harness: %s\n' "$(ho_now)" "$1" >> "$HO_RUN_DIR/logs/launcher.log" 2>/dev/null || true
}

# ho_session_other_harness_bin <dir> <own>: 0 when the folder is the bin folder of a harness
# plugin build other than the running engine's (<own>, a physical path): it holds an executable
# "harness" and its parent folder has a plugin manifest named harness, in either runtime's
# layout. A runtime session puts the bin folder of every plugin it has enabled on PATH, so a
# session started from it would find an older engine under the bare name (home#216, item 10).
ho_session_other_harness_bin() {
  local d m
  [ -f "$1/harness" ] && [ -x "$1/harness" ] || return 1
  d=$(cd -P "$1" 2>/dev/null && pwd) || return 1
  [ "$d" != "$2" ] || return 1
  # Any manifest folder layout (.<runtime>-plugin/plugin.json): the engine names no runtime.
  for m in "$d"/../.*-plugin/plugin.json; do
    [ -f "$m" ] || continue
    [ "$(jq -r '.name? // empty' "$m" 2>/dev/null)" = harness ] && return 0
  done
  return 1
}

# ho_session_clean_path: absolute PATH entries only, each once, without folders that hold a
# 0.6.0 engine script and without the bin folder of another harness build. Nothing is put in
# front: a person may have another tool named harness, and the engine prompts name the engine
# by its absolute path.
ho_session_clean_path() {
  local out="" dir s rest skip roots own
  own=""; [ -z "${HO_ROOT-}" ] || own=$(cd -P "$HO_ROOT/bin" 2>/dev/null && pwd) || own=""
  # Folders of the project, its worktrees folder and its worktrees are left out too, so nothing
  # from the repository is found on the session's PATH (#89, D61).
  roots=$(ho_session_project_roots 2>/dev/null) || roots=""
  rest="$(ho_sanitize_path "${PATH-}"):"
  while [ -n "$rest" ]; do
    dir=${rest%%:*}
    rest=${rest#*:}
    [ -n "$dir" ] || continue
    case ":$out:" in *":$dir:"*) continue ;; esac
    skip=0
    for s in $HO_OLD_SCRIPTS; do
      [ -e "$dir/$s" ] && { skip=1; break; }
    done
    [ "$skip" -eq 1 ] || ! ho_session_under_roots "$dir" "$roots" || skip=1
    [ "$skip" -eq 1 ] || ! ho_session_other_harness_bin "$dir" "$own" || skip=1
    [ "$skip" -eq 0 ] && out="${out:+$out:}$dir"
  done
  printf '%s\n' "$out"
}

# ho_session_project_roots: print the physical folders a runtime binary may not live in: the
# project, each configured repos[].worktrees_dir, and every git worktree of the project
# repository and of each configured repo (D37-FLOW-8, security review of #90).
ho_session_project_roots() {
  local proj cfg d r
  proj=$(cd "$HO_PROJECT_DIR" && pwd -P) || return 1
  cfg=$(ho_project_config_file "$HO_PROJECT_DIR")
  printf '%s\n' "$proj"
  {
    jq -r '.repos[]? | objects | .worktrees_dir | strings' "$cfg" 2>/dev/null || true
  } | while IFS= read -r d; do
    [ -n "$d" ] || continue
    case $d in /*) ;; *) d="$proj/$d" ;; esac
    (cd "$d" 2>/dev/null && pwd -P) || true
  done
  {
    printf '%s\n' "$proj"
    jq -r '.repos[]? | objects | .path | strings' "$cfg" 2>/dev/null || true
  } | while IFS= read -r r; do
    [ -n "$r" ] || continue
    case $r in /*) ;; *) r="$proj/$r" ;; esac
    { git -C "$r" worktree list --porcelain 2>/dev/null || true; } | sed -n 's/^worktree //p' | while IFS= read -r d; do
      (cd "$d" 2>/dev/null && pwd -P) || true
    done
  done
}

# ho_session_under_roots <dir> <roots>: 0 when the folder is, or lies inside, one of the roots
# (compared by identity, walking up), or is a git worktree of a repository inside the project.
ho_session_under_roots() {
  local d a root proj
  d=$(cd "$1" 2>/dev/null && pwd -P) || return 1
  while IFS= read -r root; do
    [ -n "$root" ] || continue
    a=$d
    while :; do
      [ "$a" -ef "$root" ] && return 0
      [ "$a" = / ] && break
      a=${a%/*}; a=${a:-/} # no process: this runs per level, root and PATH folder (#293)
    done
  done <<EOF_ROOTS
$2
EOF_ROOTS
  # No project folder (the first setup's plan check in a new repository): nothing to keep out.
  [ -n "${HO_PROJECT_DIR:-}" ] || return 1
  proj=$(cd "$HO_PROJECT_DIR" 2>/dev/null && pwd -P) || return 1
  ho_is_project_worktree "$d" "$proj"
}

# ho_session_runtime_path_ok <cmdpath>: refuse (65) a runtime binary that is, or links to, a
# file inside the project, its worktrees folder or a worktree of the project repository.
# Folders are compared as physical paths; every link on the way is checked.
ho_session_runtime_path_ok() {
  local f=$1 d t root roots a n=0 proj
  # A repos[] path or worktrees_dir with a line break would never become a root (#89).
  if jq -e '[.repos[]? | objects | (.path, .worktrees_dir) | strings | select(test("[\n\r]"))] | length > 0' \
      "$(ho_project_config_file "$HO_PROJECT_DIR")" >/dev/null 2>&1; then
    echo "harness: a repos[] path or worktrees_dir in the project config holds a line break; it is refused" >&2
    return 65
  fi
  roots=$(ho_session_project_roots) || { echo "harness: cannot read the project folder" >&2; return 65; }
  proj=$(cd "$HO_PROJECT_DIR" && pwd -P) || return 65
  while :; do
    d=$(cd "$(dirname "$f")" 2>/dev/null && pwd -P) || { printf 'harness: cannot resolve the runtime command path %s\n' "$f" >&2; return 65; }
    # Folders are compared by identity (-ef), walking up from the binary folder, so
    # another letter case or Unicode form of the same folder cannot pass.
    while IFS= read -r root; do
      [ -n "$root" ] || continue
      a=$d
      while :; do
        if [ "$a" -ef "$root" ]; then
          printf 'harness: the runtime command resolves to %s, inside %s; a runtime binary from the project, its worktrees folder or a worktree is never run. Put the runtime first on PATH from a folder outside the project.\n' "$f" "$root" >&2
          return 65
        fi
        [ "$a" = / ] && break
        a=${a%/*}; a=${a:-/} # no process: this runs per level, root and PATH folder (#293)
      done
    done <<EOF_ROOTS
$roots
EOF_ROOTS
    # The cwd guard's rule too: a worktree of any git repository inside the project (#89).
    if ho_is_project_worktree "$d" "$proj"; then
      printf 'harness: the runtime command resolves to %s, in a worktree of a repository inside the project; it is never run. Put the runtime first on PATH from a folder outside the project.\n' "$f" >&2
      return 65
    fi
    [ -L "$f" ] || return 0
    n=$((n + 1))
    [ "$n" -le 40 ] || { printf 'harness: the runtime command %s has too many links\n' "$1" >&2; return 65; }
    t=$(readlink "$f") || return 65
    case $t in /*) f=$t ;; *) f="$d/$t" ;; esac
  done
}

ho_session_new_id() {
  local u
  if u=$(uuidgen 2>/dev/null); then
    printf '%s\n' "$u" | tr 'A-F' 'a-f'
  else
    od -An -N16 -tx1 /dev/urandom | tr -d ' \n' | sed 's/^\(.\{8\}\)\(.\{4\}\).\(.\{3\}\).\(.\{3\}\)\(.\{12\}\).*/\1-\2-4\3-a\4-\5/'
    echo
  fi
}

ho_session_uuid_ok() {
  printf '%s' "${1-}" | grep -Eq '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' || {
    printf 'harness: session ID %s is not a lower-case UUID\n' "${1-}" >&2
    return 65
  }
}

# ho_session_identity <pid> <session-id>: 0 when that exact process is alive and its own
# command line carries the session ID. A reused PID or a dead process fails.
ho_session_identity() {
  local pid=${1-} sid=${2-} cmd
  case $pid in '' | *[!0-9]*) return 1 ;; esac
  [ -n "$sid" ] || return 1
  cmd=$(ps -ww -o command= -p "$pid" 2>/dev/null) || return 1
  case $cmd in *"$sid"*) return 0 ;; esac
  return 1
}

# ho_session_orphan_pid <pid-file> <session-id>: after a failed open with the close flag
# written, the session process its launcher started anyway, or nothing. Waits up to
# HO_SESSION_ORPHAN_WAIT seconds for one of: the launcher's end mark (it saw the flag), or a
# PID in the PID file that is alive with this session ID on two reads in a row.
HO_SESSION_ORPHAN_WAIT=${HO_SESSION_ORPHAN_WAIT:-10}
ho_session_orphan_pid() {
  local deadline p last="" n=0
  deadline=$(( $(date +%s) + HO_SESSION_ORPHAN_WAIT ))
  while [ "$(date +%s)" -le "$deadline" ]; do
    p=$(ho_session_pidfile_pid "$1" "$2")
    if [ -n "$p" ] && ho_session_identity "$p" "$2"; then
      if [ "$p" = "$last" ]; then n=$((n + 1)); else n=0; last=$p; fi
      [ "$n" -lt 1 ] || { printf '%s\n' "$p"; return 0; }
    elif [ -e "${1%.pid}.ended" ] || [ -e "${1%.pid}.failed" ]; then
      return 0
    fi
    sleep 0.2
  done
  return 0
}

# ho_session_pidfile_pid <pid-file> <session-id>: the PID the launcher reported for this run and
# session, or nothing.
ho_session_pidfile_pid() {
  local p r s
  [ -f "$1" ] || return 0
  read -r p r s 2>/dev/null < "$1" || return 0
  [ "$r" = "$HO_RUN_ID" ] && [ "$s" = "$2" ] && printf '%s\n' "$p"
  return 0
}

# ho_session_current_pid <record>: the exact live process of the session, or nothing; reads
# only. The launcher's PID file wins when it names a newer live process of the same run and
# session (model fallback).
ho_session_current_pid() {
  local rec=$1 sid pid fpid
  sid=$(jq -r '.session_id // ""' "$rec")
  pid=$(jq -r '.pid // ""' "$rec")
  fpid=$(ho_session_pidfile_pid "$(jq -r '.pid_file // ""' "$rec")" "$sid")
  if [ -n "$fpid" ] && [ "$fpid" != "$pid" ] && ho_session_identity "$fpid" "$sid"; then
    pid=$fpid
  fi
  ho_session_identity "$pid" "$sid" && printf '%s\n' "$pid"
  return 0
}

# ho_session_live_pid <record>: as ho_session_current_pid, and the record is brought up to date.
ho_session_live_pid() {
  local rec=$1 pid
  pid=$(ho_session_current_pid "$rec")
  if [ -n "$pid" ] && [ "$pid" != "$(jq -r '.pid // ""' "$rec")" ]; then
    ho_session_set "$rec" '.pid = ($p | tonumber)' --arg p "$pid" || return 1
  fi
  [ -z "$pid" ] || printf '%s\n' "$pid"
  return 0
}

# ho_session_transcript_size <session-id> <record>: the byte size of the transcript of the newest
# other record of that session ID that knows its transcript folder; nothing when none is found.
ho_session_transcript_size() {
  local sid=$1 self=$2 f best tr
  best=$(for f in $(ho_session_names_of "$sid"); do
    f="$HO_RUN_DIR/sessions/$f.json"
    [ -f "$f" ] && [ "$f" != "$self" ] || continue
    [ -n "$(jq -r '.transcript_root // ""' "$f" 2>/dev/null)" ] || [ -s "${f%.json}.transcript_root" ] || continue
    printf '%s\n' "$f"
  done | ho_session_newest_of)
  [ -n "$best" ] || return 0
  tr=$(ho_live_transcript "$best" 2>/dev/null) || tr=""
  [ -n "$tr" ] && [ -f "$tr" ] || return 0
  wc -c < "$tr" | tr -d ' '
}

# ho_session_newest_of: of the record files named on stdin (one per line), the newest one, the
# rule of ho_deliver_newest_turn (PR #192 review): a record whose turn_next names another of these
# records is older than it, whatever .created says; among the rest the latest .created wins, and
# on a tie (.created has whole seconds) an open record beats a closed one. Prints nothing for none.
ho_session_newest_of() {
  local f
  local -a recs=()
  while IFS= read -r f; do
    [ -z "$f" ] || [ ! -f "$f" ] || recs+=("$f")
  done
  [ "${#recs[@]}" -gt 0 ] || return 0
  ho_jq_recs 'select(type == "object")
      | {f: input_filename, name: (.name // ""), next: (.turn_next // ""), created: (.created // ""), open: ((.status // "") != "closed")} | tojson' -- "${recs[@]}" | jq -rs '(map(.name)) as $names
    | map(select(.next == "" or (.next as $n | $names | index($n)) == null))
    | sort_by([.created, (if .open then 1 else 0 end)]) | last | .f // empty'
}

# ho_session_set <record> <jq-filter> [jq args]: rewrite one record atomically.
ho_session_set() {
  local rec=$1 filter=$2 new
  shift 2
  new=$(jq "$@" "$filter" "$rec") || { printf 'harness: cannot update %s\n' "$rec" >&2; return 1; }
  printf '%s\n' "$new" | ho_atomic_write "$rec"
}

# ho_session_launcher_write <file> <args...>: print the launcher text. All values arrive checked.
ho_session_launcher_text() {
  local name=$1 role=$2 account=$3 acct_cmd=$4 sid=$5 cwd=$6 prompt=$7 pidfile=$8 closing=$9
  local log=${10} path=${11} grace=${12} hold=${13} cmdpath=${14} attempts=${15} profile=${16} aenv=${17} mode=${18:-interactive} result=${19-}
  printf '#!/bin/bash\n'
  printf '# ho-launcher run=%s name=%s role=%s account=%s session=%s\n' "$HO_RUN_ID" "$name" "$role" "${account:--}" "$sid"
  printf '# Generated by the harness engine. Do not edit; launch it again instead.\n'
  printf 'set -u\n'
  printf 'HO_LOG=%s\n' "$(ho_q "$log")"
  printf 'ho_note() { printf '"'"'[%%s %%s] %%s\\n'"'"' "$(date -u +%%H:%%M:%%S)" %s "$*" >> "$HO_LOG"; printf '"'"'%%s\\n'"'"' "$*" >&2; }\n' "$(ho_q "$name")"
  printf 'ho_fatal() { ho_note "FATAL: $2"; printf '"'"'%%s\\n'"'"' "$2" > %s; sleep %s; exit "$1"; }\n' "$(ho_q "${pidfile%.pid}.failed")" "$hold"
  # The engine's label (HO_ACTOR, home#216 item 7) stays with the engine: a session the watch
  # script launches names itself on its own ledger lines.
  printf 'unset %s HO_ACTOR\n' "$HO_OLD_VARS"
  ho_session_account_env_lines "$aenv" "$acct_cmd"
  printf 'export PATH=%s\n' "$(ho_q "$path")"
  printf 'export HO_PROJECT_DIR=%s HO_RUN_DIR=%s HO_RUN_ID=%s\n' "$(ho_q "$HO_PROJECT_DIR")" "$(ho_q "$HO_RUN_DIR")" "$(ho_q "$HO_RUN_ID")"
  printf 'export HO_SESSION_NAME=%s HO_SESSION_ROLE=%s HO_SESSION_ID=%s\n' "$(ho_q "$name")" "$(ho_q "$role")" "$(ho_q "$sid")"
  # D28: the account label the status line records its limits under (lib/limits.sh).
  printf 'export HO_ACCOUNT=%s\n' "$(ho_q "${account:-default}")"
  # Issue #129: the user config folder of the run, so "run tick" inside a session reads the same
  # gate, accounts, limits and channels as the start (checked by the launch).
  printf 'export HO_USER_DIR=%s\n' "$(ho_q "$(ho_user_dir)")"
  # H-027: the tracker, resolved by the launch (ho_tk_source_resolve), always written, because a
  # terminal tab opens a clean shell. The other ticket variables are passed on when the caller
  # set them (an override; the adapter program only ever comes from the caller, D61).
  printf 'export HO_TICKETS_SOURCE=%s HO_TICKETS_REPO=%s\n' "$(ho_q "${HO_TICKETS_SOURCE-}")" "$(ho_q "${HO_TICKETS_REPO-}")"
  # Issue #179: the launcher changes to the session's working folder, so a relative adapter path
  # or ticket folder is made absolute against the caller's folder first (the launch checked the
  # adapter there; it is always a path, never a name looked up on PATH).
  local tv tval
  for tv in HO_TICKETS_ADAPTER HO_TICKETS_DIR HO_STATE_PREFIX; do
    tval=${!tv-}
    [ -n "$tval" ] || continue
    case $tv:$tval in HO_STATE_PREFIX:*|*:/*) ;; *) tval=$PWD/$tval ;; esac
    printf 'export %s=%s\n' "$tv" "$(ho_q "$tval")"
  done
  # H-089 (D37-SESSIONS-2): the mark the liveness hook needs; without it the hook does nothing.
  # A config read that fails keeps every event on, never silently none.
  local hook_events
  hook_events=$(ho_live_hook_events) || hook_events=$HO_LIVE_HOOK_EVENTS_ALL
  printf 'export HO_HOOK_LOG=%s HO_HOOK_EVENTS=%s\n' "$(ho_q "$(ho_live_hook_log)")" "$(ho_q "$hook_events")"
  # H-142: set only when the run settings file the session is given carries the hooks; then the
  # plugin's own copy (if installed) writes nothing, so each event is logged once. Always
  # written, so a value from an outer session never leaks in.
  printf 'export HO_HOOK_VIA=%s\n' "$(ho_q "$([ "${HO_SL_HOOKS-}" = 1 ] && echo settings)")"
  # H-105: before anything slow, the launcher records itself (PID and start time), then reads
  # the close flag. A slot is freed only after its close flag is written and no process of the
  # session is found (lib/slots.sh), so a launcher either counts as alive or starts nothing.
  declare -f ho_proc_start
  printf 'ho_self=$(ho_proc_start "$$")\n'
  printf '[ -n "$ho_self" ] && printf '"'"'%%s %%s\\n'"'"' "$$" "$ho_self" > %s && mv -f %s %s || ho_fatal 70 "cannot record the launcher process; the session was not started"\n' \
    "$(ho_q "${pidfile%.pid}.launcher.tmp")" "$(ho_q "${pidfile%.pid}.launcher.tmp")" "$(ho_q "${pidfile%.pid}.launcher")"
  printf '[ -e %s ] && { ho_note "a close is under way; not starting"; : > %s; exit 0; }\n' "$(ho_q "$closing")" "$(ho_q "${pidfile%.pid}.ended")"
  printf 'cd -- %s || ho_fatal 66 "cannot enter the working folder; the session was not started"\n' "$(ho_q "$cwd")"
  if [ -n "$acct_cmd" ]; then
    declare -f ho_account_env_parse
    # The command's own error text stays out of the log (#89): the exit code and a fixed line.
    printf 'ho_acct=$(/bin/bash -c %s 2>/dev/null) || ho_fatal 9 "the account command failed (exit $?); its output is not logged; the session was not started"\n' "$(ho_q "$acct_cmd")"
    printf 'ho_acct=$(printf '"'"'%%s\\n'"'"' "$ho_acct" | ho_account_env_parse) || ho_fatal 9 "the account command printed no usable KEY=VALUE line"\n'
    printf 'while IFS="$(printf '"'"'\\t'"'"')" read -r ho_k ho_v; do export "$ho_k=$ho_v"; done <<HO_ACCT\n$ho_acct\nHO_ACCT\n'
    printf 'ho_note %s\n' "$(ho_q "account $account applied")"
  fi
  # H-090: the transcript folder, worked out here, after the cd and the account's variables, so
  # it is the folder the session itself uses (an account command may build it from $PWD or set
  # HOME). One function for the rule (lib/liveness.sh); the account command runs only here.
  declare -f ho_live_transcript_root
  printf 'ho_troot=$(ho_live_transcript_root %s "" 2>/dev/null) || ho_troot=""\n' "$(ho_q "$profile")"
  # Issue #103: a unique temp name (mktemp, mode 600) in the same folder, and a log line when
  # no folder could be worked out, so a missing transcript is never silent.
  printf 'if [ -z "$ho_troot" ]; then ho_note "no transcript folder could be worked out; liveness reads the transcript as missing"\n'
  printf 'else ho_t=$(mktemp %s 2>/dev/null) && { printf '"'"'%%s\n'"'"' "$ho_troot" > "$ho_t" && mv -f "$ho_t" %s || rm -f "$ho_t"; } 2>/dev/null || true; fi\n' \
    "$(ho_q "${pidfile%.pid}.transcript_root.XXXXXX")" "$(ho_q "${pidfile%.pid}.transcript_root")"
  # The runtime's data folder below it (the glob's fixed leading part) may be a link in a
  # multi-account layout. Where it resolves now is recorded once, here, so delivery accepts
  # that one link only while it still leads to the same real folder (lib/deliver.sh).
  declare -f ho_live_transcript_prefix
  printf 'ho_tpre=$(ho_live_transcript_prefix %s)\n' "$(ho_q "$(jq -r '.transcript.glob // ""' "$profile" 2>/dev/null)")"
  printf 'ho_treal=""; [ -z "$ho_troot" ] || [ -z "$ho_tpre" ] || ho_treal=$(cd "$ho_troot/$ho_tpre" 2>/dev/null && pwd -P) || ho_treal=""\n'
  printf '[ -z "$ho_treal" ] || { ho_t=$(mktemp %s 2>/dev/null) && { printf '"'"'%%s\n'"'"' "$ho_treal" > "$ho_t" && mv -f "$ho_t" %s || rm -f "$ho_t"; }; } 2>/dev/null || true\n' \
    "$(ho_q "${pidfile%.pid}.transcript_prefix_real.XXXXXX")" "$(ho_q "${pidfile%.pid}.transcript_prefix_real")"
  if [ -n "$prompt" ]; then
    printf 'HO_PROMPT=$(cat %s) || ho_fatal 65 "cannot read the prompt file"\n' "$(ho_q "$prompt")"
  fi
  # Each attempt writes its own PID, then becomes the session process (exec), so the PID
  # recorded is exactly the session's process. Between the two it looks for the close flag
  # once more: a launch that gave up writes the flag first and reads the PID file after, so
  # either the launch sees this process, or this process sees the flag and never starts.
  printf 'ho_attempt() {\n'
  if [ "$mode" = noninteractive ]; then
    # D37-RUNTIME-2: a run with no terminal session ends by itself. The recorded process is this
    # wrapper, whose own command line carries the session ID (the runtime's has none); it waits
    # for the runtime, keeps its standard output as the step's output and its exit code as the
    # proof (<name>.out, <name>.exit), and its error output for the fail line (<name>.out.err,
    # home#173: a refused model name was invisible). The runtime runs as a child that a TERM or
    # HUP to the wrapper (the recorded process, which a hard stop signals by its exact PID) is
    # passed on to, and one that is still there a second later gets a KILL, so no runtime outlives
    # its wrapper (#337). The same for the runtime's own children: what was started can be a small parent
    # process with the real runtime below it. They are read when the TERM comes, and a child gets the KILL only while it is in
    # the wrapper's own process group. A headless session (session.mode
    # headless) also exports HO_SESSION_PID, the wrapper's PID, which the liveness hook writes
    # next to the runtime's own session ID, as a terminal session does.
    local nspid=""
    [ "${HO_SL_HEADLESS-}" != 1 ] || nspid=' HO_SESSION_PID=$$; export HO_SESSION_PID;'
    printf '  /bin/sh -c '"'"'printf "%%s %%s %%s\\n" "$$" "$1" "$2" > "$3.tmp" && mv -f "$3.tmp" "$3" || exit 70; [ -e "$4" ] && exit 0; o=$5; x=$6; shift 6; rm -f "$x";%s "$@" < /dev/null > "$o" 2> "$o.err" & c=$!; t=0; k=; term() { t=1; [ -n "$k" ] || k=$(ps -axo pid=,ppid= | while read -r p q; do [ "$q" != "$c" ] || echo "$p"; done); kill -TERM "$c" 2>/dev/null; }; grp() { echo $(ps -o pgid= -p "$1" 2>/dev/null); }; up() { for p in $c $k; do ! kill -0 "$p" 2>/dev/null || return 0; done; return 1; }; trap term TERM HUP; wait "$c"; rc=$?; n=0; while [ "$t" = 1 ] && [ "$n" -lt 10 ] && up; do sleep 0.1; n=$((n + 1)); done; if [ "$t" = 1 ]; then for p in $c $k; do [ "$p" != "$c" ] && [ "$(grp "$p")" != "$(grp $$)" ] || kill -KILL "$p" 2>/dev/null; done; wait "$c"; r=$?; [ "$r" = 127 ] || rc=$r; fi; printf "%%s\\n" "$rc" > "$x"; exit "$rc"'"'"' ho-session %s %s %s %s %s %s "$@"\n' \
      "$nspid" "$(ho_q "$HO_RUN_ID")" "$(ho_q "$sid")" "$(ho_q "$pidfile")" "$(ho_q "$closing")" "$(ho_q "${pidfile%.pid}.out")" "$(ho_q "${pidfile%.pid}.exit")"
  else
    # A runtime that chooses its own session ID (hooks_argv) also gets HO_SESSION_PID, this
    # attempt's PID, the one the PID file names: the liveness hook writes it, so the runtime's
    # own session ID is bound to the attempt that runs (review of PR #192). Any other launcher
    # stays as it was.
    local spid=""
    ! jq -e '.hooks_argv | type == "object"' "$profile" >/dev/null 2>&1 || spid=' HO_SESSION_PID=$$; export HO_SESSION_PID;'
    printf '  /bin/sh -c '"'"'printf "%%s %%s %%s\\n" "$$" "$1" "$2" > "$3.tmp" && mv -f "$3.tmp" "$3" || exit 70; [ -e "$4" ] && exit 0; shift 4;%s exec "$@"'"'"' ho-session %s %s %s %s "$@"\n' \
      "$spid" "$(ho_q "$HO_RUN_ID")" "$(ho_q "$sid")" "$(ho_q "$pidfile")" "$(ho_q "$closing")"
  fi
  printf '}\n'
  printf '%s\n' "$attempts" | while IFS= read -r line; do
    [ -n "$line" ] || continue
    printf '[ -e %s ] && { ho_note "a close is under way; not starting"; : > %s; exit 0; }\n' "$(ho_q "$closing")" "$(ho_q "${pidfile%.pid}.ended")"
    # H-165: a session that took a later step of its ticket (lib/orch.sh writes <name>.shared
    # before it sends one) never starts another model with its first step's prompt; it ends,
    # and recovery starts the ticket's current step anew.
    printf '[ -e %s ] && { ho_note "the session took a later step; no other model starts"; : > %s; exit 1; }\n' "$(ho_q "${pidfile%.pid}.shared")" "$(ho_q "${pidfile%.pid}.ended")"
    # A result file a failed attempt left behind is never read as the next attempt's (D37-RUNTIME-2).
    [ -z "$result" ] || printf 'rm -f -- %s\n' "$(ho_q "$result")"
    printf 'ho_t0=$(date +%%s)\n'
    printf 'ho_note %s\n' "$(ho_q "starting session $sid")"
    printf 'ho_attempt %s %s\n' "$(ho_q "$cmdpath")" "$line"
    printf 'ho_rc=$?; ho_dt=$(( $(date +%%s) - ho_t0 ))\n'
    printf 'if [ "$ho_rc" -eq 0 ] || [ "$ho_dt" -gt %s ] || [ -e %s ]; then ho_note "session ended rc=$ho_rc after ${ho_dt}s"; : > %s; exit "$ho_rc"; fi\n' "$grace" "$(ho_q "$closing")" "$(ho_q "${pidfile%.pid}.ended")"
    # home#216: an end by a stop signal (HUP, INT, KILL, TERM: rc 128 + n) came from outside, for
    # example a hard stop or a lost terminal; it is a normal end, not a model failure, so no other
    # model starts. A crash signal (ABRT, SEGV and others) and any other exit still hand over.
    printf 'case $ho_rc in 129) ho_sig=HUP ;; 130) ho_sig=INT ;; 137) ho_sig=KILL ;; 143) ho_sig=TERM ;; *) ho_sig="" ;; esac\n'
    printf 'if [ -n "$ho_sig" ]; then ho_note "session ended by signal $ho_sig (rc $ho_rc); no model fallback"; : > %s; exit "$ho_rc"; fi\n' "$(ho_q "${pidfile%.pid}.ended")"
    printf 'ho_note "start failed rc=$ho_rc after ${ho_dt}s; trying the next model"\n'
  done
  printf 'ho_fatal 69 "every model in the chain failed to start"\n'
}

# ho_session_hooks_settings <hooks.json>: its "hooks" object with each command made to run from
# the plugin folder in any session (H-142): a command must start with the quoted plugin-root
# token, which becomes the shell-quoted absolute path, and gains the marker run-settings. Any
# other command fails the call, so a changed hooks file is never half copied.
ho_session_hooks_settings() {
  [ -f "$1" ] || return 1
  jq -ce --arg root "$HO_ROOT" '
    def q: "\u0027" + gsub("\u0027"; "\u0027\\\u0027\u0027") + "\u0027";
    (.hooks | select(type == "object" and length > 0))
    | map_values(map(.hooks |= map(
        if .type == "command" and (.command | type) == "string"
          and (.command | test("^\"\\$\\{[A-Z][A-Z0-9_]*_PLUGIN_ROOT\\}/[^\"]+\" [A-Za-z]+$"))
        then .command |= (capture("^\"\\$\\{[A-Z][A-Z0-9_]*_PLUGIN_ROOT\\}(?<p>/[^\"]+)\" (?<e>[A-Za-z]+)$")
               | (($root + .p) | q) + " " + .e + " run-settings")
        else error("unexpected hook command") end)))' "$1" 2>/dev/null
}

# ho_session_hooks_argv <profile> <hooks-json> <sid>: the hook arguments of a runtime that takes
# its hooks as launch arguments (runtime data hooks_argv; a runtime whose hooks may come from a
# -c config value). <hooks-json> is what ho_session_hooks_settings made of the plugin hooks
# file. For each event of hooks_argv.events that the run records (liveness.hook_events; always
# SessionStart, which tells the engine the runtime's own session ID) and the hooks file has,
# each command gets the session ID as its last argument, becomes a TOML basic string, and
# fills {command} and {event} in hooks_argv.each. Prints a JSON list; fails when no event
# gives a command, because the session ID on the command line is what proves the process
# (ho_session_identity).
ho_session_hooks_argv() {
  local profile=$1 hooks=$2 sid=$3 events
  events=$(ho_live_hook_events 2>/dev/null) || events=$HO_LIVE_HOOK_EVENTS_ALL
  jq -ce --argjson h "$hooks" --arg sid "$sid" --arg ev " $events SessionStart " '
    def toml: "\"" + (gsub("\\\\"; "\\\\") | gsub("\""; "\\\"")) + "\"";
    . as $p
    | [ $p.hooks_argv.events[] as $e
        | select($ev | contains(" " + $e + " "))
        | ($h[$e] // [])[] | .hooks[]? | select(.type == "command") | .command
        | (. + " " + $sid | toml) as $c
        | $p.hooks_argv.each[] | gsub("\\{event\\}"; $e) | gsub("\\{command\\}"; $c) ]
    | select(length > 0)' "$profile" 2>/dev/null
}

# ho_project_hooks <profile> <folder>: the project-level hook files of a runtime (runtime data
# project_hooks: paths relative to a project folder, such as a hooks file in the runtime's
# project folder) that a session working in <folder> may load: in <folder>, in each folder above it up to the root of its git
# worktree, and in the project (HO_PROJECT_DIR). One "path<TAB>sha256" line per file, each
# once. A .toml file counts when any line names hooks (a [hooks] table, a hooks key, dotted or
# inline; a comment may match too, which only asks for one review more) or holds a \u, \U or
# \x escape (a quoted key could spell hooks with one); any other file counts
# when it is there. A file that cannot be read counts, with the digest "unreadable" (review of
# PR #192: a collaborator could commit a hook command). The digest is for the record only: no
# approval by digest lifts the hold, because a hook may run a repository script that the digest
# does not cover (second review of PR #192).
# ho_project_dirs <folder>: the project folders a session working in <folder> may load runtime
# files from: <folder>, each folder above it up to the root of its git worktree (with no git root,
# up to the project, so it fails closed), and the project (HO_PROJECT_DIR). One per line.
ho_project_dirs() {
  local dir top d dirs=""
  dir=$(cd -P "$1" 2>/dev/null && pwd -P) || return 0
  top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || top=""
  [ -z "$top" ] || top=$(cd -P "$top" 2>/dev/null && pwd -P) || top=""
  if [ -z "$top" ] && [ -n "${HO_PROJECT_DIR-}" ]; then top=$(cd -P "$HO_PROJECT_DIR" 2>/dev/null && pwd -P) || top=""; fi
  d=$dir
  while :; do
    dirs="$dirs$d"$'\n'
    [ -n "$top" ] && [ "$d" != "$top" ] && [ "$d" != / ] || break
    case $d/ in "$top"/*) d=$(dirname "$d") ;; *) break ;; esac
  done
  [ -z "${HO_PROJECT_DIR-}" ] || dirs="$dirs$(cd -P "$HO_PROJECT_DIR" 2>/dev/null && pwd -P)"$'\n'
  printf '%s' "$dirs"
}

# ho_project_config_unsafe <profile> <folder>: the project config files of a runtime (runtime
# data project_config.files, relative to each folder of ho_project_dirs) that hold anything but
# plain settings from project_config.safe_keys (review of PR #192: a committed
# project config file with MCP servers starts a command outside the model's sandbox once the
# project is trusted). One "path<TAB>why" line per such file; never a value. Fail closed: every
# line must be blank, a comment, or "key = value" with a safe key and a plain value (a string
# without escapes, a number, true or false); a table, a dotted or quoted key, an inline table,
# an array, a multi-line string or a file that cannot be read makes the file unsafe.
ho_project_config_unsafe() {
  local profile=$1 d rel f seen="" why
  jq -e '.project_config.files | type == "array" and length > 0' "$profile" >/dev/null 2>&1 || return 0
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    while IFS= read -r rel; do
      case $rel in '' | /* | *..*) continue ;; esac
      f="$d/$rel"
      [ -e "$f" ] || [ -L "$f" ] || continue
      case $'\n'"$seen" in *$'\n'"$f"$'\n'*) continue ;; esac
      seen="$seen$f"$'\n'
      if [ ! -f "$f" ] || [ ! -r "$f" ]; then printf '%s\tcannot be read\n' "$f"; continue; fi
      why=$(LC_ALL=C awk -v safe="$(jq -r '.project_config.safe_keys // [] | map(strings) | join(" ")' "$profile")" '
        BEGIN { n = split(safe, s, " "); for (i = 1; i <= n; i++) ok[s[i]] = 1 }
        { sub(/\r$/, "") }
        /^[ \t]*$/ || /^[ \t]*#/ { next }
        {
          line = $0
          if (!match(line, /^[ \t]*[A-Za-z0-9_-]+[ \t]*=[ \t]*/)) { print "line " NR ": not a plain key = value"; exit }
          key = substr(line, 1, RLENGTH); gsub(/[ \t=]/, "", key)
          rest = substr(line, RLENGTH + 1)
          if (!(key in ok)) { print "line " NR ": key " key " is not a plain setting the harness allows"; exit }
          if (rest ~ /^"[^"\\]*"[ \t]*(#.*)?$/ || rest ~ /^\047[^\047]*\047[ \t]*(#.*)?$/ \
              || rest ~ /^-?[0-9][0-9_.]*[ \t]*(#.*)?$/ || rest ~ /^(true|false)[ \t]*(#.*)?$/) next
          print "line " NR ": the value of " key " is not a plain value"; exit
        }' "$f" 2>/dev/null) || why="cannot be read"
      [ -z "$why" ] || printf '%s\t%s\n' "$f" "$why"
    done <<EOF_REL
$(jq -r '.project_config.files[] | strings' "$profile" 2>/dev/null)
EOF_REL
  done <<EOF_DIRS
$(ho_project_dirs "$2")
EOF_DIRS
}

ho_project_hooks() {
  local profile=$1 d rel f seen="" dg
  jq -e '.project_hooks | type == "array" and length > 0' "$profile" >/dev/null 2>&1 || return 0
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    while IFS= read -r rel; do
      case $rel in '' | /* | *..*) continue ;; esac
      f="$d/$rel"
      [ -e "$f" ] || [ -L "$f" ] || continue
      case $'\n'"$seen" in *$'\n'"$f"$'\n'*) continue ;; esac
      seen="$seen$f"$'\n'
      if [ -f "$f" ] && [ -r "$f" ]; then
        case $f in
          *.toml) grep -Eq '(^|[^A-Za-z0-9_-])["'"'"']?hooks["'"'"']?[[:space:]]*[]=.]|\\[uUx]' "$f" 2>/dev/null || continue ;;
        esac
        dg=$(ho_sel_digest < "$f" 2>/dev/null) || dg=""
      else
        dg=""
      fi
      case $dg in *[!0-9a-f]* | '') dg=unreadable ;; esac
      printf '%s\t%s\n' "$f" "$dg"
    done <<EOF_REL
$(jq -r '.project_hooks[] | strings' "$profile" 2>/dev/null)
EOF_REL
  done <<EOF_DIRS
$(ho_project_dirs "$2")
EOF_DIRS
}

# ho_session_attempts <profile> <sid> <title> <perm-mode> <resume 0|1> <models>: one line per
# attempt, each the quoted argv for the launcher. {prompt} becomes "$HO_PROMPT".
# {runtime_session_id} becomes HO_SL_RSID (the runtime's own ID of a resumed session, for a
# runtime that chooses it itself; else the session ID). HO_SL_HARGV, a JSON list, is the hook
# arguments of a runtime that takes its hooks as arguments (hooks_argv), put after the launch
# arguments. A line of <models> may be "model<TAB>effort" (ho_model_effort_pairs; "-" is no
# effort): the effort goes in through the profile's argv.effort or noninteractive.effort, and a
# profile without them gets none (home#186 D1). HO_SL_HOOK_TRUST=1 adds the profile's
# argv.hook_trust after the launch arguments (session.bypass_hook_trust).
# HO_SL_HEADLESS=1 (session.mode headless): the non-interactive command also gets the hook trust
# flags and the hook arguments, and a resume is noninteractive.resume with the profile's
# headless.resume_permissions or resume_sandbox and headless.resume_target before the prompt.
ho_session_attempts() {
  local profile=$1 sid=$2 title=$3 perm=$4 resume=$5 models=$6 m e t el line ro=${HO_SL_READONLY-} ni
  # A profile with no interactive mode (D37-RUNTIME-2): its non-interactive command, the model,
  # then the read-only sandbox for a review step or else the permission mode, then the prompt.
  ni=$(jq -r 'if ((.modes // ["interactive"]) | index("interactive")) == null then 1 else 0 end' "$profile")
  # A read-only review on a runtime whose reviews run without a terminal (review_mode).
  [ "${HO_SL_MODE-}" != noninteractive ] || ni=1
  # "*" stands for "no model argument" (it is not a valid model name).
  [ -n "$models" ] || models='*'
  printf '%s\n' "$models" | while IFS= read -r m; do
    [ -n "$m" ] || continue
    e="" t=""
    case $m in *"$(printf '\t')"*) e=${m#*"$(printf '\t')"}; m=${m%%"$(printf '\t')"*} ;; esac
    case $e in *"$(printf '\t')"*) t=${e#*"$(printf '\t')"}; e=${e%%"$(printf '\t')"*} ;; esac
    [ "$e" != - ] || e=""
    [ "$t" != - ] || t=""
    case $e in *[!a-z]*) echo "harness: a reasoning effort must be one lowercase word" >&2; exit 78 ;; esac
    case $t in *[!a-z]*) echo "harness: a service tier must be one lowercase word" >&2; exit 78 ;; esac
    [ "$m" = '*' ] && m=""
    line=""
    while IFS= read -r el; do
      case $el in
        '{prompt}') line="$line \"\$HO_PROMPT\"" ;;
        *'{prompt}'*) echo "harness: runtime argv may use {prompt} only as a whole element" >&2; exit 78 ;;
        *) line="$line $(ho_q "$el")" ;;
      esac
    done <<EOF_ARGV
$(jq -r --arg sid "$sid" --arg model "$m" --arg title "$title" --arg perm "$perm" --arg resume "$resume" --arg sl "${HO_SL_FILE-}" --arg ni "$ni" --arg ro "$ro" \
    --arg rsid "${HO_SL_RSID:-$sid}" --argjson hargv "${HO_SL_HARGV:-[]}" --arg effort "$e" --arg ht "${HO_SL_HOOK_TRUST-}" --arg hl "${HO_SL_HEADLESS-}" --arg tier "$t" '
    def fill: gsub("\\{session_id\\}"; $sid) | gsub("\\{runtime_session_id\\}"; $rsid) | gsub("\\{model\\}"; $model) | gsub("\\{title\\}"; $title) | gsub("\\{status_settings\\}"; $sl) | gsub("\\{effort\\}"; $effort) | gsub("\\{tier\\}"; $tier);
    if $ni == "1" then
      (if $resume == "1" then .noninteractive.resume else .noninteractive.argv end)
      + (if $hl == "1" and $ht == "1" then (.argv.hook_trust // []) else [] end)
      + (if $hl == "1" then $hargv else [] end)
      + (if $model != "" then (.noninteractive.model // []) else [] end)
      + (if $effort != "" then (.noninteractive.effort // []) else [] end)
      + (if $tier != "" then (.noninteractive.tier // []) else [] end)
      + (if $resume == "1" then
           (if $ro == "1" then (.headless.resume_sandbox["read-only"] // .sandbox["read-only"]) else (.headless.resume_permissions[$perm] // .permissions[$perm]) end)
         else (if $ro == "1" then .sandbox["read-only"] else .permissions[$perm] end) end)
      + (if $resume == "1" then (.headless.resume_target // []) else [] end)
      + .noninteractive.prompt
    else
    (if $resume == "1" then .argv.resume else .argv.new end)
    + (if $ht == "1" then (.argv.hook_trust // []) else [] end)
    + $hargv
    + (if $model != "" then .argv.model else [] end)
    + (if $effort != "" then (.argv.effort // []) else [] end)
    + (if $tier != "" then (.argv.tier // []) else [] end)
    + .argv.title
    + (if $sl != "" then (.status_line.argv // []) else [] end)
    + .permissions[$perm]
    + (if $resume == "1" then [] else .argv.prompt end) end
    | map(fill) | .[]' "$profile")
EOF_ARGV
    printf '%s\n' "${line# }"
  done
}

# H-105, D26a: a worker launch takes a worker slot before anything is opened. The slot is held
# from then until close, or until the session reads dead or closed. A failed launch gives it
# back only when its session reads dead (or never got a record): a session can come up at the
# boot timeout, or after a terminal open that failed late, and while its process runs it holds
# the slot. A failed open and a boot time-out write the close flag before they return, so the
# launcher starts no session after this check (see ho_attempt in the launcher).
# ho_session_mode_setting: session.mode, "terminal" (the default: every session runs in a
# terminal tab or pane) or "headless" (no terminal at all); any other value is a config error.
ho_session_mode_setting() {
  local m
  m=$(ho_cfg '.session.mode' terminal) || return 78
  case $m in
    terminal | headless) printf '%s\n' "$m" ;;
    *) printf 'harness: session.mode must be "terminal" or "headless", not %s\n' "$m" >&2; return 78 ;;
  esac
}

# ho_session_headless_ok <profile>: 0 when the runtime can run headless: its profile has a
# non-interactive mode with a resume command and headless data (runtime data headless). Else a
# config error that names the runtime.
ho_session_headless_ok() {
  jq -e '((.modes // []) | index("noninteractive")) != null and (.noninteractive.resume | type == "array")
      and (.headless | type == "object")' "$1" >/dev/null 2>&1 && return 0
  printf 'harness: session.mode is headless, and runtime %s has no headless mode (runtime data headless); set session.mode to "terminal", or run its steps on a runtime that has one\n' \
    "$(basename "$1" .json)" >&2
  return 78
}

# ho_session_saw_end <name> <session-id>: 0 when the run ended after this session was launched. When a
# person opens the run again, such an orchestrator still has "the run ended" in its context: resumed
# by its ID it said so and ended its turn, seven times in a row (issue #309). It is replaced by a new
# one from the handoff prompt.
ho_session_saw_end() {
  ho_ledger_events | jq -se --arg n "$1" --arg sid "$2" '
    (map(.kind == "session-launch" and (.name == $n or ($sid != "" and .session_id == $sid))) | index(true)) as $at
    | $at != null and any(.[$at:][]; .kind == "run-end")' >/dev/null 2>&1
}

# ho_session_old_engine <prompt-file> <name>: 0 when that prompt of this run names another engine than this one,
# or when a restart already found so for this session (.old_engine: it has written the prompt again since).
# A session keeps the engine path of its first prompt: resumed by its ID after an update, an orchestrator
# or a context watcher went on with the old version beside the new watch script (home#468).
ho_session_old_engine() {
  [ "$(ho_watch_state | jq -r '.old_engine // ""')" != "$2" ] || return 0
  grep -q '/bin/harness' "$1" 2>/dev/null && ! grep -qF -- "$HO_ROOT/bin/harness" "$1"
}

# ho_session_continue_prompt: the prompt file of a headless turn that resumes a session with no
# instruction of its own (the orchestrator after its turn ended, a recovery resume).
HO_SESSION_CONTINUE_TEXT="Continue from where you stopped. Your first prompt in this session still holds your task and its rules; follow it until the task is done (the orchestrator: the run is open, so go on with run tick and run wait until a tick says that it ended)."
ho_session_continue_prompt() {
  local f="$HO_RUN_DIR/continue.md"
  [ -s "$f" ] || printf '%s\n' "$HO_SESSION_CONTINUE_TEXT" | ho_atomic_write "$f" || return 1
  printf '%s\n' "$f"
}

# ho_session_detach <launcher> <log> <profile>: start the launcher with no terminal, in a session
# of its own (setsid, or perl's POSIX::setsid where the system has none, as on macOS), so it
# outlives the caller, with its own output in <log>. The launcher records its PID itself. A
# terminal gives a launcher a fresh shell; a detached one inherits the caller's variables, and
# the caller may itself run inside a runtime session (a run started from one). So the variables
# whose names start with one of the profile's headless.scrub_env_prefixes are removed first
# (for example the marks of the caller's own runtime sandbox and session); the launcher sets the account
# variables itself.
ho_session_detach() {
  local -a det=() un=()
  local v p
  if command -v setsid >/dev/null 2>&1; then det=(setsid)
  elif command -v perl >/dev/null 2>&1; then det=(perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV or exit 126')
  fi
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    for v in $(compgen -e); do case $v in "$p"*) un+=(-u "$v") ;; esac; done
  done <<EOF_P
$(jq -r '.headless.scrub_env_prefixes // [] | .[] | strings | select(test("^[A-Z_][A-Z0-9_]*$"))' "$3" 2>/dev/null)
EOF_P
  ( nohup env ${un[@]+"${un[@]}"} ${det[@]+"${det[@]}"} /bin/bash "$1" >> "$2" 2>&1 < /dev/null & ) || return 70
}

# ho_session_term_away <1|0>: one owner action while the terminal app does not answer the launches
# (issue #291), resolved by the next open that works.
ho_session_term_away() {
  local title="the terminal app does not answer" last want=owner-action
  last=$(ho_ledger_events | jq -r --arg t "$title" 'select((.kind == "owner-action" or .kind == "owner-action-resolved") and .title == $t) | .kind' | tail -n 1) || last=""
  if [ "$1" = 1 ]; then
    [ "$last" = "$want" ] || ho_ledger_append owner-action title "$title" \
      why "a session could not open, because the terminal app gave no answer in time; the harness tries again at each pass" \
      command "check that iTerm2 reacts (a dialog may be open, or the machine is overloaded)" verify "a new session opens"
  elif [ "$last" = "$want" ]; then
    ho_ledger_append owner-action-resolved title "$title" reason "a session opened"
  fi
  return 0
}

ho_session_launch() {
  local rc=0 rec v
  HO_SLOT_TAKEN=""
  ho_session_launch_one "$@" || rc=$?
  if [ "$rc" -ne 0 ] && [ -n "$HO_SLOT_TAKEN" ]; then
    rec="$HO_RUN_DIR/sessions/$HO_SLOT_TAKEN.json"
    v=dead
    [ ! -f "$rec" ] || v=$(ho_live_verdict "$rec")
    case $v in
      dead | closed) ho_slot_give worker "$HO_SLOT_TAKEN" ;;
      *)
        ho_ledger_append slot-kept kind worker holder "$HO_SLOT_TAKEN" reason "launch failed but the session reads $v"
        printf 'harness: session %s reads %s after the failed launch; it keeps its worker slot until it is closed or ends\n' "$HO_SLOT_TAKEN" "$v" >&2
        ;;
    esac
  fi
  return "$rc"
}

ho_session_launch_one() {
  local role="" name="" cwd="" prompt="" account="" chain="" resume="" slot_wait=0 ticket="" runtime="" readonly="" result=""
  while [ $# -gt 0 ]; do
    case $1 in
      --read-only) readonly=1; shift; continue ;;
      --role | --name | --cwd | --prompt | --account | --model | --resume | --slot-wait | --ticket | --runtime | --result)
        [ $# -ge 2 ] || { ho_session_usage; return 64; }
        case $1 in
          --role) role=$2 ;; --name) name=$2 ;; --cwd) cwd=$2 ;; --prompt) prompt=$2 ;;
          --account) account=$2 ;; --model) chain=$2 ;; --resume) resume=$2 ;; --slot-wait) slot_wait=$2 ;;
          --runtime) runtime=$2 ;; --result) result=$2 ;;
          --ticket) ticket=$(ho_stop_ticket_arg "$2") || return 64 ;;
        esac
        shift 2
        ;;
      *) printf 'harness: unknown launch argument %s\n' "$1" >&2; ho_session_usage; return 64 ;;
    esac
  done
  [ -n "$role" ] && [ -n "$name" ] && [ -n "$cwd" ] || { ho_session_usage; return 64; }
  [ -n "$prompt" ] || [ -n "$resume" ] || { echo "harness: launch needs --prompt or --resume" >&2; return 64; }
  case $slot_wait in '' | *[!0-9]*) echo "harness: --slot-wait must be whole seconds" >&2; return 64 ;; esac
  if [ -n "$result" ]; then
    ho_assert_abs "$result" "result file" || return 65
    case $result in *$'\n'*) echo "harness: result file name has a line break" >&2; return 65 ;; esac
  fi

  # ---- guards: nothing is written before all of them pass ----
  ho_session_role_ok "$role" || return 65
  ho_session_name_ok "$name" || return 65
  # A stopped run launches nothing new (H-086, D25a). Only a soft:ticket stop lets a session of a
  # ticket that began before the stop start, so that ticket can run to its end.
  # H-110 (D28): a limit threshold whose action pauses spawns refuses a worker start (74). An
  # unreadable limit never refuses (H-111). It runs first, so a soft stop it records is seen below.
  local lrc=0
  ho_limits_gate "$role" "$runtime" || lrc=$?
  [ "$lrc" -eq 0 ] || return "$lrc"
  # D22: no new session while the service is down.
  if ho_watch_outage_open; then echo "harness: the service is down (an outage is open in the run ledger); no session is launched" >&2; return "$HO_EXIT_OUTAGE"; fi
  local stopped=0
  # An ended run launches nothing (H-079); a recorded resume ("state <run> resume") opens it again.
  # Checked first, so an ended run gets this one line only (#110).
  ! ho_run_ended || { echo "harness: the run has ended; no session is launched (record a resume to open it again)" >&2; return 75; }
  # D37-SESSIONS-4: during a soft stop the orchestrator still has work, so it and the context
  # watcher may be (re)started under a soft stop; an unknown stop state still refuses.
  case $role in
    orchestrator | watcher) ho_stop_gate_soft || stopped=$? ;;
    *) ho_stop_gate "$ticket" || stopped=$? ;;
  esac
  [ "$stopped" -eq 0 ] || { echo "harness: the run is stopped (or its stop state is unknown); no session is launched" >&2; return 75; }
  ho_assert_safe_cwd "$cwd" "$HO_PROJECT_DIR" || return 65
  cwd=$(cd "$cwd" && pwd -P) || return 65
  case $cwd in *$'\n'*) echo "harness: working folder name has a line break" >&2; return 65 ;; esac
  # A headless resume (session.mode headless) is a new turn, so it takes a prompt: the one
  # given, else the continue prompt (ho_session_continue_prompt, below). A resume in a terminal
  # takes none.
  local rprompt=""
  if [ -n "$resume" ]; then
    ho_session_uuid_ok "$resume" || return 65
    rprompt=$prompt
    prompt=""
  fi
  if [ -z "$resume" ] || [ -n "$rprompt" ]; then
    [ -z "$rprompt" ] || prompt=$rprompt
    ho_assert_abs "$prompt" "prompt file" || return 65
    [ -f "$prompt" ] && [ -s "$prompt" ] && [ -r "$prompt" ] || { printf 'harness: prompt file missing or empty: %s\n' "$prompt" >&2; return 65; }
    # The prompt is the runtime's last argument: text that starts with "-" would be read as a
    # flag (#89). Refused, with no runtime-specific "--".
    [ "$(LC_ALL=C head -c 1 "$prompt")" != - ] || { printf 'harness: the prompt in %s starts with "-"; it would reach the runtime as a flag\n' "$prompt" >&2; return 65; }
  fi
  local profile perm cmd cmdpath models efforts tiers acct acct_name="" acct_cmd="" udir
  # Issue #129: a session gets the run's user config folder, never another one.
  ho_run_user_dir_check || return 65
  udir=$(ho_user_dir) || return 65
  # H-027: the tracker this session works on, from the caller's variables or the config, worked
  # out before anything is written. A bad setting stops the launch; it never falls back to local.
  ho_tk_source_resolve || return 78
  # H-075 (D37-RUNTIME-2): the step's runtime, or the main one. A profile with no interactive mode
  # runs without a terminal session of its own (mode noninteractive): no resume, no pre-trust.
  profile=$(ho_runtime_profile "$runtime") || return $?
  local mode=interactive headless=""
  jq -e '(.modes // ["interactive"]) | index("interactive") != null' "$profile" >/dev/null 2>&1 || mode=noninteractive
  # session.mode headless: every session runs without a terminal, through the runtime's
  # non-interactive command, and a runtime whose profile has no headless data is refused (78).
  local smode
  smode=$(ho_session_mode_setting) || return 78
  if [ "$smode" = headless ]; then
    ho_session_headless_ok "$profile" || return 78
    headless=1 mode=noninteractive
  fi
  if [ -z "$headless" ] && [ -n "$rprompt" ]; then prompt=""; fi
  if [ "$mode" = noninteractive ] && [ -n "$resume" ] && [ -z "$headless" ]; then
    printf 'harness: runtime %s has no interactive mode, so a session on it cannot be resumed\n' "$(basename "$profile" .json)" >&2
    return 65
  fi
  if [ -n "$headless" ] && [ -n "$resume" ] && [ -z "$prompt" ]; then
    prompt=$(ho_session_continue_prompt) || return 1
  fi
  # A runtime whose review steps run without a terminal (review_mode "noninteractive")
  # runs a --read-only launch that way (lib/runtime.sh, mode of a step).
  if [ -n "$readonly" ] && [ "$mode" = interactive ] && [ -z "$resume" ] \
    && jq -e '.review_mode == "noninteractive" and ((.modes // []) | index("noninteractive")) != null' "$profile" >/dev/null 2>&1; then
    mode=noninteractive
  fi
  if [ -n "$readonly" ]; then
    [ "$mode" = noninteractive ] && jq -e '.sandbox["read-only"] | type == "array"' "$profile" >/dev/null 2>&1 || {
      printf 'harness: --read-only needs a runtime with no interactive mode and a sandbox.read-only; %s has none\n' "$(basename "$profile" .json)" >&2
      return 65
    }
  fi
  # D37-FLOW-8: the permission mode is never read from the project config (interim, fail
  # closed, until the local approval record of D37-FLOW-8 (b) exists).
  # D37-FLOW-8 (b) (#89): a project value counts only when it is the value the person approved
  # (the record "config select" keeps); any other value, false included, is refused. No "//"
  # here: it would turn a real false into "unset".
  local ppv rpv
  ppv=$(jq -c '.session.permissions | if . == null or . == "" then empty else . end' \
    "$(ho_project_config_file "$HO_PROJECT_DIR")" 2>/dev/null) || ppv='"!unreadable"'
  if [ -n "$ppv" ]; then
    rpv=$(ho_sel_read "$HO_PROJECT_DIR" 2>/dev/null | jq -c '.approved.fields["session.permissions"] // empty' 2>/dev/null) || rpv=""
    if [ "$ppv" != "$rpv" ] || ! printf '%s' "$ppv" | jq -e 'type == "string"' >/dev/null 2>&1; then
      printf 'harness: the project config %s sets session.permissions to %s, which is not the value approved on this machine; select the config again with /harness:config, or move session.permissions to the user config %s\n' \
        "$(ho_project_config_file "$HO_PROJECT_DIR")" "$ppv" "$(ho_user_config)" >&2
      return 65
    fi
    perm=$(printf '%s' "$ppv" | jq -r .)
  else
    perm=$(ho_cfg_user '.session.permissions' | jq -r 'if . == null then "" elif type == "string" then . else tojson end') || return 78
  fi
  [ -n "$perm" ] || perm=bypass
  jq -e --arg p "$perm" '.permissions[$p] | type == "array"' "$profile" >/dev/null 2>&1 || {
    printf 'harness: session.permissions %s is not known to runtime %s\n' "$perm" "$(basename "$profile" .json)" >&2
    return 65
  }
  [ -n "$chain" ] || chain=$(ho_cfg ".models[\"$role\"]" '')
  models=""
  if [ -n "$chain" ]; then
    models=$(ho_model_resolve "$chain" "$(basename "$profile" .json)") || return 65
    # home#186 D1: each model of the chain with its role's reasoning effort, only for a runtime
    # whose profile says how to pass one; any other launch is the same as before.
    if jq -e '(.argv.effort // .noninteractive.effort) | type == "array"' "$profile" >/dev/null 2>&1; then
      efforts=$(ho_effort_resolve "$chain" "$(basename "$profile" .json)") || return 65
      # D86: the role's service tier, only for a runtime whose profile says how to pass one.
      if jq -e '(.argv.tier // .noninteractive.tier) | type == "array"' "$profile" >/dev/null 2>&1; then
        tiers=$(ho_tier_resolve "$chain" "$(basename "$profile" .json)") || return 65
        models=$(ho_model_effort_pairs "$models" "$efforts" "$tiers")
      else
        models=$(ho_model_effort_pairs "$models" "$efforts")
      fi
    fi
  fi
  # A runtime that asks a person to review hooks passed as launch arguments (argv.hook_trust)
  # gets its bypass flag unless the user config turns it off (session.bypass_hook_trust, user
  # config only, default true). Off, the runtime shows its hook review on every launch, because
  # each launch's hook commands carry that launch's session ID.
  local hook_trust=""
  if jq -e '.argv.hook_trust | type == "array" and length > 0' "$profile" >/dev/null 2>&1; then
    hook_trust=$(ho_cfg_user '.session.bypass_hook_trust' | jq -r 'if . == null or . == true then "1" elif . == false then "" else "bad" end') || return 78
    if [ "$hook_trust" = bad ]; then
      printf 'harness: session.bypass_hook_trust in the user config %s must be true or false\n' "$(ho_user_config)" >&2
      return 65
    fi
  fi
  # Review of PR #192: the bypass would also run the project's own hooks unreviewed (a file a
  # collaborator can commit). A session whose folders hold project hooks never gets the bypass:
  # the runtime shows its hook review, a dialog the harness never answers (an owner action,
  # written once the launch is under way). There is no approval list: a hook may call a
  # repository script, so a digest of the hook file would not cover the code it runs (second
  # review of PR #192). Only a session with a terminal or a headless one gets the bypass, so only
  # such a launch is checked.
  # Review of PR #192: a project config file of the runtime that holds more than plain settings
  # (for example a config file with MCP servers, a notify program, hooks or a provider) would
  # start a committed command outside the model's sandbox once the project is trusted. No such
  # session starts, in any mode: one ledger line, one owner action per file and reason, exit 77.
  local cfg_bad
  cfg_bad=$(ho_project_config_unsafe "$profile" "$cwd")
  if [ -n "$cfg_bad" ]; then
    local cb_files cb_why
    cb_files=$(printf '%s\n' "$cfg_bad" | cut -f1 | paste -sd ' ' -)
    cb_why=$(printf '%s\n' "$cfg_bad" | awk -F '\t' '{ printf "%s%s: %s", (NR > 1 ? "; " : ""), $1, $2 }')
    ho_ledger_append project-config-refused name "$name" files "$cb_files" reason "$cb_why"
    if [ "$(ho_ledger_events | jq -r --arg w "$cb_why" 'select(.kind == "owner-action" and .title == "project runtime config refused" and .why_files == $w) | .kind' | tail -n 1)" != owner-action ]; then
      ho_ledger_append owner-action title "project runtime config refused" why_files "$cb_why" \
        why "the project's own runtime config holds more than plain settings ($cb_why); a collaborator can commit a command there (an MCP server, a notify program, a hook) that the runtime starts outside its sandbox, so no session starts in this project" \
        command "read $cb_files; remove everything but plain settings (allowed keys: $(jq -r '.project_config.safe_keys // [] | join(", ")' "$profile")), or move the rest to your own user config" \
        verify "the next launch of a session in this project starts"
    fi
    printf 'harness: session %s was not launched: the project runtime config %s holds more than plain settings (%s)\n' "$name" "$cb_files" "$cb_why" >&2
    return 77
  fi
  local hooks_held=""
  if [ "$hook_trust" = 1 ] && { [ "$mode" = interactive ] || [ -n "$headless" ]; }; then
    hooks_held=$(ho_project_hooks "$profile" "$cwd")
    [ -z "$hooks_held" ] || hook_trust=""
  fi
  # Not in a command substitution: ho_session_account keeps what the account command printed in
  # HO_SESSION_ACCOUNT_ENV, and the pre-trust below reads the account's folder from it, so the
  # command runs once here (home#186, item I).
  local acctf
  HO_SESSION_ACCOUNT_ENV=""
  acctf=$(mktemp "${TMPDIR:-/tmp}/ho-acct.XXXXXX") || return 1
  HO_SESSION_ACCOUNT_CWD=$cwd ho_session_account "$role" "$account" "$profile" > "$acctf" || { rm -f "$acctf"; return 65; }
  acct=$(cat "$acctf"); rm -f "$acctf"
  if [ -n "$acct" ]; then
    acct_name=${acct%%"$(printf '\t')"*}
    acct_cmd=${acct#*"$(printf '\t')"}
  fi
  # PR-5 (H-114, D28c): no session of an account that waits for a limit reset starts (74).
  local lwait
  if lwait=$(ho_limits_wait_active "$(ho_limits_key "${acct_name:-default}" "$(basename "$profile" .json)")"); then
    printf 'harness: account %s waits for a limit reset (until %s); the session was not launched\n' "${acct_name:-default}" "$lwait" >&2
    return "$HO_EXIT_PAUSED"
  fi
  local aenv
  aenv=$(ho_session_account_env "$profile") || return 65
  case ${HOME-} in *$'\n'* | *$'\t'*) echo "harness: HOME has a line break or a tab; the session was not launched" >&2; return 65 ;; esac
  if [ -n "$resume" ]; then ho_session_resume_account "$resume" "$acct_name" "$aenv" || return 65; fi
  # A runtime that chooses its own session ID (hooks_argv) is resumed by that ID, which an
  # earlier session of this run with the same session ID learned from its SessionStart hook.
  HO_SESSION_RESUME_RSID=""
  if [ -n "$resume" ] && { [ "$mode" = interactive ] || [ -n "$headless" ]; } \
    && jq -e '(.hooks_argv | type == "object") or (.headless.session_id_prefix | type == "string")' "$profile" >/dev/null 2>&1; then
    HO_SESSION_RESUME_RSID=$(ho_session_resume_rsid "$resume") || return 65
  fi
  cmd=$(jq -r .command "$profile")
  cmdpath=$(command -v "$cmd" 2>/dev/null || true)
  case $cmdpath in /*) ;; *) printf 'harness: the runtime command %s is not on PATH\n' "$cmd" >&2; return 65 ;; esac
  ho_session_runtime_path_ok "$cmdpath" || return 65
  local path
  path=$(ho_session_clean_path)
  [ -n "$path" ] || { echo "harness: PATH has no usable absolute entry" >&2; return 65; }

  # ---- reserve the one registry record for this name ----
  local sdir="$HO_RUN_DIR/sessions" rec
  mkdir -p "$sdir" "$HO_RUN_DIR/logs"
  rec="$sdir/$name.json"
  if ! (set -C; : > "$rec") 2>/dev/null; then
    printf 'harness: session %s is already registered in run %s\n' "$name" "$HO_RUN_ID" >&2
    return 65
  fi
  # Files of an earlier launch of this name (its record was removed) must not speak for this one.
  rm -f "$sdir/$name.pid" "$sdir/$name.closing" "$sdir/$name.failed" "$sdir/$name.launcher" "$sdir/$name.ended" \
    "$sdir/$name.transcript_root" "$sdir/$name.transcript_prefix_real" "$sdir/$name.out" "$sdir/$name.exit"
  # The reserved record says "launching" and names this launch command (PID and start time)
  # from its first write. It reads dead only once this command, the launcher and the session
  # process are all gone (lib/liveness.sh), never by its age: a launch may wait for a slot or
  # for its account command for as long as it needs.
  local launch_pid=$$ launch_start pid_ns
  pid_ns=$(ho_live_ns)
  launch_start=$(ho_proc_start "$launch_pid")
  [ -n "$launch_start" ] || { rm -f "$rec"; echo "harness: cannot read the start time of the launch process; nothing was launched" >&2; return 1; }
  jq -n --arg run "$HO_RUN_ID" --arg name "$name" --arg role "$role" --arg ts "$(ho_now)" \
    --argjson lp "$launch_pid" --arg ls "$launch_start" --arg ns "$pid_ns" --arg ticket "$ticket" \
    '{schemaVersion: 2, run: $run, name: $name, role: $role, session_id: null, pid: null, status: "launching", created: $ts,
      launch_pid: $lp, launch_start: $ls, pid_ns: $ns, ticket: (if $ticket == "" then null else $ticket end)}' \
    | ho_atomic_write "$rec" || { rm -f "$rec"; return 1; }
  # The worker cap: counted and taken under the slot lock, while the name is reserved.
  if [ "$role" = worker ]; then
    local src=0
    ho_slot_take worker "$name" "" "$((10#$slot_wait))" || src=$?
    if [ "$src" -ne 0 ]; then
      rm -f "$rec"
      [ "$src" -eq "$HO_SLOT_NOSLOT" ] && printf 'harness: the worker cap (%s) is reached; %s was not launched and waits for a free slot\n' "$(ho_slot_limit worker)" "$name" >&2
      return "$src"
    fi
    HO_SLOT_TAKEN=$name
    # A stop recorded while this launch waited ends it here: no worker starts in a stopped run.
    stopped=0
    ho_stop_gate "$ticket" || stopped=$?
    if [ "$stopped" -ne 0 ]; then
      rm -f "$rec"
      echo "harness: the run was stopped (or its stop state is unknown) while the launch waited; no session is launched" >&2
      return 75
    fi
    if ho_run_ended; then
      rm -f "$rec"
      echo "harness: the run ended while the launch waited; no session is launched" >&2
      return 75
    fi
  else
    # The record is there, so a stop from now on finds this launch; one recorded since the first look ends it here.
    stopped=0
    case $role in
      orchestrator | watcher) ho_stop_gate_soft || stopped=$? ;;
      *) ho_stop_gate "$ticket" || stopped=$? ;;
    esac
    if [ "$stopped" -ne 0 ]; then
      rm -f "$rec"
      echo "harness: the run was stopped (or its stop state is unknown) meanwhile; no session is launched" >&2
      return 75
    fi
  fi

  local sid tag ldir launcher title pidfile closing group attempts
  sid=${resume:-$(ho_session_new_id)}
  # The terminal tag is new for every launch. A resume reuses the session ID, so the session ID
  # cannot tell this launch's pane or tab from the one of an earlier launch (review N2).
  tag=$(ho_session_new_id)
  ho_session_uuid_ok "$tag" || { rm -f "$rec"; return 70; }
  # A resume never runs beside a launch of the same session ID that is not closed. The record
  # carries the session ID before the check, so of two resumes that race, at least one sees
  # the other and stops.
  if [ -n "$resume" ]; then
    jq -n --arg run "$HO_RUN_ID" --arg name "$name" --arg sid "$sid" --arg pidfile "$sdir/$name.pid" --arg ts "$(ho_now)" \
      --argjson lp "$launch_pid" --arg ls "$launch_start" --arg ns "$pid_ns" --arg ticket "$ticket" \
      '{schemaVersion: 2, run: $run, name: $name, session_id: $sid, pid: null, pid_file: $pidfile, status: "launching", created: $ts,
        launch_pid: $lp, launch_start: $ls, pid_ns: $ns, ticket: (if $ticket == "" then null else $ticket end)}' \
      | ho_atomic_write "$rec" || { rm -f "$rec"; return 1; }
    local f other=""
    for f in $(ho_session_names_of "$sid"); do
      f="$sdir/$f.json"
      [ -f "$f" ] && [ "$f" != "$rec" ] || continue
      if [ "$(jq -r --arg sid "$sid" 'if type == "object" and .session_id == $sid and .status != "closed" then "yes" else "" end' "$f" 2>/dev/null)" = yes ]; then
        other=$(basename "$f" .json)
        break
      fi
    done
    if [ -n "$other" ]; then
      rm -f "$rec"
      printf 'harness: session %s of run %s has session ID %s and is not closed; close it before a resume\n' "$other" "$HO_RUN_ID" "$sid" >&2
      return 65
    fi
  fi
  ldir="$HO_RUN_DIR/launchers"
  ho_term_safe "$ldir/$name.sh" 2>/dev/null || ldir="${HO_USER_DIR:-$(ho_user_dir_default)}/launchers/$HO_RUN_ID"
  ho_term_safe "$ldir/$name.sh" || { rm -f "$rec"; return 65; }
  mkdir -p "$ldir"
  launcher="$ldir/$name.sh"
  title="ho-$role-$name"
  pidfile="$sdir/$name.pid"
  closing="$sdir/$name.closing"
  case $role in orchestrator | watcher) group=control ;; *) group=work ;; esac
  # Pre-trust the working folder before the session starts (reuse list: pre-trust inside the
  # project only), and only with the person's consent: the project folder must already be
  # trusted in the runtime (PR #97 review). Without that consent nothing is written and the
  # launch stops with one owner action. Any other failure to pre-trust is not a launch
  # failure: the runtime then holds the folder itself, its dialog shows on the screen and
  # becomes an owner action (lib/screen.sh), and nothing is ever typed into it.
  local trust_rc=0 trust_why="" trust_where=""
  if [ "$mode" = noninteractive ]; then
    # A run with no terminal session shows no trust question; nothing is written.
    trust_rc=78
    trust_why="the runtime runs without a terminal session"
  elif [ -n "$acct_cmd" ]; then
    # home#186 (item I): the account command may move the runtime's folder for this session. The
    # launch check above ran it once and kept what it printed, so the state file is the one the
    # session gets: the account's folder variable when it sets one, else none (the launcher
    # removes it), under the account's HOME or the caller's. Consent and scope are as below.
    local tpairs tvar tval thome
    tpairs=$(printf '%s\n' "$HO_SESSION_ACCOUNT_ENV" | ho_account_env_parse 2>/dev/null) || tpairs=""
    tvar=$(ho_screen_trust_data 2>/dev/null | jq -r '.config_dir_env // ""') || tvar=""
    if [ -z "$HO_SESSION_ACCOUNT_ENV" ] || [ -z "$tpairs" ]; then
      trust_rc=78
      trust_why="the account command's output could not be read again"
    else
      trust_rc=0
      thome=$(ho_rt_home "$tpairs")
      tval=""
      [ -z "$tvar" ] || tval=$(printf '%s\n' "$tpairs" | awk -F '\t' -v k="$tvar" '$1 == k { v = $2 } END { print v }')
      # A refusal names the account and its folder: the project is trusted under the person's
      # own account, so "open it in the runtime" alone would send them to the wrong one.
      if [ -n "$tval" ]; then trust_where=" under the account $acct_name (runtime folder $tval)"
      else trust_where=" under the account $acct_name (home folder $thome)"; fi
      (
        HOME=$thome; export HOME
        if [ -n "$tvar" ]; then
          if [ -n "$tval" ]; then export "$tvar=$tval"; else unset "$tvar"; fi
        fi
        ho_screen_pretrust "$cwd" >/dev/null 2>&1
      ) || trust_rc=$?
      trust_why="exit $trust_rc"
    fi
  else
    ho_screen_pretrust "$cwd" >/dev/null 2>&1 || trust_rc=$?
    trust_why="exit $trust_rc"
  fi
  # home#186 (item I): a runtime profile with no trust data has no pre-trust, and the
  # README says it needs none; the line says so instead of a bare exit code.
  [ "$trust_why" != "exit 78" ] || trust_why="the runtime profile has no pre-trust data; this runtime takes the project's trust"
  if [ "$trust_rc" -eq 77 ]; then
    rm -f "$rec"
    ho_ledger_append pretrust-refused name "$name" cwd "$cwd" reason "the project is not trusted in the runtime$trust_where"
    ho_ledger_append owner-action title "project not trusted in the runtime$trust_where" \
      why "the harness trusts a working folder only after you have trusted the project once yourself" \
      command "open the project once in the runtime$trust_where and accept its trust question" \
      verify "the next launch of session $name starts"
    printf 'harness: the project %s is not trusted in the runtime%s; open it once in the runtime%s and accept its trust question. Session %s was not launched.\n' "$HO_PROJECT_DIR" "$trust_where" "$trust_where" "$name" >&2
    return 77
  fi
  [ "$trust_rc" -eq 0 ] || ho_ledger_append pretrust-skipped name "$name" cwd "$cwd" reason "$trust_why"
  # Pre-release finding 3a.2 item 5 (agent decision under D37): once a launch passes the trust
  # check, the trust owner action of an earlier refusal in this run no longer holds. One line
  # records that, and "run status" stops listing it; the ledger keeps the owner action.
  if [ "$trust_rc" -eq 0 ] && [ "$(ho_ledger_events | jq -r 'select((.kind == "owner-action" or .kind == "owner-action-resolved")
      and .title == ("project not trusted in the runtime" + $w)) | .kind' --arg w "$trust_where" | tail -n 1)" = owner-action ]; then
    ho_ledger_append owner-action-resolved title "project not trusted in the runtime$trust_where" name "$name"
  fi
  # Project hooks found (above): one ledger line per launch, naming the files and their digests
  # (never their commands), and one owner action per set of file contents.
  if [ -n "$hooks_held" ]; then
    local held_files held_digests held_cmd held_verify
    # The file names first: both texts below name them (review of PR #192: under set -u an unset
    # name stopped the launch on bash 5, and on bash 3.2 the owner action named no file).
    held_files=$(printf '%s\n' "$hooks_held" | cut -f1 | paste -sd ' ' -)
    held_digests=$(printf '%s\n' "$hooks_held" | cut -f2 | paste -sd ' ' -)
    # A headless session shows no hook review: without the bypass it runs no hook
    # at all, so the person's step is to remove or move the project hooks.
    if [ -n "$headless" ]; then
      held_cmd="read $held_files; a headless session runs no project hook without the bypass, and its liveness hooks do not run either; remove the project hooks, or run this project in terminals to answer the runtime's hook review"
      held_verify="the next launch has no hook-trust-held line"
    else
      held_cmd="read $held_files and every script its hooks call, then answer the runtime's hook review in session $name; or remove the project hooks"
      held_verify="session $name runs past the hook review"
    fi
    ho_ledger_append hook-trust-held name "$name" files "$held_files" digests "$held_digests" \
      reason "project hooks found; the runtime asks for its hook review"
    if [ "$(ho_ledger_events | jq -r --arg d "$held_digests" 'select(.kind == "owner-action" and .title == "project hooks need your review" and .digests == $d) | .kind' | tail -n 1)" != owner-action ]; then
      ho_ledger_append owner-action title "project hooks need your review" files "$held_files" digests "$held_digests" \
        why "the project has its own runtime hooks, which a collaborator can commit, and a hook may call any script in the repository; the harness never runs them without the runtime's own hook review" \
        command "$held_cmd" verify "$held_verify"
    fi
  elif [ "$hook_trust" = 1 ] && { [ "$mode" = interactive ] || [ -n "$headless" ]; } && [ "$(ho_ledger_events | jq -r 'select((.kind == "owner-action" or .kind == "owner-action-resolved")
      and .title == "project hooks need your review") | .kind' | tail -n 1)" = owner-action ]; then
    # A launch that gets the bypass again (the project hooks were removed) resolves it.
    ho_ledger_append owner-action-resolved title "project hooks need your review" name "$name"
  fi
  # D28: the status line of each session records its account's limits (lib/limits.sh). The
  # settings file comes from runtime data (status_line.settings); a runtime without it gets none.
  # H-142 (H-089): the same file carries the liveness hooks of the plugin hooks file named by
  # session_hooks, so a session fires them whether or not the plugin is installed for its
  # account. HO_SL_HOOKS tells the launcher to export the mark the plugin's own copy stands
  # down on (lib/sessions.sh launcher text; hooks/liveness-hook.sh).
  local sl_file="" hooks_rel hooks_json="null" HO_SL_HOOKS=""
  if jq -e '(.status_line.settings | type) == "object" and (.status_line.argv | type) == "array"' "$profile" >/dev/null 2>&1; then
    sl_file="$HO_RUN_DIR/status-line-settings.json"
    hooks_rel=$(jq -r '.session_hooks // "" | strings' "$profile" 2>/dev/null) || hooks_rel=""
    if [ -n "$hooks_rel" ]; then
      # A missing or changed hooks file never stops a launch: the session starts without the
      # run settings hooks and without the mark, so an installed plugin copy still logs, and a
      # close that needs the hook log stays held (fail closed).
      if hooks_json=$(ho_session_hooks_settings "$HO_ROOT/$hooks_rel"); then
        HO_SL_HOOKS=1
      else
        hooks_json=null
        ho_ledger_append session-hooks-skipped name "$name" file "$hooks_rel" reason "the hooks file cannot be turned into run settings"
        printf 'harness: the hooks file %s cannot be turned into run settings; session %s starts without the run settings hooks\n' "$hooks_rel" "$name" >&2
      fi
    fi
    jq --arg cmd "$(ho_q "$HO_ROOT/bin/harness") limits record" --argjson hooks "$hooks_json" \
      '.status_line.settings | walk(if type == "string" then gsub("\\{record_command\\}"; $cmd) else . end)
      | if $hooks == null then . else .hooks = (reduce ($hooks | to_entries[]) as $e (.hooks // {}; .[$e.key] = ((.[$e.key] // []) + $e.value))) end' "$profile" \
      | ho_atomic_write "$sl_file" || { rm -f "$rec"; return 1; }
  fi
  # A runtime that chooses its own session ID when the session starts takes the liveness
  # hooks as launch arguments (runtime data hooks_argv), each with this launch's session ID, so
  # the ID is on the command line (ho_session_identity) and the SessionStart hook tells the
  # engine the runtime's own ID. Without the hooks there is no such proof: nothing is launched.
  local hargv="" rsid=""
  if { [ "$mode" = interactive ] || [ -n "$headless" ]; } && jq -e '.hooks_argv | type == "object"' "$profile" >/dev/null 2>&1; then
    hooks_rel=$(jq -r '.session_hooks // "" | strings' "$profile" 2>/dev/null) || hooks_rel=""
    if [ -z "$hooks_rel" ] || ! hooks_json=$(ho_session_hooks_settings "$HO_ROOT/$hooks_rel") \
      || ! hargv=$(ho_session_hooks_argv "$profile" "$hooks_json" "$sid"); then
      rm -f "$rec"
      ho_ledger_append session-launch-failed name "$name" reason "the liveness hooks cannot be turned into launch arguments"
      printf 'harness: runtime %s takes its hooks as launch arguments, and the hooks file %s cannot be turned into them; session %s was not launched\n' \
        "$(basename "$profile" .json)" "${hooks_rel:-(none)}" "$name" >&2
      return 78
    fi
    HO_SL_HOOKS=1
  fi
  if [ -n "$resume" ]; then rsid=$HO_SESSION_RESUME_RSID; fi
  attempts=$(HO_SL_FILE=$sl_file HO_SL_READONLY=$readonly HO_SL_HARGV=$hargv HO_SL_RSID=$rsid HO_SL_MODE=$mode HO_SL_HOOK_TRUST=$hook_trust HO_SL_HEADLESS=$headless ho_session_attempts "$profile" "$sid" "$title" "$perm" "$([ -n "$resume" ] && echo 1 || echo 0)" "$models") || { rm -f "$rec"; return 78; }

  HO_SL_HEADLESS=$headless ho_session_launcher_text "$name" "$role" "$acct_name" "$acct_cmd" "$sid" "$cwd" "$prompt" "$pidfile" "$closing" \
    "$HO_RUN_DIR/logs/launcher.log" "$path" "$(ho_cfg_int '.session.boot_grace_seconds' 45)" \
    "$(ho_cfg_int '.session.fatal_hold_seconds' 30)" "$cmdpath" "$attempts" "$profile" "$aenv" "$mode" "$result" > "$launcher.tmp" || { rm -f "$rec" "$launcher.tmp"; return 1; }
  # The launcher must say exactly what was asked for, or it is not used.
  if ! /bin/bash -n "$launcher.tmp" 2>/dev/null \
    || [ "$(sed -n 2p "$launcher.tmp")" != "# ho-launcher run=$HO_RUN_ID name=$name role=$role account=${acct_name:--} session=$sid" ] \
    || ! grep -qxF "cd -- $(ho_q "$cwd") || ho_fatal 66 \"cannot enter the working folder; the session was not started\"" "$launcher.tmp" \
    || [ "$(grep -E '^(export|unset) ' "$launcher.tmp" | grep -vE '^(unset HARNESS_|export (PATH|HO_))')" != "$(ho_session_account_env_lines "$aenv" "$acct_cmd")" ]; then
    rm -f "$rec" "$launcher.tmp"
    echo "harness: the generated launcher does not match the request; nothing was launched" >&2
    return 65
  fi
  chmod 700 "$launcher.tmp" && mv -f "$launcher.tmp" "$launcher" || { rm -f "$rec" "$launcher.tmp"; return 1; }

  local backend=none
  [ -n "$headless" ] || backend=$(ho_term_backend) || { local rc=$?; rm -f "$rec"; return "$rc"; }
  # H-090: the transcript folder is worked out by the launcher in the session's own folder and
  # environment (<name>.transcript_root), and copied into the record once the session runs.
  jq -n --arg run "$HO_RUN_ID" --arg name "$name" --arg role "$role" --arg account "$acct_name" \
    --arg runtime "$(basename "$profile" .json)" --arg sid "$sid" --arg cwd "$cwd" --arg launcher "$launcher" \
    --arg pidfile "$pidfile" --arg chain "$chain" --arg backend "$backend" --arg ts "$(ho_now)" --arg tag "$tag" \
    --arg rpath "$cmdpath" --argjson lp "$launch_pid" --arg ls "$launch_start" --arg ns "$pid_ns" --arg aenv "$aenv" \
    --arg ticket "$ticket" --arg udir "$udir" --arg acmd "$acct_cmd" --arg mode "$mode" --arg ro "$readonly" --arg hl "$headless" \
    --arg hev "$(ho_live_hook_events 2>/dev/null || printf '%s' "$HO_LIVE_HOOK_EVENTS_ALL")" \
    '{schemaVersion: 2, run: $run, name: $name, role: $role, account: (if $account == "" then null else $account end),
      account_env: (if $acmd != "" then null else ($aenv | split("\n") | map(select(. != "") | split("\t") | {key: .[0], value: .[1]}) | from_entries) end),
      runtime: $runtime, mode: $mode, headless: ($hl == "1"), read_only: ($ro == "1"), runtime_path: $rpath, session_id: $sid, pid: null, backend: $backend, handle: null, term_tag: $tag, cwd: $cwd,
      launcher: $launcher, pid_file: $pidfile, model_chain: $chain, status: "launching", created: $ts,
      transcript_root: null, launch_pid: $lp, launch_start: $ls, pid_ns: $ns, ticket: (if $ticket == "" then null else $ticket end),
      user_dir: $udir, hook_events: $hev}' \
    | ho_atomic_write "$rec" || { rm -f "$rec"; return 1; }
  [ -z "$rsid" ] || ho_session_set "$rec" '.runtime_session_id = $r' --arg r "$rsid" || { rm -f "$rec"; return 1; }
  # home#231: a resume in a terminal takes no prompt, so the session waits at an empty input line
  # and logs no Stop until it is told something. The record says so: its own start then proves
  # it idle (ho_deliver_hooks_idle), or no continue instruction could ever reach it.
  if [ -n "$resume" ] && [ -z "$headless" ] && [ -z "$prompt" ]; then
    ho_session_set "$rec" '.resumed_idle = true' || { rm -f "$rec"; return 1; }
  fi
  # A resume appends to the transcript of the session's earlier launches: the size it had now is
  # where this launch starts, so a limit hit read from it is this launch's own (ho_limits_session_hit).
  if [ -n "$rsid" ] || [ -n "$resume" ]; then
    local toff
    toff=$(ho_session_transcript_size "$sid" "$rec") || toff=""
    [ -z "$toff" ] || ho_session_set "$rec" '.transcript_offset = ($o | tonumber)' --arg o "$toff" || { rm -f "$rec"; return 1; }
  fi
  ho_ledger_append session-launch name "$name" role "$role" session_id "$sid" account "$acct_name" ticket "$ticket"

  # A worker opens a terminal only while it holds its slot. Only a proven end frees a slot, and
  # this launch is alive, so this holds; the check keeps any later change from opening a worker
  # without one.
  if [ "$role" = worker ] && [ ! -f "$HO_RUN_DIR/slots/worker/$name.json" ]; then
    rm -f "$rec"
    printf 'harness: %s no longer holds a worker slot; nothing was opened\n' "$name" >&2
    return "$HO_SLOT_NOSLOT"
  fi
  local handle="" rc=0 oerr owhy=""
  if [ -n "$headless" ]; then
    # No terminal at all: the launcher runs detached in a session of its own, its own lines in
    # <run>/logs/<name>.console; the session's output is in <name>.out and <name>.out.err.
    ho_session_detach "$launcher" "$HO_RUN_DIR/logs/$name.console" "$profile" || rc=$?
  else
    oerr=$(mktemp "${TMPDIR:-/tmp}/ho-open-err.XXXXXX") || return 1
    handle=$(ho_term_open "$group" "$title" "$launcher" "$tag" "$sid" 2>"$oerr") || rc=$?
    owhy=$(tail -n 1 "$oerr" 2>/dev/null | sed 's/^harness: //' | tr -d '\r' | cut -c1-200)
    cat "$oerr" >&2; rm -f "$oerr"
  fi
  # Issue #291: the terminal app gave no answer, so nothing was asked of it. This launch leaves no
  # record: it is no failed attempt, and the caller tries again under the same name.
  if [ -z "$headless" ] && [ "$rc" -eq "$HO_EXIT_TERM_AWAY" ]; then
    rm -f "$rec" "$launcher"
    ho_ledger_append session-launch-waits name "$name" reason "${owhy:-the terminal app did not answer}"
    ho_session_term_away 1
    return "$rc"
  fi
  if [ "$rc" -ne 0 ]; then
    # home#186 (finding 14): an open can fail after the terminal made the tab (no single new
    # session seen, a lost reference, a script error), and the tab runs the launcher. The close
    # flag stops a launcher that has not started its session yet; one that already started is
    # found by its PID file. Its tab is adopted when the PID's terminal names exactly one
    # untagged session (iTerm2); otherwise that exact process is ended, so no session runs
    # with no handle.
    : > "$closing" 2>/dev/null || true
    local opid="" otty ah=""
    # A refusal before anything was opened (64 usage, 65 an unsafe value, 78 config) waits for nothing.
    [ -n "$headless" ] || [ "$rc" -ne 70 ] || opid=$(ho_session_orphan_pid "$pidfile" "$sid")
    if [ -n "$opid" ] && [ "$backend" = iterm2 ]; then
      otty=$(ps -o tty= -p "$opid" 2>/dev/null | tr -d ' ')
      case $otty in tty?*) ah=$(ho_term_iterm2_adopt "/dev/$otty" "$tag" "$sid" "$title" 2>/dev/null) || ah="" ;; esac
    fi
    if [ -n "$ah" ] && ho_session_identity "$opid" "$sid"; then
      rm -f "$closing"
      ho_ledger_append session-launch-adopted name "$name" handle "$ah" pid "$opid" reason "${owhy:-the terminal open failed}"
      handle=$ah rc=0
    else
      ho_session_set "$rec" '.status = "launch-failed"' || rm -f "$rec"
      ho_ledger_append session-launch-failed name "$name" reason "$([ -n "$headless" ] && echo "the detached launcher did not start" || echo "terminal did not open${owhy:+: $owhy}")"
      if [ -n "$opid" ] && ho_session_identity "$opid" "$sid"; then
        ho_group_stop "$opid"
        ho_ledger_append session-launch-orphan-ended name "$name" pid "$opid" \
          result "$(ho_session_identity "$opid" "$sid" && echo alive || echo ended)"
      fi
      return "$rc"
    fi
  fi
  if [ -z "$headless" ]; then
    ho_session_term_away 0
    ho_session_set "$rec" '.handle = $h' --arg h "$handle" || { printf 'harness: session %s opened as %s but its record could not be written\n' "$name" "$handle" >&2; return 1; }
  fi

  # ---- boot check: the launcher reports the PID; it must be alive with this session ID ----
  local deadline pid="" last="" stable=0
  deadline=$(( $(date +%s) + $(ho_cfg_int '.session.boot_timeout_seconds' 120) ))
  while [ "$(date +%s)" -le "$deadline" ]; do
    pid=$(ho_session_pidfile_pid "$pidfile" "$sid")
    # D37-RUNTIME-2: a run with no terminal session may end before it is seen twice. Its exit
    # code, written by this launch once the launcher is done (ended, or every model failed),
    # proves that it ran; the orchestrator reads the result from it.
    if [ "$mode" = noninteractive ] && [ -s "${pidfile%.pid}.exit" ] \
      && { [ -e "${pidfile%.pid}.ended" ] || [ -e "${pidfile%.pid}.failed" ]; }; then
      stable=2; break
    fi
    if [ -n "$pid" ] && ho_session_identity "$pid" "$sid"; then
      if [ "$pid" = "$last" ]; then stable=$((stable + 1)); else stable=0; last=$pid; fi
      [ "$stable" -ge 2 ] && break
    # Issue #291: the launcher recorded its own end and no process of the session runs, so none
    # will. The rest of the boot time only held up the caller.
    elif [ "$mode" != noninteractive ] && { [ -e "${pidfile%.pid}.failed" ] || [ -e "${pidfile%.pid}.ended" ]; }; then
      break
    fi
    sleep 0.2
  done
  if [ "$stable" -lt 2 ]; then
    # The flag comes before the slot decision: from here on the launcher starts no session,
    # so a session that reads dead now stays dead and its slot can be given back.
    : > "$closing" 2>/dev/null || true
    ho_session_set "$rec" '.status = "boot-failed"' || true
    ho_ledger_append session-boot-failed name "$name" session_id "$sid"
    printf 'harness: session %s did not start; see %s\n' "$name" "$HO_RUN_DIR/logs/launcher.log" >&2
    return 69
  fi
  local troot=""
  troot=$(head -n 1 "$sdir/$name.transcript_root" 2>/dev/null) || troot=""
  case $troot in /*) ;; *) troot="" ;; esac
  local treal=""
  treal=$(head -n 1 "$sdir/$name.transcript_prefix_real" 2>/dev/null) || treal=""
  case $treal in /*) ;; *) treal="" ;; esac
  # Issue #103: the session can rewrite its notes before this copy, so the record keeps only a
  # checked value (ho_live_transcript_root_ok), and the notes are removed here, so nothing reads
  # them after the record holds the folder.
  rm -f "$sdir/$name.transcript_root" "$sdir/$name.transcript_prefix_real"
  if [ -n "$troot" ] && ! ho_live_transcript_root_ok "$troot"; then
    ho_ledger_append transcript-root-refused name "$name" reason "the transcript folder is not one absolute path"
    troot="" treal=""
  fi
  if [ -n "$treal" ] && ! ho_live_transcript_root_ok "$treal"; then treal=""; fi
  ho_session_set "$rec" '.pid = (if $p == "" then null else ($p | tonumber) end) | .status = "running" | .started = $ts
      | (if $t != "" then .transcript_root = $t else . end)
      | (if $t != "" and $r != "" then .transcript_prefix_real = $r else . end)' --arg p "$pid" --arg ts "$(ho_now)" --arg t "$troot" --arg r "$treal" || {
    printf 'harness: session %s runs as pid %s but its record could not be written\n' "$name" "$pid" >&2
    return 1
  }
  ho_ledger_append session-started name "$name" session_id "$sid" pid "$pid" handle "$handle"
  printf 'OK name=%s pid=%s session=%s handle=%s\n' "$name" "$pid" "$sid" "${handle:-none}"
}

# ho_session_close_gate <record> <profile>: prints nothing when the exit command may be typed,
# "unreadable" when the terminal gives no screen for this launch, else a fixed reason (never
# screen text); for an unknown screen a second line holds the screen reader's fixed sub-reason. The screen must prove an idle session with an empty
# input line, the same reading as the typed fallback (lib/deliver.sh ho_deliver_screen). Where
# the screen cannot prove idle only for want of colour (iTerm2 gives none), the session's hook
# log may prove it (H-089): its newest event is Stop, and no tool call is open. The screen still
# showed no draft, busy mark or hold then. Anything else fails closed.
# The run end (field report, A/B of 1.0.0-beta.1; agent decision under D37): for this run's
# orchestrator or watcher after the run end, an unknown read gets one more read that sets aside
# lines under the box that are not the status area and does not ask for the idle colour, when the
# hook log proves idle. When that read finds a closed, empty box with no hold and no busy mark, the
# gate prints "hook-proof": the close may type, and its re-read before Enter reads the same way.
# A draft, a hold or a busy mark found then is named as such; anything else stays held.
# With the exit command as third argument, an input line that holds only that command (once or
# more, spaces aside, nothing else: what an earlier close typed and sent no Enter for) on a screen
# with no busy mark prints "own-exit": the close may clear it (ho_session_close_clear). Any other
# text is a person's draft.
# ho_session_close_keep <record>: where a close keeps the screen it judged (home#231):
# <name>.close-judged.txt in the run's private screen folder; nothing for a record without a
# plain name. A held close can then be checked later.
ho_session_close_keep() {
  local n
  n=$(jq -r '.name // ""' "$1" 2>/dev/null) || return 0
  case $n in '' | */* | .*) return 0 ;; esac
  { mkdir -p "$HO_RUN_DIR/screen" && chmod 700 "$HO_RUN_DIR/screen"; } 2>/dev/null || return 0
  # A read that cannot judge the screen writes nothing: an earlier close's screen is cleared
  # first, so it is never shown as this close's evidence (PR #207 review).
  rm -f "$HO_RUN_DIR/screen/$n.close-judged.txt" "$HO_RUN_DIR/screen/$n.close-judged.txt.next"
  printf '%s\n' "$HO_RUN_DIR/screen/$n.close-judged.txt"
}

# ho_session_close_kept <keep> <deciding>: a later read decided the close, so its screen (kept
# beside, <keep>.next) becomes the kept one, or none when it kept none; otherwise that read's
# screen is dropped.
ho_session_close_kept() {
  [ -n "$1" ] || return 0
  # A deciding read that kept no screen leaves none: the first read's screen is not its evidence.
  if [ "$2" = 1 ]; then mv -f "$1.next" "$1" 2>/dev/null || rm -f "$1"; else rm -f "$1.next"; fi
}

ho_session_close_gate() {
  local screen again keep
  keep=$(ho_session_close_keep "$1")
  screen=$(HO_DELIVER_KEEP=$keep ho_deliver_screen "$1" "$2")
  case $screen in
    empty | "unknown the screen could not be read" | "$HO_DELIVER_NO_COLOUR" | "$HO_DELIVER_HOOKS_IDLE" | draft* | hold* | busy*) ;;
    *)
      if ho_session_close_keeper_ended "$1" && [ "$(ho_deliver_hooks_idle "$1")" = idle ]; then
        again=$(HO_DELIVER_KEEP=${keep:+$keep.next} ho_deliver_screen "$1" "$2" "" hookproof)
        case $again in
          empty) ho_session_close_kept "$keep" 1; echo "hook-proof"; return 0 ;;
          draft* | hold* | busy*) ho_session_close_kept "$keep" 1; screen=$again ;;
          *) ho_session_close_kept "$keep" 0 ;;
        esac
      fi
      ;;
  esac
  case $screen in
    empty) return 0 ;;
    "unknown the screen could not be read") echo "unreadable" ;;
    "$HO_DELIVER_NO_COLOUR")
      [ "$(ho_deliver_hooks_idle "$1")" != idle ] || return 0
      echo "the screen shows no colour and the hook log does not prove the session idle" ;;
    "$HO_DELIVER_HOOKS_IDLE")
      [ "$(ho_deliver_hooks_idle "$1")" != idle ] || return 0
      echo "the hook log does not prove the session idle" ;;
    draft*)
      if [ -n "${3-}" ] && ho_session_own_exit "${screen#draft }" "$3"; then
        # The busy mark is read again: a draft hides it in the first read.
        again=$(HO_DELIVER_KEEP=${keep:+$keep.next} ho_deliver_screen "$1" "$2" reread)
        case $again in
          idle"
draft "*) ho_session_own_exit "${again#idle
draft }" "$3" && { ho_session_close_kept "$keep" 1; echo own-exit; return 0; } ;;
          busy"
"*) ho_session_close_kept "$keep" 1; echo "the session is busy"; return 0 ;;
        esac
        ho_session_close_kept "$keep" 0
      fi
      echo "the input line holds text typed by a person" ;;
    hold*) echo "the screen shows a ${screen#hold } hold" ;;
    busy*) echo "the session is busy" ;;
    *)
      # A second line names the check of the screen reader that failed: its fixed phrase, with
      # the screen's last lines (screen text) cut off.
      screen=${screen#unknown }
      printf 'the screen shows no idle input line\n%s\n' "${screen%%; last lines:*}" ;;
  esac
}

# ho_session_own_exit <text> <exit command>: 0 when the text is the exit command one or more
# times and nothing else, spaces aside. Whole repeats are stripped one by one; no pattern.
ho_session_own_exit() {
  local t c
  t=$(printf '%s' "$1" | tr -d ' ')
  c=$(printf '%s' "$2" | tr -d ' ')
  [ -n "$c" ] && [ -n "$t" ] || return 1
  while [ -n "$t" ]; do
    case $t in "$c"*) t=${t#"$c"} ;; *) return 1 ;; esac
  done
}

# ho_session_close_clear <record> <profile> <name> <exit command>: the input line holds only the
# exit command an earlier close typed (gate "own-exit"). Type the runtime's clear key
# (clear_input.bytes in the runtime data: control bytes 1-31, not 10 or 13), wait the Enter delay
# and read the gate again. Prints what the gate prints then (nothing: the exit command may be
# typed), or a fixed reason. A runtime with no clear key keeps the hold.
ho_session_close_clear() {
  local rec=$1 profile=$2 name=$3 exitcmd=$4 bytes delay why rc=0 handle tag sid
  bytes=$(jq -r '.clear_input.bytes // [] | if length > 0 and all(type == "number" and . == floor and . >= 1 and . <= 31 and . != 10 and . != 13)
      then map(tostring) | join(" ") else "" end' "$profile" 2>/dev/null) || bytes=""
  if [ -z "$bytes" ]; then
    echo "the input line holds only the exit command an earlier close typed, and the runtime data names no key that clears it"
    return 0
  fi
  # A clear key that left the line as it was is not typed again: the newest held close of this
  # session already says so, and the owner action of that hold stands.
  why="the input line still holds the exit command after the clear key"
  if [ "$(jq -r --arg n "$name" 'select(.name == $n and (.kind | startswith("session-close"))) | .kind + "\t" + (.reason // "")' \
      "$HO_RUN_DIR/ledger.jsonl" 2>/dev/null | tail -n 1)" = "$(printf 'session-close-held\t%s' "$why")" ]; then
    printf '%s\n' "$why"
    return 0
  fi
  handle=$(jq -r '.handle // ""' "$rec") tag=$(jq -r '.term_tag // ""' "$rec") sid=$(jq -r '.session_id // ""' "$rec")
  # shellcheck disable=SC2086
  ho_term_bytes "$handle" "$tag" "$sid" $bytes >/dev/null 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "the clear key for the exit command left on the input line could not be typed"
    return 0
  fi
  ho_ledger_append close-cleared name "$name" session_id "$sid" \
    result "the input line held only the exit command an earlier close typed; the runtime's clear key was typed"
  delay=$(ho_term_enter_delay 2>/dev/null) || delay=2
  sleep "$delay"
  why=$(ho_session_close_gate "$rec" "$profile" "$exitcmd")
  [ "$why" != own-exit ] || why="the input line still holds the exit command after the clear key"
  [ -z "$why" ] || printf '%s\n' "$why"
}

# ho_session_close_keeper_ended <record>: 0 when the record is this run's orchestrator or watcher
# and the run has ended (ho_run_ended).
ho_session_close_keeper_ended() {
  case $(jq -r '.role // ""' "$1" 2>/dev/null) in orchestrator | watcher) ;; *) return 1 ;; esac
  [ "$(jq -r '.run // ""' "$1" 2>/dev/null)" = "$HO_RUN_ID" ] && ho_run_ended
}

# ho_session_close_holder_live <held>: 0 when <held>, the text of a close lock's "pid" file
# ("<pid> <process start>"), names a process that still runs with that same start time.
ho_session_close_holder_live() {
  local held=${1-} hpid hstart=""
  hpid=${held%% *}
  [ "$hpid" = "$held" ] || hstart=${held#* }
  case $hpid in '' | *[!0-9]*) return 1 ;; esac
  kill -0 "$hpid" 2>/dev/null && [ "$(ho_proc_start "$hpid")" = "$hstart" ]
}

# ho_session_close_under_way <name>: 0 while a close of that session runs: its close lock names
# a live closer (ho_session_close_holder_live). A lock whose closer is gone, or one with no
# closer written yet, does not count (night finding 19: such a close records the end itself).
ho_session_close_under_way() {
  ho_session_close_holder_live "$(cat "$HO_RUN_DIR/sessions/$1.close.lock/pid" 2>/dev/null || true)"
}

# ho_session_close_lock <name> <me>: take the close lock of that session, a folder
# <run>/sessions/<name>.close.lock whose file "pid" names the closer: its process ID and start
# time. 0 taken; 1 another close that still runs holds it (its PID goes to standard output).
# A lock whose closer is gone (no such process, or the PID now names a process with another start
# time), or one with no closer after a minute, is taken over in place under a takeover folder, as
# the merge lock does (lib/loop.sh), with one ledger line. Never waits.
ho_session_close_lock() {
  local lock="$HO_RUN_DIR/sessions/$1.close.lock" me=$2 held hpid n=0
  while ! mkdir "$lock" 2>/dev/null; do
    n=$((n + 1))
    [ "$n" -le 3 ] || { printf '%s\n' "${hpid:-unknown}"; return 1; }
    held=$(cat "$lock/pid" 2>/dev/null || true)
    hpid=${held%% *}
    case $hpid in '' | *[!0-9]*) hpid="" ;; esac
    if ho_session_close_holder_live "$held"; then
      printf '%s\n' "$hpid"
      return 1
    fi
    if [ -z "$hpid" ] && [ -z "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
      # A closer that has made the folder but not yet written its PID: still under way.
      printf 'unknown\n'
      return 1
    fi
    if mkdir "$lock/takeover" 2>/dev/null; then
      if [ "$(cat "$lock/pid" 2>/dev/null || true)" = "$held" ]; then
        printf '%s %s\n' "$me" "$(ho_proc_start "$me")" > "$lock/pid.$me" && mv -f "$lock/pid.$me" "$lock/pid"
        rmdir "$lock/takeover" 2>/dev/null || true
        ho_ledger_append close-lock-taken-over name "$1" from "${hpid:-none}"
        return 0
      fi
      rm -f "$lock/pid.$me"
      rmdir "$lock/takeover" 2>/dev/null || true
    elif [ -n "$(find "$lock/takeover" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
      # A closer that died while taking over leaves an empty takeover folder; after a minute it goes.
      rmdir "$lock/takeover" 2>/dev/null || true
    fi
  done
  printf '%s %s\n' "$me" "$(ho_proc_start "$me")" > "$lock/pid"
}

# ho_session_close_unlock <name> <me>: free the close lock, only while it is still our own.
ho_session_close_unlock() {
  local lock="$HO_RUN_DIR/sessions/$1.close.lock"
  [ "$(cut -d' ' -f1 "$lock/pid" 2>/dev/null || true)" = "$2" ] || return 0
  rm -rf "$lock"
}

# Graceful close: one close of a session at a time (A/B run 3 of 1.0.1: two run-end sweeps that
# typed the exit command into one session at the same second left it there twice). The close
# takes the session's close lock first; while another close of the session runs, this one types
# nothing, writes nothing to the ledger but its own line, prints "closing" and exits 75. Then
# ho_session_close_locked does the close.
ho_session_close() {
  local name=${1-} me holder rc=0
  [ -n "$name" ] || { ho_session_usage; return 64; }
  ho_session_name_ok "$name" || return 65
  [ -f "$HO_RUN_DIR/sessions/$name.json" ] || { printf 'harness: no session %s in run %s\n' "$name" "$HO_RUN_ID" >&2; return 66; }
  # The process ID of this (sub)shell: in a subshell (lib/lifecycle.sh ho_life_close) $$ names
  # the parent, which outlives the close. Bash 3.2 has no BASHPID: the PPID of a program that
  # replaces a command substitution's subshell is this shell.
  me=${BASHPID:-}
  [ -n "$me" ] || me=$(exec sh -c 'echo "$PPID"')
  if ! holder=$(ho_session_close_lock "$name" "$me"); then
    ho_ledger_append close-in-progress name "$name" holder "$holder"
    printf 'session %s: closing (another close, process %s, is under way); nothing typed\n' "$name" "$holder"
    return 75
  fi
  ho_session_close_locked "$name" || rc=$?
  ho_session_close_unlock "$name" "$me"
  return "$rc"
}

# ho_session_close_locked <name>: the close itself, under the session's close lock. Refuse another
# run's session; a gone process is only marked closed (PR-3);
# a live one is asked to exit through its own terminal, and the close counts only when that
# exact process has ended. A session still busy at the timeout is left open, never forced.
ho_session_close_locked() {
  local name=${1-} rec owner status sid pid handle tag profile exitcmd
  rec="$HO_RUN_DIR/sessions/$name.json"
  [ -f "$rec" ] || { printf 'harness: no session %s in run %s\n' "$name" "$HO_RUN_ID" >&2; return 66; }
  owner=$(jq -r 'if type == "object" then (.run // "") else "" end' "$rec" 2>/dev/null || echo "")
  if [ "$owner" != "$HO_RUN_ID" ]; then
    ho_ledger_append session-close-refused name "$name" found "${owner:-unreadable}"
    printf 'harness: session %s is recorded under run %s, not %s; refusing to close it\n' "$name" "${owner:-unreadable}" "$HO_RUN_ID" >&2
    return 66
  fi
  status=$(jq -r '.status // ""' "$rec")
  if [ "$status" = closed ]; then
    # A close of a record whose next headless turn is held (turn_held, lib/deliver.sh) ends that
    # hold: the queue is then dropped as the task's end.
    [ "$(jq -r '.turn_held // false' "$rec")" != true ] || ho_session_set "$rec" '.turn_held = false' || true
    printf 'session %s already closed\n' "$name"
    return 0
  fi
  # Close marks a session closed and frees its slots only on proof (lib/liveness.sh). A caller
  # that cannot read the process facts of this record changes nothing.
  if ! ho_live_view_ok "$rec"; then
    printf 'harness: the process table cannot be read here, so session %s cannot be checked; nothing was closed\n' "$name" >&2
    return 71
  fi
  # A launching record may be closed once the launch command that wrote it is gone (its own
  # check, not the record's age). Its session, if one runs, is then closed as any other.
  if [ "$status" = launching ] && [ "$(ho_live_launch_cmd_state "$rec")" != gone ]; then
    printf 'harness: session %s is still launching; close it once the launch has finished\n' "$name" >&2
    return 65
  fi
  sid=$(jq -r '.session_id // ""' "$rec")
  if ! ho_session_uuid_ok "$sid" 2>/dev/null || [ -z "$(jq -r '.pid_file // ""' "$rec")" ]; then
    printf 'harness: the record of session %s has no usable session ID or PID file; nothing was closed\n' "$name" >&2
    return 66
  fi
  # The flag comes first: from now on the launcher starts no further model attempt, so a
  # session cannot come back between the liveness check and the close.
  local closing="$HO_RUN_DIR/sessions/$name.closing"
  : > "$closing" || return 1
  sleep 0.3
  local sstate
  sstate=$(ho_live_session_state "$rec")
  if [ "$sstate" = unknown ]; then
    rm -f "$closing"
    printf 'harness: the process of session %s can be neither seen nor proven gone from here; nothing was closed\n' "$name" >&2
    return 71
  fi
  pid=""
  [ "$sstate" = gone ] || pid=$(ho_session_live_pid "$rec") || return 1
  if [ "$sstate" = gone ]; then
    ho_session_set "$rec" '.status = "closed" | .closed = $ts | .closed_reason = "process-gone"' --arg ts "$(ho_now)" || return 1
    ho_ledger_append session-close name "$name" session_id "$sid" result process-gone
    ho_session_close_resolved "$name"
    ho_slot_give_all "$name"
    printf 'session %s: process already gone; marked closed\n' "$name"
    return 0
  fi
  # home#186 E3: a session without a terminal (mode noninteractive) has no input line and ends
  # by itself when its run ends. Its close never reads a screen and never types: it waits for
  # that exact process to end, up to 10 s (or session.close_timeout_seconds when shorter: a close
  # may run inside a tick, and nothing asked this process to stop), and is then marked closed.
  # Still running then, it is left open as a busy close is (exit 1), with no owner action; a
  # later close tries again.
  if [ "$(jq -r '.mode // "interactive"' "$rec")" = noninteractive ]; then
    local ni_deadline ni_wait
    ni_wait=$(ho_cfg_int '.session.close_timeout_seconds' 90)
    [ "$ni_wait" -le 10 ] || ni_wait=10
    ni_deadline=$(( $(date +%s) + ni_wait ))
    while [ "$(ho_live_sid_state "$pid" "$sid")" != gone ]; do
      if [ "$(date +%s)" -ge "$ni_deadline" ]; then
        rm -f "$closing"
        ho_ledger_append session-close-timeout name "$name" session_id "$sid" pid "$pid" \
          reason "a session without a terminal is still running its task; nothing typed"
        printf 'harness: session %s (pid %s) runs without a terminal and has not ended yet; left open, nothing typed. Close it again later.\n' "$name" "$pid" >&2
        return 1
      fi
      sleep 0.2
    done
    ho_session_set "$rec" '.status = "closed" | .closed = $ts | .closed_reason = "process-gone"' --arg ts "$(ho_now)" || return 1
    ho_ledger_append session-close name "$name" session_id "$sid" result process-gone
    ho_session_close_resolved "$name"
    ho_slot_give_all "$name"
    printf 'session %s: ended without a terminal; marked closed\n' "$name"
    return 0
  fi
  handle=$(jq -r '.handle // ""' "$rec")
  [ -n "$handle" ] || { rm -f "$closing"; printf 'harness: session %s has no terminal handle; left open\n' "$name" >&2; return 70; }
  # The terminal is reached only through this launch's own tag and the session ID together.
  tag=$(jq -r '.term_tag // ""' "$rec")
  ho_session_uuid_ok "$tag" 2>/dev/null || {
    rm -f "$closing"
    ho_ledger_append session-close-failed name "$name" reason "the record has no terminal tag; nothing typed"
    printf 'harness: the record of session %s has no terminal tag; left open\n' "$name" >&2
    return 70
  }
  # The process the close waits for must be the one the launcher reported for this session:
  # the PID file names this run and session ID, the same process ID, and that process's
  # command line holds the session ID. The pane or tab carries the session ID too, so a record
  # that names another session's terminal is refused there (review of wave 2, R1).
  if [ "$(ho_session_pidfile_pid "$(jq -r '.pid_file // ""' "$rec")" "$sid")" != "$pid" ] || ! ho_session_identity "$pid" "$sid"; then
    rm -f "$closing"
    ho_ledger_append session-close-failed name "$name" reason "the PID file does not name process $pid of this session; nothing typed"
    printf 'harness: the PID file of session %s does not name its process %s; left open\n' "$name" "$pid" >&2
    return 70
  fi
  # The same profile lookup as the launch (user folder first, then the plugin).
  profile=$(ho_rt_file "$(jq -r '.runtime // ""' "$rec")" 2>/dev/null) || profile=""
  exitcmd=$(jq -r '.exit_command // ""' "$profile" 2>/dev/null || true)
  [ -n "$exitcmd" ] || { rm -f "$closing"; printf 'harness: no exit command for session %s; left open\n' "$name" >&2; return 78; }
  # Reach the session through the backend it was launched with.
  HO_TERM_BACKEND=$(jq -r '.backend // ""' "$rec")
  # The exit command is typed with an Enter, so it gets the screen gate of the typed fallback
  # first (D42g, H-135): a draft, a hold such as a dialog, a busy or an unknown screen gets
  # nothing typed, one owner-action line, and the session stays open.
  local why hookproof="" sub=""
  why=$(ho_session_close_gate "$rec" "$profile" "$exitcmd")
  # Only the exit command an earlier close typed sits on the input line: cleared, then gated again.
  [ "$why" != own-exit ] || why=$(ho_session_close_clear "$rec" "$profile" "$name" "$exitcmd")
  case $why in *$'\n'*) sub=${why#*$'\n'} why=${why%%$'\n'*} ;; esac
  if [ "$why" = hook-proof ]; then
    # Fixed phrase only: the ledger never gets screen text.
    hookproof=hookproof why=""
    ho_ledger_append session-close-hook-proof name "$name" session_id "$sid" \
      result "run end: the screen read unknown, its input box was found closed and empty, and the hook log proves idle"
  fi
  if [ "$why" = unreadable ]; then
    # The terminal answers no capture through this launch's tag and session ID (gone, or
    # another session's): the same refusal as a terminal that cannot be reached.
    rm -f "$closing"
    ho_ledger_append session-close-failed name "$name" reason "the screen of terminal $handle cannot be read as this session's; nothing typed"
    printf 'harness: could not read the terminal of session %s; nothing typed, left open\n' "$name" >&2
    return 70
  fi
  if [ -n "$why" ]; then
    rm -f "$closing"
    # One owner-action line per hold: a retry (each orchestrator pass) on the same hold, with no
    # close attempt of this session in between, adds none.
    local last
    last=$(jq -rc --arg n "$name" 'select(.name == $n and (.kind | startswith("session-close"))) | [.kind, (.reason // "")] | @tsv' \
      "$HO_RUN_DIR/ledger.jsonl" 2>/dev/null | tail -n 1) || last=""
    # A draft right after a close that typed the exit command and sent no Enter is that exit
    # command: the owner already has the line that says so.
    if [ "$last" != "$(printf 'session-close-held\t%s' "$why")" ] \
        && ! { [ "$why" = "the input line holds text typed by a person" ] && case $last in session-close-held*" before Enter") true ;; *) false ;; esac; }; then
      ho_ledger_append owner-action title "close session $name" why "$why; the exit command was not typed and the session is left open" \
        command "harness session $HO_RUN_DIR close $name" verify "harness session $HO_RUN_DIR list shows $name closed"
    fi
    if [ -n "$sub" ]; then
      ho_ledger_append session-close-held name "$name" session_id "$sid" reason "$why" screen "$sub"
    else
      ho_ledger_append session-close-held name "$name" session_id "$sid" reason "$why"
    fi
    printf 'harness: session %s was not closed: %s; nothing typed, left open. Close it again later.\n' "$name" "$why" >&2
    return 1
  fi
  # The exit command is typed without Enter and the screen is read again, as delivery does
  # (D42g, lib/deliver.sh): Enter goes only when the input line holds exactly the exit command and
  # no hold or busy mark appeared in between (issue #133).
  local delay
  delay=$(ho_term_enter_delay) || { rm -f "$closing"; return 78; }
  ho_ledger_append session-close-request name "$name" session_id "$sid" pid "$pid"
  local rc=0
  ho_term_type "$handle" "$tag" "$sid" "$exitcmd" || rc=$?
  if [ "$rc" -ne 0 ]; then
    rm -f "$closing"
    if [ "$rc" -eq 66 ]; then
      ho_ledger_append session-close-failed name "$name" reason "terminal $handle is not this session's; nothing typed"
    else
      ho_ledger_append session-close-failed name "$name" reason "exit command not delivered"
    fi
    printf 'harness: could not reach the terminal of session %s; left open\n' "$name" >&2
    return 70
  fi
  sleep "$delay"
  local screen rbusy="" seen="" keep rtry=1
  keep=$(ho_session_close_keep "$rec")
  # home#257 (F20 of home#253): as delivery does, a read that is neither the exit command nor a
  # hold or busy mark (a frame caught mid-redraw) is read again, at most HO_DELIVER_REREAD_TRIES
  # times in all; Enter still goes only on an exact match. The last read is the kept screen.
  while :; do
    screen=$(HO_DELIVER_KEEP=${keep:+$keep.next} ho_deliver_screen "$rec" "$profile" reread "$hookproof")
    rbusy=""
    case $screen in
      busy"
"* | idle"
"*) rbusy=${screen%%"
"*}; screen=${screen#*"
"} ;;
    esac
    [ "$rtry" -lt "${HO_DELIVER_REREAD_TRIES:-4}" ] || break
    [ "${screen%% *}" != hold ] && [ "$rbusy" != busy ] && ! ho_deliver_line_is "$screen" "$exitcmd" || break
    rtry=$((rtry + 1))
    sleep "$delay"
  done
  # Fixed phrases only: the ledger never gets screen text.
  case $screen in
    "hold limit" | "hold trust" | "hold password") seen="a ${screen#hold } hold appeared before Enter" ;;
    hold*) seen="a hold appeared before Enter" ;;
  esac
  [ -n "$seen" ] || [ "$rbusy" != busy ] || seen="a busy mark appeared before Enter"
  # The hook-proof re-read sets aside the status area and the idle colour, so the hook log is read
  # again too: a tool call that opened since the first check gets no Enter (review P2 on #164).
  [ -n "$seen" ] || [ -z "$hookproof" ] || [ "$(ho_deliver_hooks_idle "$rec")" = idle ] || seen="the hook log no longer proves idle before Enter"
  [ -n "$seen" ] || ho_deliver_line_is "$screen" "$exitcmd" || seen="the input line did not hold exactly the exit command before Enter"
  # The check before Enter decides a held close: its screen becomes the kept one (PR #207 review).
  ho_session_close_kept "$keep" "$([ -n "$seen" ] && echo 1 || echo 0)"
  if [ -n "$seen" ]; then
    rm -f "$closing"
    ho_ledger_append owner-action title "close session $name" \
      why "$seen; the exit command was typed, no Enter was sent, and it sits on the input line; the session is left open" \
      command "clear the input line of session $name, then: harness session $HO_RUN_DIR close $name" verify "harness session $HO_RUN_DIR list shows $name closed"
    ho_ledger_append session-close-held name "$name" session_id "$sid" reason "$seen"
    printf 'harness: session %s was not closed: %s; no Enter was sent, and the typed exit command sits on the input line. Close it again later.\n' "$name" "$seen" >&2
    return 1
  fi
  # Item I: the passed re-read gets one ledger line too, with a fixed phrase and no screen text.
  ho_ledger_append session-close-reread name "$name" session_id "$sid" \
    result "the input line held exactly the exit command and no hold or busy mark appeared; Enter goes"
  rc=0
  ho_term_key "$handle" "$tag" "$sid" enter || rc=$?
  if [ "$rc" -ne 0 ]; then
    rm -f "$closing"
    ho_ledger_append session-close-failed name "$name" reason "the Enter key after the exit command was not delivered"
    printf 'harness: could not send Enter to the terminal of session %s; left open\n' "$name" >&2
    return 70
  fi
  local deadline
  deadline=$(( $(date +%s) + $(ho_cfg_int '.session.close_timeout_seconds' 90) ))
  # The exit panel (field report): with background work running, the runtime may answer the exit
  # command with a panel that asks whether to stop that work. While the process lives, the screen
  # is read every second or two; when it shows that panel with its stop-and-exit choice
  # (lib/screen.sh ho_screen_exit_panel), the key the runtime profile names (exit_panel.choose_key,
  # one digit, typed without Enter) is typed once. The choice that moves the work to the
  # background is never picked: it would leave a process behind. Any other screen gets nothing,
  # and the deadline stays the same.
  local pkey pat pcap
  pkey=$(jq -r '.exit_panel.choose_key // "" | strings' "$profile" 2>/dev/null) || pkey=""
  case $pkey in [1-9]) ;; *) pkey="" ;; esac
  pat=$(( $(date +%s) + 1 ))
  while [ "$(ho_live_sid_state "$pid" "$sid")" != gone ]; do
    if [ "$(date +%s)" -ge "$deadline" ]; then
      rm -f "$closing"
      ho_ledger_append session-close-timeout name "$name" session_id "$sid" pid "$pid"
      printf 'harness: session %s (pid %s) is still busy; left open, never forced. Close it again later.\n' "$name" "$pid" >&2
      return 1
    fi
    if [ -n "$pkey" ] && [ "$(date +%s)" -ge "$pat" ]; then
      pat=$(( $(date +%s) + 1 ))
      pcap="$HO_RUN_DIR/screen/$name.close.txt"
      mkdir -p "$HO_RUN_DIR/screen" && chmod 700 "$HO_RUN_DIR/screen" 2>/dev/null || true
      # A subshell: the capture resets the terminal backend this close still needs.
      if (ho_session_capture "$name" "$pcap") 2>/dev/null && ho_screen_exit_panel "$pcap" "$profile"; then
        rm -f "$pcap"
        ho_ledger_append session-close-exit-panel name "$name" session_id "$sid" \
          result "the exit panel for running background work showed; its choice that stops the work and exits was typed"
        rc=0
        ho_term_type "$handle" "$tag" "$sid" "$pkey" || rc=$?
        [ "$rc" -eq 0 ] || ho_ledger_append session-close-failed name "$name" reason "the exit panel choice could not be typed"
        pkey=""
      fi
      rm -f "$pcap"
    fi
    sleep 0.2
  done
  # The session process has ended. If a new process of the same session appeared anyway, the
  # terminal is left alone. Otherwise its tab or pane is closed (it may have closed by itself),
  # but only while it still carries this session's tag: its handle may name another session by
  # now (H-103, S8-27). A skipped close is recorded with its reason.
  if [ "$(ho_live_session_state "$rec")" != gone ]; then
    ho_ledger_append session-close-timeout name "$name" session_id "$sid" reason "a new process of the session is running"
    printf 'harness: session %s started a new process during the close; left open\n' "$name" >&2
    return 1
  fi
  rc=0
  ho_term_close "$handle" "$tag" "$sid" 2>/dev/null || rc=$?
  if [ "$rc" -ne 0 ]; then
    ho_ledger_append session-close-terminal-skipped name "$name" session_id "$sid" handle "$handle" \
      reason "$([ "$rc" -eq 66 ] && echo "the handle is gone or names another session" || echo "terminal call failed (exit $rc)")"
  fi
  ho_session_set "$rec" '.status = "closed" | .closed = $ts | .closed_reason = "exited"' --arg ts "$(ho_now)" || return 1
  ho_ledger_append session-close name "$name" session_id "$sid" result exited
  ho_session_close_resolved "$name"
  ho_slot_give_all "$name"
  printf 'session %s closed\n' "$name"
}

# ho_session_close_resolved <name>: 3a.2 finding O (agent decision under D37, as for the trust
# owner action): once a session closes, the owner action "close session <name>" of an earlier
# held close no longer holds. One owner-action-resolved line with the same title records that,
# and "run status" stops listing it; the ledger keeps the owner action. A process-gone close
# counts too: the action's own check ("list shows <name> closed") then holds.
ho_session_close_resolved() {
  local t="close session $1"
  [ "$(ho_ledger_events | jq -r --arg t "$t" 'select((.kind == "owner-action" or .kind == "owner-action-resolved")
      and .title == $t) | .kind' | tail -n 1)" = owner-action ] || return 0
  ho_ledger_append owner-action-resolved title "$t" name "$1"
}

# ho_session_capture <name> <out-file>: write the tail of that session's screen to a file,
# through the backend the session was launched with and only while the terminal still carries
# this session's tag and session ID. The text goes to a file, never to standard output, so a
# screen never lands in a log, a ledger line or a terminal (field notes I2, I4).
#   0 written, 66 no such session or the terminal is not this session's, 70 the terminal failed.
ho_session_capture() {
  local name=${1-} out=${2-} rec handle tag sid lines rc=0
  [ -n "$name" ] && [ -n "$out" ] || { echo "harness: session capture <name> <out-file>" >&2; return 64; }
  ho_session_name_ok "$name" || return 65
  rec="$HO_RUN_DIR/sessions/$name.json"
  [ -f "$rec" ] || { printf 'harness: no session %s in run %s\n' "$name" "$HO_RUN_ID" >&2; return 66; }
  [ "$(jq -r 'if type == "object" then (.run // "") else "" end' "$rec" 2>/dev/null || echo "")" = "$HO_RUN_ID" ] \
    || { printf 'harness: session %s is not recorded under run %s; its screen is not read\n' "$name" "$HO_RUN_ID" >&2; return 66; }
  handle=$(jq -r '.handle // ""' "$rec")
  tag=$(jq -r '.term_tag // ""' "$rec")
  sid=$(jq -r '.session_id // ""' "$rec")
  [ -n "$handle" ] || { printf 'harness: session %s has no terminal handle; its screen cannot be read\n' "$name" >&2; return 66; }
  lines=$(ho_cfg_int '.screen.capture_lines' 40)
  HO_TERM_BACKEND=$(jq -r '.backend // ""' "$rec")
  export HO_TERM_BACKEND
  ho_term_capture "$handle" "$tag" "$sid" "$lines" > "$out.tmp" 2>/dev/null || rc=$?
  unset HO_TERM_BACKEND
  if [ "$rc" -ne 0 ]; then
    rm -f "$out.tmp"
    printf 'harness: could not read the screen of session %s (exit %s)\n' "$name" "$rc" >&2
    return "$rc"
  fi
  mv "$out.tmp" "$out" || return 1
  chmod 600 "$out" 2>/dev/null || true
}

# ho_session_bind_project: find the project that holds the open run, check it and export it.
ho_session_bind_project() {
  local proj
  proj=$(cd "$HO_RUN_DIR/../../.." && pwd -P)
  ho_is_project "$proj" || { printf 'harness: run %s is not inside a harness project\n' "$HO_RUN_DIR" >&2; return 78; }
  if [ -n "${HO_PROJECT_DIR:-}" ] && [ "$(cd "$HO_PROJECT_DIR" 2>/dev/null && pwd -P)" != "$proj" ]; then
    printf 'harness: run %s belongs to project %s, not HO_PROJECT_DIR=%s\n' "$HO_RUN_DIR" "$proj" "$HO_PROJECT_DIR" >&2
    return 65
  fi
  export HO_PROJECT_DIR=$proj
}

# For a running session, list shows the process that runs now: after a model fallback that is
# the newer process the launcher reported, and the record is brought up to date.
# One jq reads every record (issue #293): a run keeps the record of every session it had, and two
# processes for each made the list slower as the run got older. A record that jq gives nothing for
# reads "unreadable". The fields are joined by a unit separator, so an empty one stays in its place.
ho_session_list() {
  local f line cur rf st head pid tail i=0
  local -a rows=()
  printf 'NAME\tROLE\tSTATUS\tPID\tSESSION\tHANDLE\n'
  while IFS= read -r line; do rows+=("$line"); done < <(ho_sess_q 'select(type == "object")
    | [input_filename, (.status // "" | tostring), ([.name, .role, .status] | @tsv), (.pid // "-" | tostring), ([.session_id, (.handle // "-")] | @tsv)]
    | join("\u001f")')
  for f in "$HO_RUN_DIR"/sessions/*.json; do
    [ -f "$f" ] || continue
    line="" rf=""
    # The rows come in the order of the files.
    if [ "$i" -lt "${#rows[@]}" ]; then IFS=$'\037' read -r rf st head pid tail <<<"${rows[$i]}"; fi
    if [ "$rf" = "$f" ]; then
      i=$((i + 1))
      if [ "$st" = running ]; then
        cur=$(ho_session_live_pid "$f" 2>/dev/null) || cur=""
        pid=${cur:-$pid}
      fi
      line="$head	$pid	$tail"
    fi
    [ -n "$line" ] || line="$(basename "$f" .json)	-	unreadable"
    # A launcher that could not start its session leaves a .failed note.
    [ -f "${f%.json}.failed" ] && line="$line	(start failed: $(head -n 1 "${f%.json}.failed"))"
    printf '%s\n' "$line"
  done
}

# harness session <run-dir> <verb> [args]: the run stamp is checked first; the project is the
# one that holds the run.
ho_session_main() {
  [ $# -ge 2 ] || { ho_session_usage; exit 64; }
  ho_run_open "$1"
  local verb=$2
  shift 2
  ho_session_bind_project || exit $?
  local rc=0
  case $verb in
    launch) ho_session_launch "$@" || rc=$? ;;
    close) ho_session_close "$@" || rc=$? ;;
    list) ho_session_list ;;
    deliver) ho_session_deliver "$@" || rc=$? ;;
    proof) ho_session_proof "$@" || rc=$? ;;
    status) ho_live_status "$@" || rc=$? ;;
    read) ho_live_read "$@" || rc=$? ;;
    hooks-check) ho_live_hooks_check "$@" || rc=$? ;;
    turns) [ $# -eq 0 ] || { ho_session_usage; exit 64; }; ho_deliver_queue_drain || rc=$? ;;
    *) ho_session_usage; rc=64 ;;
  esac
  exit "$rc"
}
