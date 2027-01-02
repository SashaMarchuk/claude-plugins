# shellcheck shell=bash
# The readiness check, harness doctor (H-154; D68). Read-only: it changes no setting and writes
# no file outside its own temp folder. It runs the existing start check (flow preflight) on the
# selected plan and adds the layer-1 checks the start check lacks:
#   - config: the config files are valid, and this machine confirmed the plan (H-072), read the
#     way "config gate --unattended" reads it, with nothing written;
#   - logins: the start check runs under the worker role's account; the main runtime's login is
#     also checked under each other role's account (orchestrator, validator) when it differs;
#   - versions: each runtime's version is at least its profile's min_version and the flow
#     system's system.min_versions.<runtime>; a version that cannot be read with a minimum set
#     is missing, never ready;
#   - terminal: the terminal backend (terminal.app) is present;
#   - remote access: a profile that pushes needs write access to git.remote (default origin);
#   - limits: the account whose limits are read is the account each role launches under; limits
#     that cannot be read are a note, never a stop (H-111).
# Notes, which never stop a start: each runtime's own check (the profile's "doctor" argv),
# shown as its first lines and a note only when it fails; the flow system's version per runtime (system.version_paths) when it differs between runtimes, naming
# the older one and the flow's install step; and a version change since the last run start of
# this project (H-151, D73), read from that run's ledger ("versions" line, written by run
# start). No machine state is kept anywhere else.
#
# The setup checks a plan it has not saved yet (H-152, D74): --flow, --runtime and --profile
# stand in for flow.use, runtime.main and autonomy.profile, and the check runs in a project that
# has no harness config yet; the plan is then not a confirmed one, so the confirmation is not
# checked.
#
# Output: the start check's own lines, one line per other check, every missing item as "- ...",
# every note as "note: ...", each runtime's own check, then one line "verdict: ready", "verdict:
# ready with notes" or "verdict: not ready (N missing)". Exit 0 ready, 69 not ready, 64 usage.
# Agent decisions (D37): stated in the CHANGELOG entry of H-154.

HO_DOCTOR_OWN_LINES=12

# ho_doctor_num <file>: the first dotted number in the file (a version), or nothing. One awk reads
# the whole file, so no pipe can end early and stop the check (set -e, pipefail).
ho_doctor_num() {
  awk 'match($0, /[0-9]+(\.[0-9]+)+/) { print substr($0, RSTART, RLENGTH); exit }' "$1" 2>/dev/null || true
}

# ho_rt_facts <facts-file> <runtime> <profile> <command path> <account pairs> <env argv...>:
# called by the start check for each runtime it found, in the login check's environment.
ho_rt_facts() {
  local facts=$1 rt=$2 f=$3 cmdpath=$4 pairs=$5 out rc=0 v tmo a
  shift 5
  local -a argv=()
  out="$facts.$rt.out"
  ho_rt_probe 5 "$out" "$@" "$cmdpath" --version || rc=$?
  v=""
  [ "$rc" -ne 0 ] || v=$(ho_doctor_num "$out")
  printf 'version\t%s\t%s\n' "$rt" "$v" >> "$facts"
  printf 'dir\t%s\t%s\t%s\n' "$rt" "$(ho_rt_config_dir "$f" "$pairs")" "$(ho_rt_home "$pairs")" >> "$facts"
  if [ "$(jq -r '.doctor.argv | type' "$f")" = array ]; then
    while IFS= read -r a; do [ -n "$a" ] && argv+=("$a"); done <<EOF_DOC
$(jq -r '.doctor.argv[]' "$f")
EOF_DOC
    tmo=$(jq -r '(.doctor.timeout_seconds // 30) | floor' "$f")
    rc=0
    ho_rt_probe "$tmo" "$facts.$rt.own" "$@" "$cmdpath" ${argv[@]+"${argv[@]}"} || rc=$?
    printf 'own\t%s\t%s\t%s\t%s\n' "$rt" "$rc" "$(jq -r '.command' "$f") ${argv[*]-}" "$tmo" >> "$facts"
  fi
  rm -f "$out"
}

