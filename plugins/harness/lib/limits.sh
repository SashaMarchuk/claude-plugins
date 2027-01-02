# shellcheck shell=bash
# Subscription limits per account and runtime (H-109, H-110, H-111, H-112; design D28, D28a, D28b, D29,
# S8-23, D37-LIMITS-5).
#
# Reading source (D28): the status line data of each session. A session's status line command
# is "harness limits record"; it reads the runtime's status line JSON on stdin and keeps one
# reading per account. Where the windows sit in that JSON is runtime data
# (runtimes/<name>.json: status_line.windows, .used, .resets; D37-RUNTIME-1). Every window
# present is kept under the name the account reports; none is named in engine code. A runtime
# with no status line that writes the account's usage into its own session files is read there
# (rate_limits in runtime data; ho_limits_files_reading below), at each read.
#
#   <run>/limits/<account>@<runtime>.json        the newest reading of a session of this run
#   <user dir>/limits/<account>@<runtime>.json   the newest reading outside a run
#   .../<account>.json                           the same, from before #339 (a status line runtime)
#   <run>/limits-state.json            the last check, so a change is recorded once
#
# A reading: {schemaVersion, account, ts, windows: {<name>: {used: <percent>, resets_at: <epoch|null>}}}
#
# Two runtimes that share an account label ("default" with no named accounts) have two separate limits
# (#339). Inside the engine one limit is the key "<account>@<runtime>"; a ledger line carries account and
# runtime, and one written before #339 has no runtime and stands for each runtime of that account. A
# person sees the account alone for the main runtime, else the key.
#
# Thresholds (H-110, D28a): optional, per window, under limits.thresholds.<window>, or
# limits.thresholds["*"] for every window without its own key. A value is a percent, or
# {"at": <percent>, "action": <action>}. Lookup per window: project <window>, project "*",
# user <window>, user "*". Nothing set means off: no threshold action and no reserve (D29).
# A value above 100 never triggers.
# Actions: pause_spawns (the default), soft_stop_step, soft_stop_ticket. hard_stop is not built
# in this beta: the config check refuses it (exit 78), so it never acts as a quiet pause.
#
# Unknown (D28b): no reading, an unreadable one, a window whose used percent is not a number,
# or a window whose reset time has passed (the reading no longer says anything) reads
# "unknown". Unknown is recorded once in the run ledger when it begins, shown as unknown in
# status, never as OK, and never blocks a start (H-111).
#
# The direct endpoint read (S8-23) is an opt-in fallback, off by default: only the user config
# can switch it on (limits.endpoint_read: true) and name its command (limits.endpoint_command),
# which prints a reading as JSON for the account in HO_ACCOUNT. A project config is never read
# for it (D61: repository files are not trusted).
#
# Exit codes: 64 usage, 74 a worker start refused because a threshold of its account paused spawns,
# 78 config error.
#
# Requires lib/config.sh, lib/run.sh and lib/sessions.sh (ho_cfg_user, ho_runtime_profile).

HO_LIMITS_ACTIONS="pause_spawns soft_stop_step soft_stop_ticket"
HO_EXIT_PAUSED=74

ho_limits_user_dir() { printf '%s/limits\n' "${HO_USER_DIR:-$HOME/.claude/harness}"; }

