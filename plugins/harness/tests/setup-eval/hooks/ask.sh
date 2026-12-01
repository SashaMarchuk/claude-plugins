#!/usr/bin/env bash
# PreToolUse hook on the question tool (setup evaluation, H-153). Records every question with
# its options and the machine's digest at the moment it is asked, then answers as the simulated
# person: the first option of each question, which the setup offers as the recommended one.
# The answer goes back as the hook's reason, so no dialog is shown and nothing waits.
set -u
. "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/seval.sh"
run=${SEVAL_RUN:?}
in=$(cat)
d=$(seval_digest "$run")
n=$(grep -c '"kind":"question"' "$run/rec/events.jsonl" 2>/dev/null || true)
answers=""
while IFS= read -r q; do
  n=$((n + 1))
  a=$(jq -r '(.options // [])[0].label // "yes"' <<<"$q")
  seval_ev "$run" "$(jq -c --argjson n "$n" --arg d "$d" --arg a "$a" \
    '{kind: "question", n: $n, header: (.header // ""), question: (.question // ""), options: [(.options // [])[].label], first_detail: (((.options // [])[0] // {}) | ((.label // "") + " " + (.description // ""))), answer: $a, digest: $d}' <<<"$q")"
  printf 'Q: %s\n' "$(jq -r '.question // ""' <<<"$q")" >> "$run/rec/output.txt"
  answers="${answers}\"$(jq -r '.question // ""' <<<"$q")\" = \"$a\". "
done < <(jq -c '.tool_input.questions[]?' <<<"$in")
jq -n --arg r "The person answered: ${answers}Go on with these answers." \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
