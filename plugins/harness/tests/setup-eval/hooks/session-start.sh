#!/usr/bin/env bash
# SessionStart hook of a real setup session (setup evaluation, H-153): every command the
# session runs first sources the machine's run.env, so it sees the throwaway machine only.
set -u
cat > /dev/null
run=${SEVAL_RUN:?}
printf '{"kind":"session-start"}\n' >> "$run/rec/events.jsonl"
[ -z "${CLAUDE_ENV_FILE:-}" ] || printf '. %s\n' "'$run/run.env'" >> "$CLAUDE_ENV_FILE"
exit 0