ho_doctor_usage() {
  cat >&2 <<'USAGE'
usage: harness doctor [--flow <flow>] [--runtime <runtime>] [--profile <profile>]
  the readiness check of the selected plan, read-only; the options check a plan that is not
  saved yet (the first setup). Exit 0 ready (with or without notes), 69 not ready, 64 usage.
USAGE
}

ho_doctor_main() {
  local pflow="" prt="" pprof="" plan="" proj tmpd facts flow out rc
  local missing="" notes="" info="" n
  while [ $# -gt 0 ]; do
    case $1 in
      --flow | --runtime | --profile)
        [ $# -ge 2 ] && [ -n "$2" ] || { ho_doctor_usage; exit "$HO_EXIT_USAGE"; }
        case $1 in --flow) pflow=$2 ;; --runtime) prt=$2 ;; --profile) pprof=$2 ;; esac
        shift 2 ;;
      *) ho_doctor_usage; exit "$HO_EXIT_USAGE" ;;
    esac
  done
  for out in "$pflow" "$prt" "$pprof"; do
    case $out in *[!a-z0-9-]*) ho_doctor_usage; exit "$HO_EXIT_USAGE" ;; esac
  done
  if [ -n "$pflow$prt$pprof" ]; then
    plan=$(jq -nc --arg f "$pflow" --arg r "$prt" --arg p "$pprof" '{}
      | if $f != "" then .flow.use = $f else . end | if $r != "" then .runtime.main = $r else . end
      | if $p != "" then .autonomy.profile = $p else . end')
    HO_DOCTOR_PLAN=$plan
  fi
  tmpd=$(mktemp -d "${TMPDIR:-/tmp}/ho-doctor.XXXXXX") || ho_die "mktemp failed"
  # shellcheck disable=SC2064
  trap "rm -rf '$tmpd'" EXIT
  facts=$tmpd/facts
  : > "$facts"
  miss() { missing="$missing- $1
"; }
  note() { notes="${notes}note: $1
"; }
  one() { printf '%s' "$1" | sed -e 's/^harness: //' | grep -v '^attention: ' | paste -sd ' ' - ; }

  if proj=$(ho_project_root 2>/dev/null); then
    HO_PROJECT_DIR=$proj
  elif [ -n "$plan" ]; then
    proj=$(git rev-parse --show-toplevel 2>/dev/null) || proj=$(pwd -P)
    HO_DOCTOR_PROJECT=$proj
  else
    miss "config: no harness config in this project. Install step: run /harness:config"
    ho_doctor_print "" "$missing" "" ""
    exit "$HO_EXIT_UNAVAILABLE"
  fi

  # Config validity first: with a config that cannot be read, nothing else can be checked.
  rc=0; out=$( (ho_config_files >/dev/null && ho_limits_check_config) 2>&1 ) || rc=$?
  if [ "$rc" -ne 0 ]; then
    miss "config: $(one "$out")"
    ho_doctor_print "" "$missing" "" ""
    exit "$HO_EXIT_UNAVAILABLE"
  fi
  info="config: valid"
  if [ -z "$plan" ]; then
    rc=0; out=$( (HO_SEL_READONLY=1 ho_sel_gate --unattended) 2>&1 ) || rc=$?
    if [ "$rc" -ne 0 ]; then miss "config: $(one "$out")"; else info="$info, confirmed on this machine"; fi
  fi
  flow=$(ho_cfg '.flow.use' '' 2>/dev/null) || flow=""
  local main prof pname push
  main=$(ho_cfg '.runtime.main' '' 2>/dev/null) || main=""
  prof=$( (ho_au_resolve) 2>"$tmpd/au.err") || prof=""
  pname=$(printf '%s' "$prof" | jq -r '.name // empty' 2>/dev/null)
  push=$(printf '%s' "$prof" | jq -r '.push // false' 2>/dev/null)
  [ -n "$prof" ] || miss "autonomy: $(one "$(cat "$tmpd/au.err")")"
  printf 'harness doctor: flow %s, main runtime %s, autonomy profile %s\n' "${flow:-none}" "${main:-none}" "${pname:-unknown}"
  printf '%s\n' "$info"

  # The same gate check as run start: a profile that merges needs a gate. Not for a plan that is not saved yet.
  if [ -z "$plan" ] && [ -n "$prof" ] && ! out=$( (ho_orch_gate_check) 2>&1 ); then miss "gate: $(one "$out" | sed 's/harness run: //')"; fi

  ho_doctor_accounts
  # The start check (flow preflight), with the facts this check adds.
  local pf=""
  if [ -z "$flow" ]; then
    miss "flow: no flow is selected (flow.use). Install step: run /harness:config"
  else
    rc=0; pf=$( (HO_PREFLIGHT_FACTS=$facts ho_flow_preflight "$flow") 2>&1 ) || rc=$?
    case $rc in
      0 | "$HO_EXIT_UNAVAILABLE") printf '%s\n' "$pf" ;;
      *) miss "flow $flow: $(one "$pf")" ;;
    esac
    # The main runtime's login under every other role's account (H-154: each account the plan uses).
    ho_doctor_roles "$flow"
  fi

  ho_doctor_versions "$flow"
  ho_doctor_own
  ho_doctor_terminal
  ho_doctor_remote "$pname" "$push"
  ho_doctor_limits "$main"

  # The start check's own missing items count too (its lines start with "- ").
  n=$(printf '%s\n' "$pf" | grep -c '^- ' || true)
  ho_doctor_print "$pf" "$missing" "$notes" "$n"
  [ -z "$missing" ] && [ "$n" -eq 0 ] || exit "$HO_EXIT_UNAVAILABLE"
}

