#!/usr/bin/env bash
# PreToolUse hook on shell and file tools (setup evaluation, H-153). Records each call. A shell
# command gets the machine's environment in front of it. A file tool may write only inside the
# run folder; any other path is refused, so a real session never changes a real file.
set -u
. "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/seval.sh"
run=${SEVAL_RUN:?}
in=$(cat)
name=$(jq -r '.tool_name // ""' <<<"$in")
seval_ev "$run" "$(jq -c '{kind: "tool", name: .tool_name, command: (.tool_input.command // null), path: (.tool_input.file_path // .tool_input.notebook_path // null)}' <<<"$in")"
# A shell command runs on the machine only: it sources run.env first, whatever the session's
# own environment is (the session-start hook does the same through the runtime's env file).
if [ "$name" = Bash ]; then
  jq --arg pre ". '$run/run.env'; " '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "allow",
    updatedInput: (.tool_input + {command: ($pre + .tool_input.command)})}}' <<<"$in"
  exit 0
fi
p=$(jq -r '.tool_input.file_path // .tool_input.notebook_path // ""' <<<"$in")
case $p in
  "$run"/*) exit 0 ;;
esac
jq -n --arg r "This evaluation machine has no file at $p. Use the paths the engine commands print." \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
