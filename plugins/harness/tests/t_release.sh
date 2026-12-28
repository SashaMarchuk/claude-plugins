: "${HO_TESTS_DIR:?start this file with tests/run.sh t_release.sh}"
# Release documents of the stable beta (tasks.md 20.5, 22.2): H-141 (a release checklist in
# the plugin that covers the automated tests, the real terminals and the main success flow),
# H-142 (tmux and iTerm2 on the real app with the real runtime), H-143 (the main success flow
# end to end), H-153 (the setup evaluation runs with the checklist), H-125 (display name in the
# manifest, the marketplace entry and the README title, and a migration note).
root=$HO_PLUGIN_ROOT
list="$root/RELEASE-CHECKLIST.md"
readme="$root/README.md"
log="$root/CHANGELOG.md"
m="$root/.claude-plugin/plugin.json"
mkt="$root/../../.claude-plugin/marketplace.json"

# ---- H-141: the checklist file and its sections -------------------------------------------
assert_eq "H-141: the release checklist ships in the plugin" yes "$([ -f "$list" ] && echo yes || echo no)"
c=$(cat "$list" 2>/dev/null || true)
for s in "## 1. Automated tests" "## 2. Real terminals with the real runtime" "### 2a. tmux" "### 2b. iTerm2" \
  "## 3. Main success flow end to end" "## 3a. Pre-release evaluation runs" "## 4. Setup evaluation" "## 5. Version, rollback tag and release" "## Recording the results"; do
  assert_contains "H-141: the checklist has the section '$s'" "$c" "$s"
done
assert_contains "H-141: a failed or skipped item blocks the release" "$c" "skipped item counts as not passed"
assert_contains "H-141: the automated tests run the whole suite" "$c" "bash tests/run-all.sh"
assert_contains "H-141: the automated tests run on the oldest supported jq" "$c" "HO_TEST_JQ=/usr/bin/jq"
assert_contains "H-141: the automated tests validate the spec" "$c" "openspec validate"
t=$(sed -n '/^## 2\. Real terminals/,/^## 3\./p' "$list" 2>/dev/null || true)
for step in launch deliver alive close; do
  assert_contains "H-142: the terminal checks name the '$step' step" "$t" "**$step**"
done
assert_contains "H-142: a backend run only against fakes does not count" "$t" "fake"
# H-101 D37-SESSIONS-6 (owner decision 2026-11-29; build lead item H): on iTerm2 the message
# route goes first, then the typed fallback with the hook-log idle proof and the transcript proof.
sec2b=$(sed -n '/^### 2b\. iTerm2/,/^## 3\./p' "$list" 2>/dev/null || true)
assert_eq "H-101: section 2b no longer says iTerm2 is never typed into" "" "$(printf '%s\n' "$sec2b" | grep -i 'never typed' || true)"
assert_contains "H-101: section 2b names the message route first" "$sec2b" "message route first"
assert_contains "H-101: section 2b names the typed fallback" "$sec2b" "typed fallback"
assert_contains "H-101: section 2b names the hook-log idle proof" "$sec2b" "hook log"
assert_contains "H-101: section 2b names the transcript proof" "$sec2b" "transcript"
assert_contains "H-101: section 2b says a draft gets nothing typed and one owner action" "$sec2b" "draft"
f=$(sed -n '/^## 3\. Main success flow/,/^## 3a\./p' "$list" 2>/dev/null || true)
assert_contains "H-143: the flow runs in a throwaway repository" "$f" "throwaway repository"
assert_contains "H-143: git confirms the merge" "$f" "git merge-base --is-ancestor"
assert_contains "H-143: a human hand fails the item" "$f" "human"
se=$(sed -n '/^## 4\. Setup evaluation/,/^## 5\./p' "$list" 2>/dev/null || true)
assert_contains "H-153: the setup evaluation is a checklist item" "$se" "H-153"
assert_contains "H-153 D64: the beta release 1.0.0-beta.1 does not wait for the setup evaluation" "$se" "1.0.0-beta.1 does not wait for it"
assert_contains "H-153 D64: the setup evaluation runs before every later release" "$se" "every release after the beta"
assert_eq "H-153 D64: the checklist no longer says the release waits for the setup evaluation" "" "$(printf '%s\n' "$se" | grep -i 'release waits for it' || true)"
pr=$(sed -n '/^## 3a\. Pre-release evaluation runs/,/^## 4\./p' "$list" 2>/dev/null || true)
assert_contains "D64: the checklist has the pre-release evaluation runs" "$pr" "D64"
assert_contains "D64: a clean install by the guide in a separate config folder is required" "$pr" "Clean install"
assert_contains "D64: the clean install uses a separate config folder" "$pr" "separate config folder"
assert_contains "D64: one typical scenario end to end is required" "$pr" "One typical scenario"
v=$(sed -n '/^## 5\. Version/,/^## Recording/p' "$list" 2>/dev/null || true)
assert_contains "task 22.1: the checklist names the rollback tag" "$v" "harness--v0.6.0"
assert_contains "task 22.3: the checklist names the archive step" "$v" "openspec archive harness-stable-beta --yes"
assert_contains "D64: the release waits for items 1 to 3a" "$v" "Items 1 to 3a pass first"
assert_contains "D62: the build session merges the release PR itself" "$v" "The build session merges it itself (D62)"
assert_contains "D62: the merge waits for every final gate" "$v" "only after every final gate passes"
assert_contains "D62: the owner gets one message after the merge" "$v" "sends the owner one message"
assert_eq "D62: the checklist no longer says the owner merges the release PR" "" "$(printf '%s\n' "$v" | grep 'The owner merges it' || true)"
assert_contains "D64 task 21.1: the isolation self-test comes before the pre-release runs" "$pr" "task 21.1"
assert_eq "D64: the release does not wait for item 4 on the beta" "" "$(printf '%s\n' "$v" | grep 'Items 1 to 4 pass first' || true)"

