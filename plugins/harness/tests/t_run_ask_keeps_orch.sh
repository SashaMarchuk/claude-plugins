: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_ask_keeps_orch.sh}"
# claude-plugins#310: the engine asks a person for a limit (#261) inside the orchestrator's tick, so
# the question is recorded for the orchestrator. In the Codex run each later tick then tried to close
# it. The orchestrator and the watcher go on after a question; a worker that asked is still closed.
RUN_STEPS='["plan","execute"]'
. "$HO_TESTS_DIR/run-setup.sh"
o=$(orch_name)
w=$(rec "$t" .session)
# A run from before 1.0.15 may still hold a context watcher (home#477).
wn=watcher
"$h" session "$run" launch --role watcher --name watcher --cwd "$proj" --prompt "$base/body.md" >/dev/null 2>&1
printf '1. Which one?\n' > "$base/q.md"
# ask <session> <role>: as inside that session, where the launcher exports these variables.
ask() { # each about a ticket of its own, so that no limit of question rounds comes in
  local id
  id=$(cd "$proj" && "$h" tickets add "Question of $2" "$base/body.md" blocked 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
  (cd "$proj" && HO_RUN_DIR=$run HO_SESSION_NAME=$1 HO_SESSION_ID=$(sid_of "$1") HO_SESSION_ROLE=$2 "$h" tickets ask "$id" "$base/q.md") >/dev/null 2>"$base/ask.err" || cat "$base/ask.err"
}
n() { jq -c --arg s "$1" --arg k "$2" 'select(.kind == $k and .session == $s)' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
closes() { jq -c --arg s "$1" 'select((.kind | startswith("session-close")) and ((.name // .session) == $s))' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
ask "$o" orchestrator; ask "$wn" watcher; ask "$w" worker
assert_eq "setup: one question is recorded for each session" "1 1 1" "$(n "$o" question) $(n "$wn" question) $(n "$w" question)"
out=$(tick; tick)
assert_eq "#310: no tick tries to close the orchestrator" "0 0 0" "$(n "$o" question-closed) $(n "$o" question-close-failed) $(closes "$o")"
assert_eq "#310: its record stays open, and the watcher's too" "running running" "$(jq -r .status "$run/sessions/$o.json") $(jq -r .status "$run/sessions/$wn.json")"
assert_contains "#310: a worker that asked is closed" "$out" "closed $w"
