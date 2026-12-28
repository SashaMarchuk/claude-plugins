: "${HO_TESTS_DIR:?start this file with tests/run.sh t_session_scan.sh}"
# claude-plugins#240 (home#401, findings 14, 16, 19 and 27 of the Codex run of 26.12): a run keeps
# the record of every session it had. The engine's passes start no process per closed record, so a
# long run does not get slower with its age. Counted, never timed: a jq on PATH that logs each start.
# shellcheck source=sessions-setup.sh
. "$HO_TESTS_DIR/sessions-setup.sh"
export HO_TICKETS_DIR="$proj/.harness/tickets"
printf '## Outcome\nWork.\n## Scope\nAll.\n## Acceptance criteria\nDone.\n' > "$base/body.md"
t=$("$h" tickets add "Long run" "$base/body.md" | sed -n "s/.*created ticket \([0-9]*\).*/\1/p")
"$h" tickets claim "$t" > /dev/null
launch live1 --ticket "$t" > /dev/null
rid=$(jq -r .run "$run/sessions/live1.json")

# closed <from> <to>: that many closed worker records of the ticket, older than the live one.
closed() {
  local i
  for i in $(seq "$1" "$2"); do
    jq -c --arg n "c$i" --arg s "$(printf '00000000-0000-4000-8000-%012d' "$i")" \
      '.name = $n | .session_id = $s | .status = "closed" | .closed_reason = "process-gone" | .pid = null | .handle = null | .created = "2026-01-01T00:00:00Z"' \
      "$run/sessions/live1.json" > "$run/sessions/c$i.json"
  done
}
real_jq=$(command -v jq)
mkdir -p "$base/count"
printf '#!/bin/bash\nprintf x >> "%s/starts"\nexec "%s" "$@"\n' "$base" "$real_jq" > "$base/count/jq"
chmod +x "$base/count/jq"
# starts <verb...>: how many times that engine call starts jq.
starts() { : > "$base/starts"; PATH="$base/count:$PATH" "$h" "$@" > "$base/out" 2>/dev/null || true; wc -c < "$base/starts" | tr -d ' '; }

calls() {
  printf 'status %s\n' "$(starts session "$run" status)"
  printf 'role %s\n' "$(starts session "$run" status --role worker)"
  printf 'all %s\n' "$(starts session "$run" status --all)"
  printf 'list %s\n' "$(starts session "$run" list)"
  printf 'limits %s\n' "$(starts limits "$run" status)"
  printf 'recover %s\n' "$(starts recover "$run" tick)"
  printf 'reopen %s\n' "$(starts recover "$run" reopen)"
  printf 'lifecycle %s\n' "$(starts lifecycle "$run" check)"
  printf 'watch %s\n' "$(starts watch "$run" cycle)"
}
closed 1 5
calls > "$base/few"
closed 6 65
calls > "$base/many"
for v in status role all list limits recover reopen lifecycle watch; do
  a=$(sed -n "s/^$v //p" "$base/few") b=$(sed -n "s/^$v //p" "$base/many")
  if [ "$a" -gt 0 ] && [ $((b - a)) -lt 20 ]; then ok "#240: $v starts no process per closed record"
  else bad "#240: $v starts no process per closed record" "60 more closed records: $a -> $b starts of jq"; fi
done

# What the calls answer.
assert_eq "#240: status without a name lists the sessions that are not closed" live1 "$("$h" session "$run" status | jq -r .name)"
assert_eq "#240: status --all lists the closed ones too" 66 "$("$h" session "$run" status --all | wc -l | tr -d ' ')"
assert_eq "#240: a closed one reads closed there" closed "$("$h" session "$run" status --all | jq -r 'select(.name == "c7") | .liveness')"
assert_eq "#240: a closed session is still read by its name" closed "$("$h" session "$run" status c7 | jq -r .liveness)"
assert_exit "#240: an unknown option is a usage error" 64 "$h" session "$run" status --closed
assert_exit "#240: a role with no session is not found" 66 "$h" session "$run" status --role orchestrator

# The newest orchestrator, whatever a restart named it (finding 27).
for o in "orchestrator closed 2026-01-01T00:00:00Z" "orchestrator-r9 running 2026-01-02T00:00:00Z"; do
  set -- $o
  jq -c --arg n "$1" --arg st "$2" --arg c "$3" '.name = $n | .role = "orchestrator" | .status = $st | .created = $c | .ticket = null' \
    "$run/sessions/live1.json" > "$run/sessions/$1.json"
done
assert_eq "#240: --role gives the newest orchestrator under its new name" orchestrator-r9 "$("$h" session "$run" status --role orchestrator | jq -r .name)"
assert_contains "#240: the watcher asks by role" "$(cat "$HO_PLUGIN_ROOT/prompts/watcher.md")" 'status --role orchestrator'
rm -f "$run/sessions/orchestrator.json" "$run/sessions/orchestrator-r9.json"

# One record that cannot be parsed hides no other: neither before nor after it in the order.
printf '{"name": "c30", "status": "clo' > "$run/sessions/c30.json"
assert_eq "#240: a broken record does not hide the live session" live1 "$("$h" session "$run" status | jq -r 'select(.liveness == "working") | .name')"
assert_eq "#240: the broken record itself reads unknown" unknown "$("$h" session "$run" status | jq -r 'select(.name == "c30") | .liveness')"
assert_eq "#240: nor the other closed ones" 64 "$("$h" session "$run" status --all | jq -r 'select(.liveness == "closed") | .name' | wc -l | tr -d ' ')"
rm -f "$run/sessions/c30.json"

# The hook log: a call that has no end line yet is open, whatever its place in a long log.
sid=$(jq -r .session_id "$run/sessions/live1.json")
now=$(date +%s)
jq -nc --arg s "$sid" --argjson t "$now" '
  def l($e; $id): {t: $t, ts: "x", event: $e, session_id: $s, tool: "Bash", tool_use_id: $id};
  l("PreToolUse"; "before-stop"), {t: $t, ts: "x", event: "Stop", session_id: $s},
  l("PreToolUse"; "open-1"), (range(300) | l("PreToolUse"; "d\(.)"), l("PostToolUse"; "d\(.)")),
  l("PreToolUse"; "again"), l("PostToolUse"; "again"), l("PreToolUse"; "again"), l("PostToolUseFailure"; "open-2"), l("PreToolUse"; "open-2")' > "$run/hooks.jsonl"
assert_eq "#240: open calls are those with no later end line, after the last end of a turn" "again open-1 open-2" \
  "$("$h" session "$run" status live1 | jq -r '[.hooks.open_tools[].tool_use_id] | sort | join(" ")')"
# The list keeps its answer with one read of all records: order, an empty field, a broken record.
printf 'not json\n' > "$run/sessions/c9x.json"
lst=$("$h" session "$run" list)
assert_eq "#293: the list names every record, in the order of the files" "$(for f in "$run"/sessions/*.json; do basename "$f" .json; done)" "$(printf '%s\n' "$lst" | sed 1d | cut -f1)"
assert_eq "#293: a record that cannot be read is listed as such" "c9x	-	unreadable" "$(printf '%s\n' "$lst" | grep '^c9x	')"
assert_eq "#293: a closed record keeps its fields" "c1	worker	closed	-	00000000-0000-4000-8000-000000000001	-" "$(printf '%s\n' "$lst" | grep '^c1	')"
assert_eq "#293: a running one shows its live process" "live1	worker	running	$(rec live1 .pid)	$(rec live1 .session_id)	$(rec live1 .handle)" "$(printf '%s\n' "$lst" | grep '^live1	')"