# Every command the checklist names exists.
missing=""
for x in $(printf '%s\n' "$c" | grep -oE '/harness:[a-z-]+' | sort -u); do
  [ -f "$root/commands/${x#/harness:}.md" ] || missing="$missing $x"
done
assert_eq "H-141: every /harness command in the checklist exists" "" "$missing"
verbs=$("$root/bin/harness" help | sed -n 's/^  \([a-z]*\) .*/\1/p' | tr '\n' ' ')
missing=""
for x in $(printf '%s\n' "$c" | grep -oE 'bin/harness [a-z]+' | awk '{print $2}' | sort -u); do
  case " $verbs " in *" $x "*) ;; *) missing="$missing $x" ;; esac
done
assert_eq "H-141: every bin/harness verb in the checklist exists" "" "$missing"
assert_eq "T43: the checklist holds no local path" "" "$(grep -nE '/(Users|home)/[A-Za-z]' "$list" 2>/dev/null || true)"

# ---- task 22.2, H-125: version, display name, upgrade notes ---------------------------------
# Every release (D63: a release after 1.0.0-beta.1 bumps the third number): the manifest version
# is the newest CHANGELOG heading, and the newest section carries exactly one Migration line.
ver=$(jq -r .version "$m")
assert_eq "task 22.2: the newest CHANGELOG entry is the manifest version" "## $ver" "$(grep -m1 '^## ' "$log" | awk '{print $1, $2}')"
newest=$(awk '/^## /{n++} n==1' "$log")
assert_eq "H-125: the newest CHANGELOG entry has one Migration line" 1 "$(printf '%s\n' "$newest" | grep -c '^- Migration:' || true)"
assert_contains "H-125: the newest migration note says /plugin update" "$(printf '%s\n' "$newest" | grep '^- Migration:' || true)" "/plugin update"
assert_contains "H-125: the newest migration note says no reinstall" "$(printf '%s\n' "$newest" | grep '^- Migration:' || true)" "no reinstall"
assert_eq "H-125: the marketplace entry keeps the id harness" harness "$(jq -r '.plugins[] | select(.source == "./plugins/harness") | .name' "$mkt")"
assert_eq "H-125: the marketplace entry shows Harness Orchestrator" "Harness Orchestrator" "$(jq -r '.plugins[] | select(.name == "harness") | .displayName' "$mkt")"
assert_eq "H-125: the README title is Harness Orchestrator" "# Harness Orchestrator" "$(head -n 1 "$readme")"
assert_eq "task 22.2: the manifest no longer says it is unusable" "" "$(jq -r .description "$m" | grep -i 'not usable' || true)"
# The beta's own section (1.0.0-beta.1) keeps its display-name migration note.
e=$(sed -n '/^## 1\.0\.0-beta\.1/,/^## 0\.6\.0/p' "$log")
mig=$(printf '%s\n' "$e" | grep '^- Migration:' || true)
assert_eq "H-125: the 1.0.0-beta.1 entry has one Migration line" 1 "$(printf '%s\n' "$e" | grep -c '^- Migration:' || true)"
assert_contains "H-125: the migration note names the new display name" "$mig" "Harness Orchestrator"
assert_contains "H-125: the migration note says /plugin update" "$mig" "/plugin update"
assert_contains "H-125: the migration note says no reinstall" "$mig" "no reinstall"
for d in "$log" "$readme"; do
  u=$(awk '/^##+ Upgrading from 0\.6\.0/ {on=1; print; next} on && /^##+ / {exit} on' "$d")
  n=$(basename "$d")
  assert_contains "task 22.2: $n has an Upgrading from 0.6.0 section" "$u" "Upgrading from 0.6.0"
  for w in "/plugin update" "jq 1.7" "/harness:config" "schemaVersion" "harness autonomy migrate" "harness--v0.6.0"; do
    assert_contains "task 22.2: the $n upgrade steps name '$w'" "$u" "$w"
  done
done