# ho_doctor_print <preflight output> <missing> <notes> <preflight missing count>
ho_doctor_print() {
  local m=$2 nt=$3 k=${4:-0} t rt rc cmd tmo f
  [ -z "$m" ] || printf '%s' "$m"
  [ -z "$nt" ] || printf '%s' "$nt"
  # Each runtime's own check: its first lines, for the person to read (not repeated as checks).
  if [ -n "${facts:-}" ] && [ -s "$facts" ]; then
    while IFS="$(printf '\t')" read -r t rt rc cmd tmo; do
      [ "$t" = own ] || continue
      f="$facts.$rt.own"
      [ -s "$f" ] || continue
      printf "%s's own check (%s), its first lines:\n" "$rt" "$cmd"
      # One awk reads the whole file: escape codes and control bytes out, blank lines skipped.
      awk -v max="$HO_DOCTOR_OWN_LINES" '{ gsub(/\033\[[0-9;?]*[A-Za-z]/, ""); gsub(/[[:cntrl:]]/, "") }
        /^[[:space:]]*$/ { next } n < max { print "  | " $0; n++ }' "$f" 2>/dev/null || true
    done < "$facts"
  fi
  t=$(printf '%s' "$m" | grep -c '^- ' || true)
  t=$((t + k))
  if [ "$t" -gt 0 ]; then printf 'verdict: not ready (%s missing); nothing was changed or installed\n' "$t"
  elif [ -n "$nt" ]; then echo "verdict: ready with notes"
  else echo "verdict: ready"; fi
}

