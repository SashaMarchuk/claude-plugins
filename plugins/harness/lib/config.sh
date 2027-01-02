# shellcheck shell=bash
# Config lookup (design "Rebuild" reuse list; D28a uses the same order for limit thresholds):
# project value, then user value, then the default. Only a missing key or JSON null falls
# through; false and 0 are real values. A config file that exists must be readable JSON with
# schemaVersion 2, or the engine refuses it (exit 78). It is never skipped silently.
#
#   project config  <project>/.harness/config.json
#   user config     $HO_USER_DIR/config.json   (default ho_user_dir_default: $HOME/.claude/harness
#                   when that folder exists, else $HOME/.config/harness)

HO_CONFIG_SCHEMA=2
HO_EXIT_CONFIG=78

# ho_project_root needs ho_is_project from lib/select.sh (committed configs and the local
# selection). Load it here, so this file is safe to source alone.
if ! declare -F ho_is_project >/dev/null 2>&1; then
  # shellcheck source=select.sh
  . "$(dirname "${BASH_SOURCE[0]}")/select.sh"
fi

# ho_project_root: print the project folder (the one holding .harness/config.json).
# Order: $HO_PROJECT_DIR, then walk up from $PWD to .harness/config.json or to a
# .harness-project pointer file (a worktree outside the project carries one).
ho_project_root() {
  local d p
  if [ -n "${HO_PROJECT_DIR:-}" ]; then
    ho_is_project "$HO_PROJECT_DIR" && { printf '%s\n' "$HO_PROJECT_DIR"; return 0; }
    printf 'harness: HO_PROJECT_DIR=%s has no .harness/config.json, named config or local selection\n' "$HO_PROJECT_DIR" >&2
    return 1
  fi
  d=$PWD
  while :; do
    if ho_is_project "$d"; then
      # A linked git worktree reads the main checkout's selection (D37-FLOW-5).
      if [ -f "$d/.git" ] && p=$(git -C "$d" rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
        case $p in */.git) p=${p%/.git}; ho_is_project "$p" && { printf '%s\n' "$p"; return 0; } ;; esac
      fi
      printf '%s\n' "$d"
      return 0
    fi
    if [ -f "$d/.harness-project" ]; then
      p=$(head -n 1 "$d/.harness-project")
      [ -n "$p" ] && ho_is_project "$p" && { printf '%s\n' "$p"; return 0; }
    fi
    [ "$d" = / ] && break
    d=$(dirname "$d")
  done
  return 1
}

# ho_user_dir_default: the user folder when HO_USER_DIR is not set (home#186 E4). A person whose
# machine already has $HOME/.claude/harness keeps it; anyone else gets $HOME/.config/harness, so
# a person who runs the harness on another runtime needs no folder of the plugin's first host.
# bin/harness works it out once and exports HO_USER_DIR, so every library, every session
# launcher (which writes HO_USER_DIR into the launcher) and every child command of one call
# uses the same folder, and a run records it in run.json (userDir); a later command whose
# folder differs is refused (ho_run_user_dir_check).
ho_user_dir_default() {
  if [ -d "$HOME/.claude/harness" ]; then
    printf '%s\n' "$HOME/.claude/harness"
  else
    printf '%s\n' "$HOME/.config/harness"
  fi
}

ho_user_config() { printf '%s/config.json\n' "${HO_USER_DIR:-$(ho_user_dir_default)}"; }

