#!/usr/bin/env bash
# Regression harness for the home-todo plugin: contract checks over the published files.
# The record (label todo, one status label, first body line "Due: YYYY-MM-DD") is what a
# home-base repo reads, so the skill and the chat-assistant block must both keep it.
# Final line matches the master runner: "PASS=<N>  FAIL=<M>".
#   bash plugins/home-todo/tests/run.sh
set -uo pipefail
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
PLUGIN_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
REPO_ROOT=$(cd "$PLUGIN_DIR/../.." && pwd)
SKILL="$PLUGIN_DIR/skills/home-todo/SKILL.md"
CHAT="$PLUGIN_DIR/references/chat-assistants.md"
MANIFEST="$PLUGIN_DIR/.claude-plugin/plugin.json"
MARKET="$REPO_ROOT/.claude-plugin/marketplace.json"
RUNALL="$REPO_ROOT/tests/run-all.sh"
PASS=0; FAIL=0
pass() { PASS=$((PASS+1)); printf 'PASS  %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); printf 'FAIL  %s - %s\n' "$1" "$2"; }
check() { # check <id> <message> <command...>
  local id=$1 msg=$2; shift 2
  if "$@" >/dev/null 2>&1; then pass "$id"; else fail "$id" "$msg"; fi
}

check MANIFEST-JSON "plugin.json is not valid JSON" jq -e . "$MANIFEST"
check MANIFEST-NAME "plugin.json name is not home-todo" jq -e '.name == "home-todo"' "$MANIFEST"
check MANIFEST-VERSION "plugin.json has no semver version" jq -e '.version | test("^[0-9]+\\.[0-9]+\\.[0-9]+$")' "$MANIFEST"
check MARKET "marketplace.json does not register ./plugins/home-todo" \
  jq -e '[.plugins[] | select(.name == "home-todo" and .source == "./plugins/home-todo")] | length == 1' "$MARKET"
check MARKET-AUTHOR "marketplace author must be absent or name-only" \
  jq -e '.plugins[] | select(.name == "home-todo") | (.author == null) or (.author | keys == ["name"])' "$MARKET"
check RUNALL "tests/run-all.sh does not run home-todo" grep -Eq '^PLUGINS=\(.*\bhome-todo\b' "$RUNALL"
check SKILL-NAME "SKILL.md frontmatter name is not home-todo" grep -qx 'name: home-todo' "$SKILL"
for phrase in 'add to home repo' 'додай в home-repo' 'TODO на потім'; do
  check "TRIGGER-$phrase" "SKILL.md description lacks the trigger '$phrase'" \
    awk -v p="$phrase" '/^description:/ && index($0, p) { f = 1 } END { exit !f }' "$SKILL"
done
for f in "$SKILL" "$CHAT"; do
  b=$(basename "$f")
  check "CONTRACT-DUE-$b" "$b lacks the exact Due line" grep -q 'Due: YYYY-MM-DD' "$f"
  check "CONTRACT-TODO-$b" "$b lacks the label todo" grep -q '`todo`' "$f"
  check "CONTRACT-INBOX-$b" "$b lacks status:inbox" grep -q 'status:inbox' "$f"
  check "CONTRACT-READY-$b" "$b lacks status:ready" grep -q 'status:ready' "$f"
  check "SAVE-FIRST-$b" "$b must say the save comes before any question" grep -Eqi 'before (you )?ask|Do not ask anything yet' "$f"
  check "NO-SAVED-WITHOUT-LINK-$b" "$b must forbid 'saved' without the link" grep -Eqi 'never say "saved" without' "$f"
done
check NO-DOUBLE-CREATE "SKILL.md must look for the issue before creating again on an unknown outcome" grep -q 'do \*\*not\*\* create again yet' "$SKILL"
check RECOVER-MATCH "a recovered issue must match title and body and be recent" grep -q "title \*\*and\*\* body equal" "$SKILL"
check LABELS-DROPPED "SKILL.md must handle labels dropped on read-back" grep -q "saved \*\*without labels\*\*" "$SKILL"
check YAML-PLAIN "SKILL.md description must not hold ': ' (breaks an unquoted YAML scalar)" awk '/^description:/ { sub(/^description: /, ""); if (index($0, ": ")) bad = 1 } END { exit bad }' "$SKILL"
check WRITE-ACCESS "chat-assistants.md must say read-only access cannot save" grep -q 'Reading is not enough' "$CHAT"
# gh issue create --label fails on a missing label; the skill must use gh api.
check GH-API "SKILL.md must create through gh api, not gh issue create" grep -q 'gh api repos/<owner>/<repo>/issues' "$SKILL"
# No private home repo name in a public plugin: the repo comes from the user's config.
if grep -RIEq '[A-Za-z0-9-]+/(home|[a-z0-9-]+-home)([^-A-Za-z0-9/]|$)' "$PLUGIN_DIR" --include='*.md' --include='*.json'; then
  fail NO-PRIVATE-REPO "a concrete home repo name appears in the plugin"
else pass NO-PRIVATE-REPO; fi
# The check itself must catch one.
if printf 'write to acme/home now\n' | grep -Eq '[A-Za-z0-9-]+/(home|[a-z0-9-]+-home)([^-A-Za-z0-9/]|$)'; then pass NO-PRIVATE-REPO-SELFTEST
else fail NO-PRIVATE-REPO-SELFTEST "the repo-name pattern misses acme/home"; fi

echo "PASS=$PASS  FAIL=$FAIL"
[ "$FAIL" = 0 ]
