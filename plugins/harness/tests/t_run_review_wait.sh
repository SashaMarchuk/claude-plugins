: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_review_wait.sh}"
# The review-bot wait before the merge (D141, D153 of home; claude-plugins#196, lib/orch.sh
# ho_orch_review): under the full profile, with CI green, the merge waits for every code-review
# bot the repository's PR history shows, reads only GitHub's own objects (a review on the head
# commit, a thumbs-up after the head, unresolved review threads), never merges past a bot that
# gave no result, and waits a short time in a repository with no history.
# The fake runtime, the fake terminal and the fake gh with a local bare remote.
h="$HO_PLUGIN_ROOT/bin/harness"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
base=$(cd -P "$PWD" && pwd)
git init -q --bare -b main "$base/remote.git"
git clone -q "$base/remote.git" "$base/proj" 2>/dev/null
proj="$base/proj"
user="$base/user"
mkdir -p "$proj/.harness" "$user" "$base/bin"
printf '.harness/\n' >> "$proj/.git/info/exclude"
printf 'base\n' > "$proj/README.txt"
git -C "$proj" add README.txt && git -C "$proj" commit -qm base && git -C "$proj" push -q origin main
export HO_PROJECT_DIR="$proj" HO_USER_DIR="$user" HO_TICKETS_SOURCE=local
export HO_FAKE_GH_DIR="$base/gh" HO_FAKE_GH_REMOTE="$base/remote.git"
mkdir -p "$HO_FAKE_GH_DIR"
export HO_FAKE_TERM_DIR="$base/term" HO_FAKE_CLAUDE_LOG="$base/claude.log" HO_FAKE_CLAUDE_HOLD=exit HO_FAKE_CLAUDE_HOLD_MAX=600 HO_FAKE_CLAUDE_TRANSCRIPT=1 HO_FAKE_CLAUDE_IDLE=1
# The readiness judge (claude -p) answers at once; only launched sessions are held open.
real_claude=$(command -v claude)
cat > "$base/bin/claude" <<SH
#!/bin/bash
for a in "\$@"; do [ "\$a" = -p ] && { unset HO_FAKE_CLAUDE_HOLD; export HO_FAKE_CLAUDE_STDOUT='{"ready": true, "questions": []}'; }; done
exec "$real_claude" "\$@"
SH
# No network: the watch script's outage check reads a fake service that is up.
printf '#!/bin/bash\nprintf 200\n' > "$base/bin/curl"
chmod +x "$base/bin/claude" "$base/bin/curl"
export PATH="$base/bin:$PATH"
jq -n --arg p "$proj" '.projects[$p].hasTrustDialogAccepted = true' > "$HOME/.claude.json"

cat > "$proj/.harness/config.json" <<'JSON'
{"schemaVersion": 2,
 "flow": {"use": "mini"}, "requirements": {"format": "none"},
 "autonomy": {"profile": "full"},
 "terminal": {"app": "tmux"},
 "session": {"boot_timeout_seconds": 30, "close_timeout_seconds": 5, "boot_grace_seconds": 5, "fatal_hold_seconds": 0},
 "watch": {"service_url": "https://service.invalid/", "internet_url": "https://net.invalid/", "cycle_seconds": 1},
 "limits": {"workers": 1}}
JSON
cat > "$user/config.json" <<'JSON'
{"schemaVersion": 2, "runtime": {"main": "claude-code"}, "terminal": {"enter_delay_seconds": 0},
 "delivery": {"wait_seconds": 2, "message_timeout_seconds": 1},
 "gate": {"use": "t", "list": {"t": {"command": "test -f README.txt"}}}}
JSON
# An own two-step flow (plan, execute), copied from basic.
"$h" flow copy basic mini >/dev/null 2>&1 || true
f="$proj/.harness/flows/mini/flow.json"
jq '.steps |= map(select(.id == "plan" or .id == "execute"))' "$f" > "$f.t" && mv "$f.t" "$f"
printf '## Outcome\nA greeting file.\n\n## Scope\ngreeting.txt\n\n## Acceptance criteria\ngreeting.txt says hello.\n' > "$base/body.md"