# ho_user_dir: the user config folder this command runs with (HO_USER_DIR, else the default
# under HOME), resolved once: one absolute path, no line break or tab, no trailing slash.
# Issue #129: a run records it, every session it launches gets it, and a command of the run
# that runs with another folder is refused (ho_run_user_dir_check).
ho_user_dir() {
  local d=${HO_USER_DIR:-$(ho_user_dir_default)}
  case $d in
    *$'\n'* | *$'\t'*) echo "harness: HO_USER_DIR has a line break or a tab" >&2; return 65 ;;
    /*) ;;
    *) printf 'harness: HO_USER_DIR must be an absolute folder path, not %s\n' "$d" >&2; return 65 ;;
  esac
  while [ "$d" != / ] && [ "${d%/}" != "$d" ]; do d=${d%/}; done
  printf '%s\n' "$d"
}

# ho_run_user_dir_check [warn]: 0 when the open run recorded no user config folder (a run of an
# older engine) or the one this command runs with. Else 65 with the run's folder named: the
# gate, accounts, limits and channels of a run come from one user config. With "warn" (a read
# only verb) the mismatch is printed and 0 returned. The recorded folder is never adopted: run
# state is writable by sessions, and the user config holds commands (agent decision, D37).
ho_run_user_dir_check() {
  local recd cur
  recd=$(jq -r '.userDir // "" | strings' "$HO_RUN_DIR/run.json" 2>/dev/null) || recd=""
  [ -n "$recd" ] || return 0
  cur=$(ho_user_dir) || return 65
  [ "$recd" = "$cur" ] && return 0
  if [ -d "$recd" ] && [ -d "$cur" ] && [ "$(cd -P "$recd" && pwd -P)" = "$(cd -P "$cur" && pwd -P)" ]; then return 0; fi
  printf 'harness: run %s was started with the user config folder %s, and this command runs with %s. Run it with HO_USER_DIR=%s; nothing was changed.\n' \
    "$HO_RUN_ID" "$recd" "$cur" "$recd" >&2
  [ "${1-}" = warn ] && return 0
  return 65
}

# ho_config_file_check <file>: 0 if absent or valid schema 2; else print why and exit 78.
ho_config_file_check() {
  local f=$1 v
  [ -e "$f" ] || return 0
  if ! v=$(jq -r 'if type == "object" then (.schemaVersion | tojson) else error("not an object") end' "$f" 2>/dev/null); then
    printf 'harness: config %s is unreadable (not a JSON object). Fix it or copy a template from templates/.\n' "$f" >&2
    exit "$HO_EXIT_CONFIG"
  fi
  if [ "$v" = 1 ]; then
    # Item K ("Upgrading from 0.6.0"): a 0.6.0 config gets the exact one-step fix for this file.
    local old="${f%.json}.0.6.0.json"
    printf "harness: config %s is a 0.6.0 config (schemaVersion 1); this engine needs schemaVersion 2 and does not read it. One-step fix: mv '%s' '%s' then run /harness:config again; it writes a new schemaVersion 2 config. \"harness autonomy migrate '%s'\" prints the autonomy profile the old file maps to.\n" \
      "$f" "$f" "$old" "$old" >&2
    exit "$HO_EXIT_CONFIG"
  fi
  if [ "$v" != "$HO_CONFIG_SCHEMA" ]; then
    printf 'harness: config %s has schemaVersion %s; this engine needs schemaVersion 2. A 0.6.0 config is schemaVersion 1: start from templates/*-config.example.json and set schemaVersion 2.\n' "$f" "$v" >&2
    exit "$HO_EXIT_CONFIG"
  fi
}

# ho_config_files: print the config files in lookup order (project first), each checked.
# The project file is the selected committed config (lib/select.sh), none on the confirmed
# default, or .harness/config.json while nothing is selected yet.
ho_config_files() {
  local proj user pf
  user=$(ho_user_config)
  # HO_CFG_USER_ONLY=1: the caller is outside a harness project and reads the user config alone
  # (the ticket tracker, #181), with the same checks.
  if [ "${HO_CFG_USER_ONLY:-}" = 1 ]; then
    :
  elif proj=$(ho_project_root 2>/dev/null); then
    pf=$(ho_sel_project_config "$proj") || exit "$HO_EXIT_CONFIG"
    if [ -n "$pf" ]; then
      ho_config_file_check "$pf"
      printf '%s\n' "$pf"
    fi
  elif [ -n "${HO_PROJECT_DIR:-}" ] && [ -z "${HO_DOCTOR_PLAN:-}" ]; then
    ho_project_root >/dev/null || true
    exit "$HO_EXIT_CONFIG"
  fi
  ho_config_file_check "$user"
  [ -f "$user" ] && printf '%s\n' "$user"
  return 0
}

# ho_project_config_file <project>: the project config file the lookup reads, or /dev/null.
ho_project_config_file() {
  local pf
  pf=$(ho_sel_project_config "$1" 2>/dev/null) || pf=""
  printf '%s\n' "${pf:-/dev/null}"
}

# ho_cfg <jq-path> [default]: project value, else user value, else default. With a local
# selection, a declined OpenSpec setup comes first for .requirements.format, and the confirmed
# default and then the shipped default config come after the user value (D37-FLOW-7).
ho_cfg() {
  local path=${1:?jq path required} def=${2-} files f v proj
  files=$(ho_config_files) || exit $?
  # harness doctor --flow/--runtime/--profile: the plan the first setup checks before it saves
  # anything (H-152, H-154); set only inside that verb.
  if [ -n "${HO_DOCTOR_PLAN:-}" ]; then
    v=$(printf '%s' "$HO_DOCTOR_PLAN" | jq -r "($path) // empty" 2>/dev/null) || v=""
    [ -z "$v" ] || { printf '%s\n' "$v"; return 0; }
  fi
  if [ "${HO_CFG_USER_ONLY:-}" != 1 ]; then
    v=$(ho_sel_local_value override "$path")
    [ -z "$v" ] || { printf '%s\n' "$v"; return 0; }
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    v=$(jq -r "$path" "$f" 2>/dev/null) || {
      printf 'harness: cannot read %s from config %s\n' "$path" "$f" >&2
      exit "$HO_EXIT_CONFIG"
    }
    # Only a real null falls through; a value that is the text "null" is a value (#88).
    [ "$v" = null ] && [ "$(jq -r "($path) | type" "$f" 2>/dev/null)" = null ] && continue
    printf '%s\n' "$v"
    return 0
  done <<EOF_FILES
$files
EOF_FILES
  [ "${HO_CFG_USER_ONLY:-}" != 1 ] || { printf '%s\n' "$def"; return 0; }
  v=$(ho_sel_local_value default "$path")
  [ -z "$v" ] || { printf '%s\n' "$v"; return 0; }
  if proj=$(ho_project_root 2>/dev/null) && [ -f "$(ho_sel_file "$proj")" ]; then
    v=$(ho_sel_local_value shipped "$path")
    [ -z "$v" ] || { printf '%s\n' "$v"; return 0; }
  fi
  printf '%s\n' "$def"
}

# ho_cfg_int <jq-path> <default>: a plain non-negative integer, read base 10.
# Anything else is reported on stderr and the default is used.
ho_cfg_int() {
  local path=${1:?jq path required} def=${2:?integer default required} v
  v=$(ho_cfg "$path" "$def") || exit $?
  # More than 18 digits would wrap in 64-bit shell arithmetic (#88).
  [ "${#v}" -le 18 ] || v="$v (too long)"
  case $v in
    '' | *[!0-9]*)
      printf 'harness: config %s=%s is not a non-negative integer; using %s\n' "$path" "$v" "$def" >&2
      printf '%s\n' "$def"
      ;;
    *) printf '%s\n' "$((10#$v))" ;;
  esac
}

# ho_low_priority: set HO_LOW to the words that start a heavy command of the project (the gate, the
# smoke test) with a lower priority (issue #291): two live runs and a test suite once slowed the
# terminal so much that no session of the run could open. "nice" becomes the command itself, so
# the PID, the process group and the exit code are the command's own. limits.nice: 0 (off) to 19,
# default 10. It is the priority the command gets, not one added to the run's own: a run that was started
# with nice 10 ran its gate at the lowest priority of all. Use: ${HO_LOW[@]+"${HO_LOW[@]}"} <command>.
ho_low_priority() {
  local n own
  HO_LOW=()
  n=$(ho_cfg_int '.limits.nice' 10 2>/dev/null) || n=10
  [ "${#n}" -le 2 ] && [ "$n" -le 19 ] || n=19
  own=$(ps -o ni= -p "$$" 2>/dev/null | tr -d ' ') || own=0
  case $own in '' | *[!0-9]*) own=0 ;; esac
  n=$((n > own ? n - own : 0))
  [ "$n" -eq 0 ] || ! command -v nice >/dev/null 2>&1 || HO_LOW=(nice -n "$n")
}

ho_config_usage() {
  cat >&2 <<'USAGE'
usage: harness config get <jq-path> [default] | config get --int <jq-path> <default> | config check
       harness config list                       the committed configs: <name> TAB <path>
       harness config select <name>              use a committed config on this machine (and record
                                                 the approved profile, D37-FLOW-8)
       harness config select --default [--flow F] [--format openspec|none]
       harness config save-default [--flow F] [--format openspec|none]   for projects with no config
       harness config format openspec|none       the requirements format on this machine
       harness config status                     the local selection, as JSON
       harness config gate [--unattended]        the start check: 0 may start, 73 stops and asks
       harness config language                   the agent language (English by default)
       harness config path                       the user config file (HO_USER_DIR, else the default)
       harness config detect                     what the first setup recommends from: read-only,
                                                 no model, nothing written (H-175)
       harness config openspec [--yes]           the OpenSpec CLI: present, or the pinned install
                                                 command; --yes runs it after the person's yes (D49)
USAGE
}

# harness config get <jq-path> [default] | config get --int <jq-path> <default> | config check
ho_config_main() {
  case ${1-} in
    get)
      shift
      # A key from the command line is a plain path (.a.b), never a jq program: only engine
      # code may pass a filter to the lookup (#88).
      local key=${1-}
      [ "$key" != --int ] || key=${2-}
      if [ -n "$key" ] && ! printf '%s' "$key" | grep -Eqx '(\.[A-Za-z_][A-Za-z0-9_]*)+'; then
        printf 'harness: config get takes a plain key such as .flow.use, not %s\n' "$key" >&2; exit 64
      fi
      if [ "${1-}" = --int ]; then
        shift
        [ -n "${1-}" ] && [ -n "${2-}" ] || { ho_config_usage; exit 64; }
        ho_cfg_int "$@"
      else
        [ -n "${1-}" ] || { ho_config_usage; exit 64; }
        ho_cfg "$@"
      fi
      ;;
    check)
      ho_config_files >/dev/null
      ho_limits_check_config || exit 78
      # H-027: the tracker settings (tickets.source, tickets.repo).
      ho_tk_config_check || exit 78
      echo "config OK"
      ;;
    list)
      local proj
      proj=$(ho_project_root 2>/dev/null) || exit 0
      ho_sel_list "$proj"
      ;;
    select) shift; ho_sel_select "$@" || exit $? ;;
    save-default) shift; ho_sel_save_default "$@" || exit $? ;;
    format) shift; [ $# -eq 1 ] || { ho_config_usage; exit 64; }; ho_sel_format "$1" || exit $? ;;
    status)
      local proj s
      proj=$(ho_project_root 2>/dev/null) || { echo '{"selected": false}'; exit 0; }
      s=$(ho_sel_read "$proj") || exit 78
      if [ -n "$s" ]; then printf '%s\n' "$s"; else echo '{"selected": false}'; fi
      ;;
    gate) shift; ho_sel_gate "$@" || exit $? ;;
    language) ho_sel_language || exit $? ;;
    openspec) shift; ho_config_openspec "$@" ;;
    detect) shift; ho_config_detect "$@" ;;
    path)
      # The user config this command runs with: $HO_USER_DIR/config.json, by default under HOME.
      local ud
      [ $# -eq 1 ] || { ho_config_usage; exit 64; }
      ud=$(ho_user_dir) || exit $?
      printf '%s/config.json\n' "$ud"
      ;;
    *) ho_config_usage; exit 64 ;;
  esac
}
