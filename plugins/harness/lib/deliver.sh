# shellcheck shell=bash
# Instruction delivery: messages first, terminal typing as a checked fallback.
# H-101 (messages first, typing as the fallback), H-099 (nothing is typed to wake a session;
# typing only onto an empty input line), H-137 (a byte limit for typed text; longer text
# through a file). Design S8-24, D42b, D42f, D42g, D37-LIFECYCLE-4.
#
#   harness session <run-dir> deliver <name> (--text T | --file F) [--id ID] [--force-send]
#   harness session <run-dir> proof <name> <id>
#
# Every instruction carries a short unique id (S8-24): the engine makes one ("ho-" and 8 hex
# digits) unless the caller passes --id. The text that reaches the session starts with
# "<id>: ". The instruction counts as delivered only when the session's transcript records a
# user turn whose own text carries the id, a queued-command record that carries it, or a reply
# of the session that names it. Any other growth of the transcript proves only that the session
# is alive; it never counts as delivery. A tool result never counts, so a session that reads
# the message file does not confirm itself.
#
# Order of a delivery:
#   1. The message route: the runtime data's message.argv, when it names one. Then the proof.
#      A message whose outcome is unknown is never typed; a proven failure falls back to
#      typing (H-101). See the route block in ho_session_deliver. A runtime that keeps the
#      message in a queue of its own until the running turn ends (message.queue_store, home#186)
#      gets one more proof: a row of that store that holds the id proves it queued, and the
#      delivery is accepted (QUEUED, exit 0, ledger deliver-queued). It is never sent again.
#   2. The typed fallback, only when the session's screen shows the runtime's idle input line,
#      empty, with no busy mark (D42g). The screen is read, never probed with a test key (H-099).
#      Text of at most terminal.typed_max_bytes bytes (default 800, D42f) inside the safe
#      character set is typed as it is; any other text goes into <run>/messages/<id>.txt and a
#      short line that names the file is typed instead (H-137). Then the proof.
#      A session that runs directly in iTerm2 gets the same typed fallback (D37-SESSIONS-6).
#      Its screen text keeps no colours, so idle is proven in two parts: the screen text shows
#      an empty input line, and the session's hook log shows Stop as the newest event with no
#      open tool call (ho_deliver_hooks_idle). The hook log is read again before Enter. On
#      iTerm2 every refusal of the typed route, except a turn in progress, writes one
#      owner-action line. On every terminal, typed text with no proof writes one too.
#   3. If neither proves delivery, the instruction is reported as not delivered. The engine
#      types an id at most once and never retries by itself.
# With no readable transcript, nothing is sent at all: delivery could not be checked, and an
# unchecked send is what lost instructions in field notes B1 and B2.
#
# --force-send is the one exception of D42g, for the stop message of a hard stop
# (D37-LIFECYCLE-4): the text may be typed while the session is busy. Once the transcript shows
# the instruction queued, the runtime's send-now chord (force_send.bytes in the runtime data,
# so engine code holds no key name) is sent once, to that session's own terminal only, and only
# when the runtime's version is at least force_send.min_version.
#
# Settings: terminal.typed_max_bytes (800, at most 1000), delivery.wait_seconds (30, how long
# each route waits for the proof), delivery.message_timeout_seconds (30, for the message
# command itself), delivery.message_kill_grace_seconds (2, between SIGTERM and SIGKILL of a
# stopped message command), terminal.enter_delay_seconds (2, 0 to 10, user config only; anything else exits 78).
# Exit codes: 0 delivered (or proven queued in the runtime's own queue), 1 not delivered (the
# reason is printed and written to the ledger; its deliver-failed line carries "sent": "none"
# only when nothing reached the session, so the instruction may be sent again; any other
# failure is uncertain and is not sent again),
# 64 usage, 65 refused, 66 no such session of this run, 78 runtime data missing or a setting
# out of range.
#
# Requires lib/run.sh, lib/config.sh, lib/files.sh, lib/term.sh, lib/sessions.sh, lib/screen.sh and
# lib/runtime.sh.

HO_DELIVER_MAX_TEXT=65536

ho_deliver_usage() {
  cat >&2 <<'USAGE'
usage: harness session <run-dir> deliver <name> (--text T | --file F) [--id ID] [--force-send]
       harness session <run-dir> proof <name> <id>
USAGE
}

ho_deliver_new_id() {
  printf 'ho-%s\n' "$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')"
}

# The id is checked as one whole value by case patterns, never line by line: a newline or any
# other byte outside the set fails (validator B1). The set is spelled out, so no locale can widen
# a range.
ho_deliver_id_ok() {
  local v=${1-}
  case $v in
    [abcdefghijklmnopqrstuvwxyz]*) ;;
    *) v="" ;;
  esac
  case $v in *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) v="" ;; esac
  if [ -z "$v" ] || [ "${#v}" -lt 6 ] || [ "${#v}" -gt 40 ]; then
    echo "harness: an instruction id must be 6-40 characters of a-z 0-9 - and start with a letter" >&2
    return 65
  fi
}

ho_deliver_bytes() { printf '%s' "$1" | LC_ALL=C wc -c | tr -d ' '; }

# ho_deliver_outside_project <folder>: 0 when the folder (resolved) is not the project, its
# worktrees folder or a worktree, nor inside one. The same identity check the launch uses for
# the runtime binary.
ho_deliver_outside_project() {
  ho_session_runtime_path_ok "$1/ho-probe" 2>/dev/null
}

# ho_deliver_not_above_project <folder>: 0 when the folder holds neither the project, its
# worktrees folder nor a worktree. A transcript folder above the project would let a glob or a
# cached path reach a transcript planted inside it (PR #118 validator, minors 1 and 2).
# Folders are compared by identity (-ef), walking up from each project folder.
ho_deliver_not_above_project() {
  local d roots r a
  d=$(cd "$1" 2>/dev/null && pwd -P) || return 1
  roots=$(ho_session_project_roots 2>/dev/null) || return 1
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    a=$r
    while :; do
      [ ! "$a" -ef "$d" ] || return 1
      [ "$a" != / ] || break
      a=${a%/*}; a=${a:-/} # no process: this runs per level, root and PATH folder (#293)
    done
  done <<EOF_ROOTS
$roots
EOF_ROOTS
  return 0
}

# ho_deliver_exec_path <program>: the PATH for a program that delivery runs (the version check
# and the message command): the fixed system folders and the program's own folder, never a
# folder of the project or a worktree, and never the caller's PATH. So a "#!/usr/bin/env bash"
# line cannot pick up an interpreter planted in a project folder (PR #95 review). The
# launch's own PATH is a separate matter (issue #91).
ho_deliver_exec_path() {
  local d p=/usr/bin:/bin:/usr/sbin:/sbin
  d=$(cd "$(dirname "$1")" 2>/dev/null && pwd -P) || d=""
  case $d in '' | *:* | *"
"*) ;; *) ho_deliver_outside_project "$d" && p="$p:$d" ;; esac
  printf '%s\n' "$p"
}

# ho_deliver_setting <jq-path> <default> <min> <max>: a delivery safety setting. It is read
# from the user config only: a project config that sets it is refused (65), as with
# session.permissions, because a repository must not be able to loosen how delivery decides.
# The value must be a JSON number, a whole number from <min> to <max>; anything else exits 78.
# The settings (PR #95 review, round 7): delivery.wait_seconds (30, 2-3600),
# delivery.message_timeout_seconds (30, 1-600), delivery.message_kill_grace_seconds (2, 0-30),
# terminal.typed_max_bytes (800, 300-1000; 300 leaves room for the pointer line to the file).
ho_deliver_setting() {
  local path=$1 def=$2 min=$3 max=$4 v
  # Presence counts, not truthiness: false or 0 in the project config is refused too.
  v=$(jq -r --arg p "$path" 'if type == "object" then (try getpath($p | ltrimstr(".") | split(".")) catch null) else null end
    | if . == null then "" else "set" end' "$(ho_project_config_file "$HO_PROJECT_DIR")" 2>/dev/null) || v=set
  if [ -n "$v" ]; then
    printf 'harness: the project config sets %s; it is a delivery safety setting and belongs in the user config %s\n' "${path#.}" "$(ho_user_config)" >&2
    return 65
  fi
  v=$(ho_cfg_user "$path" | jq -r --arg d "$def" 'if . == null then $d elif type == "number" then tostring else "x" end') || return 78
  case $v in '' | *[!0-9]*) v=x ;; esac
  if [ "$v" = x ] || [ "${#v}" -gt 5 ] || [ "$((10#$v))" -lt "$min" ] || [ "$((10#$v))" -gt "$max" ]; then
    printf 'harness: %s must be a JSON number, a whole number from %s to %s\n' "${path#.}" "$min" "$max" >&2
    return 78
  fi
  printf '%s\n' "$((10#$v))"
}

# ho_deliver_record <name>: the record of a running session of this run, with a live process.
ho_deliver_record() {
  local name=$1 rec owner
  ho_session_name_ok "$name" || return 65
  rec="$HO_RUN_DIR/sessions/$name.json"
  [ -f "$rec" ] || { printf 'harness: no session %s in run %s\n' "$name" "$HO_RUN_ID" >&2; return 66; }
  owner=$(jq -r 'if type == "object" then (.run // "") else "" end' "$rec" 2>/dev/null || echo "")
  [ "$owner" = "$HO_RUN_ID" ] || { printf 'harness: session %s is recorded under run %s, not %s\n' "$name" "${owner:-unreadable}" "$HO_RUN_ID" >&2; return 66; }
  printf '%s\n' "$rec"
}

ho_deliver_profile() {
  local name f
  name=$(jq -r '.runtime // ""' "$1")
  case $name in '' | *[!a-z0-9-]*) printf 'harness: the record names no usable runtime: %s\n' "$name" >&2; return 78 ;; esac
  # The same lookup as the launch (the user's runtimes folder, then the shipped one).
  f=$(ho_rt_file "$name" 2>/dev/null) || f=""
  [ -n "$f" ] && [ -f "$f" ] && jq -e '(.transcript.glob | type == "string") and (.screen.prompt_prefixes | type == "array")' "$f" >/dev/null 2>&1 || {
    printf 'harness: runtime file %s has no transcript or screen data for delivery\n' "$f" >&2
    return 78
  }
  printf '%s\n' "$f"
}

# ho_deliver_transcript <record> <profile>: the session's transcript file, found by its session
# ID under the config folder the launch recorded (transcript_root). Delivery never runs the
# account command (PR #95 review). The recorded folder is checked again as the launch
# made it: an absolute path with no line break, and a folder. The file found must be a regular,
# readable file inside it. The path is kept in the record once found.
ho_deliver_transcript() {
  local rec=$1 profile=$2 sid cached glob root f fdir fpat
  root=$(jq -r '.transcript_root // ""' "$rec")
  case $root in /*) ;; *) return 1 ;; esac
  case $root in *"
"*) return 1 ;; esac
  [ -d "$root" ] || return 1
  # A folder of the project or a worktree is never a transcript folder: a record there could
  # be planted (validator, PR #95).
  ho_deliver_outside_project "$root" || return 1
  ho_deliver_not_above_project "$root" || return 1
  # The runtime's own ID of the session (the session ID, unless the runtime chooses its own:
  # lib/liveness.sh ho_live_runtime_sid). It is kept in the record once known, with the PID of
  # the launch attempt it belongs to (runtime_session_pid), so a later attempt never reads it.
  local apid
  sid=$(ho_live_runtime_sid "$rec" "$profile")
  ho_session_uuid_ok "$sid" 2>/dev/null || return 1
  if [ "$sid" != "$(jq -r '.session_id // ""' "$rec")" ] && [ "$(jq -r '.runtime_session_id // ""' "$rec")" != "$sid" ]; then
    apid=$(ho_live_attempt_pid "$rec")
    ho_session_set "$rec" '.runtime_session_id = $r | .runtime_session_pid = (if $p == "" then null else ($p | tonumber) end)' \
      --arg r "$sid" --arg p "$apid" >/dev/null 2>&1 || return 1
  fi
  # The cached path is resolved first (".." segments and links of its folders), then it counts
  # only inside the resolved root (or the checked data folder below) and only when its file name is <id>.jsonl or a folder on its
  # path is <id>, so it cannot point at another session's transcript (PR #95 review).
  local rroot cdir pre want base rest
  rroot=$(cd "$root" 2>/dev/null && pwd -P) || return 1
  # The runtime's data folder (the glob's fixed leading part) may be a link, as in a
  # multi-account layout, but only to the real folder the launch recorded
  # (transcript_prefix_real). It must still resolve there now and lie outside the project. The
  # glob then runs from that real folder, and no folder below it may be a link. A record
  # without the field gets no link at all. The rest of the glob is never a link either.
  glob=$(jq -r '.transcript.glob' "$profile")
  base=$root rest=$glob
  pre=$(ho_live_transcript_prefix "$glob")
  want=$(jq -r '.transcript_prefix_real // ""' "$rec")
  if [ -n "$pre" ] && [ -n "$want" ]; then
    case $want in /*) ;; *) return 1 ;; esac
    base=$(cd "$root/$pre" 2>/dev/null && pwd -P) || return 1
    [ "$base" = "$want" ] || return 1
    ho_deliver_outside_project "$base" || return 1
    ho_deliver_not_above_project "$base" || return 1
    rest=${glob#"$pre"/}
  fi
  cached=$(jq -r '.transcript // ""' "$rec")
  case $cached in
    /*)
      cdir=$(cd "$(dirname "$cached")" 2>/dev/null && pwd -P) || cdir=""
      # The cached file's own folder is never inside the project or a worktree.
      [ -n "$cdir" ] && ho_deliver_outside_project "$cdir" && cached="$cdir/$(basename "$cached")" || cached=""
      ;;
    *) cached="" ;;
  esac
  local cbase=$base
  [ "$cbase" != "$root" ] || cbase=$rroot
  case $cached in
    "$cbase"/*)
      # Whole name parts only: the file is <id>.jsonl, or a folder on the way is <id>. A glob
      # whose file part is not exactly {session_id}.jsonl (such as rollout-*-{session_id}.jsonl)
      # names the file by that part, with the ID filled in.
      fpat=${glob##*/}
      [ "$fpat" = '{session_id}.jsonl' ] || fpat=${fpat//\{session_id\}/$sid}
      if [ "$(basename "$cached")" = "$sid.jsonl" ] || case "/$(dirname "$cached")/" in */"$sid"/*) true ;; *) false ;; esac \
        || { [ "$fpat" != '{session_id}.jsonl' ] && case $(basename "$cached") in $fpat) true ;; *) false ;; esac; }; then
        [ -f "$cached" ] && [ ! -L "$cached" ] && [ -r "$cached" ] && { printf '%s\n' "$cached"; return 0; }
      fi
      ;;
  esac
  rest=${rest//\{session_id\}/$sid}
  for f in "$base"/$rest; do
    [ -f "$f" ] && [ ! -L "$f" ] && [ -r "$f" ] || continue
    # No folder below the base may be a link: a linked folder could lead to a planted
    # transcript (PR #95 review). The base itself was checked above.
    ho_deliver_no_link_below "$base" "$f" || continue
    # Nor is the found file's own folder inside the project or a worktree.
    fdir=$(cd "$(dirname "$f")" 2>/dev/null && pwd -P) || continue
    ho_deliver_outside_project "$fdir" || continue
    ho_session_set "$rec" '.transcript = $t' --arg t "$f" >/dev/null 2>&1 || true
    printf '%s\n' "$f"
    return 0
  done
  return 1
}

# ho_deliver_no_link_below <root> <path>: 0 when no folder between <root> and <path> is a link.
ho_deliver_no_link_below() {
  local p=$1 rest=${2#"$1"/} part
  [ "$rest" != "$2" ] || return 1
  while :; do
    case $rest in */*) ;; *) return 0 ;; esac
    part=${rest%%/*}
    rest=${rest#*/}
    p="$p/$part"
    [ ! -L "$p" ] || return 1
  done
}

