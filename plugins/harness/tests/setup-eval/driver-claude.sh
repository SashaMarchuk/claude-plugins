#!/usr/bin/env bash
# Setup evaluation (H-153): the real driver. It runs the first setup, /harness:config, once in a
# real Claude Code session on the throwaway machine of one run folder.
# usage: driver-claude.sh <run folder>
#
# run.sh starts it confined (sandbox-exec, the run folder's sandbox.sb): the session and every
# command it runs can write files only inside the run folder. Run directly, unconfined, it
# refuses (exit 69). So the session has its own HOME, config folder and TMPDIR inside the run
# folder (session/, tmp/), never the person's account folder, and it signs in with a credential
# from the caller's environment: CLAUDE_CODE_OAUTH_TOKEN (from "claude setup-token") or
# ANTHROPIC_API_KEY; with neither it refuses (exit 69). SEVAL_CLAUDE is the absolute path of the
# real claude (default: the claude on PATH). The session loads no user or project settings, no
# MCP server and no installed plugin: only the plugin under test (--plugin-dir) and the
# evaluation's hooks (--settings). Every command the session runs sources the machine's run.env
# first, so it sees the throwaway HOME, PATH and runtime folders only. The question tool is
# answered by the hook (ask.sh), never by a person.
# SEVAL_MODEL picks the model (default: the account's default). SEVAL_SESSION_LIMIT is the time
# limit in seconds (default 1200); a session that runs longer is stopped by its PID.
set -euo pipefail
run=$(cd -P "${1:?usage: driver-claude.sh <run folder>}" && pwd)
plugin=$(cat "$run/plugin.path")
claude=${SEVAL_CLAUDE:-$(command -v claude || true)}
case $claude in /*) ;; *) echo "setup-eval: set SEVAL_CLAUDE to the absolute path of the real claude" >&2; exit 69 ;; esac
# Confined means a write next to the run folder is refused.
probe=$(dirname "$run")/.seval-confined.$$
if ( : > "$probe" ) 2>/dev/null; then
  rm -f "$probe"
  echo "setup-eval: the driver must run confined to its run folder; start it through run.sh" >&2
  exit 69
fi
[ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}${ANTHROPIC_API_KEY:-}" ] ||
  { echo "setup-eval: set CLAUDE_CODE_OAUTH_TOKEN (claude setup-token) or ANTHROPIC_API_KEY: the session cannot use your account folder" >&2; exit 69; }
limit=${SEVAL_SESSION_LIMIT:-1200}
rec=$run/rec
mkdir -p "$run/session/home" "$run/session/config"
# Its temp files too: TMPDIR, the runtime's own temp folder, zsh's here-documents.
export HOME=$run/session/home CLAUDE_CONFIG_DIR=$run/session/config TMPDIR=$run/tmp
export CLAUDE_CODE_TMPDIR=$run/tmp TMPPREFIX=$run/tmp/zsh
"$claude" --version > "$rec/runtime.txt" 2>&1 || true
model=()
[ -z "${SEVAL_MODEL:-}" ] || model=(--model "$SEVAL_MODEL")
# One user message, then the input ends; the session ends when its turn is done.
jq -nc '{type: "user", message: {role: "user", content: "/harness:config"}}' > "$run/tmp/input.jsonl"
cd "$run/repo"
"$claude" -p --input-format stream-json --output-format stream-json --verbose \
  --permission-prompt-tool stdio --permission-mode bypassPermissions \
  --setting-sources "" --strict-mcp-config --plugin-dir "$plugin" --settings "$run/settings.json" \
  ${model[@]+"${model[@]}"} < "$run/tmp/input.jsonl" > "$rec/session.jsonl" 2> "$rec/session.err" &
pid=$!
i=0
while kill -0 "$pid" 2>/dev/null && [ "$i" -lt $((limit * 2)) ]; do sleep 0.5; i=$((i + 1)); done
rc=0
if kill -0 "$pid" 2>/dev/null; then
  kill "$pid" 2>/dev/null || true
  echo "setup-eval: the session ran longer than $limit s and was stopped" >> "$rec/session.err"
  rc=124
fi
wait "$pid" 2>/dev/null || { r=$?; [ "$rc" -ne 0 ] || rc=$r; }
# What the session said, for the record.
jq -r 'select(.type == "assistant") | .message.content[]? | select(.type == "text") | .text' "$rec/session.jsonl" >> "$rec/output.txt" 2>/dev/null || true
jq -r 'select(.type == "result") | "result: \(.subtype) turns=\(.num_turns // "?") cost_usd=\(.total_cost_usd // "?")"' "$rec/session.jsonl" > "$rec/session.result" 2>/dev/null || true
exit "$rc"
