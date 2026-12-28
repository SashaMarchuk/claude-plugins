: "${HO_TESTS_DIR:?start this file with tests/run.sh t_status_newest_run.sh}"
# Night finding 20 (home#346): a bare "run status" reads the newest run of the project, ended or
# not. An older run that a hard stop left unfinished is not shown in its place; one line names it
# and the command that reads it.
h="$HO_PLUGIN_ROOT/bin/harness"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
proj="$PWD/proj"
mkdir -p "$proj/.harness" "$PWD/user"
git -C "$proj" init -q -b main
printf '.harness/\n' >> "$proj/.git/info/exclude"
printf 'base\n' > "$proj/README.txt"
git -C "$proj" add README.txt && git -C "$proj" commit -qm base
export HO_PROJECT_DIR="$proj" HO_USER_DIR="$PWD/user" HO_TICKETS_SOURCE=local HO_TICKETS_DIR="$proj/.harness/tickets"
printf '%s\n' '{"schemaVersion":2}' > "$PWD/user/config.json"
printf '%s\n' '{"schemaVersion":2,"flow":{"use":"basic"},"requirements":{"format":"none"}}' > "$proj/.harness/config.json"
select_config "$proj"
"$h" run new >/dev/null
"$h" run new >/dev/null
old="$proj/.harness/runs/$(ls "$proj/.harness/runs" | sort | head -n 1)"
new="$proj/.harness/runs/$(ls "$proj/.harness/runs" | sort | tail -n 1)"
status() { HO_SESSION_NAME= "$h" run status "$@" 2>/dev/null; }

# The newer run has not ended yet: a bare status reads it and names no other run.
out=$(status)
assert_eq "Night finding 20: a bare status reads the newest unfinished run" "run $(basename "$new") ($new)" "$(printf '%s\n' "$out" | head -n 1)"
assert_eq "Night finding 20: no older-run line when the newest run is the unfinished one" "" "$(printf '%s\n' "$out" | grep 'older run' || true)"

# The newer run ends by itself (a soft stop); the older one stays unfinished (a hard stop).
printf '{"ts":"2026-12-20T01:02:56Z","run":"%s","kind":"run-end","reason":"stop","actor":"orchestrator:orchestrator"}\n' "$(basename "$new")" >> "$new/ledger.jsonl"
out=$(status)
assert_eq "Night finding 20: a bare status reads the newest run once it ended, not an older unfinished one" \
  "run $(basename "$new") ($new)" "$(printf '%s\n' "$out" | head -n 1)"
assert_contains "Night finding 20: the ended newest run reads ended" "$out" "state: ended"
assert_contains "Night finding 20: one line names the older unfinished run and the command that reads it" "$out" \
  "an older run has not ended: $(basename "$old") (read it: harness run status $old)"
assert_eq "Night finding 20: the older run is named once" 1 "$(printf '%s\n' "$out" | grep -c 'older run has not ended')"

# A run folder given by the person is read as before, with no line about another run.
out=$(status "$old")
assert_eq "Night finding 20: status of a given run reads that run" "run $(basename "$old") ($old)" "$(printf '%s\n' "$out" | head -n 1)"
assert_eq "Night finding 20: status of a given run names no other run" "" "$(printf '%s\n' "$out" | grep 'older run' || true)"