ho_deliver_size() { { wc -c < "$1"; } 2>/dev/null | tr -d ' '; }

# ho_deliver_grew <transcript> <offset>: yes, no, or unreadable.
ho_deliver_grew() {
  local n
  n=$(ho_deliver_size "$1")
  case $n in '' | *[!0-9]*) echo unreadable ;; *) [ "$n" -gt "$2" ] && echo yes || echo no ;; esac
}

# The whole-word match of an instruction id ($id) in a list of strings, shared by the transcript
# scan and the queue store read.
HO_DELIVER_JQ_WORD='def wordch: length > 0 and (test("[A-Za-z0-9_.-]") or (explode[0] >= 128));
      def word($s): ($s | split($id)) as $q | ($q | length) as $n
        | any(range(0; $n - 1); . as $i
            | ($q[$i][-1:] | wordch | not) and ($q[$i + 1][0:1] | wordch | not)
            and ($i == 0 or $q[$i] != "") and ($i + 1 == $n - 1 or $q[$i + 1] != ""));
      def has_id: any(.[]; word(.));'

# ho_deliver_scan <profile> <transcript> <offset> <id>: what the transcript recorded for the id
# after byte <offset>: "delivered user-turn", "delivered queued-command", "delivered reply",
# "queued", "dequeued" (it left the queue and was not taken), or "none".
# The id is matched as a literal string (jq split), never as a pattern built from input
# (validator B2), and only as a whole word: no letter of either case, digit, "_", "." or "-"
# may touch it, and no character outside ASCII either (minor 1), so "stop-1" is not found in
# "stop-10" or "stop-1.txt". An id glued to another copy of itself is no whole word (minor 2). The character on each
# side is taken out and tested alone, with no line anchor: "$" in a pattern also matches
# before a final line break, which hid an id at the start of a second line (validator F2). Not counted: lines that
# are not JSON objects, tool results, and user records marked isMeta, isCompactSummary or
# isSidechain (a sidechain record of any type). Each record is judged alone, so one odd record
# hides no other.
ho_deliver_scan() {
  local profile=$1 tr=$2 off=$3 id=$4 out
  out=$(tail -c +"$((off + 1))" "$tr" 2>/dev/null | jq -R -r --arg id "$id" --slurpfile p "$profile" '
    ($p[0].transcript) as $t
    | ($t.kind_path // ["type"]) as $kp | ($t.content_path // ["message", "content"]) as $cp | ($t.text_types // ["text"]) as $tt
    | def texts: if type == "string" then [.]
        elif type == "array" then [.[] | select(type == "object" and ((.type // "") as $x | $tt | index($x)) != null) | .text | strings]
        else [] end;
      '"$HO_DELIVER_JQ_WORD"'
      def content: if ($cp | length) == 0 then "" else (try (if (getpath($cp[0:-1]) | type) == "object" then (getpath($cp) // "") else "" end) catch "") end;
    fromjson? | select(type == "object") | select((.isSidechain // false) != true)
    | try (
      (try (getpath($kp) // "" | strings) catch "") as $ty
      | if ($t.user_types // [] | any(. == $ty)) and (.isMeta // false) != true and (.isCompactSummary // false) != true
          and (content | texts | has_id) then "delivered user-turn"
        elif $ty == "attachment" and (((.attachment.type // "") as $a | $t.delivered_attachments // [] | any(. == $a)))
          and ((.attachment.humanTurn // .humanTurn // false) == true) and ([.attachment | .. | strings] | has_id) then "delivered queued-command"
        elif ($t.reply_types // [] | any(. == $ty)) and (content | texts | has_id) then "delivered reply"
        elif $ty == ($t.queue_type // "") and (.operation // "") == ($t.queue_enqueue // "") and ([.. | strings] | has_id) then "queued"
        elif $ty == ($t.queue_type // "") and (.operation // "") == ($t.queue_remove // "") and ([.. | strings] | has_id) then "dequeued"
        else empty end) catch empty' 2>/dev/null) || out=""
  case $out in
    *delivered*) printf '%s\n' "$out" | grep -m 1 '^delivered' ;;
    *dequeued*) echo dequeued ;;
    *queued*) echo queued ;;
    *) echo none ;;
  esac
}

# ho_deliver_queue_store <profile> <record> <id>: the runtime's own message queue (home#186). A
# runtime whose message command queues the instruction into a store of its own and writes
# nothing to the transcript until the session takes it (an SQLite table that holds it until the
# running turn ends) names that store in message.queue_store: the file under the
# session's config folder from its record (transcript_root, never the caller's), the table, the
# thread column and the payload column. 0 when a row of this session's runtime ID holds the id as
# a whole word in its payload text, 1 when the store was read and holds no such row, 2 when there
# is nothing to read (no key, a bad name, no file, no sqlite3 in the system folders, or a read
# that failed): then nothing is proven either way. The store is opened read-only and never
# written; names from the runtime data are checked as plain identifiers, and the runtime ID is a
# UUID (ho_live_runtime_sid), before they enter the query.
ho_deliver_queue_store() {
  local profile=$1 rec=$2 id=$3 qs file table tcol pcol root db rsid sq out v
  qs=$(jq -c '.message.queue_store // empty | objects' "$profile" 2>/dev/null) || qs=""
  [ -n "$qs" ] || return 2
  file=$(printf '%s' "$qs" | jq -r '.sqlite // "" | strings')
  table=$(printf '%s' "$qs" | jq -r '.table // "" | strings')
  tcol=$(printf '%s' "$qs" | jq -r '.thread_column // "" | strings')
  pcol=$(printf '%s' "$qs" | jq -r '.payload_column // "" | strings')
  case $file in '' | .* | *[!A-Za-z0-9_.-]*) return 2 ;; esac
  for v in "$table" "$tcol" "$pcol"; do
    case $v in '' | [!A-Za-z_]* | *[!A-Za-z0-9_]*) return 2 ;; esac
  done
  root=$(jq -r '.transcript_root // ""' "$rec")
  case $root in /*) ;; *) return 2 ;; esac
  db="$root/$file"
  [ -f "$db" ] && [ -r "$db" ] || return 2
  rsid=$(ho_live_runtime_sid "$rec" "$profile")
  ho_session_uuid_ok "$rsid" 2>/dev/null || return 2
  sq=$(PATH=/usr/bin:/bin:/usr/sbin:/sbin command -v sqlite3 2>/dev/null) || return 2
  out=$("$sq" -readonly -bail -cmd '.timeout 2000' -json "$db" \
    "select $pcol as p from $table where $tcol = '$rsid'" 2>/dev/null < /dev/null) || return 2
  [ -n "$out" ] || return 1
  case $(printf '%s' "$out" | jq -r --arg id "$id" "$HO_DELIVER_JQ_WORD"'
    [.[] | .p | strings | fromjson? | [.. | strings] | has_id] | any' 2>/dev/null) in
    true) return 0 ;;
    false) return 1 ;;
  esac
  return 2
}

# The lines of a screen that delivery and close judge; "session read <name> screen" shows the
# same number by default (F7 of home#253), so a person sees what the reader judged.
HO_SCREEN_JUDGED_LINES=60

# ho_deliver_screen <record> <profile>: read the session's screen and print one word and a
# reason: "empty", "draft <text>", "busy <mark>", "hold <class>" or "unknown <why>". Only "empty"
# (and "busy" for --force-send) lets the typed fallback or the chord run (D42g). The rule is
# fail-closed (PR #95 review, round 7):
#   - Every CSI escape code is stripped first (any parameters, ";" or ":" forms, any final
#     byte), and so is the runtime's link wrapper when its runtime data names one (screen.link_osc:
#     the complete one-line form ESC ] N ; params ; URI ESC \, printable ASCII only; the link text
#     stays). A capture that still holds an escape byte reads as unknown.
#   - The same capture goes to the engine's screen reader (lib/screen.sh), with the pattern
#     file of the session's own runtime. A limit notice, a trust dialog or a password prompt is
#     a hold. If the reader cannot run, the screen reads as unknown.
#   - The input line is a line that starts with a prompt prefix right below a rule line. More
#     than one such line reads as a draft.
#   - The box ends at the LAST line of the whole capture below the input line that equals the
#     opening frame line (the rule line right above the input line) byte for byte, with no line
#     cap. A rule line of another width or character is the person's text. With no equal line
#     the box is not closed and reads as a draft (round 8, B6).
#   - A session launched with a name shows it at the right end of the top rule. That rule
#     opens the box only when the name is the session's own launch name from its record
#     (ho_screen_named_rule); it then stands for the plain rule of the same width, which the
#     closing line must equal. A title of the runtime itself in that place (screen.rule_titles) counts
#     as the name does. Another name, or a named closing line, is no frame.
#   - The lines above the opening frame are read by the screen reader once more, so a hold
#     above a box that already holds typed text is still a hold (the check before Enter).
#   - The box is empty only if the input line holds no text (dim suggested text in the
#     runtime's suggestion style aside) and every other line inside the box is blank. Any other
#     text inside the box, a rule line included, is the person's text: a draft.
#   - A backend that keeps no colours (iTerm2) cannot tell suggested text from typed text, so
#     any text after the prompt there is a draft, except an input line that is exactly one of
#     the runtime's placeholder texts (screen.placeholders, home#186).
#   - A busy mark counts above the box and in the runtime's status area under it (issue #104).
#     On a narrow pane the status line is cut short with the profile's cut_mark: a cut part
#     after the last status_separator that is the start of a busy mark counts as that mark.
#   - Every line under the box must be the runtime's status area (ho_screen_status_area): any
#     other line there, a dialog or a notice say, reads as unknown (PR #105 review, M1). A styled capture also shows a busy
#     session by the colour of its prompt (busy_prompt_sgr in the profile), at any width.
#   - Idle is proven, never read from a missing busy mark (PR #105 review round 1): the screen
#     is empty only when the prompt shows the runtime's idle colour (idle_prompt_sgr in the
#     profile). A prompt line with no colour code at all (a plain capture, as iTerm2 gives) or
#     with any other colour reads as unknown, so nothing is typed. A draft is still a draft.
#     The one exit is ho_deliver_gate: on a session that runs in iTerm2, the "no colour" answer
#     plus a hook log that proves idle counts as empty (D37-SESSIONS-6).
# For the check before Enter, "draft <text>" carries the box text, its lines joined. With the
# third argument "reread", a first line "busy" or "idle" tells whether a busy mark shows. With
# "learn" (issue #108, harness screen learn), lines under the box that are not the status area
# do not stop the read; every other check stays, and an idle screen ends with "learn <width>"
# (the frame width) and then the lines under the box, or "learned" when they all read already.
# With the fourth argument "hookproof" (only the close of this run's orchestrator or watcher after
# the run end, when the hook log already proves idle: lib/sessions.sh ho_session_close_gate), lines
# under the box that are not the status area do not stop the read either, and the idle colour is
# not asked: a found, closed and empty box with no hold and no busy mark reads as empty. Every
# other check stays, so a draft, a hold, a busy mark or a screen with no input line still reads so.
ho_deliver_screen() {
  local rec=$1 profile=$2 mode=${3-} hookproof=${4-} cap plain esc lnk rc sgr bsgr isgr sep cutm k kend i n line raw text part mark p pfx="" prefixes marks cand=0 csi top busy="" learn_under=0
  esc=$(printf '\033')
  csi="$esc\\[[0-?]*[ -/]*[@-~]"
  # The runtime's link wrapper (screen.link_osc, digits only): ESC ] N ; params ; URI ESC \, all
  # printable ASCII on one line (params without ";"). With no such key, no OSC code is stripped.
  lnk=$(jq -r '.screen.link_osc // "" | strings' "$profile")
  case $lnk in '' | *[!0-9]*) lnk="" ;; *) lnk="$esc\\]$lnk;[ -:<-~]*;[ -~]*$esc\\\\" ;; esac
  cap=$(HO_TERM_BACKEND=$(jq -r '.backend // ""' "$rec") ho_term_capture "$(jq -r '.handle // ""' "$rec")" \
    "$(jq -r '.term_tag // ""' "$rec")" "$(jq -r '.session_id // ""' "$rec")" "$HO_SCREEN_JUDGED_LINES" styled 2>/dev/null) || { echo "unknown the screen could not be read"; return 0; }
  [ -z "$lnk" ] || cap=$(printf '%s\n' "$cap" | LC_ALL=C sed -E "s$(printf '\001')$lnk$(printf '\001\001')g")
  plain=$(printf '%s\n' "$cap" | LC_ALL=C sed -E "s|$csi||g")
  case $plain in *"$esc"*) echo "unknown the screen holds escape codes that cannot be read"; return 0 ;; esac
  # home#231: the screen this read judged, kept for the caller that asked (HO_DELIVER_KEEP), so a
  # refusal can be checked later; the run's screen folder holds the session's captures already.
  [ -z "${HO_DELIVER_KEEP-}" ] || (umask 077 && printf '%s\n' "$plain" > "$HO_DELIVER_KEEP") 2>/dev/null || true
  local class box titles
  box=$(ho_screen_box_name "$rec")
  titles=$(ho_screen_rule_titles "$profile")
  class=$(ho_deliver_classify "$profile" "$plain" "$box")
  [ "$class" != limit ] || ! ho_deliver_limit_stale "$rec" || class=none
  case $class in
    none) ;;
    limit | trust | password) echo "hold $class"; return 0 ;;
    *) echo "unknown the screen reader gave no answer"; return 0 ;;
  esac
  rc=$(jq -r '.screen.rule_char // ""' "$profile")
  sgr=$(jq -r '.screen.suggestion_sgr // ""' "$profile")
  case $sgr in *[!0-9]*) sgr="" ;; esac
  bsgr=$(jq -r '.screen.busy_prompt_sgr // "" | strings' "$profile")
  case $bsgr in *[!0-9\;]*) bsgr="" ;; esac
  isgr=$(jq -r '.screen.idle_prompt_sgr // "" | strings' "$profile")
  sep=$(jq -r '.screen.status_separator // "" | strings' "$profile")
  cutm=$(jq -r '.screen.cut_mark // "" | strings' "$profile")
  case $isgr in *[!0-9\;]*) isgr="" ;; esac
  prefixes=$(jq -r '.screen.prompt_prefixes[] | strings' "$profile")
  marks=$(jq -r '.screen.busy_marks[]? | strings' "$profile")
  local -a P R C
  n=0
  while IFS= read -r line; do P[n]=$line; n=$((n + 1)); done <<EOF_P
$plain
EOF_P
  i=0
  while IFS= read -r line; do R[i]=$line; i=$((i + 1)); done <<EOF_R
$cap
EOF_R
  # A runtime with no frame around its input line (screen.input_frame "none"): the input
  # line is the LAST line that starts with a prompt prefix (the runtime shows the person's earlier
  # prompts and its command menu with the same prefix, above it). The box is that line and the
  # lines right under it up to the first blank line; everything under that must be the status
  # area, as under a framed box.
  local unframed=0
  [ "$(jq -r '.screen.input_frame // "" | strings' "$profile")" != none ] || unframed=1
  k=-1
  i=1
  [ "$unframed" -eq 0 ] || i=$n
  if [ "$unframed" -eq 1 ]; then
    i=$((n - 1))
    while [ "$i" -ge 0 ] && [ "$k" -lt 0 ]; do
      while IFS= read -r p; do
        [ -n "$p" ] || continue
        case ${P[i]} in "$p"* | "${p% }") k=$i; pfx=$p; cand=1; break ;; esac
      done <<EOF_PFX0
$prefixes
EOF_PFX0
      i=$((i - 1))
    done
    i=$n
  fi
  # The input line: a prompt-prefix line right below a rule line.
  while [ "$i" -lt "$n" ]; do
    line=${P[i]}
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      case $line in
        "$p"* | "${p% }")
          if ho_deliver_rule "${P[i - 1]}" "$rc" || ho_screen_top_rule "${P[i - 1]}" "$rc" "$box" "$titles" >/dev/null; then
            k=$i; pfx=$p; C[cand]=$i; cand=$((cand + 1)); break
          fi
          ;;
      esac
    done <<EOF_PFX
$prefixes
EOF_PFX
    i=$((i + 1))
  done
  if [ "$k" -lt 0 ]; then
    # A prompt line with text but no frame is still a draft: nothing may be typed.
    i=0
    while [ "$i" -lt "$n" ]; do
      while IFS= read -r p; do
        [ -n "$p" ] || continue
        case ${P[i]} in "$p"?*) echo "draft (no frame)"; return 0 ;; esac
      done <<EOF_PFX2
$prefixes
EOF_PFX2
      i=$((i + 1))
    done
    printf 'unknown no idle input line of the runtime is shown (a dialog, a notice or an unknown screen); last lines: %s\n' \
      "$(printf '%s\n' "$plain" | grep -v '^[[:space:]]*$' | tail -n 3 | sed 's/^[[:space:]]*//' | tr '\n' '|' | sed 's/|$//' | cut -c1-200)"
    return 0
  fi
  # home#231: a stale frame the terminal kept on screen (a half-drawn line from the session's
  # start: a rule, then a prompt prefix with the runtime's own status text glued on) is no input
  # line, and the lines down to it are history: no busy mark is read there. Only positive
  # evidence makes a frame stale: it does not close before the next input line, the next input
  # line opens with the session's own named rule, and the stale line's text after its prompt
  # prefix starts like a line of the status area under the live box (its first 12 characters).
  # A whole box the terminal kept from earlier in a turn (an empty input line whose next line
  # starts with rule characters, sometimes with the status text drawn into it, then more output)
  # is history too: a person types only into the live box, the last one, with the status area
  # under it, and an empty earlier box holds no text, so no draft can be lost. Its own status
  # lines (they start like a line of the live status area) are history as well. An earlier box
  # with text, or with a text line under its empty input line, still reads as a draft.
  local floor=0
  if [ "$unframed" -eq 0 ] && [ "$cand" -gt 1 ]; then
    local c j ctop live=1 stale st0 sl si lead
    c=0
    while [ "$c" -lt $((cand - 1)) ]; do
      ctop=$(ho_screen_top_rule "${P[C[c] - 1]}" "$rc" "$box" "$titles") || ctop=${P[C[c] - 1]}
      stale=0
      st0=${P[C[c]]}
      while IFS= read -r p; do
        [ -n "$p" ] || continue
        case $st0 in "$p"*) st0=${st0#"$p"}; break ;; esac
      done <<EOF_PFX3
$prefixes
EOF_PFX3
      st0=$(printf '%s' "$st0" | sed 's/^[[:space:]]*//')
      sl=${P[C[c] + 1]}
      sl=${sl#"${sl%%[! ]*}"}
      sl=${sl%"${sl##*[! ]}"}
      # The closing line starts and ends with rule characters and is as wide as the opening rule;
      # any text between its rule characters starts like a line of the live status area (the
      # runtime draws its status into a kept box's rule). A rule of another width, or other text
      # in it, is a person's text (PR #208 review).
      # In a real run the runtime also drew its status line over the start of that rule, two spaces
      # included, so the line starts with the status text and ends with the rest of the rule
      # (home#408). It counts by the same rules; its leading spaces are part of its width.
      si=$sl
      while case $si in "$rc"*) true ;; *) false ;; esac; do si=${si#"$rc"}; done
      while case $si in *"$rc") true ;; *) false ;; esac; do si=${si%"$rc"}; done
      lead=0
      case $sl in
        "$rc"*) ;;
        *"$rc$rc$rc") lead=${P[C[c] + 1]%%[! ]*}; lead=${#lead} ;;
      esac
      if [ -z "$st0" ] && case $sl in "$rc$rc"*"$rc" | *"$rc$rc$rc") true ;; *) false ;; esac \
        && [ $(($(ho_deliver_cols "$sl") + lead)) -eq "$(ho_deliver_cols "$ctop")" ] \
        && { [ -z "$si" ] || ho_deliver_like_status "$si"; }; then
        stale=3
      else
        ho_screen_top_rule "${P[C[c + 1] - 1]}" "$rc" "$box" "$titles" >/dev/null || stale=2
      fi
      j=$((C[c] + 1))
      while [ "$stale" -lt 2 ] && [ "$j" -lt $((C[c + 1] - 1)) ]; do
        [ "${P[j]}" != "$ctop" ] || stale=2
        j=$((j + 1))
      done
      [ "$stale" -ne 0 ] || ! ho_deliver_like_status "$st0" || stale=1
      # The same frame with an empty input line and the status text over its whole closing rule
      # (home#408): no rule character is left in it, or single ones inside the text, where the runtime
      # skipped a space (issue #318). A line that starts or ends with one, or has two side by side,
      # still holds a part of the rule and must have the right width, above (review of PR #274).
      case $sl in
        "$rc"* | *"$rc" | *"$rc$rc"*) ;;
        *) [ "$stale" -ne 0 ] || [ -n "$st0" ] || ! ho_deliver_like_status "${sl//"$rc"/ }" || stale=1 ;;
      esac
      case $stale in
        1) floor=$((C[c] + 1)) ;;
        3)
          j=$((C[c] + 2))
          while [ "$j" -lt $((C[c + 1] - 1)) ]; do
            case ${P[j]} in *[![:space:]]*) ho_deliver_like_status "${P[j]}" || break ;; esac
            j=$((j + 1))
          done
          floor=$j
          ;;
        *) live=$((live + 1)) ;;
      esac
      c=$((c + 1))
    done
    cand=$live
  fi
  [ "$cand" -eq 1 ] || { echo "draft (more than one input line on the screen)"; return 0; }
  if [ "$unframed" -eq 1 ]; then
    top=""
    kend=$n
    i=$((k + 1))
    while [ "$i" -lt "$n" ]; do
      case ${P[i]} in *[![:space:]]*) ;; *) kend=$i; break ;; esac
      i=$((i + 1))
    done
  else
  # The box ends at the last line below the input line that equals the opening frame line
  # (the rule line right above it) byte for byte. A rule line of another width or another
  # character, typed by the person, is no frame; with no equal line the box is not closed and
  # reads as a draft (validator B6).
  # A top rule that carries the session's own launch name stands for the plain rule of the
  # same width; the closing line must be that plain rule (real end-to-end check).
  top=$(ho_screen_top_rule "${P[k - 1]}" "$rc" "$box" "$titles") || top=${P[k - 1]}
  kend=-1
  i=$((k + 1))
  while [ "$i" -lt "$n" ]; do
    [ "${P[i]}" != "$top" ] || kend=$i
    i=$((i + 1))
  done
  [ "$kend" -gt "$k" ] || { echo "draft (no closing frame equal to the opening frame)"; return 0; }
  fi
  # home#257 (F24 of home#253): with a command typed on the input line (the close types the exit
  # command), the runtime opens its command menu right under the box. Rows of that menu
  # (screen.command_menu.row in the runtime data) are not the status area; they are passed over
  # only while the input line holds a command (screen.command_menu.prefix).
  local cmpre cmrow mend=$kend
  cmpre=$(jq -r '.screen.command_menu.prefix // "" | strings' "$profile")
  cmrow=$(jq -r '.screen.command_menu.row // "" | strings' "$profile")
  if [ -n "$cmpre" ] && [ -n "$cmrow" ] && [ "$unframed" -eq 0 ]; then
    case ${P[k]#"$pfx"} in
      "$cmpre"?*)
        while [ $((mend + 1)) -lt "$n" ] && printf '%s\n' "${P[mend + 1]}" | LC_ALL=C grep -Eq -- "$cmrow" 2>/dev/null; do
          mend=$((mend + 1))
        done ;;
    esac
  fi
  # Every line under the box must be the runtime's status area (PR #105 review, M1).
  # With no frame, the blank lines between the box and the status area vary (one runtime shows one more
  # under a draft); the status area starts at the first line that is not blank.
  local sfrom=$((mend + 1))
  if [ "$unframed" -eq 1 ]; then
    while [ "$sfrom" -lt "$n" ]; do case ${P[sfrom]} in *[![:space:]]*) break ;; esac; sfrom=$((sfrom + 1)); done
  fi
  if [ "$sfrom" -lt "$n" ]; then
    local sdata src=0
    sdata=$(ho_screen_profile_data "$profile" 2>/dev/null) || { echo "unknown the runtime data holds no status area shapes"; return 0; }
    (i=$sfrom; while [ "$i" -lt "$n" ]; do printf '%s\n' "${P[i]}"; i=$((i + 1)); done) | ho_screen_status_area "$sdata" || src=$?
    case $src in
      0) ;;
      1)
        if [ "$mode" = learn ]; then learn_under=1
        elif [ "$hookproof" = hookproof ]; then :
        else echo "unknown a line under the input box is not the runtime's status area (a custom status line can be learned once: harness screen <run> learn <session>)"; return 0; fi
        ;;
      *) echo "unknown the status area under the input box could not be read"; return 0 ;;
    esac
  fi
  # The lines above the opening frame go to the screen reader once more: a hold shown above a
  # box that already holds typed text reads as later text in the whole capture, but not here.
  # The runtime's notification line glued to the top rule is not session text (round 2).
  local above=$((k - 1))
  [ "$unframed" -eq 0 ] || above=$k
  if [ "$unframed" -eq 0 ] && [ "$above" -ge 1 ] && [ -n "${P[above - 1]}" ]; then
    local ndata
    if ndata=$(ho_screen_profile_data "$profile" 2>/dev/null) && ho_screen_notification "$ndata" "${P[above - 1]}" "$top"; then
      above=$((above - 1))
    fi
  fi
  if [ "$above" -ge 1 ]; then
    class=$(ho_deliver_classify "$profile" "$(i=0; while [ "$i" -lt "$above" ]; do printf '%s\n' "${P[i]}"; i=$((i + 1)); done)" "$box")
    [ "$class" != limit ] || ! ho_deliver_limit_stale "$rec" || class=none
    case $class in
      none) ;;
      limit | trust | password) echo "hold $class"; return 0 ;;
      *) echo "unknown the screen reader gave no answer"; return 0 ;;
    esac
  fi
  # A busy mark above the box, below any stale frame.
  i=$floor
  while [ "$i" -lt "$k" ] && [ -z "$busy" ]; do
    while IFS= read -r mark; do
      [ -n "$mark" ] || continue
      case ${P[i]} in *"$mark"*) busy=$mark; break ;; esac
    done <<EOF_BUSY
