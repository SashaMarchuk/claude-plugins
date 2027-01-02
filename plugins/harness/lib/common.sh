# shellcheck shell=bash
# Shared helpers for the Harness Orchestrator engine. Sourced by bin/harness.
# Requires HO_ROOT (the plugin root) to be set.

# ho_locale_ranges (issue #325): a character range in a pattern of this shell ([a-z], [!\ -~]) means its ASCII
# characters. bash 3.2 of macOS orders a range by the user's locale: under en_US.UTF-8 [a-z] also
# holds "B" and "é", and [ -~] holds no letter at all. Only the order is set to C, so a length or
# a cut still counts characters. The order is not exported, and each program, gate and session this shell
# starts keeps the user's locale: LC_ALL, which would win over it, moves to LANG; an order that the
# user exports moves to LANG too, and the other categories then name the value they had.
# The hook and the functions that a launcher copies run without this file: they list their characters.
ho_locale_ranges() {
  local v all="LC_CTYPE LC_MESSAGES LC_MONETARY LC_NUMERIC LC_TIME LC_ADDRESS LC_IDENTIFICATION LC_MEASUREMENT LC_NAME LC_PAPER LC_TELEPHONE"
  if [ -n "${LC_ALL:-}" ]; then
    export LANG=$LC_ALL
    unset LC_ALL $all
  elif [ -n "${LC_COLLATE:-}" ]; then
    case $(declare -p LC_COLLATE) in "declare -x"*)
      for v in $all; do
        [ -n "${!v:-}" ] || export "$v=${LANG:-C}"
      done
      export LANG=$LC_COLLATE ;;
    esac
  fi
  unset LC_COLLATE
  LC_COLLATE=C
}
ho_locale_ranges

ho_die() {
  printf 'harness: %s\n' "$*" >&2
  exit 1
}

# ho_jq_check: the lowest supported jq is 1.7 (issue #117; the macOS system jq is 1.7.1). A jq
# that reports an older version is refused (exit 78, one line); a missing jq too. A version line
# that cannot be read (a development build) is let through.
ho_jq_check() {
  local v maj min
  v=$(jq --version 2>/dev/null) || { printf 'harness: jq was not found on PATH; the harness needs jq 1.7 or newer\n' >&2; exit 78; }
  case $v in
    jq-[0-9]*.[0-9]*) ;;
    *) return 0 ;;
  esac
  maj=${v#jq-}; maj=${maj%%.*}
  min=${v#jq-*.}; min=${min%%[!0-9]*}
  case $maj$min in '' | *[!0-9]*) return 0 ;; esac
  if [ "$((10#$maj))" -lt 1 ] || { [ "$((10#$maj))" -eq 1 ] && [ "$((10#${min:-0}))" -lt 7 ]; }; then
    printf 'harness: found %s (%s); the harness needs jq 1.7 or newer\n' "$v" "$(command -v jq)" >&2
    exit 78
  fi
}

# Print the version from the plugin manifest.
ho_version() {
  local manifest="$HO_ROOT/.claude-plugin/plugin.json"
  [ -f "$manifest" ] || ho_die "manifest not found: $manifest"
  jq -er '.version' "$manifest" || ho_die "manifest has no version"
}

# ho_group_start <cmd...>: start cmd in the background as the leader of its own process group,
# so it and every child it starts can be stopped together. Sets HO_GROUP_PID. Stdin, stdout and
# stderr are the caller's to redirect around the call.
ho_group_start() {
  local had_m=0
  case $- in *m*) had_m=1 ;; esac
  set -m
  # Said again here: bash gives a background command an empty standard input otherwise.
  "$@" <&0 &
  HO_GROUP_PID=$!
  [ "$had_m" -eq 1 ] || set +m
}

# ho_group_stop <pid>: stop what ho_group_start started. TERM, then KILL after 2 s. The signal
# goes to the process group only when its ID is exactly <pid> and is not our own group;
# otherwise only to <pid>. Never by name (H-103). Reaps the process.
ho_group_stop() {
  local pid=${1-} grp=0 i=0
  ho_pid_ok "$pid" || return 0
  pid=$((10#$pid))
  ho_group_is_own_child "$pid" && grp=1
  if [ "$grp" -eq 1 ]; then ho_signal_group TERM "$pid" || true; else ho_signal TERM "$pid" || true; fi
  while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 20 ]; do sleep 0.1; i=$((i + 1)); done
  # The leader may be gone while a child of its group lives on; KILL the group in any case.
  if [ "$grp" -eq 1 ]; then ho_signal_group KILL "$pid" || true; else ho_signal KILL "$pid" || true; fi
  wait "$pid" 2>/dev/null || true
}

# Every signal the engine sends goes through ho_signal or ho_signal_group (home#186). A plain
# "kill <value>" reads an empty value as an error, but 0 as our own process group, a negative
# value as a process group and -1 as every process of this user: one bad PID from a record
# ended every session on the machine. tests/t_kill_guard.sh fails on any other signal call.

# ho_pid_ok <value>: 0 when the value is a plain decimal PID above 1 ("01" counts as 1).
ho_pid_ok() {
  case ${1-} in '' | *[!0-9]*) return 1 ;; esac
  [ "${#1}" -le 9 ] && [ "$((10#$1))" -gt 1 ]
}

