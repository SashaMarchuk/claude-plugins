: "${HO_TESTS_DIR:?start this file with tests/run.sh t_flow_run_rules.sh}"
# home#401 (finding 11 of the Codex run of 26.12): rules that only the person who runs the harness
# knows reach every worker and validator prompt, from run-rules.md in the user folder.
h="$HO_PLUGIN_ROOT/bin/harness"
base=$(cd -P "$PWD" && pwd)
proj="$base/proj"
user="$base/user"
mkdir -p "$proj/.harness" "$user"
git -C "$proj" init -q -b main
printf '%s\n' '{"schemaVersion":2}' > "$user/config.json"
export HO_USER_DIR="$user" HO_PROJECT_DIR="$proj"
printf '%s\n' '{"schemaVersion":2}' > "$proj/.harness/config.json"; select_config "$proj"
printf 'ticket body\n' | "$h" tickets fence 7 > "$base/ticket.txt"
printf 'none\n' | "$h" tickets fence 7 > "$base/people.txt"
render() { # <role> [args]: the prompt; its exit code in $base/rc
  local r=$1 c=0; shift
  "$h" flow render basic "$r" "$@" --set RUN_ID r --set TICKET_ID 7 --file TICKET_TEXT "$base/ticket.txt" --file PERSON_COMMENTS "$base/people.txt" \
    --set BRANCH b --set BASE m --set WORKDIR /w --set STEP_RESULT_FILE /r --set VERDICT_FILE /v --set LANE t1 --set SHA 0123abc 2>&1 || c=$?
  echo "$c" > "$base/rc"
}
f="$user/run-rules.md"

plain=$(render worker --step plan)
assert_eq "finding 11: without the file the prompt renders" 0 "$(cat "$base/rc")"
assert_eq "finding 11: and has no section for it" 0 "$(printf '%s\n' "$plain" | grep -c 'Rules of this machine' || true)"

printf 'Never touch Docker on this Mac. Keep @TOKENS@ and $(this) as written.\n' > "$f"
for role in "worker --step plan" "validator"; do
  # shellcheck disable=SC2086
  p=$(render $role)
  assert_eq "finding 11: ${role%% *}: the prompt renders with the rules" 0 "$(cat "$base/rc")"
  assert_contains "finding 11: ${role%% *}: the section is there" "$p" "## Rules of this machine"
  assert_contains "finding 11: ${role%% *}: the text comes through as written" "$p" 'Never touch Docker on this Mac. Keep @TOKENS@ and $(this) as written.'
done

# Only the user folder counts: a file of the project never becomes a rule.
rm -f "$f"
printf 'Project text.\n' > "$proj/run-rules.md"; cp "$proj/run-rules.md" "$proj/.harness/run-rules.md"
assert_eq "finding 11: a run-rules.md of the project is not read" "$plain" "$(cd "$proj" && render worker --step plan)"

# A file that cannot be used stops the prompt.
ln -s "$proj/run-rules.md" "$f"
out=$(render worker --step plan)
assert_eq "finding 11: a link is refused" 65 "$(cat "$base/rc")"
assert_contains "finding 11: the refusal names the file" "$out" "run-rules.md cannot be used"
rm -f "$f"; head -c 20000 /dev/zero | tr '\0' 'a' > "$f"
render worker --step plan >/dev/null
assert_eq "finding 11: a file over 16 KB is refused" 65 "$(cat "$base/rc")"
printf 'bad \377 byte\n' > "$f"
render validator >/dev/null
assert_eq "finding 11: text that is not UTF-8 is refused" 65 "$(cat "$base/rc")"
printf ' \n\n' > "$f"
assert_eq "finding 11: an empty file adds nothing" "$plain" "$(render worker --step plan)"