# ho_doctor_accounts: each role's account label, worked out once (the account command runs once
# per role): <role> TAB <exit code> TAB <label> lines in $facts.roles, the error in $facts.<role>.err.
ho_doctor_accounts() {
  local role l rc mainprof pc uc
  : > "$facts.roles"
  # No accounts.roles in either config: every role launches on the caller's login, the start
  # check covers it, and no account command runs. A config file that does not exist reads as
  # empty, so an absent user config never hides the project's role accounts.
  pc=$(ho_project_config_file "${HO_PROJECT_DIR:-}"); uc=$(ho_user_config)
  [ -f "$pc" ] || pc=/dev/null
  [ -f "$uc" ] || uc=/dev/null
  if ! jq -se 'any(.[]; type == "object" and ((.accounts // {}) | type) == "object" and (.accounts.roles // null) != null)' \
      "$pc" "$uc" >/dev/null 2>&1; then
    return 0
  fi
  mainprof=$(ho_runtime_profile 2>/dev/null) || return 0
  for role in worker orchestrator validator; do
    # It prints "<label> TAB <command>"; only the label is kept, and the command is never shown.
    rc=0; l=$( (ho_session_account "$role" "" "$mainprof") 2>"$facts.$role.err") || rc=$?
    l=${l%%"$(printf '\t')"*}
    printf '%s\t%s\t%s\n' "$role" "$rc" "$l" >> "$facts.roles"
    # The start check reports the worker's account itself.
    [ "$rc" -eq 0 ] || [ "$role" = worker ] || miss "account of role $role: $(one "$(cat "$facts.$role.err")")"
  done
}

# ho_doctor_roles <flow>: the main runtime's login under the orchestrator's and the validator's
# account, when that account differs from the worker's (the start check used the worker's).
ho_doctor_roles() {
  local flow=$1 role rc l w out
  w=$(awk -F '\t' '$1 == "worker" && $2 == 0 { print $3 }' "$facts.roles")
  while IFS="$(printf '\t')" read -r role rc l; do
    [ "$role" != worker ] && [ "$rc" = 0 ] && [ "$l" != "$w" ] || continue
    rc=0; out=$( (HO_PREFLIGHT_ROLE=$role HO_PREFLIGHT_LOGIN_ONLY=1 ho_flow_preflight "$flow") 2>&1 ) || rc=$?
    [ "$rc" -eq 0 ] || miss "role $role (account ${l:-the normal login}): $(printf '%s\n' "$out" | sed 's/^- //' | paste -sd ' ' -)"
  done < "$facts.roles"
}