$marks
EOF_BUSY
    i=$((i + 1))
  done
  # A busy mark under the box, whole or cut short with "…" (issue #104).
  i=$((kend + 1))
  while [ "$i" -lt "$n" ] && [ -z "$busy" ]; do
    line=${P[i]}
    line=${line%"${line##*[! ]}"}
    while IFS= read -r mark; do
      [ -n "$mark" ] || continue
      case $line in *"$mark"*) busy=$mark; break ;; esac
      case $line in
        *"$cutm")
          [ -n "$cutm" ] && [ -n "$sep" ] || continue
          part=${line%"$cutm"}
          part=${part##*"$sep"}
          part=${part#"${part%%[! ]*}"}
          if [ -n "$part" ]; then case $mark in "$part"*) busy=$mark; break ;; esac; fi
          ;;
      esac
    done <<EOF_BUSY2
$marks
EOF_BUSY2
    i=$((i + 1))
  done
  # The prompt in the busy colour (a styled capture only; a plain one has no colour codes).
  if [ -z "$busy" ] && [ -n "$bsgr" ]; then
    case ${R[k]-} in "$esc[${bsgr}m"*) busy="the busy prompt colour" ;; esac
  fi
  # The input line: dim suggested text aside, then the prompt prefix off.
  raw=${R[k]-}
  [ -z "$sgr" ] || raw=$(printf '%s\n' "$raw" | LC_ALL=C sed -E "s/$esc\\[${sgr}m[^$esc]*($esc\\[(0|22)?m|\$)//g")
  text=$(printf '%s\n' "$raw" | LC_ALL=C sed -E "s|$csi||g")
  case $text in "$pfx"*) text=${text#"$pfx"} ;; *) text=${text#"${pfx% }"} ;; esac
  text=$(printf '%s' "$text" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  # A capture with no colour (iTerm2) shows the runtime's dim placeholder as plain text: an input
  # line that holds exactly one of the runtime's placeholder texts (screen.placeholders) and has
  # no colour code is empty (home#186). Any other text is still a draft; a styled capture loses
  # the placeholder by its suggestion style above.
  if [ -n "$text" ]; then
    case ${R[k]-} in
      *"$esc["*) ;;
      *) jq -e --arg t "$text" '.screen.placeholders // [] | any(. == $t)' "$profile" > /dev/null 2>&1 && text="" ;;
    esac
  fi
  # Every other line inside the box must be blank; a rule line there is the person's text.
  i=$((k + 1))
  while [ "$i" -lt "$kend" ]; do
    part=$(printf '%s' "${P[i]}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    text="$text$part"
    i=$((i + 1))
  done
  # In "reread" mode (the check before Enter) the first line says whether a busy mark shows.
  [ "$mode" != reread ] || { [ -n "$busy" ] && echo busy || echo idle; }
  [ -z "$text" ] || { echo "draft $text"; return 0; }
  [ -z "$busy" ] || { echo "busy $busy"; return 0; }
  [ "$hookproof" != hookproof ] || { echo "empty"; return 0; }
  # A runtime whose prompt looks the same idle and busy (screen.idle_proof "hooks"): the
  # screen never proves idle; the hook log decides (ho_deliver_gate), on every backend.
  if [ "$(jq -r '.screen.idle_proof // "" | strings' "$profile")" = hooks ]; then
    [ "$mode" != learn ] || { echo "unknown this runtime's status area cannot be learned"; return 0; }
    echo "$HO_DELIVER_HOOKS_IDLE"
    return 0
  fi
  # Idle is proven by the idle prompt colour; anything else reads as unknown.
  case ${R[k]-} in
    *"$esc["*) ;;
    *) echo "$HO_DELIVER_NO_COLOUR"; return 0 ;;
  esac
  [ -n "$isgr" ] || { echo "unknown the runtime data names no idle prompt colour, so idle is not proven"; return 0; }
  case ${R[k]-} in
    "$esc[${isgr}m$pfx"* | "$esc[${isgr}m${pfx% }") ;;
    *) echo "unknown the prompt does not show the idle colour, so idle is not proven"; return 0 ;;
  esac
  if [ "$mode" = learn ]; then
    [ "$learn_under" -eq 1 ] || { echo "learned"; return 0; }
    printf 'learn %s\n' "$(printf '%s\n' "$top" | HO_SC_CONT=$(printf '[\200-\277]') LC_ALL=C awk '{ gsub(ENVIRON["HO_SC_CONT"], ""); print length($0) }')"
    i=$((kend + 1)); while [ "$i" -lt "$n" ]; do printf '%s\n' "${P[i]}"; i=$((i + 1)); done
    return 0
  fi
  echo "empty"
}

