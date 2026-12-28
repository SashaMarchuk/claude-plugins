: "${HO_TESTS_DIR:?start this file with tests/run.sh t_user_dir_default.sh}"
# home#186 E4: with HO_USER_DIR unset, the user folder is ~/.claude/harness when that folder
# exists, else ~/.config/harness, worked out once per call. A run records the folder it started
# with (run.json userDir), every session launcher of the run exports it, and a later command
# whose default turned into another folder is refused, so the folder never changes mid-run.
h="$HO_PLUGIN_ROOT/bin/harness"
fh=$(cd -P "$PWD" && pwd)/home
proj="$fh/proj"
mkdir -p "$proj/.harness" "$proj/src"
printf '{"schemaVersion": 2, "runtime": {"main": "claude-code"}, "terminal": {"app": "tmux"}}\n' > "$proj/.harness/config.json"
export HOME="$fh" HO_PROJECT_DIR="$proj"
unset HO_USER_DIR
select_config "$proj"
run=$(cd "$proj" && "$h" run new)
assert_eq "home#186 E4: a run started with no ~/.claude/harness records ~/.config/harness" "$fh/.config/harness" "$(jq -r .userDir "$run/run.json")"
assert_eq "home#186 E4: the run start made no ~/.claude folder" no "$([ -e "$fh/.claude" ] && echo yes || echo no)"
# The default would now be ~/.claude/harness; a command of the run that would use it is refused.
mkdir -p "$fh/.claude/harness"
printf 'go\n' > "$fh/prompt.md"
rc=0; err=$("$h" session "$run" launch --role worker --name u1 --cwd "$proj/src" --prompt "$fh/prompt.md" 2>&1) || rc=$?
assert_eq "home#186 E4: a launch whose default folder changed since the run start is refused (exit 65)" 65 "$rc"
assert_contains "home#186 E4: the refusal names the run's folder" "$err" "HO_USER_DIR=$fh/.config/harness"