# ho_doctor_versions <flow>: minimum versions, the flow system's versions per runtime, and the
# change since the last run start (H-151, D73). Prints one line "versions: k=v ...".
ho_doctor_versions() {
  local flow=$1 t rt v d home min sys want pats p sv line="" last old new k
  [ -s "$facts" ] || return 0
  sys=""
  # ho_flow_load exits on a flow it cannot read (the start check already reported that), so it
  # runs once, in a subshell that prints the flow file.
  [ -z "$flow" ] || sys=$( (ho_flow_load "$flow" >/dev/null 2>&1 && printf '%s' "$HO_FLOW_JSON") ) || sys=""
  while IFS="$(printf '\t')" read -r t rt v; do
    [ "$t" = version ] || continue
    line="$line $rt=${v:-unknown}"
    for want in "$(jq -r '.min_version // ""' "$(ho_rt_file "$rt")")" \
                "$( [ -z "$sys" ] || jq -r --arg r "$rt" '.system.min_versions[$r] // ""' "$sys")"; do
      [ -n "$want" ] || continue
      if [ -z "$v" ]; then
        miss "runtime $rt: its version cannot be read, and $want or newer is needed. Install step: $(jq -r .install "$(ho_rt_file "$rt")")"
      elif ! ho_deliver_version_ge "$v" "$want"; then
        miss "runtime $rt: version $v is below $want, which this plan needs. Install step: $(jq -r .install "$(ho_rt_file "$rt")")"
      fi
    done
  done < "$facts"
  # The flow system's version per runtime: the first file of system.version_paths that exists,
  # under the runtime's own folder only ({config_dir} or {home}, no "..").
  : > "$facts.sys"
  if [ -n "$sys" ]; then
    while IFS="$(printf '\t')" read -r t rt d home; do
      [ "$t" = dir ] || continue
      pats=$(jq -r '.system.version_paths // [] | .[] | strings
        | select(test("\\A\\{(config_dir|home)\\}/") and (test("\\.\\.") | not))' "$sys")
      sv=""
      while IFS= read -r p; do
        [ -n "$p" ] || continue
        p=${p//\{config_dir\}/$d}; p=${p//\{home\}/$home}
        [ -f "$p" ] && [ ! -L "$p" ] || continue
        sv=$(ho_doctor_num "$p")
        [ -z "$sv" ] || break
      done <<EOF_P
$pats
EOF_P
      [ -z "$sv" ] || { printf '%s\t%s\n' "$rt" "$sv" >> "$facts.sys"; line="$line flow-system@$rt=$sv"; }
    done < "$facts"
    if [ "$(cut -f2 "$facts.sys" | sort -u | grep -c . || true)" -gt 1 ]; then
      new=$(cut -f2 "$facts.sys" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)
      while IFS="$(printf '\t')" read -r rt sv; do
        [ "$sv" != "$new" ] || continue
        note "flow system $(jq -r '.system.name // "of the flow"' "$sys"): runtime $rt has the older version $sv (newest here: $new). Update step: $(jq -r '.system.install // "see the flow system"' "$sys")"
      done < "$facts.sys"
    fi
  fi
  line=${line# }
  [ -n "$line" ] || return 0
  printf 'versions: %s\n' "$line"
  # H-151 (D73): the change since the last run start of this project, from that run's ledger.
  last=$(ho_doctor_last_versions)
  [ -n "$last" ] || return 0
  for k in $line; do
    new=${k#*=}; k=${k%%=*}
    old=$(printf '%s\n' $last | sed -n "s/^$k=//p" | head -n 1)
    [ -n "$old" ] && [ "$old" != "$new" ] || continue
    case $k in
      flow-system@*) note "flow system on runtime ${k#flow-system@}: version $old at the last run start, $new now" ;;
      *) note "runtime $k: version $old at the last run start, $new now" ;;
    esac
  done
}

# ho_doctor_own: a runtime's own check that failed or did not answer is a note, never a stop.
ho_doctor_own() {
  local t rt rc cmd tmo
  while IFS="$(printf '\t')" read -r t rt rc cmd tmo; do
    [ "$t" = own ] || continue
    case $rc in
      0) ;;
      124) note "runtime $rt: its own check ($cmd) did not answer within $tmo s" ;;
      *) note "runtime $rt: its own check ($cmd) exited $rc; run $cmd to read all of it" ;;
    esac
  done < "$facts"
}