HO_DELIVER_NO_COLOUR="unknown the screen shows no colour, so idle is not proven"
HO_DELIVER_HOOKS_IDLE="unknown the runtime shows idle only in its hook log"

# ho_deliver_hooks_idle <record>: what the session's hook log says (H-089, D37-SESSIONS-6):
# "idle" when the log can be read, tool calls are tracked, the newest event is Stop and no tool
# call is open; "busy" when it can be read and shows a turn in progress (another newest event or
# an open call); "unproven" in every other case (no log, no line of the session, calls not
# tracked). Only "idle" proves anything.
# home#231: a session resumed in a terminal with no prompt (record field resumed_idle) is idle
# after its own start as well: the newest event is the SessionStart of this launch (within two
# minutes of the record's start time), with no call open. A later SessionStart (a compaction or
# a clear) is no such proof.
ho_deliver_hooks_idle() {
  local hooks st
  st=$(jq -r 'if .resumed_idle == true then (.started // "") else "" end' "$1" 2>/dev/null) || st=""
  hooks=$(ho_live_hooks "$1" working 2>/dev/null) || hooks=""
  printf '%s' "$hooks" | jq -r --arg st "$st" '.hooks // {} | if .state != "present" or .tools_tracked != true then "unproven"
    elif ((.open_tools // [1]) | length) != 0 then "busy"
    elif .last_event == "Stop" then "idle"
    elif .last_event == "SessionStart" and $st != "" and (.last_event_at | type) == "string"
      and ((((.last_event_at | fromdateiso8601) - ($st | fromdateiso8601)) | fabs) <= 120) then "idle"
    else "busy" end' 2>/dev/null | grep -x -e idle -e busy || echo unproven
}

# ho_deliver_gate <record> <profile>: ho_deliver_screen, with the idle proof of a session that
# runs directly in iTerm2 (D37-SESSIONS-6): where the screen text shows an empty input line and
# only the colour is missing, the hook log decides. It prints "empty" when it proves idle,
# "busy <why>" for a turn in progress, and "unproven <why>" otherwise. Any other backend gets the
# screen's own answer, unchanged.
ho_deliver_gate() {
  local screen
  screen=$(ho_deliver_screen "$1" "$2")
  if { [ "$screen" = "$HO_DELIVER_NO_COLOUR" ] && [ "$(jq -r '.backend // ""' "$1")" = iterm2 ]; } || [ "$screen" = "$HO_DELIVER_HOOKS_IDLE" ]; then
    case $(ho_deliver_hooks_idle "$1") in
      idle) screen=empty ;;
      busy) screen="busy the hook log shows a turn in progress" ;;
      *) screen="unproven the hook log does not prove the session idle" ;;
    esac
  fi
  printf '%s\n' "$screen"
}

# ho_deliver_owner <id> <name> <why>: one owner-action line for an instruction that did not
# arrive. Fixed phrases only, never screen text.
ho_deliver_owner() {
  ho_ledger_append owner-action title "check instruction $1 of session $2" why "$3" \
    command "harness session $HO_RUN_DIR proof $2 $1" verify "proof prints delivered, or the owner sends the instruction again by hand"
}

# ho_deliver_limit_stale <record>: 0 when a limit notice on that session's screen is stale: the
# engine's own continue instruction after the reset (HO_DELIVER_LIMIT_RESET=1, set only by
# "limits look"), and the run ledger shows that session's hit followed by its account's reset
# with no continue delivered yet (lib/limits.sh, H-114). Nothing else passes a limit notice.
ho_deliver_limit_stale() {
  [ "${HO_DELIVER_LIMIT_RESET-}" = 1 ] || return 1
  ho_limits_pending "$(jq -r '.name // ""' "$1" 2>/dev/null)"
}

# ho_deliver_classify <profile> <plain-text> [<box-name>]: the engine's screen reader on that
# text, with the pattern file of the given runtime and the session's launch name. The text lives in the run's screen folder only while it is
# read; a trap removes it if this step is stopped. Prints the class word, or "unknown".
ho_deliver_classify() {
  local profile=$1 sdir class
  sdir="$HO_RUN_DIR/screen"
  mkdir -p "$sdir" && chmod 700 "$sdir" 2>/dev/null || true
  HO_DELIVER_CFILE=$(umask 077 && mktemp "$sdir/.deliver.XXXXXX" 2>/dev/null) || { echo unknown; return 0; }
  trap 'rm -f "$HO_DELIVER_CFILE"' EXIT HUP INT TERM
  printf '%s\n' "$2" > "$HO_DELIVER_CFILE"
  unset HO_SCREEN_SELFTEST
  class=$(ho_screen_classify "$HO_DELIVER_CFILE" "$profile" "${3-}" 2>/dev/null) || class=unknown
  rm -f "$HO_DELIVER_CFILE"
  trap - EXIT HUP INT TERM
  printf '%s\n' "$class"
}