ledger_n() { jq -c "select(.kind == \"$1\")" "$run/ledger.jsonl" 2>/dev/null | wc -l | tr -d ' '; }
# tick: one pass, run the way production runs it: from inside the orchestrator session.
# awk reads the whole list (no early exit): the lister writes one line per session, and a
# reader that left after the first match gave it a broken pipe (exit 141) under pipefail.
orch_name() { "$h" session "$run" list 2>/dev/null | awk '$2 == "orchestrator" && $3 != "closed" && !n { print $1; n = 1 }'; }
# The poll interval is the orchestrator's "run wait"; here each tick finds the poll due.
tick() {
  local o
  [ ! -f "$run/intake/poll.json" ] || touch -t 200001010000 "$run/intake/poll.json"
  o=$(orch_name)
  HO_SESSION_NAME=$o HO_SESSION_ID=$(jq -r '.session_id // ""' "$run/sessions/$o.json" 2>/dev/null) HO_SESSION_ROLE=orchestrator \
    "$h" run tick "$run" 2>>"$base/tick.err" || echo "tick-exit $?"
}
rec() { jq -r "$2" "$run/orch/$1.json"; }
sid_of() { jq -r .session_id "$run/sessions/$1.json"; }
ho_test_cleanup() {
  local f p
  for f in "$HO_FAKE_TERM_DIR"/*.pid "$proj"/.harness/runs/*/sessions/*.json "$proj"/.harness/runs/*/watch/guard.pid "$proj"/.harness/runs/*/watch/watch.pid; do
    [ -f "$f" ] || continue
    case $f in *.json) p=$(jq -r '.pid // empty' "$f" 2>/dev/null || true) ;; *) p=$(awk '{print $1}' "$f") ;; esac
    case $p in '' | *[!0-9]*) continue ;; esac
    ho_test_kill "$p"
    stopped="${stopped-} $p"
  done
  wait_pids_gone ${stopped-}
}
trap ho_test_cleanup EXIT

select_config "$proj"
t=$(cd "$proj" && "$h" tickets add "Add a greeting" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
out=$("$h" run start 2>"$base/err") || true
run=$(printf '%s\n' "$out" | sed -n 's/^run //p')
assert_eq "the run starts" yes "$([ -n "$run" ] && [ -f "$run/run.json" ] && echo yes || echo no)"

merges() { grep -c '^pr	merge' "$HO_FAKE_GH_DIR/calls.log" || true; }
pf="$HO_FAKE_GH_DIR/prs/1.json"
setpr() { jq "$@" "$pf" > "$pf.t" && mv "$pf.t" "$pf"; }
bot_hist='[{"number": 0, "reviews": {"nodes": [{"author": {"__typename": "Bot", "login": "review-bot"}}]}, "reactions": {"nodes": []}}]'
# A new repository first: no earlier PR at all.
echo '[]' > "$HO_FAKE_GH_DIR/history.json"
# Drive the ticket the way sessions would, until its PR is open and CI is green.
drive() {
for i in $(seq 1 20); do
  wt=$(rec "$t" '.worktree // ""' 2>/dev/null || true)
  for s in plan execute; do
    if [ -s "$run/orch/$t/$s.prompt.md" ] && [ ! -f "$run/orch/$t/$s.result" ]; then
      [ "$s" = plan ] || { printf "hello\n" > "$wt/greeting-$t.txt"; git -C "$wt" add "greeting-$t.txt"; git -C "$wt" commit -qm "add greeting"; }
      printf 'pass\n' > "$run/orch/$t/$s.result"
    fi
  done
  v=$(rec "$t" '.validator // ""' 2>/dev/null || true)
  if [ -n "$v" ] && [ ! -f "$run/verdicts/t$t/$(rec "$t" .sha).json" ]; then
    vsid=$(sid_of "$v")
    HO_SESSION_NAME=$v HO_SESSION_ID=$vsid "$h" verify "$run" tests "t$t" --total 1 --passed 1 --failed 0 --skipped 0 >/dev/null
    printf 'passed\nRisk: safe\nok\n' | HO_SESSION_NAME=$v HO_SESSION_ID=$vsid "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null
  fi
  [ ! -f "$pf" ] || [ "$(jq -r '.statusCheckRollup // [] | length' "$pf")" != 0 ] || setpr '.statusCheckRollup = [{name: "ci", conclusion: "SUCCESS"}]'
  out=$(tick)
  case $out in *"wait $t merge"* | *"end $t done"*) break ;; esac
done
}
drive
sha=$(rec "$t" .sha)
setpr '.statusCheckRollup = [{name: "ci", conclusion: "SUCCESS"}]'
facts() { jq -r '"\(.review): \(.review_why)"' "$run/orch/$t/facts.json"; }
out=$(tick)
assert_contains "D153: a repository with no history waits for a bot to show" "$(facts)" "waiting: a new repository with no history"
assert_eq "D153: no merge while the first wait runs" 0 "$(merges)"

# The ship clock goes back past the first wait: no bot showed, so there is none.
age_clock() { jq -c 'if (.kind | IN("ship-pushed", "ship-pr-opened", "ship-pr-ready")) then .ts = $ts else . end' --arg ts "$1" \
  "$run/ledger.jsonl" > "$run/ledger.t" && mv "$run/ledger.t" "$run/ledger.jsonl"; }
recent=$(jq -rn 'now - 600 | todate')
# A bot in the history: the merge waits for it.
echo "$bot_hist" > "$HO_FAKE_GH_DIR/history.json"
age_clock "$recent"
out=$(tick)
assert_contains "D141: a bot from the history keeps the merge waiting" "$(facts)" "waiting: waiting for the review of review-bot"
assert_eq "D141: no merge before the bot's result" 0 "$(merges)"
# Signs that are not a result for the head: a review on an older commit, a thumbs-up from before
# the head, an eyes reaction, and a thumbs-up from a person.
setpr --arg old 0000000000000000000000000000000000000000 '.reviewNodes = [{author: {__typename: "Bot", login: "review-bot"}, state: "COMMENTED", commit: {oid: $old}}]
  | .reactionNodes = [{content: "THUMBS_UP", createdAt: "1999-01-01T00:00:00Z", user: {login: "review-bot[bot]"}},
                      {content: "EYES", createdAt: "2099-01-01T00:00:00Z", user: {login: "review-bot[bot]"}},
                      {content: "THUMBS_UP", createdAt: "2099-01-01T00:00:00Z", user: {login: "someone"}}]'
out=$(tick)
assert_contains "D141: an old review, an old thumbs-up and an eyes reaction are no result" "$(facts)" "waiting: waiting for the review of review-bot"
assert_eq "D141: still no merge" 0 "$(merges)"
# A failed read is unknown, never "no bot".
out=$(HO_FAKE_GH_FAIL_REVIEW=1 tick)
assert_contains "D141: an unreadable review read holds the merge" "$(facts)" "unknown: the PR reviews cannot be read"
assert_eq "D141: no merge on an unreadable read" 0 "$(merges)"
age_clock 2000-01-01T00:00:00Z
out=$(HO_FAKE_GH_FAIL_REVIEW=1 tick); HO_FAKE_GH_FAIL_REVIEW=1 tick >/dev/null
assert_contains "D141: a read that keeps failing writes an owner action" "$out" "review bot (owner action)"
assert_eq "D141: one owner action per head for a failing read" 1 \
  "$(jq -c 'select(.kind == "owner-action" and (.title | test("cannot be read")))' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
age_clock "$recent"
# Past the owner limit: one owner action, and still no merge.
age_clock 2000-01-01T00:00:00Z
out=$(tick); tick >/dev/null
assert_contains "D141: a bot overdue writes an owner action" "$out" "review bot (owner action)"
assert_eq "D141: one owner action per head for an overdue bot" 1 \
  "$(jq -c 'select(.kind == "owner-action" and (.title | test("has not reviewed")))' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
assert_eq "D141: never merged past a bot with no result" 0 "$(merges)"
age_clock "$recent"
# The bot reviews the head and opens a thread: findings hold the merge.
setpr --arg sha "$sha" '.reviewNodes += [{author: {__typename: "Bot", login: "review-bot"}, state: "COMMENTED", commit: {oid: $sha}}]
  | .threadNodes = [{isResolved: false, comments: {nodes: [{author: {__typename: "Bot", login: "review-bot"}}]}}]'
out=$(tick)
assert_contains "D141: open findings hold the merge with an owner action" "$out" "review bot (owner action)"
assert_contains "D141: the owner action names the findings" \
  "$(jq -r 'select(.kind == "owner-action") | .title' "$run/ledger.jsonl")" "left findings on PR #1"
assert_eq "D141: no merge with open findings" 0 "$(merges)"
# More threads than one read returns: an unread thread could be a finding, so it holds.
setpr '.threadNodes[0].isResolved = true | .threadCount = 101'
out=$(tick)
assert_contains "D141: more review threads than one read holds the merge (PR #224 review)" "$(facts)" "unknown: the PR reviews cannot be read"
assert_eq "D141: no merge with threads left unread" 0 "$(merges)"
setpr 'del(.threadCount)'
# The same for the PR's own reviews: later reviews of people must not push a bot's out of the read.
setpr '.reviewCount = 101'
out=$(tick)
assert_contains "D141: more PR reviews than one read holds the merge (PR #224 review)" "$(facts)" "unknown: the PR reviews cannot be read"
setpr 'del(.reviewCount)'
# A bot seen only through its open thread is still waited for, with no history and no review.
cp "$HO_FAKE_GH_DIR/history.json" "$base/hist.keep"; echo '[{"number": 0, "reviews": {"nodes": []}, "reactions": {"nodes": []}}]' > "$HO_FAKE_GH_DIR/history.json"
setpr '.reviewNodes as $r | .keepReviews = $r | .keepReactions = .reactionNodes | .reviewNodes = [] | .reactionNodes = [] | .threadNodes[0].isResolved = false'
out=$(tick)
assert_contains "D141: a bot known only by its open thread holds the merge (PR #224 review)" "$(facts)" "findings: unresolved review findings from review-bot"
setpr '.reviewNodes = .keepReviews | .reactionNodes = .keepReactions | del(.keepReviews, .keepReactions) | .threadNodes[0].isResolved = true'
mv "$base/hist.keep" "$HO_FAKE_GH_DIR/history.json"
assert_eq "D141: no merge so far" 0 "$(merges)"
# The history is the 20 newest other PRs: a bot seen only on an older one is not waited for.
jq -n '[{number: 0, reviews: {nodes: [{author: {__typename: "Bot", login: "old-bot"}}]}, reactions: {nodes: []}}]
  + [range(1; 21) | {number: (100 + .), reviews: {nodes: []}, reactions: {nodes: []}}]' > "$HO_FAKE_GH_DIR/history.json"
# (CI is held pending meanwhile, so the PR cannot merge in this step.)
setpr '.keep = .reviewNodes | .keepX = .reactionNodes | .keepT = .threadNodes | .reviewNodes = [] | .reactionNodes = [] | .threadNodes = []
  | .statusCheckRollup = [{name: "ci", status: "IN_PROGRESS", conclusion: ""}]'
out=$(tick)
assert_eq "H-145: a bot only on a PR older than the 20 newest is not waited for (PR #224 review)" "none" "$(jq -r .review "$run/orch/$t/facts.json")"
setpr '.reviewNodes = .keep | .reactionNodes = .keepX | .threadNodes = .keepT | del(.keep, .keepX, .keepT)
  | .statusCheckRollup = [{name: "ci", conclusion: "SUCCESS"}]'
echo "$bot_hist" > "$HO_FAKE_GH_DIR/history.json"
# A history PR with more reviews than one read returns: an unread one could be a bot's.
echo '[{"number": 0, "reviews": {"totalCount": 101, "nodes": []}, "reactions": {"nodes": []}}]' > "$HO_FAKE_GH_DIR/history.json"
out=$(tick)
assert_contains "D153: a history read cut short holds the merge (PR #224 review)" "$(facts)" "unknown: the PR reviews cannot be read"
echo "$bot_hist" > "$HO_FAKE_GH_DIR/history.json"
# A change request stays open after a later comment-only review of the bot.
setpr --arg sha "$sha" '.reviewNodes += [{author: {__typename: "Bot", login: "review-bot"}, state: "CHANGES_REQUESTED", commit: {oid: $sha}},
  {author: {__typename: "Bot", login: "review-bot"}, state: "COMMENTED", commit: {oid: $sha}}]'
out=$(tick)
assert_contains "D141: a change request is not undone by a later comment (PR #224 review)" "$(facts)" "findings: unresolved review findings from review-bot"
assert_eq "D141: no merge while changes are requested" 0 "$(merges)"
# A later approval of an older commit does not clear a change request on the head.
setpr '.reviewNodes += [{author: {__typename: "Bot", login: "review-bot"}, state: "APPROVED", commit: {oid: "1111111111111111111111111111111111111111"}}]'
out=$(tick)
assert_contains "D141: an approval of an older commit leaves the head's change request (PR #224 review)" "$(facts)" "findings: unresolved review findings from review-bot"
setpr --arg sha "$sha" '.reviewNodes += [{author: {__typename: "Bot", login: "review-bot"}, state: "APPROVED", commit: {oid: $sha}}]'
# The thread is resolved: the bot's review on the head is clean, and the PR merges.
setpr '.threadNodes[0].isResolved = true'
out=$(tick)
for i in 1 2 3; do case $out in *"end $t done"*) break ;; esac; out=$(tick); done
assert_contains "D141: a clean review on the head merges" "$out" "end $t done"
assert_eq "D141: one merge" 1 "$(merges)"

# PR #224 review: an owner action asks a person to merge (a silent bot here). A merge by hand
# finishes the ticket: git confirms it, and the run does not try its own merge at every tick.
t=$(cd "$proj" && "$h" tickets add "Add a farewell" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
pf="$HO_FAKE_GH_DIR/prs/2.json"
# The first run ended with its queue empty; a new run takes the new ticket.
out=$("$h" run start 2>"$base/err") || true
run=$(printf '%s\n' "$out" | sed -n 's/^run //p')
assert_eq "a second run starts" yes "$([ -n "$run" ] && [ -f "$run/run.json" ] && echo yes || echo no)"
drive
setpr '.statusCheckRollup = [{name: "ci", conclusion: "SUCCESS"}]'
age_clock 2000-01-01T00:00:00Z
out=$(tick)
assert_contains "D141: the second PR waits for the silent bot with an owner action" "$out" "review bot (owner action)"
gh pr merge 2 --merge >/dev/null
out=$(tick)
for i in 1 2 3; do case $out in *"end $t done"*) break ;; esac; out=$(tick); done
assert_contains "PR #224 review: a PR merged by a person during the bot wait ends the ticket" "$out" "end $t done"
assert_eq "PR #224 review: the run made no merge of its own" 2 "$(merges)"
# Night finding 9: the done ticket's owner actions about its merge no longer hold.
assert_eq "finding 9: the owner action of the done ticket is resolved" 1 \
  "$(jq -c --arg t "$t" 'select(.kind == "owner-action-resolved" and (.title | endswith("of ticket " + $t)))' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
st=$("$h" run status "$run" 2>/dev/null | sed -n '/^owner actions:/,$p')
assert_eq "finding 9: run status no longer lists it" 0 "$(printf '%s\n' "$st" | grep -c "of ticket $t" || true)"
