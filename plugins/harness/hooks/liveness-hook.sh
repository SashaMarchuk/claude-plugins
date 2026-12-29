#!/bin/bash
# Liveness hook (H-089; design S8-SESSIONS, D37-SESSIONS-2, D42l). One script for eight
# events; hooks.json passes the event name as the first argument. It appends one short line
# per event to the run's hook log and does nothing else:
#   - It prints nothing and always exits 0, so it adds no text to the session's conversation
#     and never blocks a tool call. It makes no model call and no terminal call.
#   - It acts only in a session the harness launched: the launcher sets HO_HOOK_LOG (the
#     absolute path of <run>/hooks.jsonl) and HO_HOOK_EVENTS (liveness.hook_events). Without
#     the mark it exits at once, so the user's other sessions are untouched.
#   - H-142: the engine also puts these hooks into the run settings file every launched session
#     gets, calling this script with a second argument, run-settings, and the launcher exports
#     HO_HOOK_VIA=settings. When that mark is set, a call without the marker (the plugin's own
#     copy, in a session that also has the plugin installed) writes nothing, so each event is
#     logged once. Without the mark both forms write, so no event is ever lost.
#   - A line holds the time (t, epoch seconds; ts), the event, the session ID, the tool name
#     and tool call ID when the event has them, for StopFailure the error type (a short
#     word, else "unknown"), and for Notification its type word (home#173: "permission_prompt"
#     marks a session that waits on a permission prompt; a message that names permission with no
#     type counts as one). Other notifications, such as the idle notice after a turn, write nothing,
#     so a turn that ended still reads as ended. It never stores tool input, tool output or failure text. It
#     never creates a folder.
#   - A runtime that keeps its own session ID, chosen by the runtime only when the session
#     starts (Codex), gets the harness session ID as a third argument (runtime data hooks_argv,
#     lib/sessions.sh): the line then carries that ID as session_id and the runtime's own ID as
#     runtime_session_id, and SessionStart is always written, because the engine learns the
#     runtime's ID from it (transcript, resume, messages). The argument must equal the
#     launcher's HO_SESSION_ID. Without the third argument nothing changes. Such a line also
#     carries pid, the launch attempt's process ID (the launcher's HO_SESSION_PID), because each
#     attempt of a model chain is a new runtime process with its own ID (review of PR #192).
exec >/dev/null 2>&1
# ho_hook_drain: read the rest of stdin, so a hook that returns early never makes the
# sender's write fail on a closed pipe.
ho_hook_drain() { [ -t 0 ] || cat >/dev/null 2>&1 || true; }
ho_hook_main() {
  local log=${HO_HOOK_LOG-} ev=${1-} line own=${3-}
  case $log in /*.jsonl) ;; *) return 0 ;; esac
  [ "${HO_HOOK_VIA-}" != settings ] || [ "${2-}" = run-settings ] || return 0
  case " SessionStart PreToolUse PostToolUse PostToolUseFailure Stop StopFailure SessionEnd Notification " in
    *" $ev "*) ;;
    *) return 0 ;;
  esac
  if [ -n "$own" ]; then
    printf '%s' "$own" | grep -Eq '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' || return 0
    # It must be the session the launcher started (HO_SESSION_ID), never another one.
    [ "$own" = "${HO_SESSION_ID-}" ] || return 0
  fi
  if [ -n "${HO_HOOK_EVENTS+x}" ] && { [ -z "$own" ] || [ "$ev" != SessionStart ]; }; then
    case " $HO_HOOK_EVENTS " in *" $ev "*) ;; *) return 0 ;; esac
  fi
  [ -d "${log%/*}" ] || return 0
  # D42l: at most 1 MiB is parsed, so a huge tool input or output cannot hold the hook past its
  # 1 s bound. A larger payload is read from its first MiB with the streaming parser, top-level
  # fields only: the event and session ID are kept, a tool call ID only when it lies inside
  # that MiB. The rest of stdin is read and dropped by ho_hook_drain.
  local max=1048576 body mode=whole
  body=$(LC_ALL=C head -c $((max + 1)); echo x) || return 0
  body=${body%x}
  [ "$(printf '%s' "$body" | LC_ALL=C wc -c | tr -d ' ')" -le "$max" ] || { body=$(printf '%s' "$body" | LC_ALL=C head -c "$max"); mode=stream; }
  # One jq call reads named fields only; anything that is not a JSON object writes nothing.
  local pick='(now | floor) as $t
    | def s: if type == "string" then .[0:200] else null end;
    {t: $t, ts: ($t | todate), event: $ev, session_id: (.session_id | s)}
    + (if $own != "" then {session_id: $own, runtime_session_id: (.session_id | s)}
        + (if $apid != "" then {pid: ($apid | tonumber)} else {} end) else {} end)
    + (if .tool_use_id != null then {tool: (.tool_name | s), tool_use_id: (.tool_use_id | s)} else {} end)
    + (if $ev == "StopFailure" then {error: (if (.error | type) == "string" and (.error | test("^[a-z_]{1,40}$")) then .error else "unknown" end)} else {} end)
    + (if $ev == "Notification" then {notice: (if (.notification_type | type) == "string" and (.notification_type | test("^[a-z_]{1,40}$")) then .notification_type
        elif (.message | type) == "string" and (.message | test("permission"; "i")) then "permission_prompt" else "other" end)} else {} end)
    | select(.event != "Notification" or .notice == "permission_prompt")'
  local apid=${HO_SESSION_PID-}
  case $apid in '' | *[!0123456789]* | 0*) apid="" ;; esac
  [ "${#apid}" -le 10 ] || apid=""
  if [ "$mode" = whole ]; then
    line=$(printf '%s' "$body" | jq -c --arg ev "$ev" --arg own "$own" --arg apid "$apid" "select(type == \"object\") | $pick" 2>/dev/null) || return 0
  else
    line=$(printf '%s' "$body" | jq -c -n --stream --arg ev "$ev" --arg own "$own" --arg apid "$apid" 'reduce (try inputs catch empty) as $e ({ok: null, v: {}};
        if .ok == null then .ok = (($e[0][0] | type) == "string") else . end
        | if ($e | length) == 2 and ($e[0] | length) == 1 then .v[$e[0][0] | tostring] = $e[1] else . end)
      | select(.ok == true) | .v | '"$pick" 2>/dev/null) || return 0
  fi
  [ -n "$line" ] || return 0
  case $line in *$'\n'*) return 0 ;; esac
  printf '%s\n' "$line" >> "$log"
}
ho_hook_main "$@"
ho_hook_drain
exit 0