# ho_deliver_like_status <line>: 0 when the line starts (12 characters, leading space dropped)
# like a line of the status area under the live box. It reads the caller's screen (P, n) and
# input lines (C, cand) of ho_deliver_screen.
ho_deliver_like_status() {
  local t q m
  q=$(printf '%s' "$1" | sed 's/^[[:space:]]*//')
  [ "${#q}" -ge 12 ] || return 1
  m=$((C[cand - 1] + 1))
  while [ "$m" -lt "$n" ]; do
    t=$(printf '%s' "${P[m]}" | sed 's/^[[:space:]]*//')
    [ "${t:0:12}" != "${q:0:12}" ] || return 0
    m=$((m + 1))
  done
  return 1
}

# ho_deliver_cols <line>: the line's width in characters, leading and trailing blanks set
# aside, in any locale (UTF-8 continuation bytes are not counted).
ho_deliver_cols() {
  printf '%s\n' "$1" | HO_SC_CONT=$(printf '[\200-\277]') LC_ALL=C awk '{ gsub(ENVIRON["HO_SC_CONT"], ""); gsub(/^ +| +$/, ""); print length($0) }'
}

# ho_deliver_rule <line> <rule-char>: 0 when the line is only rule characters (at least three)
# and spaces.
ho_deliver_rule() {
  local l=$1 c=$2 t
  [ -n "$c" ] || return 1
  case $l in *"$c$c$c"*) ;; *) return 1 ;; esac
  t=${l//"$c"/}
  t=$(printf '%s' "$t" | tr -d ' \t')
  [ -z "$t" ]
}

# ho_deliver_version_of <runtime-path>: the first word of "<runtime> --version", run with the
# fixed PATH in its own process group; after 5 s the group gets SIGTERM, the grace, then
# SIGKILL, and nothing is printed.
ho_deliver_version_of() {
  local cmd=$1 out pid deadline rc=0
  out=$(umask 077 && mktemp "$HO_RUN_DIR/logs/.version.XXXXXX" 2>/dev/null) || return 0
  set -m
  PATH=$(ho_deliver_exec_path "$cmd") "$cmd" --version < /dev/null > "$out" 2>/dev/null &
  pid=$!
  set +m
  deadline=$(( $(date +%s) + 5 ))
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$(date +%s)" -ge "$deadline" ]; then
      ho_deliver_stop_group "$pid"
      { wait "$pid"; } 2>/dev/null || true
      rm -f "$out"
      return 0
    fi
    sleep 0.1
  done
  { wait "$pid"; } 2>/dev/null || rc=$?
  [ "$rc" -eq 0 ] && /usr/bin/awk 'NR == 1 { print $1 }' "$out"
  rm -f "$out"
  return 0
}

# ho_deliver_version_ge <have> <want>: 0 when the dotted version <have> is at least <want>.
ho_deliver_version_ge() {
  /usr/bin/awk -v a="$1" -v b="$2" 'BEGIN {
    na = split(a, x, "."); nb = split(b, y, ".")
    n = (na > nb) ? na : nb
    for (i = 1; i <= n; i++) { p = x[i] + 0; q = y[i] + 0; if (p > q) exit 0; if (p < q) exit 1 }
    exit 0 }'
}