# ho_limits_runtime: the label of the main runtime.
ho_limits_runtime() { local p; p=$(ho_runtime_profile 2>/dev/null) || p=none.json; basename "${p:-none.json}" .json; }
# ho_limits_key <account or key> [runtime]: the key; with no runtime, the main one.
ho_limits_key() {
  case $1 in *@*) printf '%s\n' "$1" ;; *) printf '%s@%s\n' "${1:-default}" "${2:-$(ho_limits_runtime)}" ;; esac
}
ho_limits_key_ok() { ho_limits_account_ok "${1%%@*}" && case ${1#*@} in '' | *[!a-z0-9-]*) false ;; esac; }
# ho_limits_label <key>: the name a person sees.
ho_limits_label() { if [ "${1#*@}" = "$(ho_limits_runtime)" ]; then printf '%s\n' "${1%%@*}"; else printf '%s\n' "$1"; fi; }
# jq of($k): a ledger line of that key.
HO_LIMITS_JQ='def of($k): ($k / "@") as $p | .account == $p[0] and ((.runtime // "") | IN("", $p[1]));
'

ho_limits_account_ok() { printf '%s' "${1-}" | grep -Eqx '[a-z0-9][a-z0-9-]{0,39}'; }

# ho_limits_record: read the status line JSON on stdin, keep the reading, then run the user's
# own status line command with the same stdin and print its output unchanged, so a harness
# session keeps the user's line (the screen reader expects its shape: status_first_line). The
# user's command is the one in the settings the session would otherwise load
# (status_line.user_settings and .user_command in runtime data, {config_dir} as the session
# gets it). With none, nothing is printed. A failure of the reading or of the user's command
# never fails the other, and the status line command always exits 0.
ho_limits_record() {
  local in profile rt=""
  in=$(cat) || in=""
  # The runtime of the session itself, which need not be the main one.
  [ -z "${HO_RUN_DIR:-}" ] || [ -z "${HO_SESSION_NAME:-}" ] || rt=$(jq -r '.runtime // "" | strings' "$HO_RUN_DIR/sessions/$HO_SESSION_NAME.json" 2>/dev/null) || rt=""
  if [ -n "$rt" ]; then profile=$(ho_rt_file "$rt" 2>/dev/null) || return 0
  else profile=$(ho_runtime_profile 2>/dev/null) || return 0; fi
  printf '%s' "$in" | ho_limits_keep "$profile" 2>/dev/null || true
  ho_limits_user_line "$profile" "$in" || true
  return 0
}

# ho_limits_keep <profile>: the reading of stdin, kept for $HO_ACCOUNT.
ho_limits_keep() {
  local profile=$1 acct=${HO_ACCOUNT:-default} w u r dir reading
  ho_limits_account_ok "$acct" || acct=default
  local key; key="$acct@$(basename "$profile" .json)"
  w=$(jq -r '.status_line.windows // empty' "$profile")
  u=$(jq -r '.status_line.used // empty' "$profile")
  r=$(jq -r '.status_line.resets // empty' "$profile")
  [ -n "$w" ] && [ -n "$u" ] && [ -n "$r" ] || return 0
  reading=$(jq -c --arg w "$w" --arg u "$u" --arg r "$r" --arg acct "$acct" --argjson ts "$(date +%s)" '
      def epoch: if type == "number" then floor
        elif type == "string" then (try (sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | fromdateiso8601) catch null)
        else null end;
      # A session before its first reply reports no windows. That is no reading: written, it would hide
      # the last one, and the threshold of the account would no longer hold (home#460).
      (getpath($w | ltrimstr(".") | split(".")) // {}) as $win
      | if ($win | type) != "object" or ($win | length) == 0 then error("no windows") else . end
      | {schemaVersion: 2, account: $acct, ts: $ts,
         windows: ($win | with_entries(select(.key | test("^[A-Za-z0-9_-]{1,40}$"))
           | .value = (if (.value | type) == "object" then {used: .value[$u], resets_at: (.value[$r] | epoch)} else {used: null, resets_at: null} end)))}') \
    || return 0
  if [ -n "${HO_RUN_DIR:-}" ] && [ -f "$HO_RUN_DIR/run.json" ]; then dir="$HO_RUN_DIR/limits"; else dir=$(ho_limits_user_dir); fi
  mkdir -p "$dir" && [ ! -L "$dir/$key.json" ] && printf '%s\n' "$reading" | ho_atomic_write "$dir/$key.json"
}

# ho_limits_user_line <profile> <stdin-text>: run the user's own status line command.
ho_limits_user_line() {
  local profile=$1 in=$2 cdir sf key cmd
  # A user line that is itself this command must not call itself again.
  [ -z "${HO_LIMITS_IN_RECORD:-}" ] || return 0
  sf=$(jq -r '.status_line.user_settings // ""' "$profile")
  key=$(jq -r '.status_line.user_command // ""' "$profile")
  [ -n "$sf" ] && [ -n "$key" ] || return 0
  cdir=$(ho_rt_config_dir "$profile" "" 2>/dev/null) || return 0
  sf=${sf//\{config_dir\}/$cdir}
  [ -f "$sf" ] || return 0
  cmd=$(jq -r "$key | strings" "$sf" 2>/dev/null) || return 0
  [ -n "$cmd" ] || return 0
  printf '%s' "$in" | HO_LIMITS_IN_RECORD=1 /bin/bash -c "$cmd" 2>/dev/null || true
}

# ho_limits_accounts [key]: the limits to read, as keys: for the main runtime every label in the user
# config's accounts.list, "default" (the normal login) when the list is empty, and the account that workers
# start on; then the given key (the gate judges it), each session's own, and any with a reading in this run.
ho_limits_accounts() {
  local w main
  main=$(ho_limits_runtime)
  w=$(ho_session_account_name worker) || w=""
  {
    printf '%s\n' "${w:-default}"
    ho_cfg_user '.accounts.list // {} | if type == "object" then keys[] else empty end' | jq -r 'strings'
    case $(ho_cfg_user '.accounts.list // {} | if type == "object" then length else 0 end') in '' | 0 | null) echo default ;; esac
    [ -z "${1-}" ] || printf '%s\n' "$1"
    ho_sess_q 'select(type == "object" and (.runtime // "") != "" and (.role // "") != "") | "\(.account // "" | if . == "" then "default" else . end)@\(.runtime)"'
    for f in "$HO_RUN_DIR/limits"/*.json; do [ -f "$f" ] && basename "$f" .json; done
  } | while IFS= read -r a; do case $a in *@*) ;; *) a="$a@$main" ;; esac; ! ho_limits_key_ok "$a" || printf '%s\n' "$a"; done | sort -u
}

# ho_limits_reading <key>: the newest readable reading (run, user dir, or the opt-in
# endpoint command); "null" when there is none.
ho_limits_reading() {
  local a=${1%%@*} rt=${1#*@} best=null f r cmd old="" p
  p=$(ho_rt_file "$rt" 2>/dev/null) || p=""
  # A file with no runtime in its name is older than #339, and only a status line wrote one.
  [ -z "$p" ] || ! jq -e '.status_line.windows | type == "string"' "$p" >/dev/null 2>&1 || old=1
  for f in "$HO_RUN_DIR/limits/$1.json" "$(ho_limits_user_dir)/$1.json" ${old:+"$HO_RUN_DIR/limits/$a.json" "$(ho_limits_user_dir)/$a.json"}; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    r=$(jq -c 'select(type == "object" and (.windows | type) == "object" and (.ts | type) == "number")' "$f" 2>/dev/null) || continue
    [ -n "$r" ] || continue
    best=$(jq -cn --argjson a "$best" --argjson b "$r" 'if $a == null or $b.ts > $a.ts then $b else $a end')
  done
  # The command knows no runtime, so its answer is the main one's.
  if [ "$best" = null ] && [ "$rt" = "$(ho_limits_runtime)" ] && [ "$(ho_cfg_user '.limits.endpoint_read')" = true ]; then
    cmd=$(ho_cfg_user '.limits.endpoint_command' | jq -r 'strings // ""')
    if [ -n "$cmd" ]; then
      r=$(HO_ACCOUNT=$a /bin/bash -c "$cmd" 2>/dev/null | jq -c --arg a "$a" --argjson ts "$(date +%s)" \
        'select(type == "object" and (.windows | type) == "object") | {schemaVersion: 2, account: $a, ts: $ts, windows}' 2>/dev/null) || r=""
      [ -n "$r" ] && best=$r
    fi
  fi
  # A runtime that writes its usage into its own session files (rate_limits in runtime data):
  # its windows are read now and merged in; for a window name both give, the higher use counts,
  # among the windows still in force: a window whose reset has passed never wins over a current
  # one (review of PR #192: an expired 100% reading hid a current 99% one, which then read as
  # unknown and no threshold applied).
  r=$(ho_limits_files_reading "$1" 2>/dev/null) || r=""
  if [ -n "$r" ] && [ "$r" != null ]; then
    best=$(jq -cn --argjson a "$best" --argjson b "$r" --argjson now "$(date +%s)" '
      def live: (.used | type) == "number" and ((.resets_at | type) != "number" or .resets_at > $now);
      if $a == null then $b
      else $a | .ts = ([.ts, $b.ts] | max) | .windows = (reduce ($b.windows | to_entries[]) as $e (.windows;
        if (.[$e.key] | live) and (($e.value | live | not) or .[$e.key].used >= $e.value.used) then . else .[$e.key] = $e.value end)) end')
  fi
  printf '%s\n' "$best"
}

# ---- readings from a runtime's own session files (C1 of the 1.0.4 evaluation) -------------------
# Some runtimes give no status line but write the account's usage into each session file. The
# runtime data says where and how (rate_limits: dir and name under the runtime's own folder,
# days, newest_files, line_mark, event_path, event, limits_path, id_key, id, windows, used,
# minutes, resets, names). The reading is made on each read and never written.

# ho_limits_file_dirs <profile> <account>: the runtime's own folders of that account: the folder
# each session of the run on that runtime and account recorded (its transcript folder, when the
# transcript lives in the runtime's own folder, else its account variable), and for the normal
# login the folder a launch would get. An account command is never run for a reading.
ho_limits_file_dirs() {
  local p=$1 a=$2 rt var f
  rt=$(basename "$p" .json)
  var=$(jq -r 'if (.transcript.root_env // "") == (.config_dir.env // "-") then .config_dir.env else "" end' "$p" 2>/dev/null) || var=""
  {
    ho_sess_q 'select(type == "object" and .runtime == $rt and ((.account // "default") == $a))
        | (if $var != "" then (.transcript_root // empty) else empty end), (.account_env[$env]? // empty) | strings' \
      --arg rt "$rt" --arg a "$a" --arg var "$var" --arg env "$(jq -r '.config_dir.env // ""' "$p")"
    [ "$a" != default ] || ho_rt_config_dir "$p" "" 2>/dev/null
  } | while IFS= read -r f; do case $f in /*) [ -d "$f" ] && printf '%s\n' "${f%/}" ;; esac; done | sort -u
}

# ho_limits_files_reading <key>: the reading from the session files of that runtime, or nothing. Per file the newest line of the account's own limit (id_key == id) with a window
# object; a window whose reset time has passed says nothing; per window the highest use over the
# newest files (several sessions of one account write values that lag each other).
ho_limits_files_reading() {
  local a=${1%%@*} p spec d sub files="" f now n days mark
  now=$(date +%s)
  p=$(ho_rt_file "${1#*@}" 2>/dev/null) && jq -e '.rate_limits | type == "object"' "$p" >/dev/null 2>&1 || return 0
  # Both path lists are read one whole line at a time (review of PR #192): a runtime folder or
  # a user folder with a space in its name stays one path. A list's own exit status never counts
  # (as before, in a for list): under pipefail it would drop the whole reading. Every file gets
  # its modification time, and the whole list is sorted once before the newest N are cut with
  # sed: xargs may split a long list into batches, and batches sorted one by one would pick the
  # wrong files; sed reads the whole list, so no producer ends with SIGPIPE (review of PR #192).
  printf '%s\n' "$p" | while IFS= read -r p; do
    spec=$(jq -c '.rate_limits' "$p") || continue
    n=$(jq -r '.newest_files // 5 | if type == "number" and . >= 1 and . <= 50 then floor else 5 end' <<<"$spec")
    days=$(jq -r '.days // 7 | if type == "number" and . >= 1 and . <= 31 then floor else 7 end' <<<"$spec")
    mark=$(jq -r '.line_mark // ""' <<<"$spec")
    files=$({ ho_limits_file_dirs "$p" "$a" || true; } | while IFS= read -r d; do
        [ -n "$d" ] || continue
        sub=$(jq -r '.dir // "" | select(test("\\A[A-Za-z0-9._-]+\\z"))' <<<"$spec")
        [ -n "$sub" ] && [ -d "$d/$sub" ] || continue
        find "$d/$sub" -type f -name "$(jq -r '.name // "*.jsonl"' <<<"$spec")" -mtime "-$days" -print0 2>/dev/null
      done | { if stat -c %Y / >/dev/null 2>&1; then xargs -0 stat -c '%Y %n' --; else xargs -0 stat -f '%m %N' --; fi 2>/dev/null || true; } | sort -rn -k1,1 | sed -n "1,${n}p" | cut -d' ' -f2-) || files=""
    [ -n "$files" ] || continue
    while IFS= read -r f; do
      [ -f "$f" ] && [ ! -L "$f" ] || continue
      { if [ -n "$mark" ]; then grep -F -- "$mark" "$f" 2>/dev/null || true; else cat "$f"; fi; } | tail -n 400 \
        | jq -R -c --argjson s "$spec" '(try fromjson catch null) | select(type == "object")
            | select(getpath($s.event_path // []) == ($s.event // null))
            | getpath($s.limits_path) | select(type == "object" and .[$s.id_key] == $s.id)
            | [$s.windows[] as $w | .[$w] | select(type == "object")] | select(length > 0)' 2>/dev/null \
        | tail -n 1 | jq -c --argjson s "$spec" '{s: $s, w: .}' || true
    done <<EOF_FILES
$files
EOF_FILES
  done | jq -sc --arg a "$a" --argjson now "$now" '
    [.[] | .s as $s | .w[]
      | {minutes: .[$s.minutes], used: .[$s.used], resets_at: .[$s.resets], names: ($s.names // {})}
      | select((.used | type) == "number" and (.resets_at | type) == "number" and .resets_at > $now)
      | .name = (.names[(.minutes | tostring)] // "\(.minutes)m")
      | select(.name | test("^[A-Za-z0-9_-]{1,40}$"))]
    | if length == 0 then null else
        {schemaVersion: 2, account: $a, ts: $now, source: "session-files",
         windows: (group_by(.name) | map({key: .[0].name, value: (max_by(.used) | {used, resets_at})}) | from_entries)} end'
}

# ho_limits_check_config: every window key under limits.thresholds of every config file reads as
# a valid threshold (config check, H-110). Exit 78 on the first bad one.
ho_limits_check_config() {
  local files f key
  files=$(ho_config_files) || return 78
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    for key in $(jq -r '(.limits.thresholds // {}) | if type == "object" then keys[] else "!" end | select(test("^[A-Za-z0-9_*-]+$") or . == "!")' "$f" 2>/dev/null); do
      [ "$key" != "!" ] || { printf 'harness: config %s limits.thresholds must be an object\n' "$f" >&2; return 78; }
      [ "$key" = '*' ] && continue
      ho_limits_threshold "$key" >/dev/null || return 78
    done
    ho_limits_threshold '*' >/dev/null || return 78
  done <<EOF_FILES
$files
EOF_FILES
}

# ho_limits_threshold <window>: {"at": N, "action": A} or null. Exit 78 on a bad value.
ho_limits_threshold() {
  local w=$1 files f key v
  files=$(ho_config_files) || return 78
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    for key in "$w" '*'; do
      v=$(jq -c --arg k "$key" '.limits.thresholds[$k] // null' "$f" 2>/dev/null) || v=bad
      [ "$v" = null ] && continue
      v=$(printf '%s' "$v" | jq -c 'if type == "number" then {at: ., action: "pause_spawns"}
          elif type == "object" and (.at | type) == "number" then {at, action: (.action // "pause_spawns")}
          else error("bad") end' 2>/dev/null) || v=bad
      if [ "$v" != bad ] && [ "$(printf '%s' "$v" | jq -r .action)" = hard_stop ]; then
        printf 'harness: config %s limits.thresholds["%s"]: action hard_stop is not built in this beta; use soft_stop_step, soft_stop_ticket or pause_spawns\n' "$f" "$key" >&2
        return 78
      fi
      if [ "$v" = bad ] || ! printf '%s' "$v" | jq -e --arg acts "$HO_LIMITS_ACTIONS" '.at >= 0 and (.action | IN($acts | split(" ")[]))' >/dev/null 2>&1; then
        printf 'harness: config %s limits.thresholds["%s"] must be a percent or {"at": <percent>, "action": one of %s}\n' "$f" "$key" "$HO_LIMITS_ACTIONS" >&2
        return 78
      fi
      printf '%s\n' "$v"
      return 0
    done
  done <<EOF_FILES
$files
EOF_FILES
  echo null
}

# ho_limits_eval [key]: the verdict for every limit and window, as one JSON object:
# {ts, rows: [{account, runtime, window, used, resets_at, state: ok|over|unknown, at, action}]}
ho_limits_eval() {
  local now a reading rows='[]' w t names
  now=$(date +%s)
  for a in $(ho_limits_accounts "${1-}"); do
    reading=$(ho_limits_reading "$a")
    if [ "$reading" = null ]; then
      rows=$(jq -cn --argjson r "$rows" --arg a "$a" '$r + [{account: ($a / "@")[0], runtime: ($a / "@")[1], window: "-", used: null, resets_at: null, state: "unknown", at: null, action: null}]')
      continue
    fi
    names=$(printf '%s' "$reading" | jq -r '.windows | keys[] | select(test("^[A-Za-z0-9_-]{1,40}$"))')
    [ -n "$names" ] || rows=$(jq -cn --argjson r "$rows" --arg a "$a" '$r + [{account: ($a / "@")[0], runtime: ($a / "@")[1], window: "-", used: null, resets_at: null, state: "unknown", at: null, action: null}]')
    for w in $names; do
      t=$(ho_limits_threshold "$w") || return 78
      rows=$(jq -cn --argjson r "$rows" --argjson rd "$reading" --arg a "$a" --arg w "$w" --argjson t "$t" --argjson now "$now" '
        ($rd.windows[$w]) as $x
        | ($x.used | if type == "number" then . else null end) as $u
        | ($x.resets_at | if type == "number" then . else null end) as $rs
        | (if $u == null or ($rs != null and $rs <= $now) then "unknown"
           elif $t != null and $t.at <= 100 and $u >= $t.at then "over" else "ok" end) as $st
        | $r + [{account: ($a / "@")[0], runtime: ($a / "@")[1], window: $w, used: $u, resets_at: $rs, state: $st, at: ($t.at // null), action: ($t.action // null)}]')
    done
  done
  jq -cn --argjson r "$rows" --argjson now "$now" '{ts: $now, rows: $r}'
}

# ho_limits_apply <verdict>: record what changed since the last check and run the actions.
# Prints one line per action taken. Never fails because of a reading.
ho_limits_apply() {
  local v=$1 prev sf="$HO_RUN_DIR/limits-state.json" key row a rt l w used at act rs st main
  main=$(ho_limits_runtime)
  prev='{"rows":[]}'
  [ -f "$sf" ] && [ ! -L "$sf" ] && prev=$(jq -c 'select(type == "object" and (.rows | type) == "array")' "$sf" 2>/dev/null) && [ -n "$prev" ] || prev='{"rows":[]}'
  # One ledger line when a window becomes unknown, starts or ends a crossing (D28b).
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    a=$(jq -r .account <<<"$row"); rt=$(jq -r .runtime <<<"$row"); l=$a; [ "$rt" = "$main" ] || l="$a@$rt"; w=$(jq -r .window <<<"$row"); st=$(jq -r .state <<<"$row")
    used=$(jq -r '.used // "?"' <<<"$row"); at=$(jq -r '.at // ""' <<<"$row"); act=$(jq -r '.action // ""' <<<"$row")
    rs=$(jq -r '.resets_at // ""' <<<"$row")
    case $st in
      unknown) ho_ledger_append limits-unknown account "$a" runtime "$rt" window "$w" ;;
      ok) ho_ledger_append limits-clear account "$a" runtime "$rt" window "$w" used "$used" ;;
      over)
        key="$l/$w/$rs"
        ho_ledger_append limits-over account "$a" runtime "$rt" window "$w" used "$used" at "$at" action "$act" resets_at "$rs" key "$key"
        case $act in
          soft_stop_step | soft_stop_ticket)
            ho_stop_read
            if [ "$HO_STOP_STATE" != stop ]; then
              local type=soft:step
              [ "$act" = soft_stop_ticket ] && type=soft:ticket
              echo "limits: account $l window $w at ${used}% (threshold ${at}%): soft stop"
              ho_state_stop --type "$type" "limit threshold: account $l window $w at ${used}% (threshold ${at}%)"
            fi
            ;;
          *) echo "limits: account $l window $w at ${used}% (threshold ${at}%): spawns on this account paused" ;;
        esac
        ;;
    esac
  done <<EOF_ROWS
$(jq -cn --argjson p "$prev" --argjson v "$v" --arg main "$main" '
    def k: "\(.account)@\(.runtime // $main)/\(.window)";
    ($p.rows | map({key: k, value: .}) | from_entries) as $old
    | $v.rows[] | . as $r | ($old[k] // {state: "none"}) as $o
    | select(.state != $o.state and (.state != "ok" or $o.state == "over"))')
EOF_ROWS
  printf '%s\n' "$v" | ho_atomic_write "$sf" 2>/dev/null || true
}

# ho_limits_paused <verdict> <key>: 0 when a window of that account is over a threshold whose
# action pauses spawns.
ho_limits_paused() {
  printf '%s' "$1" | jq -e --arg a "$2" 'any(.rows[]; "\(.account)@\(.runtime)" == $a and .state == "over" and .action == "pause_spawns")' >/dev/null 2>&1
}

# ho_limits_gate <role> [runtime]: may a session of this role start? Only workers are gated (the worker cap
# counts workers too), each by the account its role starts on ("default": the normal login) and its runtime;
# another account over its threshold holds nothing back (home#453). 0 yes, 74 a threshold paused
# spawns, 78 a bad threshold config. An unreadable limit never refuses (H-111).
ho_limits_gate() {
  local v a rc=0
  [ "$1" = worker ] || return 0
  a=$(ho_session_account_name "$1") || a=""
  a=$(ho_limits_key "${a:-default}" "${2-}")
  v=$(ho_limits_eval "$a") || rc=$?
  [ "$rc" -ne 78 ] || return 78
  [ "$rc" -eq 0 ] && [ -n "$v" ] || return 0
  ho_limits_apply "$v" >/dev/null 2>&1 || true
  if ho_limits_paused "$v" "$a"; then
    printf 'harness: a limit threshold paused spawns (%s); the worker was not launched and waits until the window resets or drops below its threshold\n' \
      "$(printf '%s' "$v" | jq -r --arg a "$a" --arg l "$(ho_limits_label "$a")" '[.rows[] | select("\(.account)@\(.runtime)" == $a and .state == "over" and .action == "pause_spawns") | "\($l) \(.window) \(.used)% >= \(.at)%"] | join(", ")')" >&2
    return "$HO_EXIT_PAUSED"
  fi
  return 0
}

# ho_limits_status_lines <verdict>: one line per account and window; unknown is never OK.
ho_limits_status_lines() {
  printf '%s' "$1" | jq -r --arg main "$(ho_limits_runtime)" '.rows[] | "\(.account)\(if .runtime == $main then "" else "@\(.runtime)" end)\t\(.window)\t\(if .used == null or .state == "unknown" then "unknown" else "\(.used)%" end)\t\(if .resets_at == null then "-" else (.resets_at | todate) end)\t\(.state)\(if .at != null then "\tthreshold \(.at)% \(.action)" else "" end)"'
}

# ho_limits_wait <account or key> [--until EPOCH]: the STOP-aware wait for a hit limit (H-114, D28c).
# The reset time is --until, else the one an open wait of this account recorded (PR-8: a reading
# that turns unreadable or disagrees does not move it), else the latest reset of the account's
# windows at 100% (else of all its windows), else limits.unknown_wait_seconds (900) from now. One
# wait-begin line, one wait-end line (PR-5: one wait, not one line per cycle). The D21 attempt
# clock stops while the wait is open (lib/recover.sh). Exit 0 at the reset time plus
# limits.resume_margin_seconds (60): the caller continues the run with no owner action, a
# session by its ID (D37-LIFECYCLE-1). Exit 75 when a STOP arrives during the wait.
ho_limits_wait() {
  local a=${1-} until="" slice margin now left st
  shift || true
  [ -z "$a" ] || a=$(ho_limits_key "$a")
  ho_limits_key_ok "$a" || { echo "harness: limits wait needs an account label (a-z 0-9 -)" >&2; return 64; }
  while [ $# -gt 0 ]; do
    case $1 in
      --until) [ $# -ge 2 ] && case $2 in '' | *[!0-9]*) false ;; esac || { echo "harness: --until needs epoch seconds" >&2; return 64; }; until=$2; shift 2 ;;
      *) ho_limits_usage; return 64 ;;
    esac
  done
  slice=$(ho_cfg_int '.limits.wait_slice_seconds' 30) || return 78
  [ "$slice" -ge 1 ] || slice=1
  margin=$(ho_cfg_int '.limits.resume_margin_seconds' 60) || return 78
  local open
  open=$(ho_limits_open_until "$a") || open=""
  if [ -n "$open" ]; then
    until=$open
  else
    if [ -z "$until" ]; then
      until=$(ho_limits_until "$a")
    fi
    ho_limits_wait_begin "$a" "$until"
  fi
  local l; l=$(ho_limits_label "$a")
  echo "limits: account $l waits until $(jq -rn --argjson u "$until" '$u | todate') (+${margin}s)"
  while :; do
    st=0; ho_stopped 2>/dev/null || st=$?
    if [ "$st" -eq 0 ]; then
      ho_limits_wait_end "$a" stopped
      echo "limits: a stop ended the wait of account $l"
      return 75
    fi
    now=$(date +%s)
    left=$(( until + margin - now ))
    if [ "$left" -le 0 ]; then
      ho_limits_wait_end "$a" reset
      echo "limits: account $l reset; continue"
      return 0
    fi
    [ "$left" -le "$slice" ] || left=$slice
    sleep "$left"
  done
}

# ---- the wait at a hit limit, in the run (H-114, H-113 in use; D28c, PR-5, PR-8) -----------------
# The watch script (lib/watch.sh), which runs no model session, calls "limits <run> look <session>"
# for each running session of the run. One look never sleeps; the wait lives in the run ledger:
#   1. The session's screen is read through "screen watch --no-wait" (it types nothing). A limit
#      notice not recorded before for this session (keyed by the screen's digest) is one
#      limit-hit line, and opens the account's wait unless one is open: one wait-begin line,
#      until the reset time the limits reader gives (ho_limits_until), never the screen's.
#      The match is within the session's episode: after its newest limit-cleared line, written
#      once the session went on after a delivered continue (a hook event after it; #155).
#   2. While the account's wait is open, nothing is sent to a session of that account and no
#      session of it starts (session deliver and session launch exit 74, PR-5). A STOP ends the
#      wait (wait-end result stopped); at the reset time plus limits.resume_margin_seconds it
#      ends with result reset.
#   3. After the reset, each session whose hit came before it gets one continue instruction
#      through "session deliver" (D37-LIFECYCLE-1: a live session continues through the wait;
#      a dead one is resumed by recovery). The notice stays on the screen, because nothing was
#      typed; delivery lets this one instruction pass that stale notice (lib/deliver.sh). At most
#      3 tries per hit; each is one limit-continue line.
# Agent decision (D37): the wait is driven by the watch script and not by "run tick", because on
# one account the orchestrator stops at the same limit and would not call the tick.

HO_LIMITS_CONTINUE_TEXT="The wait is over. Continue your task from where you stopped."

ho_limits_wait_begin() { ho_ledger_append wait-begin reason limit account "${1%%@*}" runtime "${1#*@}" until "$2"; }
# ho_limits_wait_end <key> <result>: a wait that began with no runtime (before #339) ends with none.
ho_limits_wait_end() {
  if ho_ledger_events | jq -se --arg a "$1" "$HO_LIMITS_JQ"'[.[] | select((.kind == "wait-begin" or .kind == "wait-end") and .reason == "limit" and of($a))] | last | .kind == "wait-begin" and (.runtime // "") == ""' >/dev/null 2>&1; then
    ho_ledger_append wait-end reason limit account "${1%%@*}" result "$2"
  else ho_ledger_append wait-end reason limit account "${1%%@*}" runtime "${1#*@}" result "$2"; fi
}

# ho_limits_open_until <key>: the until of the account's open limit wait; exit 1 when none.
ho_limits_open_until() {
  local u
  u=$(ho_ledger_events | jq -sr --arg a "$1" "$HO_LIMITS_JQ"'[.[] | select((.kind == "wait-begin" or .kind == "wait-end") and .reason == "limit" and of($a))] | last // {} | if .kind == "wait-begin" then (.until | tostring) else "" end' 2>/dev/null) || u=""
  [ -n "$u" ] || return 1
  printf '%s\n' "$u"
}

# ho_limits_wait_active <key>: the until of the account's open limit wait while it still
# holds (before until + limits.resume_margin_seconds); exit 1 when none holds. A wait whose time
# has passed holds nothing back, also when no look has ended it yet (no running session, or a
# reboot): the gates of session deliver and session launch use this.
ho_limits_wait_active() {
  local u m
  u=$(ho_limits_open_until "$1") || return 1
  m=$(ho_cfg_int '.limits.resume_margin_seconds' 60 2>/dev/null) || m=60
  case $u in '' | *[!0-9]*) return 1 ;; esac
  [ "$(date +%s)" -lt $(( u + m )) ] || return 1
  printf '%s\n' "$u"
}

# ho_limits_any_wait_active: the until of an open limit wait of any account on the main runtime that
# still holds; exit 1 when none holds. The orchestrator's tick takes no ticket while one holds, so the readiness
# judge and the path vote, which call the model without "session launch", wait too (home#186).
ho_limits_any_wait_active() {
  local a u main
  grep -q '"wait-begin"' "$HO_RUN_DIR/ledger.jsonl" 2>/dev/null || return 1
  main=$(ho_limits_runtime)
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    u=$(ho_limits_wait_active "$a") && { printf '%s\n' "$u"; return 0; }
  done < <(ho_ledger_events | jq -r --arg m "$main" 'select(.kind == "wait-begin" and .reason == "limit" and ((.runtime // $m) == $m)) | .account // empty | "\(.)@\($m)"' 2>/dev/null | sort -u)
  return 1
}

# ho_limits_end_due: end every open limit wait whose time has passed (result reset), or every
# open one while a STOP is in force (result stopped). The watch script calls it each look round,
# so a wait ends per account even when no session of that account runs.
ho_limits_end_due() {
  local a st=1
  grep -q '"wait-begin"' "$HO_RUN_DIR/ledger.jsonl" 2>/dev/null || return 0
  ho_stopped 2>/dev/null && st=0
  for a in $(ho_ledger_events | jq -sr --arg m "$(ho_limits_runtime)" '[.[] | select((.kind == "wait-begin" or .kind == "wait-end") and .reason == "limit") | "\(.account)@\(.runtime // $m)"] | unique | .[]' 2>/dev/null); do
    ho_limits_key_ok "$a" || continue
    ho_limits_open_until "$a" >/dev/null || continue
    if [ "$st" -eq 0 ]; then ho_limits_wait_end "$a" stopped
    elif ! ho_limits_wait_active "$a" >/dev/null; then ho_limits_wait_end "$a" reset; fi
  done
}

# ho_limits_until <key>: the reset time to wait for: the latest reset of the account's windows
# at 100%, else of its most used window (a late reading shows less than 100% at the hit; the latest
# reset of all windows made a 5-hour limit wait for the weekly one), else limits.unknown_wait_seconds (900) from now. A reset
# time that has already passed says nothing (D28b) and never means "continue now" (PR-8).
ho_limits_until() {
  local reading until now
  now=$(date +%s)
  reading=$(ho_limits_reading "$1")
  until=$(printf '%s' "$reading" | jq -r 'if . == null then "" else
      ([.windows[] | select((.used | type) == "number" and .used >= 100) | .resets_at | numbers] | max)
      // ([.windows[] | select((.used | type) == "number" and (.resets_at | type) == "number")] | max_by(.used) | .resets_at) // "" end' 2>/dev/null) || until=""
  case $until in '' | *[!0-9]*) until="" ;; esac
  if [ -z "$until" ] || [ "$until" -le "$now" ]; then until=$(( now + $(ho_cfg_int '.limits.unknown_wait_seconds' 900) )); fi
  printf '%s\n' "$until"
}

# ---- a hit limit read from the session's own files (C1 of the 1.0.4 evaluation) ---------------
# A runtime whose screen gives no limit notice the screen reader knows, or whose session ends at
# the limit, says so in its files (runtime data limit_hit): an event in the session's transcript
# whose code_path holds one of codes, or the notice text in the tail of its error output
# (<name>.out.err, a session without a terminal). The reset time is the reading's (a window at
# 100%), else the one the notice gives (reset_pattern, local time), else ho_limits_until. An event that
# holds its own reset time (resets_path, epoch seconds) decides before all of them, a passed one too: over now. With "modes" the files
# count only for a session of such a mode: the screen of the others shows the notice.

# ho_limits_session_hit <session> [key]: with another key of the runtime data in the same form
# ("refusal"), the newest event of that kind instead. "<digest> TAB <notice> TAB <reset or nothing>" for the newest hit in that session's
# files; exit 1 when there is none.
ho_limits_session_hit() {
  local name=$1 rec p spec tr line="" msg="" dg="" err reset=""
  rec="$HO_RUN_DIR/sessions/$name.json"
  [ -f "$rec" ] || return 1
  p=$(ho_rt_file "$(jq -r '.runtime // ""' "$rec" 2>/dev/null)" 2>/dev/null) || return 1
  spec=$(jq -c --arg k "${2:-limit_hit}" '.[$k] // empty | select(type == "object")' "$p" 2>/dev/null) || return 1
  [ -n "$spec" ] || return 1
  jq -e --arg m "$(jq -r '.mode // "interactive"' "$rec" 2>/dev/null)" '.modes == null or (.modes | index([$m]) != null)' <<<"$spec" >/dev/null 2>&1 || return 1
  tr=$(ho_live_transcript "$rec" 2>/dev/null) || tr=""
  local -a marks=()
  while IFS= read -r line; do [ -z "$line" ] || marks+=(-e "$line"); done < <(jq -r '.line_marks // [] | .[] | strings' <<<"$spec")
  line=""
  # A resumed launch reads only what it added to the transcript (transcript_offset, the size at
  # its launch), never an earlier launch's hit; a file shorter than that is read whole.
  local toff size
  toff=$(jq -r '.transcript_offset // 0 | tostring' "$rec" 2>/dev/null) || toff=0
  case $toff in '' | *[!0-9]*) toff=0 ;; esac
  if [ -n "$tr" ] && [ -f "$tr" ] && [ "${#marks[@]}" -gt 0 ]; then
    size=$(wc -c < "$tr" | tr -d ' ')
    [ "$size" -ge "$toff" ] 2>/dev/null || toff=0
    line=$(tail -c +$((toff + 1)) -- "$tr" 2>/dev/null | grep -F "${marks[@]}" 2>/dev/null \
      | jq -R -c --argjson s "$spec" '(try fromjson catch null) | select(type == "object")
          | select(getpath($s.code_path) as $c | ($s.codes // []) | index([$c]) != null)' 2>/dev/null | tail -n 1) || line=""
    if [ -n "$line" ]; then
      msg=$(jq -r --argjson s "$spec" 'getpath($s.message_path // []) // "" | strings' <<<"$line" 2>/dev/null) || msg=""
      reset=$(jq -r --argjson s "$spec" 'if $s.resets_path then getpath($s.resets_path) | numbers | floor else empty end' <<<"$line" 2>/dev/null) || reset=""
      dg="file:$(printf '%s' "$line" | cksum | awk '{ print $1 }')"
    fi
  fi
  err="${rec%.json}.out.err"
  if [ -z "$dg" ] && [ -f "$err" ] && [ ! -L "$err" ]; then
    line=$(tail -n 40 "$err" 2>/dev/null | grep -F -- "$(jq -r '.text // ""' <<<"$spec")" | tail -n 1) || line=""
    if [ -n "$line" ] && [ -n "$(jq -r '.text // ""' <<<"$spec")" ]; then
      msg=$line
      dg="err:$(printf '%s' "$line" | cksum | awk '{ print $1 }')"
    fi
  fi
  # error_line (the refusal): a session with no terminal can have no transcript on record, and then
  # only its error output names the event. The runtime's own line counts, at the start of a line,
  # near the end, after the session ended with an error. The prompt and the work of a session can
  # quote the same words, and the runtime can print other errors after it (issue #242).
  if [ -z "$dg" ] && [ -f "$err" ] && [ ! -L "$err" ]; then
    local own rc
    own=$(jq -r '.error_line // "" | strings' <<<"$spec")
    rc=$(head -n 1 "${rec%.json}.exit" 2>/dev/null | tr -d ' \r') || rc=""
    if [ -n "$own" ] && { [ -e "${rec%.json}.ended" ] || [ -e "${rec%.json}.failed" ]; } && [ -n "$rc" ] && [ "$rc" != 0 ]; then
      line=$(tail -n 40 "$err" 2>/dev/null | HO_OWN=$own LC_ALL=C awk 'index($0, ENVIRON["HO_OWN"]) == 1 { l = $0 } END { print l }') || line=""
      if [ -n "$line" ]; then
        msg=$line
        dg="err:$(printf '%s %s' "$name" "$line" | cksum | awk '{ print $1 }')"
      fi
    fi
  fi
  [ -n "$dg" ] || return 1
  printf '%s\t%s\t%s\n' "$dg" "$(printf '%s' "$msg" | tr '\t\n' '  ' | cut -c1-300)" "$reset"
}

# ho_limits_notice_reset <session> <notice>: the reset time the notice gives, as epoch seconds
# (local time of this machine, where the session ran); nothing when it gives none.
ho_limits_notice_reset() {
  local p pat parts e
  p=$(ho_rt_file "$(jq -r '.runtime // ""' "$HO_RUN_DIR/sessions/$1.json" 2>/dev/null)" 2>/dev/null) || return 0
  pat=$(jq -r '.limit_hit.reset_pattern // ""' "$p" 2>/dev/null) || return 0
  [ -n "$pat" ] || return 0
  parts=$(jq -rn --arg t "$2" --arg p "$pat" '$t | capture($p) | "\(.mon) \(.day) \(.year) \(.time):00 \(.ampm | ascii_upcase)"' 2>/dev/null) || return 0
  [ -n "$parts" ] || return 0
  e=$(LC_ALL=C date -j -f '%b %d %Y %I:%M:%S %p' "$parts" +%s 2>/dev/null) || e=$(LC_ALL=C date -d "$parts" +%s 2>/dev/null) || e=""
  case $e in '' | *[!0-9]*) return 0 ;; esac
  printf '%s\n' "$e"
}

# ho_limits_hit_until <key> <session> <notice> [reset]: the reset time to wait for after that hit.
ho_limits_hit_until() {
  local now u
  now=$(date +%s)
  case ${4-} in '' | *[!0-9]*) ;; *) printf '%s\n' "$4"; return 0 ;; esac
  u=$(ho_limits_reading "$1" | jq -r 'if . == null then "" else
      ([.windows[] | select((.used | type) == "number" and .used >= 100) | .resets_at | numbers] | max) // "" end' 2>/dev/null) || u=""
  case $u in '' | *[!0-9]*) u="" ;; esac
  if [ -z "$u" ] || [ "$u" -le "$now" ]; then u=$(ho_limits_notice_reset "$2" "$3"); fi
  case $u in '' | *[!0-9]*) u="" ;; esac
  if [ -z "$u" ] || [ "$u" -le "$now" ]; then u=$(ho_limits_until "$1"); fi
  printf '%s\n' "$u"
}

# ho_limits_note_hit <session>: record a hit read from the session's files, once per hit: one
# limit-hit line, and the account's wait unless one is open. Exit 0 when the files show a hit
# (new or recorded before), 1 when they show none. A transcript event is one hit in the whole
# run: a session resumed by its ID reads the same transcript as the session it replaces.
ho_limits_note_hit() {
  local name=$1 hit dg msg a reset
  hit=$(ho_limits_session_hit "$name") || return 1
  dg=${hit%%	*}; msg=${hit#*	}; reset=${msg##*	}; msg=${msg%	*}
  a=$(ho_limits_session_account "$name")
  if ! ho_ledger_events | jq -e --arg n "$name" --arg d "$dg" \
      'select(.kind == "limit-hit" and .digest == $d and (.session == $n or ($d | startswith("file:"))))' >/dev/null 2>&1; then
    ho_ledger_append limit-hit session "$name" account "${a%%@*}" runtime "${a#*@}" digest "$dg" source files
    ho_limits_wait_active "$a" >/dev/null || ho_limits_end_due
    ho_limits_open_until "$a" >/dev/null || ho_limits_wait_begin "$a" "$(ho_limits_hit_until "$a" "$name" "$msg" "$reset")"
  elif ! ho_limits_open_until "$a" >/dev/null && ho_limits_stop_ended "$name" && ! ho_stopped 2>/dev/null; then
    ho_limits_wait_begin "$a" "$(ho_limits_hit_until "$a" "$name" "$msg" "$reset")"
  fi
  return 0
}

# ho_limits_session_account <session>: the key of a session of this run (account "default" for none).
ho_limits_session_account() {
  local a rt
  a=$(jq -r 'if type == "object" then (.account // "") else "" end' "$HO_RUN_DIR/sessions/$1.json" 2>/dev/null) || a=""
  ho_limits_account_ok "$a" || a=default
  rt=$(jq -r 'if type == "object" then (.runtime // "") else "" end' "$HO_RUN_DIR/sessions/$1.json" 2>/dev/null) || rt=""
  ho_limits_key "$a" "$rt"
}

# ho_limits_pending <session>: 0 when that session's newest limit hit was followed by its
# account's reset and the session has not yet got its continue instruction (at most 3 tries).
# Only a try that delivery proved not sent counts as failed; a delivered or uncertain try ends
# the tries (S8-24: an instruction whose outcome is unknown is never sent again).
ho_limits_pending() {
  local a
  a=$(ho_limits_session_account "$1")
  ho_ledger_events | jq -se --arg n "$1" --arg a "$a" "$HO_LIMITS_JQ"'
    [.[] | select(((.kind == "limit-hit" or .kind == "limit-continue") and .session == $n)
      or (.kind == "wait-end" and .reason == "limit" and of($a)))] as $e
    | ([$e | to_entries[] | select(.value.kind == "limit-hit") | .key] | last) as $h
    | if $h == null then false else
        ($e[$h + 1:]) as $after
        | ($after | map(select(.kind == "wait-end")) | last) as $end
        | ($after | map(select(.kind == "limit-continue"))) as $c
        | $end != null and $end.result == "reset"
          and ($c | length) < 3 and (all($c[]; (.rc | tostring) != "0" and (.outcome // "not-sent") == "not-sent"))
      end' >/dev/null 2>&1
}

# ho_limits_stop_ended <session>: 0 when the wait after that session's newest hit was ended by a
# STOP (not by the reset).
ho_limits_stop_ended() {
  local a
  a=$(ho_limits_session_account "$1")
  ho_ledger_events | jq -se --arg n "$1" --arg a "$a" "$HO_LIMITS_JQ"'
    [.[] | select((.kind == "limit-hit" and .session == $n) or (.kind == "wait-end" and .reason == "limit" and of($a)))] as $e
    | ([$e | to_entries[] | select(.value.kind == "limit-hit") | .key] | last) as $h
    | $h != null and (($e[$h + 1:] | map(select(.kind == "wait-end")) | last | .result) // "") == "stopped"' >/dev/null 2>&1
}

# ho_limits_continue_id <session>: the id of the next continue instruction to that session,
# unique in the run (messages/<id>.txt is run-wide): a checksum of the session name, the number
# of this try among the session's continues, and the second. It fits the 40-character id limit
# for any session name.
ho_limits_continue_id() {
  local seq
  seq=$(ho_ledger_events | jq -s --arg n "$1" '[.[] | select(.kind == "limit-continue" and .session == $n)] | length + 1' 2>/dev/null) || seq=""
  case $seq in '' | *[!0-9]*) seq=0 ;; esac
  printf 'ho-limit-%s-%s-%s\n' "$(printf '%s' "$1" | cksum | awk '{ print $1 }')" "$seq" "$(date +%s)"
}

# ho_limits_continue_outcome <id> <rc>: delivered, not-sent (delivery proved nothing reached the
# session: it never got as far as a deliver-request, or its deliver-failed line says sent none),
# held (the next turn could not start yet; the instruction stays queued and goes in later),
# or uncertain (anything else: queued, typed with no proof, a message with an unknown outcome).
ho_limits_continue_outcome() {
  [ "$2" != 0 ] || { echo delivered; return 0; }
  ho_ledger_events | jq -rs --arg id "$1" '
    if any(.[]; .kind == "deliver-request" and .id == $id) | not then "not-sent"
    elif any(.[]; .kind == "deliver-failed" and .id == $id and .sent == "none") then "not-sent"
    elif any(.[]; .kind == "deliver-failed" and .id == $id and .state == "held") then "held"
    else "uncertain" end' 2>/dev/null || echo uncertain
}

# ho_limits_screen_hit_known <session> <digest>: 0 when that session's limit hit with this notice
# digest is recorded in its current episode: after its newest limit-cleared line (issue #155).
# A notice that stays on the screen after the continue (the status area may redraw under it) is
# the same episode; once the session went on after the continue (ho_limits_note_cleared), the
# same notice is a new hit.
ho_limits_screen_hit_known() {
  ho_ledger_events | jq -se --arg n "$1" --arg d "$2" '
    [.[] | select((.kind == "limit-hit" or .kind == "limit-cleared") and .session == $n)]
    | (([to_entries[] | select(.value.kind == "limit-cleared") | .key] | last) // -1) as $c
    | any(.[$c + 1:][]; .kind == "limit-hit" and .digest == $d)' >/dev/null 2>&1
}

# ho_limits_note_cleared <session>: one limit-cleared line when the session went on after its
# newest screen hit: a continue after that hit was delivered (rc 0), and the session wrote a hook
# event (any, a StopFailure of a turn the limit refused included) after the hook-log boundary that
# continue recorded. The boundary is the hook log's size in bytes taken before the instruction was
# sent (hookpos), so an event written during delivery counts and an older one in the same second
# does not (review of PR #233). A continue line with no boundary (written before it existed) falls
# back to its ledger time. That turn put text below the notice, so a notice that is the last block
# above the box after it is a new one, even with the same text (#155). Without both proofs nothing
# is cleared, as before: a notice that stays on the screen while the status area redraws is the
# same hit, and a screen read that saw no notice proves nothing.
ho_limits_note_cleared() {
  local name=$1 c pos at sid log
  c=$(ho_ledger_events | jq -sr --arg n "$name" '
    [.[] | select(.session == $n and ((.kind == "limit-hit" and (.source // "") != "files")
      or .kind == "limit-cleared" or .kind == "limit-continue"))] as $e
    | ([$e | to_entries[] | select(.value.kind != "limit-continue") | .key] | last) as $h
    | if $h == null or $e[$h].kind != "limit-hit" then empty else
        [$e[$h + 1:][] | select(.kind == "limit-continue" and (.rc | tostring) == "0")] | first // empty
        | "\(.hookpos // "")\t\((try (.ts | fromdateiso8601) catch "") // "")"
      end' 2>/dev/null) || c=""
  pos=${c%%	*}; at=${c#*	}
  case $pos in *[!0-9]*) pos="" ;; esac
  case $at in *[!0-9]*) at="" ;; esac
  [ -n "$pos" ] || [ -n "$at" ] || return 0
  sid=$(jq -r '.session_id // "" | strings' "$HO_RUN_DIR/sessions/$name.json" 2>/dev/null) || sid=""
  log=$(ho_live_hook_log)
  [ -n "$sid" ] && [ -f "$log" ] || return 0
  if [ -n "$pos" ]; then
    # Only the bytes after the boundary: events written once the continue was being sent.
    { tail -c "+$((pos + 1))" "$log" 2>/dev/null | grep -F -- "\"$sid\"" || true; } | jq -R -s -e --arg sid "$sid" '
      [split("\n")[] | select(length > 0) | (try fromjson catch null)
        | select(type == "object" and .session_id == $sid)] | length > 0' >/dev/null 2>&1 \
      || return 0
  else
    { grep -F -- "\"$sid\"" "$log" 2>/dev/null || true; } | jq -R -s -e --arg sid "$sid" --argjson t "$at" '
      [split("\n")[] | select(length > 0) | (try fromjson catch null)
        | select(type == "object" and .session_id == $sid and (.t | type) == "number" and .t >= $t)] | length > 0' >/dev/null 2>&1 \
      || return 0
  fi
  ho_ledger_append limit-cleared session "$name"
}

# ho_limits_hook_pos: the hook log's size in bytes now (0 when it does not exist yet); the
# boundary a continue records before it is sent (ho_limits_note_cleared).
ho_limits_hook_pos() {
  local n=0 log
  log=$(ho_live_hook_log)
  [ ! -f "$log" ] || n=$(wc -c < "$log" 2>/dev/null | tr -d ' ') || n=0
  case $n in '' | *[!0-9]*) n=0 ;; esac
  printf '%s\n' "$n"
}

# limits <run> look <session>: one look (see above). Prints wait <account> <until>, continued,
# not-continued <rc> or clear.
ho_limits_look() {
  local name=${1-} a class digest until st rc margin now
  ho_session_name_ok "$name" 2>/dev/null && [ -f "$HO_RUN_DIR/sessions/$name.json" ] \
    || { echo "harness: limits look needs a session of this run" >&2; return 64; }
  a=$(ho_limits_session_account "$name")
  if ! ho_limits_pending "$name"; then
    # #155: a session that went on after its continue ends its hit's episode.
    ho_limits_note_cleared "$name"
    class=$(ho_screen_watch "$name" --no-wait 2>/dev/null) || true
    if [ "$class" = limit ]; then
      # The notice digest of this look (ho_screen_watch): a status-area redraw under a stale
      # notice is not a new hit; only a different notice is.
      digest=$(cat "$HO_RUN_DIR/screen/$name.notice" 2>/dev/null) || digest=""
      [ -n "$digest" ] || digest=$(ho_screen_digest "$HO_RUN_DIR/screen/$name.txt" 2>/dev/null || echo none)
      if ! ho_limits_screen_hit_known "$name" "$digest"; then
        ho_ledger_append limit-hit session "$name" account "${a%%@*}" runtime "${a#*@}" digest "$digest"
        ho_limits_wait_active "$a" >/dev/null || ho_limits_end_due
        ho_limits_open_until "$a" >/dev/null || ho_limits_wait_begin "$a" "$(ho_limits_until "$a")"
      elif ! ho_limits_open_until "$a" >/dev/null && ho_limits_stop_ended "$name" && ! ho_stopped 2>/dev/null; then
        # A STOP ended the wait of this hit and the run was resumed: the session still waits.
        ho_limits_wait_begin "$a" "$(ho_limits_until "$a")"
      fi
    else
      # A runtime that says it in its files (limit_hit in runtime data).
      ho_limits_note_hit "$name" || true
    fi
  fi
  if until=$(ho_limits_open_until "$a"); then
    st=0; ho_stopped 2>/dev/null || st=$?
    if [ "$st" -eq 0 ]; then
      ho_limits_wait_end "$a" stopped
      echo "stopped"
      return 0
    fi
    margin=$(ho_cfg_int '.limits.resume_margin_seconds' 60) || return 78
    now=$(date +%s)
    if [ "$now" -lt $(( until + margin )) ]; then echo "wait $(ho_limits_label "$a") $until"; return 0; fi
    ho_limits_wait_end "$a" reset
  fi
  if ho_limits_pending "$name"; then
    local id outcome hookpos
    id=$(ho_limits_continue_id "$name")
    # Before the send: a hook event the continued turn writes during delivery is after it.
    hookpos=$(ho_limits_hook_pos)
    rc=0
    HO_DELIVER_LIMIT_RESET=1 HO_PROJECT_DIR=$HO_PROJECT_DIR "$HO_ROOT/bin/harness" session "$HO_RUN_DIR" deliver "$name" \
      --text "$HO_LIMITS_CONTINUE_TEXT" --id "$id" >/dev/null 2>&1 || rc=$?
    outcome=$(ho_limits_continue_outcome "$id" "$rc")
    ho_ledger_append limit-continue session "$name" account "${a%%@*}" runtime "${a#*@}" rc "$rc" id "$id" outcome "$outcome" hookpos "$hookpos"
    if [ "$rc" -eq 0 ]; then echo continued; else
      if [ "$outcome" = uncertain ]; then
        # Something may have reached the session: no new continue, one owner action (S8-24).
        ho_ledger_append owner-action title "session $name did not continue after a limit reset" \
          why "the outcome of continue instruction $id is unknown (exit $rc); it is not sent again" \
          command "harness session $HO_RUN_DIR proof $name $id" verify "proof prints delivered and the session works, or the owner sends the instruction by hand"
      else
        # The third try that sent nothing: one owner action, and no more tries for this hit.
        [ "$outcome" = held ] || ho_limits_pending "$name" || ho_ledger_append owner-action title "session $name did not continue after a limit reset" \
          why "the continue instruction was not delivered after 3 tries (last exit $rc)" \
          command "harness session $HO_RUN_DIR status $name" verify "the session works again, or it is closed and recovery takes over"
      fi
      echo "not-continued $rc"
    fi
    return 0
  fi
  echo clear
}

ho_limits_usage() {
  cat >&2 <<'USAGE'
usage: harness limits record                 status line command: read the runtime's status line
                                             JSON on stdin and keep the reading of $HO_ACCOUNT
       harness limits <run-dir> check        read every account, record changes in the run
                                             ledger and run the threshold actions
       harness limits <run-dir> status       one line per account and window (unknown is never OK)
       harness limits <run-dir> gate [role] [runtime]
                                             exit 0 a start on the role's account and that
                                             runtime (else the main one) may go ahead, 74
                                             spawns on it are paused
       harness limits <run-dir> wait <account> [--until EPOCH]
                                             wait for a hit limit to reset; 0 continue, 75 a
                                             stop ended the wait
       harness limits <run-dir> look <session>   one look of the watch script at a session: a
                                             limit notice opens the account's wait; after the
                                             reset the session gets one continue instruction
USAGE
}

ho_limits_main() {
  local v rc=0
  [ "${1-}" = record ] && { ho_limits_record; return 0; }
  [ $# -ge 2 ] || { ho_limits_usage; exit 64; }
  ho_run_open "$1"
  # The thresholds and the account of a role come from the project of the run.
  case $2 in check | status | gate | wait) ho_session_bind_project || exit $? ;; esac
  case $2 in
    check)
      v=$(ho_limits_eval) || exit $?
      ho_limits_apply "$v"
      ho_limits_status_lines "$v"
      ;;
    status)
      v=$(ho_limits_eval) || exit $?
      ho_limits_status_lines "$v"
      ;;
    gate) ho_limits_gate "${3:-worker}" "${4-}" || rc=$?; exit "$rc" ;;
    wait) shift 2; ho_limits_wait "$@" || rc=$?; exit "$rc" ;;
    look) ho_session_bind_project || exit $?; ho_limits_look "${3-}" || rc=$?; exit "$rc" ;;
    *) ho_limits_usage; exit 64 ;;
  esac
}