# ho_doctor_last_versions: the "versions" field of the newest run's last "versions" ledger line.
ho_doctor_last_versions() {
  local d last=""
  [ -n "${HO_PROJECT_DIR:-}" ] && [ -d "$HO_PROJECT_DIR/.harness/runs" ] || return 0
  for d in "$HO_PROJECT_DIR/.harness/runs"/*/; do d=${d%/}; [ -f "$d/run.json" ] && [ -f "$d/ledger.jsonl" ] && last=$d; done
  [ -n "$last" ] || return 0
  jq -cR 'fromjson? | select(type == "object" and .kind == "versions") | .versions | strings' "$last/ledger.jsonl" 2>/dev/null \
    | tail -n 1 | jq -r '.' 2>/dev/null | grep -E '^[a-z0-9@=. -]*$' || true
}

# ho_doctor_terminal: the backend terminal.app names (or auto finds) is present.
ho_doctor_terminal() {
  local b rc=0 why="" step="Install step: install tmux, or install iTerm2, or set terminal.app to the one you have"
  # session.mode headless opens no terminal, so none is needed (a bad value is named here).
  b=$( (ho_session_mode_setting) 2>"$facts.term.err") || { miss "session.mode: $(one "$(cat "$facts.term.err")")"; return; }
  [ "$b" != headless ] || { echo "terminal: none (session.mode headless)"; return; }
  b=$( (ho_term_backend) 2>"$facts.term.err") || rc=$?
  if [ "$rc" -ne 0 ]; then miss "terminal: $(one "$(cat "$facts.term.err")"). $step"; return; fi
  why=$(ho_term_missing "$b")
  if [ -n "$why" ]; then miss "terminal: $why. $step"; else echo "terminal: $b"; fi
}

# ho_doctor_remote <profile> <push>: a profile that pushes needs write access to git.remote. The
# access is read with the tracker account (gh) for a GitHub remote; another host is not checked
# (a note). With a plan (the setup), the access is shown even for a profile that pushes nothing,
# because the autonomy question marks the levels that need a push (H-152).
ho_doctor_remote() {
  local pname=$1 push=$2 r url slug login acc state why gdir
  if [ "$push" != true ] && [ -z "${HO_DOCTOR_PLAN:-}" ]; then
    echo "remote access: not needed (profile ${pname:-unknown} pushes nothing)"; return 0
  fi
  r=$(ho_cfg '.git.remote' origin 2>/dev/null) || r=origin
  gdir=${HO_PROJECT_DIR:-}
  [ -n "$gdir" ] || gdir=${HO_DOCTOR_PROJECT:-.}
  url=$(git -C "$gdir" remote get-url "$r" 2>/dev/null) || url=""
  slug=$(printf '%s' "$url" | sed -nE 's#^(https://|ssh://git@|git@)github\.com[:/]([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)$#\2#p' | sed 's/\.git$//')
  if [ -z "$url" ]; then state=unknown why="the project has no remote $r"
  elif [ -z "$slug" ]; then state=unchecked why="the remote $r is not on GitHub, so write access is not checked"
  else
    login=$(ho_tk_own_login)
    if [ -z "$login" ]; then state=unknown why="the GitHub account cannot be read (gh is missing or not logged in)"
    else
      acc=$(ho_tk_access "$login" "$slug")
      if [ "$acc" = writer ]; then state=write why="$login on $slug"; else state=read-only why="$login has read-only access to $slug"; fi
    fi
  fi
  if [ "$push" != true ]; then
    echo "remote access: $state ($why)$([ "$state" = write ] || echo '; the profiles that push are not available')"
    return 0
  fi
  case $state in
    write) echo "remote access: write ($why)"
      # F18 of home#253: comments of that account are the harness's own.
      # The tracker is GitHub when set so, or when nothing is set (then the GitHub remote decides).
      local tsrc
      tsrc=${HO_TICKETS_SOURCE:-$(ho_cfg '.tickets.source' '' 2>/dev/null || true)}
      [ -n "$tsrc" ] && [ "$tsrc" != github ] || note "tickets: the harness posts as $login; a comment a person writes as $login counts as the harness's own. Such a person records a scope answer with: harness tickets answer <ticket> <GitHub login> <file>" ;;
    unchecked) echo "remote access: unchecked"; note "remote access: $why" ;;
    unknown) miss "remote access: profile $pname pushes, and $why. Install step: add the remote and log in with gh auth login, or choose the safe profile" ;;
    *) miss "remote access: profile $pname pushes, and $why. Install step: get write access, or choose the safe profile" ;;
  esac
}

# ho_doctor_limits <main runtime>: the account whose limits are read (the session's HO_ACCOUNT,
# lib/limits.sh) is the account each role launches under; limits that cannot be read are a note.
ho_doctor_limits() {
  local main=$1 role rc l f
  while IFS="$(printf '\t')" read -r role rc l; do
    [ "$rc" = 0 ] && [ -n "$l" ] || continue
    ho_limits_account_ok "$l" || miss "limits: role $role launches under account $l, and its limits would be read as account default (a label for limits has at most 40 characters: a-z, 0-9 and -). Install step: rename the account label in accounts.list and accounts.roles"
  done < "$facts.roles"
  [ -n "$main" ] || return 0
  f=$( (ho_rt_file "$main") 2>/dev/null) || return 0
  if ! jq -e '((.status_line.windows | type) == "string" and (.status_line.used | type) == "string" and (.status_line.resets | type) == "string")
      or (.rate_limits | type) == "object"' "$f" >/dev/null 2>&1; then
    note "limits: the limits of runtime $main sessions cannot be read, so limit thresholds do not apply to them (H-111)"
  fi
}