# ho_deliver_chord <record> <profile> <id>: send the runtime's send-now chord once (D37-LIFECYCLE-4).
ho_deliver_chord() {
  local rec=$1 profile=$2 id=$3 bytes want cmd have rc=0
  # The chord passes the same screen gate as typing: only an empty input line or a busy
  # session. A hold, a draft, an unknown screen or a reader that cannot run gets no chord.
  local gate
  gate=$(ho_deliver_screen "$rec" "$profile")
  case $gate in
    empty | busy*) ;;
    *) ho_ledger_append deliver-force-send id "$id" result skipped reason "the screen gate is closed (${gate%% *})"; return 1 ;;
  esac
  # Once per instruction, across both routes: the marker is taken before anything is sent.
  (set -C; : > "$HO_RUN_DIR/messages/$id.chord") 2>/dev/null || return 1
  # Numbers 1-31 only, never 10 (line feed) or 13 (carriage return): a chord must not act as
  # Enter (minor 12). Any other value, a string included, refuses the whole chord.
  bytes=$(jq -r '.force_send.bytes // [] | if length > 0 and all(type == "number" and . == floor and . >= 1 and . <= 31 and . != 10 and . != 13)
    then map(tostring) | join(" ") else "" end' "$profile" 2>/dev/null) || bytes=""
  want=$(jq -r '.force_send.min_version // ""' "$profile")
  [ -n "$bytes" ] && [ -n "$want" ] || { ho_ledger_append deliver-force-send id "$id" result skipped reason "the runtime data names no usable send-now chord"; return 1; }
  # The version comes from the runtime the launch checked and recorded, checked again here;
  # never from a PATH lookup, which a folder the project controls could win (PR #95 review).
  cmd=$(jq -r '.runtime_path // ""' "$rec")
  case $cmd in /*) ;; *) cmd="" ;; esac
  if [ -n "$cmd" ] && { [ ! -x "$cmd" ] || ! ho_session_runtime_path_ok "$cmd" 2>/dev/null; }; then cmd=""; fi
  have=""
  # The version check runs in its own process group under a time limit of 5 s, like the
  # message command; on a timeout the version is unknown and no chord is sent (PR #95 review).
  [ -z "$cmd" ] || have=$(ho_deliver_version_of "$cmd")
  case $have in '' | *[!0-9.]*) have="" ;; esac
  if [ -z "$have" ] || ! ho_deliver_version_ge "$have" "$want"; then
    ho_ledger_append deliver-force-send id "$id" result skipped reason "runtime version ${have:-unknown} is below $want"
    return 1
  fi
  # shellcheck disable=SC2086
  HO_TERM_BACKEND=$(jq -r '.backend // ""' "$rec") ho_term_bytes "$(jq -r '.handle // ""' "$rec")" \
    "$(jq -r '.term_tag // ""' "$rec")" "$(jq -r '.session_id // ""' "$rec")" $bytes || rc=$?
  ho_ledger_append deliver-force-send id "$id" result "$([ "$rc" -eq 0 ] && echo sent || echo "failed (exit $rc)")"
  [ "$rc" -eq 0 ]
}

# ho_deliver_wait <record> <profile> <transcript> <offset> <id> <force> [store]: wait for the proof.
# Prints the scan result, or "unreadable". With force, a queued instruction gets the chord, once
# per id, whatever happened to the command that sent it (validator N3).
# With "store" (the message route only), the runtime's own message queue is read too, before the
# transcript (ho_deliver_queue_store): a row that holds the id reads "queued-store". The session
# takes it off the queue a moment before its transcript shows the prompt, so a row seen earlier
# and gone now, with no proof yet, reads "left-store", and the wait gets 3 s more once for the
# transcript to catch up.
ho_deliver_wait() {
  local rec=$1 profile=$2 tr=$3 off=$4 id=$5 force=$6 store=${7-} st deadline chord=0 q seen=0 more=0
  deadline=$(( $(date +%s) + ${HO_DELIVER_WAIT:-30} ))
  while :; do
    q=2
    [ "$store" != store ] || { q=0; ho_deliver_queue_store "$profile" "$rec" "$id" || q=$?; }
    # A transcript that cannot be read gives no answer at all, never "none" (validator N2).
    if head -c 1 "$tr" > /dev/null 2>&1; then
      st=$(ho_deliver_scan "$profile" "$tr" "$off" "$id")
    else
      st=unreadable
    fi
    case $st in delivered*) break ;; esac
    if [ "$q" -eq 0 ]; then
      st=queued-store seen=1
    elif [ "$seen" -eq 1 ] && [ "$st" = none ]; then
      st=left-store
    fi
    if [ "$st" = left-store ] && [ "$more" -eq 0 ] && [ "$(date +%s)" -ge "$deadline" ]; then
      more=1 deadline=$((deadline + 3))
    fi
    if [ "$st" = queued ] && [ "$force" = 1 ] && [ "$chord" -eq 0 ] && [ ! -e "$HO_RUN_DIR/messages/$id.chord" ]; then
      chord=1
      ho_deliver_chord "$rec" "$profile" "$id" || true
    fi
    [ "$(date +%s)" -lt "$deadline" ] || break
    sleep 0.2
  done
  printf '%s\n' "$st"
}

# ho_deliver_message <profile> <record> <id> <file>: run the runtime's message command, if
# any. 0 exited 0, 1 exited non-zero, 4 timed out, 5 ended by a signal, 2 no route, 3 refused
# before start (the
# command is missing, not executable, inside the project, or names a "#!" interpreter that is
# missing). Only 2 and 3 mean "not started": no process ever ran.
# The command runs in its own process group. On timeout, and also after a non-zero exit (for
# what is left of the group), the group gets SIGTERM, a grace of
# delivery.message_kill_grace_seconds (default 2), then SIGKILL, so the call returns within the
# timeout plus the grace (PR #95 review, validator N4). Only that exact group is signalled, and
# the shell's own notice of a stopped job is not printed.
ho_deliver_message() {
  local profile=$1 rec=$2 id=$3 file=$4 sid rsid text renv rroot el pid deadline grace cmd rc=0
  local -a argv
  jq -e '.message.argv | type == "array" and length > 0 and all(type == "string")' "$profile" >/dev/null 2>&1 || return 2
  sid=$(jq -r '.session_id' "$rec")
  # {runtime_session_id}: the runtime's own ID of the session (lib/liveness.sh); {text}: the
  # instruction itself ("<id>: <text>"), for a command that takes the text as an argument.
  if jq -e '.message.argv | any(contains("{runtime_session_id}"))' "$profile" >/dev/null 2>&1; then
    rsid=$(ho_live_runtime_sid "$rec" "$profile")
    [ -n "$rsid" ] || return 3
  fi
  text=""
  if jq -e '.message.argv | index("{text}") != null' "$profile" >/dev/null 2>&1; then text=$(cat -- "$file" 2>/dev/null) || return 3; fi
  argv=()
  while IFS= read -r el; do
    case $el in '{text}') argv+=("$text"); continue ;; esac
    el=${el//\{session_id\}/$sid}
    el=${el//\{runtime_session_id\}/${rsid-}}
    el=${el//\{instruction_id\}/$id}
    el=${el//\{text_file\}/$file}
    argv+=("$el")
  done <<EOF_ARGV
$(jq -r '.message.argv[]' "$profile")
EOF_ARGV
  cmd=$(command -v -- "${argv[0]}" 2>/dev/null || true)
  case $cmd in /*) ;; *) return 3 ;; esac
  [ -f "$cmd" ] && [ -x "$cmd" ] || return 3
  ho_session_runtime_path_ok "$cmd" 2>/dev/null || return 3
  # A script whose "#!" line names a missing interpreter cannot start (an exec failure).
  local first interp
  first=$(head -c 256 "$cmd" 2>/dev/null | head -n 1) || first=""
  case $first in
    '#!'*)
      interp=${first#'#!'}
      interp=${interp# }
      interp=${interp%% *}
      [ -f "$interp" ] && [ -x "$interp" ] || return 3
      ;;
  esac
  # message.root_env: the variable that names the runtime's folder is set to
  # the session's transcript folder from its record, so the command reaches the session's own
  # account folder, never the caller's.
  renv=$(jq -r '.message.root_env // "" | strings' "$profile" 2>/dev/null) || renv=""
  case $renv in *[!A-Z0-9_]*) return 3 ;; esac
  rroot=""
  if [ -n "$renv" ]; then
    rroot=$(jq -r '.transcript_root // ""' "$rec")
    case $rroot in /*) ;; *) return 3 ;; esac
  fi
  # set -m gives the background job a process group of its own (its ID is the job's PID).
  set -m
  if [ -n "$renv" ]; then
    env "$renv=$rroot" PATH="$(ho_deliver_exec_path "$cmd")" "$cmd" "${argv[@]:1}" < /dev/null > /dev/null 2>> "$HO_RUN_DIR/logs/deliver.log" &
  else
  PATH=$(ho_deliver_exec_path "$cmd") "$cmd" "${argv[@]:1}" < /dev/null > /dev/null 2>> "$HO_RUN_DIR/logs/deliver.log" &
  fi
  pid=$!
  set +m
  deadline=$(( $(date +%s) + ${HO_DELIVER_MSG_TIMEOUT:-30} ))
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$(date +%s)" -ge "$deadline" ]; then
      ho_deliver_stop_group "$pid"
      { wait "$pid"; } 2>/dev/null || true
      return 4
    fi
    sleep 0.1
  done
  { wait "$pid"; } 2>/dev/null || rc=$?
  [ "$rc" -eq 0 ] && return 0
  # A failed command may have left processes in its group: they are stopped before the
  # transcript is judged, so nothing of it can write later.
  ho_deliver_stop_group "$pid" pid-gone
  # An exit by a signal (128+N) says nothing about whether the hand-off happened: unknown.
  [ "$rc" -gt 128 ] && return 5
  return 1
}

# ho_deliver_stop_group <pgid>: SIGTERM to that exact process group, a bounded grace, then
# SIGKILL. A group that is already gone is left alone. [pid-gone]: the leader was already
# reaped (ho_signal_group then refuses a live process that took its PID).
ho_deliver_stop_group() {
  local g=${1-} gone=${2-} grace
  ho_pid_ok "$g" || return 0
  kill -0 -- "-$g" 2>/dev/null || return 0
  ho_signal_group TERM "$g" "$gone" || return 0
  grace=$(( $(date +%s) + ${HO_DELIVER_GRACE:-2} ))
  while kill -0 -- "-$g" 2>/dev/null && [ "$(date +%s)" -lt "$grace" ]; do sleep 0.1; done
  ho_signal_group KILL "$g" "$gone" || true
}

# ho_deliver_typed_line <id> <text> <file>: the line to type. The text itself when it is one
# line of safe characters within the byte limit, else a short line that names the file.
ho_deliver_typed_line() {
  local id=$1 text=$2 file=$3 max line
  max=${HO_DELIVER_MAX_BYTES:-800}
  line="$id: $text"
  if [ "$(ho_deliver_bytes "$line")" -le "$max" ] && ho_term_text_ok "$line" 2>/dev/null; then
    printf 'direct\t%s\n' "$line"
    return 0
  fi
  line="$id: read the file $file and follow the instruction in it"
  if [ "$(ho_deliver_bytes "$line")" -le "$max" ] && ho_term_text_ok "$line" 2>/dev/null; then
    printf 'file\t%s\n' "$line"
    return 0
  fi
  return 1
}

# ho_deliver_not <id> <name> <reason> <detail> [ledger pairs]: the detail (for example what the
# screen showed) is printed only, never written to the ledger, so screen text such as a draft
# never reaches it.
ho_deliver_not() {
  local id=$1 name=$2 reason=$3 detail=$4
  shift 4
  ho_ledger_append deliver-failed id "$id" name "$name" reason "$reason" "$@"
  printf 'NOT-DELIVERED id=%s session=%s: %s%s\n' "$id" "$name" "$reason" "${detail:+; $detail}"
  return 1
}

ho_session_deliver() {
  local name="" text="" file="" id="" force=0 have_text=0
  name=${1-}
  [ -n "$name" ] && shift || { ho_deliver_usage; return 64; }
  while [ $# -gt 0 ]; do
    case $1 in
      --text) [ $# -ge 2 ] || { ho_deliver_usage; return 64; }; text=$2; have_text=1; shift 2 ;;
      --file) [ $# -ge 2 ] || { ho_deliver_usage; return 64; }; file=$2; shift 2 ;;
      --id) [ $# -ge 2 ] || { ho_deliver_usage; return 64; }; id=$2; shift 2 ;;
      --force-send) force=1; shift ;;
      *) printf 'harness: unknown deliver argument %s\n' "$1" >&2; ho_deliver_usage; return 64 ;;
    esac
  done
  if [ -n "$file" ]; then
    [ "$have_text" -eq 0 ] || { echo "harness: give --text or --file, not both" >&2; return 64; }
    case $file in -*) echo "harness: a --file name may not start with -" >&2; return 65 ;; esac
    [ -f "$file" ] && [ -r "$file" ] || { printf 'harness: cannot read %s\n' "$file" >&2; return 65; }
    text=$(cat -- "$file") || return 65
  fi
  [ -n "$text" ] || { echo "harness: the instruction text is empty" >&2; return 64; }
  # H-095 (D22): while the service is down nothing is sent; the watch script says when it is back.
  if ho_watch_outage_open; then
    printf 'harness: the service is down (an outage is open in the run ledger); nothing was sent to %s\n' "$name" >&2
    return "$HO_EXIT_OUTAGE"
  fi
  # PR-5 (H-114, D28c): while the session's account waits for a limit reset nothing is sent to it.
  local lwait
  if [ -f "$HO_RUN_DIR/sessions/$name.json" ] && lwait=$(ho_limits_wait_active "$(ho_limits_session_account "$name")"); then
    printf 'harness: the account of session %s waits for a limit reset (until %s); nothing was sent\n' "$name" "$lwait" >&2
    return "$HO_EXIT_PAUSED"
  fi
  [ "$(ho_deliver_bytes "$text")" -le "$HO_DELIVER_MAX_TEXT" ] || { printf 'harness: the instruction is longer than %s bytes\n' "$HO_DELIVER_MAX_TEXT" >&2; return 65; }
  if [ -n "$id" ]; then ho_deliver_id_ok "$id" || return 65; else id=$(ho_deliver_new_id); fi
  local delay
  delay=$(ho_term_enter_delay) || return 78
  HO_DELIVER_WAIT=$(ho_deliver_setting .delivery.wait_seconds 30 2 3600) || return $?
  HO_DELIVER_MSG_TIMEOUT=$(ho_deliver_setting .delivery.message_timeout_seconds 30 1 600) || return $?
  HO_DELIVER_GRACE=$(ho_deliver_setting .delivery.message_kill_grace_seconds 2 0 30) || return $?
  HO_DELIVER_MAX_BYTES=$(ho_deliver_setting .terminal.typed_max_bytes 800 300 1000) || return $?
  local rec profile tr off msg tmp st rc pid screen
  rec=$(ho_deliver_record "$name") || return $?
  profile=$(ho_deliver_profile "$rec") || return $?
  # session.mode headless: no input line and no message route; see ho_deliver_headless.
  if [ "$(jq -r '.headless // false' "$rec" 2>/dev/null)" = true ]; then
    ho_deliver_headless "$name" "$rec" "$profile" "$id" "$text"
    return $?
  fi
  [ "$(jq -r '.status // ""' "$rec")" = running ] || { printf 'harness: session %s is not running\n' "$name" >&2; return 65; }
  pid=$(ho_session_live_pid "$rec") || return 1
  [ -n "$pid" ] || ho_deliver_not "$id" "$name" "the session's process is gone" "" sent none || return 1
  mkdir -p "$HO_RUN_DIR/messages" "$HO_RUN_DIR/logs"
  msg="$HO_RUN_DIR/messages/$id.txt"
  [ ! -e "$msg" ] || { printf 'harness: instruction id %s was used before in this run\n' "$id" >&2; return 65; }
  # No readable transcript, nothing sent (H-101): the file must exist, be readable and read.
  tr=$(ho_deliver_transcript "$rec" "$profile") || tr=""
  off=""
  [ -z "$tr" ] || { head -c 1 "$tr" > /dev/null 2>&1 && off=$(ho_deliver_size "$tr"); }
  case $off in '' | *[!0-9]*) ho_deliver_not "$id" "$name" "no readable transcript of the session to check delivery against; nothing was sent" "" sent none || return 1 ;; esac
  # One id, one instruction. The file is written to a temp file in the same folder, mode 600,
  # then linked into place; the link fails if the id was used before (no clobber).
  tmp=$(umask 077 && mktemp "$HO_RUN_DIR/messages/.tmp.XXXXXX") || return 1
  printf '%s: %s\n' "$id" "$text" > "$tmp" || { rm -f "$tmp"; return 1; }
  if ! ln "$tmp" "$msg" 2>/dev/null; then
    rm -f "$tmp"
    printf 'harness: instruction id %s was used before in this run\n' "$id" >&2
    return 65
  fi
  rm -f "$tmp"
  ho_ledger_append deliver-request id "$id" name "$name" bytes "$(ho_deliver_bytes "$text")" force_send "$force"

  # ---- 1. the message route ----
  # A message whose outcome is unknown is never typed; a proven failure falls back to typing
  # (H-101). After any start, the transcript is read with the same bounded wait.
  #   - the id was seen (delivered, queued or dequeued): reported; never typed;
  #   - known failure, so the typed route runs with all its checks: the command could not
  #     start (no process ran), or it exited non-zero, its group is gone, and the transcript is
  #     readable and holds no record of the id;
  #   - unknown (a timeout, an exit by a signal, exit 0 with no proof, or an unreadable
#     transcript): one
  #     owner-action line, nothing typed, no retry.
  rc=0
  ho_deliver_message "$profile" "$rec" "$id" "$msg" || rc=$?
  case $rc in
    2) ho_ledger_append deliver-message id "$id" result "no message route in the runtime data" ;;
    3) ho_ledger_append deliver-message id "$id" result "refused before start (command missing, not executable, inside the project, or its interpreter is missing)" ;;
    *)
      local how=sent
      case $rc in 1) how="failed (non-zero exit)" ;; 4) how="timed out and stopped" ;; 5) how="ended by a signal" ;; esac
      ho_ledger_append deliver-message id "$id" result "$how"
      st=$(ho_deliver_wait "$rec" "$profile" "$tr" "$off" "$id" "$force" store)
      case $st in
        delivered*)
          ho_ledger_append deliver-confirmed id "$id" name "$name" route message proof "${st#delivered }"
          printf 'DELIVERED id=%s session=%s route=message proof=%s\n' "$id" "$name" "${st#delivered }"
          return 0
          ;;
        queued-store)
          # home#186: the runtime's own queue holds the instruction for this session, which takes
          # it as its next prompt when the running turn ends. It is accepted, never sent again;
          # proof reads delivered once the transcript shows it.
          ho_ledger_append deliver-queued id "$id" name "$name" route message proof queue-store
          printf 'QUEUED id=%s session=%s route=message proof=queue-store: the session takes it when its turn ends; it is not sent again\n' "$id" "$name"
          return 0
          ;;
        left-store) st=dequeued ;;
      esac
      ho_ledger_append deliver-message id "$id" result unconfirmed transcript_grew "$(ho_deliver_grew "$tr" "$off")" state "$st"
      ho_deliver_pending "$id" "$name" "$st" || return 1
      if [ "$rc" -eq 1 ] && [ "$st" = none ]; then
        ho_ledger_append deliver-message id "$id" result "proven failure: non-zero exit, group gone, no record of the id; typed fallback"
      else
        ho_ledger_append owner-action title "check instruction $id of session $name" \
          why "the message command was started ($how) and its outcome is unknown; it is not sent again" \
          command "harness session $HO_RUN_DIR proof $name $id" verify "proof prints delivered, or the owner sends the instruction again by hand"
        ho_deliver_not "$id" "$name" "unknown, not sent again: the message command was started ($how) but its outcome is unknown" "" state "$st"
        return 1
      fi
      ;;
  esac

  # ---- 2. the typed fallback (D42g, H-099, H-137; on iTerm2 D37-SESSIONS-6) ----
  local typed mode line h tag sid backend iterm=0
  backend=$(jq -r '.backend // ""' "$rec")
  [ "$backend" != iterm2 ] || iterm=1
  mkdir -p "$HO_RUN_DIR/screen" 2>/dev/null && chmod 700 "$HO_RUN_DIR/screen" 2>/dev/null || true
  # The staging file is removed first, so only a screen this read judged is ever kept.
  # home#231: a terminal can show two frames for a moment while the runtime redraws (for example
  # when background agents start), so a read that finds more than one input line or cannot read
  # the screen is read again, at most HO_DELIVER_GATE_TRIES (3) times, before it refuses; nothing
  # is typed until one read is clean.
  local gtry=1
  while :; do
    rm -f "$HO_RUN_DIR/screen/$name.deliver.txt"
    screen=$(HO_DELIVER_KEEP="$HO_RUN_DIR/screen/$name.deliver.txt" ho_deliver_gate "$rec" "$profile")
    case $screen in "draft (more than one input line on the screen)" | unknown*) ;; *) break ;; esac
    [ "$gtry" -lt "${HO_DELIVER_GATE_TRIES:-3}" ] || break
    gtry=$((gtry + 1))
    sleep "$delay"
  done
  # home#231: a refusal keeps the screen it was judged on (<name>.refused.txt) and records the
  # reader's verdict. Only the reader's own fixed phrases go to the ledger; a verdict that can
  # carry screen text (a draft's box text, the last lines of an unknown screen) is named by its
  # kind only (PR #207 review).
  local verdict=""
  case $screen in
    empty | busy*) ;;
    *)
      case $screen in
        "draft (no frame)" | "draft (more than one input line on the screen)" | "draft (no closing frame equal to the opening frame)" \
          | "hold limit" | "hold trust" | "hold password" | "unproven the hook log does not prove the session idle") verdict=$screen ;;
        draft*) verdict="draft (text on the input line)" ;;
        "unknown no idle input line"*) verdict="unknown (no idle input line of the runtime is shown)" ;;
        "unknown a line under the input box"*) verdict="unknown (a line under the input box is not the status area)" ;;
        unknown*)
          case ${screen#unknown } in *[!a-z\ \'\(\),]*) verdict="unknown" ;; *) verdict=$screen ;; esac
          ;;
        *) verdict="${screen%% *}" ;;
      esac
      # A refusal whose read kept no screen keeps none: an earlier refusal's screen is not its
      # evidence (PR #207 review).
      mv -f "$HO_RUN_DIR/screen/$name.deliver.txt" "$HO_RUN_DIR/screen/$name.refused.txt" 2>/dev/null \
        || rm -f "$HO_RUN_DIR/screen/$name.refused.txt"
      ;;
  esac
  # On iTerm2, every refusal but a turn in progress gets one owner-action line: neither route
  # can deliver the instruction (D37-SESSIONS-6).
  [ "$iterm" -eq 0 ] || case $screen in
    empty | busy*) ;;
    draft*) ho_deliver_owner "$id" "$name" "the message failed and the input line holds text typed by a person; nothing was typed" ;;
    hold*) ho_deliver_owner "$id" "$name" "the message failed and the screen shows a ${screen#hold } hold; nothing was typed" ;;
    unproven*) ho_deliver_owner "$id" "$name" "the message failed and the hook log does not prove the session idle; nothing was typed" ;;
    *) ho_deliver_owner "$id" "$name" "the message failed and the screen shows no idle input line; nothing was typed" ;;
  esac
  case $screen in
    empty) ;;
    draft*) ho_deliver_not "$id" "$name" "the input line holds text typed by the user; nothing was typed" "" screen draft verdict "$verdict" sent none || return 1 ;;
    hold*) ho_deliver_not "$id" "$name" "the screen shows a ${screen#hold } hold (D42g); nothing was typed and no Enter was sent" "" screen "$screen" sent none || return 1 ;;
    unproven*) ho_deliver_not "$id" "$name" "the hook log does not prove the session idle (D37-SESSIONS-6); nothing was typed" "" screen unproven verdict "$verdict" sent none || return 1 ;;
    busy*)
      # A turn seen only in the hook log is never the forced-stop exception: that needs a busy
      # screen the chord gate can read.
      { [ "$force" -eq 1 ] && [ "$iterm" -eq 0 ]; } || ho_deliver_not "$id" "$name" "the session is busy; nothing was typed, the instruction waits" "" screen busy sent none || return 1
      ;;
    *) ho_deliver_not "$id" "$name" "the screen shows no idle input line; nothing was typed" "${screen#unknown }" screen unknown verdict "$verdict" sent none || return 1 ;;
  esac
  typed=$(ho_deliver_typed_line "$id" "$text" "$msg") || ho_deliver_not "$id" "$name" "the message file path cannot be typed; nothing was typed" "" sent none || return 1
  mode=${typed%%"$(printf '\t')"*}
  line=${typed#*"$(printf '\t')"}
  h=$(jq -r '.handle // ""' "$rec") tag=$(jq -r '.term_tag // ""' "$rec") sid=$(jq -r '.session_id' "$rec")
  rc=0
  HO_TERM_BACKEND=$backend ho_term_type "$h" "$tag" "$sid" "$line" 2>/dev/null || rc=$?
  [ "$rc" -eq 0 ] || ho_deliver_not "$id" "$name" "the terminal refused the typed line (exit $rc)" "" || return 1
  sleep "$delay"
  # Enter goes only when the input line holds exactly the typed text and nothing more: a key
  # pressed or a dialog opened in between gets no Enter (D42g). home#231: a long line can still
  # be drawing, or the runtime can show a short-lived list under the box while it is typed, so a
  # read that is neither the typed text nor a hold or busy mark is read again, at most
  # HO_DELIVER_REREAD_TRIES times in all; Enter still goes only on an exact match.
  local rbusy="" rtry=1
  while :; do
    screen=$(ho_deliver_screen "$rec" "$profile" reread)
    rbusy=""
    case $screen in
      busy"
"* | idle"
"*) rbusy=${screen%%"
"*}; screen=${screen#*"
"} ;;
    esac
    [ "$rtry" -lt "${HO_DELIVER_REREAD_TRIES:-4}" ] || break
    [ "${screen%% *}" != hold ] && [ "$rbusy" != busy ] && ! ho_deliver_line_is "$screen" "$line" || break
    rtry=$((rtry + 1))
    sleep "$delay"
  done
  # A hold, or a busy mark on a delivery that is not a forced stop, gets no Enter; the typed
  # text stays on the input line, which the owner is told (validator, round 8).
  # On iTerm2 the hook log is read again too: a turn that started in between gets no Enter.
  # A forced stop may pass a busy screen mark, never a lost hook proof: on iTerm2 that proof is
  # the only idle check, so losing it refuses Enter even with --force-send.
  local seen="a busy mark" lost=0
  if [ "$iterm" -eq 1 ] && [ "$(ho_deliver_hooks_idle "$rec")" != idle ]; then
    lost=1 seen="a hook log that no longer proves idle"
  fi
  if [ "${screen%% *}" = hold ] || [ "$lost" -eq 1 ] || { [ "$rbusy" = busy ] && [ "$force" -eq 0 ]; }; then
    # The ledger gets a fixed phrase and the class word only, never screen text (round 9, B7).
    case $screen in "hold limit" | "hold trust" | "hold password") seen="a ${screen#hold } hold" ;; esac
    ho_ledger_append owner-action title "typed text waits on the input line of session $name" \
      why "$seen appeared before Enter; instruction $id was typed and no Enter was sent" \
      command "harness session $HO_RUN_DIR list" verify "the input line of session $name is cleared or sent by the owner"
    ho_deliver_not "$id" "$name" "the screen changed before Enter ($seen); no Enter was sent, and the typed text sits on the input line" "" screen "${screen%% *}" || return 1
  fi
  if ! ho_deliver_line_is "$screen" "$line"; then
    ho_deliver_not "$id" "$name" "the input line did not hold exactly the typed text before Enter; no Enter was sent, and the typed text may still sit on the input line" "" screen "${screen%% *}" reads "$rtry" || return 1
  fi
  rc=0
  HO_TERM_BACKEND=$backend ho_term_key "$h" "$tag" "$sid" enter 2>/dev/null || rc=$?
  [ "$rc" -eq 0 ] || ho_deliver_not "$id" "$name" "the terminal refused the Enter key (exit $rc)" "" || return 1
  ho_ledger_append deliver-typed id "$id" name "$name" mode "$mode" bytes "$(ho_deliver_bytes "$line")"
  st=$(ho_deliver_wait "$rec" "$profile" "$tr" "$off" "$id" "$force")
  case $st in
    delivered*)
      ho_ledger_append deliver-confirmed id "$id" name "$name" route typed proof "${st#delivered }"
      printf 'DELIVERED id=%s session=%s route=typed proof=%s\n' "$id" "$name" "${st#delivered }"
      return 0
      ;;
  esac
  ho_deliver_pending "$id" "$name" "$st" || return 1
  # Typed but not sent (D37-SESSIONS-6): not delivered, nothing more is typed, and the owner
  # gets one line, on every terminal.
  ho_deliver_owner "$id" "$name" "the instruction was typed and no transcript entry carries it; it is not typed again"
  ho_deliver_not "$id" "$name" "no transcript entry carries the instruction id" "" state "$st" \
    transcript_grew "$(ho_deliver_grew "$tr" "$off")"
}

# ---- headless sessions (session.mode headless) ------------------------------------------------
# A headless session runs one turn of the runtime's non-interactive command and ends; a turn
# that runs takes no input. So an instruction to a session whose turn still runs is queued
# (<run>/queue/<session id>: one instruction id per line; its text is messages/<id>.txt, as for
# every delivery): exit 1 with state queued, so no caller sends it again, and "proof" reads
# delivered once it went in. It goes in as the session's next turn once this one has ended: a
# resume of the session (session launch --resume <session id> --prompt <the instructions>), a new
# record <base>-r<n> with the same role, folder, ticket, runtime, account, model chain and
# read-only mark. The watch script starts that turn (ho_deliver_queue_drain). An instruction to a
# session whose turn has ended starts that turn at once. The proof is the same as for every
# delivery: a user turn of the transcript that carries the instruction id.
# The turn is not started while the session's account waits for a limit reset (a hit noted from
# the ended turn's files first), during an outage, or when the launch is refused; the queue then
# keeps what was queued, and an instruction that would have started the turn itself is reported
# not sent (sent none) and is not kept.

# ho_deliver_queued <session-id>: 0 when instructions wait in the queue of that session ID.
ho_deliver_queued() { [ -s "$HO_RUN_DIR/queue/$1" ]; }

# ho_deliver_turn_name <name>: a free record name for the next turn: the base name (no -r<n>
# suffix), cut to 32 characters, then -r and a number from the clock, so it stays within 40.
ho_deliver_turn_name() {
  local base k
  base=$(printf '%s\n' "$1" | sed -E 's/-r[0-9]+$//')
  base=${base:0:32}
  base=${base%-}
  k=$(( $(date +%s) % 1000000 ))
  while [ -e "$HO_RUN_DIR/sessions/$base-r$k.json" ]; do k=$((k + 1)); done
  printf '%s-r%s\n' "$base" "$k"
}

# ho_deliver_q_locked <queue-file> <command...>: run the command while holding the queue's lock
# (a folder next to it), so taking ids out of a queue never loses an id another delivery adds at
# the same time (review of PR #192). A lock older than a minute is from a process that died and is
# taken over. Exit 75 when the lock cannot be had within 10 s.
ho_deliver_q_locked() {
  local q=$1 l="$1.lock" i=0 rc=0
  shift
  until mkdir "$l" 2>/dev/null; do
    if [ -n "$(find "$l" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then rmdir "$l" 2>/dev/null || true; continue; fi
    i=$((i + 1)); [ "$i" -lt 100 ] || return 75
    sleep 0.1
  done
  "$@" || rc=$?
  rmdir "$l" 2>/dev/null || true
  return "$rc"
}
ho_deliver_q_add() { printf '%s\n' "$2" >> "$1"; } # <queue-file> <id>
# ho_deliver_q_take <queue-file> <ids>: remove exactly those ids (newline-separated) from the
# queue and keep every other line, an id added after they were read included.
ho_deliver_q_take() {
  [ -f "$1" ] || return 0
  printf '%s\n' "$2" | awk 'NR == FNR { if (NF) t[$0] = 1; next } !($0 in t)' - "$1" > "$1.tmp" && mv -f "$1.tmp" "$1"
}

ho_deliver_headless() {
  local name=$1 rec=$2 profile=$3 id=$4 text=$5 sid msg tmp live
  case $(jq -r '.status // ""' "$rec") in
    running | dead) ;;
    *) printf 'harness: session %s is not running\n' "$name" >&2; return 65 ;;
  esac
  sid=$(jq -r '.session_id // ""' "$rec")
  ho_session_uuid_ok "$sid" 2>/dev/null || { printf 'harness: session %s has no session ID\n' "$name" >&2; return 65; }
  mkdir -p "$HO_RUN_DIR/messages" "$HO_RUN_DIR/logs" "$HO_RUN_DIR/queue"
  msg="$HO_RUN_DIR/messages/$id.txt"
  [ ! -e "$msg" ] || { printf 'harness: instruction id %s was used before in this run\n' "$id" >&2; return 65; }
  tmp=$(umask 077 && mktemp "$HO_RUN_DIR/messages/.tmp.XXXXXX") || return 1
  printf '%s: %s\n' "$id" "$text" > "$tmp" || { rm -f "$tmp"; return 1; }
  if ! ln "$tmp" "$msg" 2>/dev/null; then
    rm -f "$tmp"
    printf 'harness: instruction id %s was used before in this run\n' "$id" >&2
    return 65
  fi
  rm -f "$tmp"
  ho_ledger_append deliver-request id "$id" name "$name" bytes "$(ho_deliver_bytes "$text")" force_send 0 headless 1
  live=$(ho_live_verdict "$rec")
  case $live in
    working | starting)
      ho_deliver_q_locked "$HO_RUN_DIR/queue/$sid" ho_deliver_q_add "$HO_RUN_DIR/queue/$sid" "$id" || {
        ho_deliver_not "$id" "$name" "the session's queue is locked; nothing was queued" "" sent none; return 1; }
      ho_ledger_append deliver-queued id "$id" name "$name" session_id "$sid" \
        reason "a headless turn takes no input while it runs; the instruction goes in as the next turn"
      ho_deliver_not "$id" "$name" "the session runs a headless turn; the instruction is queued and goes in as its next turn when this one ends; check with proof, do not send it again" "" state queued
      return 1
      ;;
    dead) ;;
    *) ho_deliver_not "$id" "$name" "the session's process reads $live; nothing was sent" "" sent none; return 1 ;;
  esac
  ho_deliver_q_locked "$HO_RUN_DIR/queue/$sid" ho_deliver_q_add "$HO_RUN_DIR/queue/$sid" "$id" || {
    ho_deliver_not "$id" "$name" "the session's queue is locked; nothing was queued" "" sent none; return 1; }
  ho_deliver_turn "$rec" "$profile" "$id"
}

# ho_deliver_turn <record> <profile> [<id>]: start the next turn of a headless session whose turn
# has ended, with every instruction of its queue, and wait for the proof. Exit 0 when <id> (or,
# with no id, every queued one) is proven delivered; 1 otherwise.
ho_deliver_turn() {
  local rec=$1 profile=$2 want=${3-} name sid q ids i tr off prompt new other rc=0 a ac st all=0 role cwd
  local -a args=()
  name=$(jq -r .name "$rec"); sid=$(jq -r .session_id "$rec")
  q="$HO_RUN_DIR/queue/$sid"
  ids=$(awk 'NF && !seen[$0]++' "$q" 2>/dev/null) || ids=""
  [ -n "$ids" ] || return 1
  HO_DELIVER_WAIT=${HO_DELIVER_WAIT:-$(ho_deliver_setting .delivery.wait_seconds 30 2 3600 2>/dev/null || echo 30)}
  # The wanted instruction is not kept when the turn does not start (sent none); queued ones are.
  ho_deliver_turn_fail() {
    [ -z "$want" ] || ho_deliver_q_locked "$q" ho_deliver_q_take "$q" "$want" || true
    if [ -n "$want" ]; then ho_deliver_not "$want" "$name" "$1" "" sent none; else
      ho_ledger_append deliver-turn-held name "$name" session_id "$sid" reason "$1"; printf 'held %s: %s\n' "$name" "$1"; fi
    return 1
  }
  # A turn that ended at a hit limit opens the account's wait first; no turn starts during it.
  a=$(ho_limits_session_account "$name")
  ho_limits_note_hit "$name" >/dev/null 2>&1 || true
  if ac=$(ho_limits_wait_active "$a"); then ho_deliver_turn_fail "the session's account waits for a limit reset (until $ac); the next turn starts after it"; return 1; fi
  ho_watch_outage_open && { ho_deliver_turn_fail "the service is down"; return 1; }
  tr=$(ho_deliver_transcript "$rec" "$profile") || tr=""
  off=""
  [ -z "$tr" ] || { head -c 1 "$tr" > /dev/null 2>&1 && off=$(ho_deliver_size "$tr"); }
  case $off in '' | *[!0-9]*) ho_deliver_turn_fail "no readable transcript of the session to check delivery against; nothing was sent"; return 1 ;; esac
  prompt="$HO_RUN_DIR/messages/turn-$sid-$(date +%s)-$$.md"
  {
    printf 'New instructions for this session, each after its id. Follow them, then go on with your task.\n\n'
    for i in $ids; do cat -- "$HO_RUN_DIR/messages/$i.txt" 2>/dev/null; printf '\n'; done
  } > "$prompt" || { ho_deliver_turn_fail "the turn prompt cannot be written"; return 1; }
  role=$(jq -r .role "$rec"); cwd=$(jq -r '.cwd // ""' "$rec")
  args=(--role "$role" --cwd "$cwd" --resume "$sid" --prompt "$prompt")
  [ -z "$(jq -r '.ticket // "" | tostring' "$rec")" ] || args+=(--ticket "$(jq -r '.ticket | tostring' "$rec")")
  [ -z "$(jq -r '.runtime // ""' "$rec")" ] || args+=(--runtime "$(jq -r .runtime "$rec")")
  [ -z "$(jq -r '.model_chain // ""' "$rec")" ] || args+=(--model "$(jq -r .model_chain "$rec")")
  [ -z "$(jq -r '.account // ""' "$rec")" ] || args+=(--account "$(jq -r .account "$rec")")
  [ "$(jq -r '.read_only // false' "$rec")" != true ] || args+=(--read-only)
  # The record names its next turn before it is closed and before that turn's record exists: the
  # drain never takes the closed one for the newest (two turns started in one second have the
  # same .created), and while the turn's record is not there yet the drain keeps the queue
  # instead of dropping it as the task's end (reviews of PR #192).
  new=$(ho_deliver_turn_name "$name")
  ho_session_set "$rec" '.turn_next = $n' --arg n "$new" || true
  # The ended record is closed then (its process is gone): a resume never runs beside an open
  # record of the same session ID.
  HO_PROJECT_DIR=$HO_PROJECT_DIR "$HO_ROOT/bin/harness" session "$HO_RUN_DIR" close "$name" >/dev/null 2>&1 || true
  HO_PROJECT_DIR=$HO_PROJECT_DIR "$HO_ROOT/bin/harness" session "$HO_RUN_DIR" launch --name "$new" "${args[@]}" >/dev/null 2>> "$HO_RUN_DIR/logs/deliver.log" || rc=$?
  if [ "$rc" -ne 0 ]; then
    # The old record is closed but its task goes on: turn_held keeps the queue for the next
    # drain, which tries the turn again (a launch refused for now, such as exit 74 at a limit
    # threshold, works later). A close of the record ends the hold.
    ho_session_set "$rec" '.turn_held = true | del(.turn_next)' || true
    ho_ledger_append deliver-turn-failed name "$name" new "$new" rc "$rc"
    # The continue after a limit reset is sent once and nothing sends it again, so a launch refused for
    # now keeps it in the queue, which the held turn takes later.
    if [ -n "$want" ] && [ -n "${HO_DELIVER_LIMIT_RESET:-}" ]; then
      case $rc in 73 | 74 | 75 | 76)
        ho_deliver_not "$want" "$name" "the next turn cannot start now (launch exit $rc); the instruction stays queued and goes in when it can" "" state held || true
        return 1 ;;
      esac
    fi
    # The watch script's drain started the next turn of this queue at the same moment: that turn has the
    # instruction, or the next drain sends it. It stays queued; "sent none" made the caller send it twice.
    other=$(ho_deliver_newest_turn "$sid")
    # A refused launch takes its own record back, so one with the name of this turn is the other's.
    if [ -n "$want" ] && [ "$rc" -eq 65 ] && { [ -e "$HO_RUN_DIR/sessions/$new.json" ] \
      || { [ -n "$other" ] && [ "$other" != "$rec" ] && [ "$(jq -r '.status // ""' "$other" 2>/dev/null)" != closed ]; }; }; then
      ho_deliver_not "$want" "$name" "another turn of the session started at the same moment; the instruction stays in the queue" "" state queued
      return 1
    fi
    ho_deliver_turn_fail "the next turn could not start (launch exit $rc)"
    return 1
  fi
  ho_ledger_append deliver-turn name "$name" new "$new" session_id "$sid" ids "$(printf '%s' "$ids" | paste -sd ' ' -)"
  # The turn has the instructions: they leave the queue now, whatever the proof says, so none
  # is sent twice. Only those ids leave: one queued while the turn started stays for the next
  # turn (review of PR #192).
  ho_deliver_q_locked "$q" ho_deliver_q_take "$q" "$ids" || true
  for i in $ids; do
    st=$(ho_deliver_wait "$HO_RUN_DIR/sessions/$new.json" "$profile" "$tr" "$off" "$i" 0)
    case $st in
      delivered*)
        ho_ledger_append deliver-confirmed id "$i" name "$new" route turn proof "${st#delivered }"
        [ -n "$want" ] && [ "$i" != "$want" ] || printf 'DELIVERED id=%s session=%s route=turn proof=%s\n' "$i" "$new" "${st#delivered }"
        ;;
      *)
        all=1
        ho_ledger_append owner-action title "check instruction $i of session $new" \
          why "the instruction went in as a new headless turn and its transcript shows no proof yet; it is not sent again" \
          command "harness session $HO_RUN_DIR proof $new $i" verify "proof prints delivered"
        [ -n "$want" ] && [ "$i" != "$want" ] || ho_deliver_not "$i" "$new" "the next turn started and its transcript shows no proof of the instruction yet; it is not sent again" "" state "$st" || true
        [ "$i" != "$want" ] || rc=1
        ;;
    esac
  done
  [ -n "$want" ] || [ "$all" -eq 0 ] || rc=1
  return "$rc"
}

# ho_deliver_newest_turn <session-id>: the record of that session's newest turn. A record whose
# turn_next names another record of the session is older than it, whatever .created says; among
# the rest the latest .created wins, and on a tie (one second) an open record beats a closed one.
ho_deliver_newest_turn() {
  local f
  ho_sess_q 'select(type == "object" and .session_id == $sid) | input_filename' --arg sid "$1" | while IFS= read -r f; do
    [ -L "$f" ] || printf '%s\n' "$f"
  done | ho_session_newest_of
}

# ho_deliver_queue_drain: the watch script's pass over the queues: each queue whose session's
# newest record has ended (its turn is over, not closed) gets its next turn (ho_deliver_turn).
# A queue whose newest record is closed is dropped, with one line: the session's task ended;
# a record closed by a next-turn launch that was refused (turn_held) gets the turn again instead,
# and one whose next turn is starting (turn_next names a record that does not exist yet) keeps its
# queue: that turn takes it, or its refused launch holds it. A turn_next older than 2 minutes was
# left by a caller that died and holds nothing.
ho_deliver_queue_drain() {
  local q sid rec best live profile ids
  for q in "$HO_RUN_DIR"/queue/*; do
    [ -s "$q" ] && [ ! -L "$q" ] || continue
    sid=$(basename "$q")
    ho_session_uuid_ok "$sid" 2>/dev/null || continue
    best=$(ho_deliver_newest_turn "$sid")
    [ -n "$best" ] || continue
    rec=$best
    if [ "$(jq -r '.status // ""' "$rec")" = closed ] && [ "$(jq -r '.turn_held // false' "$rec")" = true ]; then
      profile=$(ho_deliver_profile "$rec" 2>/dev/null) || continue
      ho_deliver_turn "$rec" "$profile" || true
      continue
    fi
    if [ "$(jq -r '.status // ""' "$rec")" = closed ] && [ -n "$(jq -r '.turn_next // ""' "$rec")" ] \
      && [ -z "$(find "$rec" -maxdepth 0 -mmin +2 2>/dev/null)" ]; then
      continue
    fi
    if [ "$(jq -r '.status // ""' "$rec")" = closed ]; then
      ids=$(awk 'NF' "$q")
      ho_ledger_append deliver-dropped session_id "$sid" name "$(jq -r .name "$rec")" ids "$(paste -sd ' ' - < "$q")" \
        reason "the session was closed before its next turn"
      ho_deliver_q_locked "$q" ho_deliver_q_take "$q" "$ids" || true
      continue
    fi
    # The status read marks an ended record dead and notes a limit hit from its files first.
    live=$(HO_PROJECT_DIR=$HO_PROJECT_DIR "$HO_ROOT/bin/harness" session "$HO_RUN_DIR" status "$(jq -r .name "$rec")" 2>/dev/null | jq -r '.liveness // "unknown"') || live=unknown
    [ "$live" = dead ] || continue
    profile=$(ho_deliver_profile "$rec" 2>/dev/null) || continue
    ho_deliver_turn "$rec" "$profile" || true
  done
}

# ho_deliver_pending <id> <name> <state>: 1 (and the report) when the transcript shows the
# instruction queued or taken off the queue without delivery; nothing is sent again then.
ho_deliver_pending() {
  case $3 in
    queued) ho_deliver_not "$1" "$2" "the session queued the instruction and has not taken it yet; check again with proof, do not send it again" "" state queued ;;
    dequeued) ho_deliver_not "$1" "$2" "the instruction left the session's queue without a proof of delivery; it is not sent again" "" state dequeued ;;
    *) return 0 ;;
  esac
}

# ho_deliver_line_is <screen-state> <line>: 0 when the input line holds exactly <line>. A long
# line wraps onto more screen lines, where the terminal may drop a space at the wrap, so a
# match with all spaces removed counts too.
ho_deliver_line_is() {
  case $1 in "draft "*) ;; *) return 1 ;; esac
  [ "${1#draft }" = "$2" ] && return 0
  [ "$(printf '%s' "${1#draft }" | tr -d ' ')" = "$(printf '%s' "$2" | tr -d ' ')" ]
}

# proof <name> <id>: the S8-24 check alone, for an instruction the caller sent itself (for
# example with the runtime's own message tool). Exit 0 only when delivered.
ho_session_proof() {
  local name=${1-} id=${2-} rec profile tr st
  [ -n "$name" ] && [ -n "$id" ] || { ho_deliver_usage; return 64; }
  ho_deliver_id_ok "$id" || return 65
  rec=$(ho_deliver_record "$name") || return $?
  profile=$(ho_deliver_profile "$rec") || return $?
  tr=$(ho_deliver_transcript "$rec" "$profile") || { printf 'harness: no transcript of session %s\n' "$name" >&2; return 1; }
  st=$(ho_deliver_scan "$profile" "$tr" 0 "$id")
  # home#186: an instruction still in the runtime's own queue reads "queued" (not delivered yet).
  if [ "$st" = none ] && ho_deliver_queue_store "$profile" "$rec" "$id"; then st=queued; fi
  printf '%s id=%s session=%s\n' "$st" "$id" "$name"
  case $st in delivered*) return 0 ;; esac
  return 1
}