# ho_signal <SIG> <pid>: that one signal to that one process. Refuses (1) a value that is not a
# PID above 1 and a signal name that is not plain letters. The caller has checked that the PID
# is the expected process: its own child still unreaped, or a start time or session ID match.
ho_signal() {
  case ${1-} in '' | *[!A-Z]*) return 1 ;; esac
  ho_pid_ok "${2-}" || return 1
  kill -s "$1" "$((10#$2))" 2>/dev/null # kill-guard: checked above
}

# ho_group_is_own_child <pid>: 0 when <pid> is a child of this shell that leads its own process
# group (ho_group_start), and that group is not the group of this shell.
ho_group_is_own_child() {
  local pid=${1-} pg ppid own
  ho_pid_ok "$pid" || return 1
  pg=$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ') || return 1
  ppid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ') || return 1
  own=$(ps -o pgid= -p "$$" 2>/dev/null | tr -d ' ') || return 1
  [ -n "$pg" ] && [ -n "$own" ] && [ "$pg" = "$pid" ] && [ "$pg" != "$own" ] || return 1
  # $$ in a subshell is the main shell; the job's parent may be either.
  [ "$ppid" = "$$" ] || [ "$ppid" = "$(exec sh -c 'echo "$PPID"')" ]
}

# ho_signal_group <SIG> <pgid>: that signal to the process group <pgid>, a group this shell
# started with ho_group_start. Refuses (1) a value that is not a PID above 1, our own group,
# and a group whose leader ID now names another process: when <pid-gone> is given, the
# leader was already reaped, so any live process with that PID is a stranger (a reused PID).
ho_signal_group() {
  local g=${2-} own
  case ${1-} in '' | *[!A-Z]*) return 1 ;; esac
  ho_pid_ok "$g" || return 1
  g=$((10#$g))
  own=$(ps -o pgid= -p "$$" 2>/dev/null | tr -d ' ')
  [ -n "$own" ] && [ "$g" != "$own" ] || return 1
  if [ "${3-}" = pid-gone ] && ps -p "$g" > /dev/null 2>&1; then return 1; fi
  kill -s "$1" -- "-$g" 2>/dev/null # kill-guard: checked above
}

# ho_sess_q <jq filter> [jq args]: run the filter (raw output) over every session record of the
# run in one jq process; input_filename is the record's path. A run keeps the record of every
# session it ever had, so one jq per record made each pass slower as the run got older (#240).
# jq stops at a record it cannot parse: then every record is read by itself, and only the bad one
# is left out, as before. A filter must take any JSON value ("select(type == "object")" first).
ho_sess_q() {
  local flt=$1
  shift
  local -a recs=("${HO_RUN_DIR:-/nonexistent}"/sessions/*.json)
  [ -e "${recs[0]}" ] || return 0
  ho_jq_recs "$flt" "$@" -- "${recs[@]}"
}

# ho_jq_recs <jq filter> [jq args] -- <file>...: the same over the files named.
ho_jq_recs() {
  local flt=$1 out f
  local -a args=() recs
  shift
  while [ $# -gt 0 ] && [ "$1" != -- ]; do args+=("$1"); shift; done
  shift
  recs=("$@")
  if out=$(jq -r ${args[@]+"${args[@]}"} "$flt" "${recs[@]}" 2>/dev/null); then
    [ -z "$out" ] || printf '%s\n' "$out"
    return 0
  fi
  for f in "${recs[@]}"; do
    [ ! -f "$f" ] || jq -r ${args[@]+"${args[@]}"} "$flt" "$f" 2>/dev/null || true
  done
}

# Looks that repeat (issue #297). "run wait" looks every second and "watch loop" every cycle, and
# each look read every file again: with two live runs that was several hundred processes a second,
# although little changes between two looks. A look now asks first whether its files changed.
#
# ho_look_mark <name>: call it before the read. ho_look_same <name> <path>...: 0 when every path is
# older than that mark, or does not exist. Both start no process. A path as old as the mark counts as
# changed: bash 3.2 compares whole seconds, so a write in the second of the read is read once more.
# A folder's time changes when a file is made, moved in or removed there. What changes no file (a
# process that ends, a time that passes) is never asked this way.
ho_look_mark() { { printf '.\n' > "$HO_RUN_DIR/.look.$$.$1"; } 2>/dev/null || true; }
ho_look_same() {
  local m="$HO_RUN_DIR/.look.$$.$1" p
  shift
  [ -f "$m" ] || return 1
  for p in "$@"; do
    [ ! -e "$p" ] || [ "$p" -ot "$m" ] || return 1
  done
}
# ho_look_end: remove the marks of this process: at the end of the looks, and before the first one (a
# mark left by an ended process with the same PID would hide a change). No EXIT trap: with one, a TERM
# would wait for the running sleep.
ho_look_end() { rm -f "${HO_RUN_DIR:-/nonexistent}/.look.$$."* 2>/dev/null || true; }

# ho_sess_open: the record paths that are not proven closed, one per line: every record of this
# run but the closed ones. A record that cannot be read is not listed.
ho_sess_open() {
  ho_sess_q 'select(type == "object" and .run == $run and (.status // "") != "closed") | input_filename' --arg run "$HO_RUN_ID"
}
