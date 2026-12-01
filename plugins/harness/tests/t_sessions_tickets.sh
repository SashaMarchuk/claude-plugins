# H-027 (task 3.2 of harness-1-0-x): the tracker set in config reaches every session the
# engine launches (orchestrator, workers, watcher), with no HO_TICKETS_* variable in the
# caller's environment. A terminal tab opens a clean shell, so only the launcher carries it.
unset HO_TICKETS_SOURCE HO_TICKETS_REPO HO_TICKETS_ADAPTER HO_TICKETS_DIR
. "$HO_TESTS_DIR/sessions-setup.sh"
jq '.tickets = {"source": "github", "repo": "acme/widgets"}' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
select_config "$proj"

echo 0 > "$base/n"
nn() { cat "$base/n"; }
# go <role>: launch one session of that role, named t<count>; prints its exit code.
go() {
  local rc=0 n
  n=$(($(nn) + 1)); echo "$n" > "$base/n"
  HO_FAKE_CLAUDE_SHOW_ENV="HO_TICKETS_SOURCE HO_TICKETS_REPO" "$h" session "$run" launch --role "$1" --name "t$n" \
    --cwd "$proj/src" --prompt "$base/prompt.md" >/dev/null 2>"$base/err" || rc=$?
  echo "$rc"
}
# envseen <count>: wait until the fake runtime has logged that many source lines, then print the last pair.
envseen() {
  local i=0
  while [ "$(grep -c '^env HO_TICKETS_SOURCE=' "$HO_FAKE_CLAUDE_LOG" 2>/dev/null || echo 0)" -lt "$1" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  printf '%s %s\n' "$(grep '^env HO_TICKETS_SOURCE=' "$HO_FAKE_CLAUDE_LOG" | tail -n 1)" "$(grep '^env HO_TICKETS_REPO=' "$HO_FAKE_CLAUDE_LOG" | tail -n 1)"
}

k=0
for role in orchestrator worker watcher; do
  k=$((k + 1))
  assert_eq "H-027: the $role session launches" 0 "$(go "$role")"
  assert_eq "H-027: the $role session sees the configured tracker with no variable set" \
    "env HO_TICKETS_SOURCE=github env HO_TICKETS_REPO=acme/widgets" "$(envseen "$k")"
  assert_eq "H-027: the $role launcher exports the tracker" "export HO_TICKETS_SOURCE=github HO_TICKETS_REPO=acme/widgets" \
    "$(grep '^export HO_TICKETS_SOURCE=' "$(rec "t$(nn)" .launcher)" | tr -d "'")"
done

# An override in the caller's environment reaches the launcher too (not only an inherited shell).
k=$((k + 1))
assert_eq "H-027: a launch with HO_TICKETS_SOURCE=local set succeeds" 0 "$(HO_TICKETS_SOURCE=local go worker)"
assert_eq "H-027: the launcher carries the override, not the config value" "export HO_TICKETS_SOURCE=local HO_TICKETS_REPO=" \
  "$(grep '^export HO_TICKETS_SOURCE=' "$(rec "t$(nn)" .launcher)" | tr -d "'")"

# A bad tracker setting stops the launch; it never starts a session on the wrong tracker.
jq '.tickets.source = "jira"' "$proj/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$proj/.harness/config.json"
select_config "$proj"
assert_eq "H-027: an unknown tickets.source stops the launch (78)" 78 "$(go worker)"
assert_contains "H-027: the refusal names tickets.source" "$(cat "$base/err")" "tickets.source"
assert_eq "H-027: no record is left for the refused launch" no "$([ -f "$run/sessions/t$(nn).json" ] && echo yes || echo no)"
