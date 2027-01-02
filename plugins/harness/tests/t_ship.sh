: "${HO_TESTS_DIR:?start this file with tests/run.sh t_ship.sh}"
# H-043 (push and PR only when the settings allow), H-044 (the draft PR opening point), H-045 (a
# confirmed merge closes the ticket after its post-merge steps), H-046 (every merge is confirmed
# through git), H-050 (stage release with an automatic smoke test), H-051 (revert or fix after a
# failed smoke test); design D10, D11, S8-07. tasks.md 14.2. A local bare remote and the fake gh;
# nothing reaches GitHub.
. "$HO_TESTS_DIR/ship-setup.sh"

# ---- H-043: remote writes forbidden (safe) ------------------------------------------------------
mkrun safe
t=$(issue "fix the login")
assert_eq "H-043: a push the profile forbids is refused (77)" 77 "$(ship_rc push "$lane" --ticket "$t" --title "Fix the login")"
assert_eq "H-043: nothing reaches the remote until a human pushes" none "$(remote_sha "harness/$t-fix-the-login")"

# ---- S8-07, H-043: push to the ticket branch -----------------------------------------------------
mkrun draft-pr
assert_eq "H-043: the push is allowed under draft-pr" 0 "$(ship_rc push "$lane" --ticket "$t" --title "Fix the login!")"
assert_eq "S8-07: the branch is harness/<ticket>-<short title> and git shows it at the finalize commit" "$sha" "$(remote_sha "harness/$t-fix-the-login")"
cfg draft-pr '{"git": {"branch_prefix": "bot/"}}'
r_prev=$run
mkrun draft-pr '{"git": {"branch_prefix": "bot/"}}'
ship push "$lane" --ticket "$t" --title "Other" >/dev/null
assert_eq "S8-07: the branch prefix is configurable" "$sha" "$(remote_sha "bot/$t-other")"
run=$r_prev lane=l2 sha=$(jq -r .sha "$r_prev/ship/l2.json")

# ---- D10, H-044: no draft PR before the validator passes ---------------------------------------
assert_eq "D10: no draft PR before the validator passes (65)" 65 "$(ship_rc pr "$lane")"
assert_eq "D10: gh was not asked to open a PR" "" "$(grep '^pr' "$HO_FAKE_GH_DIR/calls.log" || true)"
pass
assert_eq "H-056: no PR without a test result for the pushed commit (65)" 65 "$(ship_rc pr "$lane")"
"$h" verify "$run" tests "$lane" --total 2 --passed 1 --failed 1 --skipped 0 >/dev/null || true
assert_eq "H-056: no PR while the test check failed (65)" 65 "$(ship_rc pr "$lane")"
"$h" verify "$run" tests "$lane" --total 1 --passed 1 --failed 0 --skipped 0 >/dev/null
mkdir -p "$run/orch/$t"
printf 'pass\nTitle: Fix the login\nBody:\nWhat changed.\n\nCloses #%s\nCloses #99999\n' "$t" > "$run/orch/$t/ship.result"
assert_eq "D10: after a passed verdict the PR opens" 0 "$(ship_rc pr "$lane")"
pr=$(jq -r .pr "$run/ship/$lane.json")
assert_eq "D10: the PR is a draft on the ticket branch into main" "true harness/$t-fix-the-login main" "$(prf "$pr" '"\(.isDraft) \(.headRefName) \(.baseRefName)"')"
assert_contains "S8-07: the PR links its ticket and, on GitHub, closes it" "$(prf "$pr" .body)" "Closes #$t"
assert_eq "operator 163 (home#401): the PR closes its ticket in one line, also when the ship step wrote that line" 1 "$(prf "$pr" .body | grep -c "^Closes #$t\$" || true)"
assert_contains "operator 163: the rest of the step's text stays" "$(prf "$pr" .body)" "What changed."
assert_contains "operator 163: a line about another ticket stays" "$(prf "$pr" .body)" "Closes #99999"
# Issue #277: the ship step's closing line with a short note after it ("Closes #1 (dependency
# audit)."), the form of the Codex-only run, slipped past the drop, so the body closed the ticket
# twice. close_refs <ship.result text>: the closing lines of the PR body the engine builds from it.
close_refs() {
  printf '%b' "$1" > "$run/orch/$t/ship.result"
  ship push "$lane" --ticket "$t" --title "Fix the login!" >/dev/null 2>&1
  prf "$pr" .body | grep -iE '^[-* ]*(close[sd]?|fix(es|ed)?|resolve[sd]?):? #[0-9]+' || true
}
for l in "Closes #$t (dependency audit)." "Closes #$t (dependency audit)" "**Fixes #$t** (login)." "- Closes #$t"; do
  assert_eq "#277: one closing line when the ship step wrote: $l" "Closes #$t" "$(close_refs "pass\nTitle: x\nBody:\n$l\n\nWhat changed.\n")"
done
assert_contains "#277: the rest of the step's text stays" "$(prf "$pr" .body)" "What changed."
assert_eq "#277: a body with no closing line gets one" "Closes #$t" "$(close_refs 'pass\nBody:\nWhat changed.\n')"
assert_eq "#277: a line about #${t}2 does not count for #$t and stays" "Closes #$t|Closes #${t}2 (another ticket)." \
  "$(close_refs "pass\nBody:\nCloses #${t}2 (another ticket).\n" | paste -sd '|' -)"
for l in "Closes #$t (also closes #99999)." "Closes #$t (also closes https://github.com/o/r/issues/99999)." "Closes #$t (also closes GH-99999)." "Closes #$t, closes #99999"; do
  assert_contains "#277: a line that names another ticket too stays: $l" "$(close_refs "pass\nBody:\n$l\n")" "$l"
done
assert_eq "F14: a PR that adds no media has no Media section" "" "$(prf "$pr" .body | grep -F '### Media' || true)"
assert_eq "D10: a profile that never merges does not mark the PR ready" "" "$(grep '^pr	ready' "$HO_FAKE_GH_DIR/calls.log" || true)"

# ---- H-046: a merge git does not confirm keeps the ticket open ---------------------------------
assert_eq "H-046: no merge on the base: not confirmed (70)" 70 "$(ship_rc merged "$lane")"
assert_contains "H-046: it is reported as failed" "$(cat "$base/out")" "merge FAILED"
assert_eq "H-046: the ticket stays open and in progress" "OPEN harness:in-progress" "$(istate "$t")"
# A merge that "reports success" but changed nothing: the PR reads merged with a commit that holds
# some other change.
other=$(git -C "$proj" rev-parse HEAD)
printf 'x\n' > "$proj/unrelated.txt"; git -C "$proj" add unrelated.txt; git -C "$proj" commit -qm unrelated; git -C "$proj" push -q origin main
pr_merged "$pr" "$(git -C "$proj" rev-parse HEAD)"
assert_eq "H-046: a merge reported as done whose commit holds another change is not confirmed (70)" 70 "$(ship_rc merged "$lane")"
assert_eq "H-046: the ticket is still not done" "OPEN harness:in-progress" "$(istate "$t")"

# ---- H-045, D11: a confirmed merge sets the ticket to done and closes it ------------------------
merge_into main merge >/dev/null
assert_eq "H-046: a merge git shows in the base is confirmed" 0 "$(ship_rc merged "$lane")"
assert_eq "H-045: the ticket is done and closed" "CLOSED harness:done" "$(istate "$t")"
assert_contains "H-046: the ledger records the confirmed merge" "$(jq -r .kind "$run/ledger.jsonl")" ship-merge-confirmed

# ---- H-046 squash merge; D11 close_on_merge false -----------------------------------------------
mkrun draft-pr '{"close_on_merge": false}'
t2=$(issue "second")
ship push "$lane" --ticket "$t2" --title second >/dev/null; pass_ok; ship pr "$lane" >/dev/null
pr2=$(jq -r .pr "$run/ship/$lane.json")
pr_merged "$pr2" "$(merge_into main squash)"
assert_eq "H-046: a squash merge whose commit carries the same change is confirmed" 0 "$(ship_rc merged "$lane")"
assert_eq "D11: with close_on_merge false the ticket is done and left open" "OPEN harness:done" "$(istate "$t2")"

# ---- H-045: post-merge steps the profile does not run keep the ticket in progress ---------------
user_cfg "{\"smoke\": {\"use\": \"s\", \"list\": {\"s\": {\"command\": \"test ! -e $base/smoke-fail\"}}}}"
mkrun draft-pr
t3=$(issue "third")
ship push "$lane" --ticket "$t3" --title third >/dev/null; pass_ok; ship pr "$lane" >/dev/null
merge_into main merge >/dev/null
assert_eq "H-045: a confirmed merge with a smoke test the profile does not run waits for a human (76)" 76 "$(ship_rc merged "$lane")"
assert_eq "H-045: the ticket stays in progress" "OPEN harness:in-progress" "$(istate "$t3")"

# ---- H-050: stage release, the smoke test starts by itself ---------------------------------------
git -C "$proj" push -q origin main:stage
mkrun full '{"stage": {"allow": true, "branch": "stage"}}'
t4=$(issue "fourth")
ship push "$lane" --ticket "$t4" --title fourth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
pr4=$(jq -r .pr "$run/ship/$lane.json")
assert_eq "H-050: with a stage release allowed the PR goes into the stage branch" stage "$(prf "$pr4" .baseRefName)"
assert_eq "D10: a profile that may merge marks the PR ready" false "$(prf "$pr4" .isDraft)"
merge_into stage merge >/dev/null
assert_eq "H-050: the confirmed stage merge runs the smoke test and then sets done" 0 "$(ship_rc merged "$lane")"
assert_contains "H-050: the smoke test started without a human" "$(jq -r .kind "$run/ledger.jsonl")" smoke-passed
assert_eq "H-045: done only after the smoke test passed" "CLOSED harness:done" "$(istate "$t4")"

# ---- H-051: a failed smoke test runs the configured reaction ------------------------------------
: > "$base/smoke-fail"
mkrun full '{"smoke": {"on_fail": "fix"}}'
t5=$(issue "fifth")
ship push "$lane" --ticket "$t5" --title fifth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
merge_into main merge >/dev/null
assert_eq "H-051: a failed smoke test fails the post-merge step (72)" 72 "$(ship_rc merged "$lane")"
assert_eq "H-051: reaction fix: a fix is due for the ticket" "$t5" "$(jq -r 'select(.kind == "smoke-fix-due") | .ticket' "$run/ledger.jsonl")"
assert_eq "H-045: after a failed smoke test the ticket is not done; it waits in blocked" "OPEN harness:blocked" "$(istate "$t5")"
mkrun full '{"smoke": {"on_fail": "revert"}}'
t6=$(issue "sixth")
ship push "$lane" --ticket "$t6" --title sixth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
merge_into main merge >/dev/null
assert_eq "H-051: reaction revert also fails the step (72)" 72 "$(ship_rc merged "$lane")"
git -C "$proj" fetch -q origin
assert_eq "H-051: reaction revert: the change is reverted on the base" "no" \
  "$(git -C "$proj" cat-file -e "origin/main:f$n.txt" 2>/dev/null && echo yes || echo no)"
assert_eq "H-051: the earlier merged changes stay" yes "$(git -C "$proj" cat-file -e "origin/main:f2.txt" 2>/dev/null && echo yes || echo no)"
assert_eq "H-051: the reverted ticket is not done; it waits in blocked" "OPEN harness:blocked" "$(istate "$t6")"

# ---- a push after a fix keeps the open PR and refreshes its Verification block ----------------
mkrun draft-pr
t7=$(issue "seventh")
ship push "$lane" --ticket "$t7" --title seventh >/dev/null; pass_ok; ship pr "$lane" >/dev/null
pr7=$(jq -r .pr "$run/ship/$lane.json")
printf 'fix\n' >> "$wt/f$n.txt"; git -C "$wt" commit -qam fix; git -C "$wt" commit -q --allow-empty -m "finalize($lane): again"
sha=$(git -C "$wt" rev-parse HEAD); "$h" loop "$run" ready "$lane" --worktree "$wt" >/dev/null
prs_before=$(ls "$HO_FAKE_GH_DIR/prs" | grep -c json)
assert_eq "S8-07: a second push after a fix succeeds" 0 "$(ship_rc push "$lane" --ticket "$t7" --title seventh)"
assert_eq "S8-07: the ship record keeps its PR" "$pr7" "$(jq -r .pr "$run/ship/$lane.json")"
assert_eq "S8-07: no second PR is opened" "$prs_before" "$(ls "$HO_FAKE_GH_DIR/prs" | grep -c json)"
assert_contains "H-053: the PR body now shows the new commit" "$(prf "$pr7" .body)" "commit: $sha"
assert_eq "H-055: the new head has no verdict yet, so it is not merged" 70 "$(ship_rc merged "$lane")"

# ---- H-050: the remote merge, only under a profile that may merge -------------------------------
printf '{"validator": "passed", "tests": {"total": 1, "failed": 0}, "ci": "green", "review": "none", "open_questions": 0, "paths": ["f.txt"], "risk": "safe"}\n' > "$base/facts.json"
rm -f "$base/smoke-fail"
user_cfg
pass_ok
assert_eq "H-050: a profile that never merges does not merge (77)" 77 "$(ship_rc merge "$lane" --facts "$base/facts.json")"
mkrun full
t8=$(issue "eighth")
ship push "$lane" --ticket "$t8" --title eighth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
# no fake remote here: GitHub's report of the PR head is stored in the PR file
pf8="$HO_FAKE_GH_DIR/prs/$(jq -r .pr "$run/ship/$lane.json").json"; jq --arg s "$sha" '.headRefOid = $s' "$pf8" > "$pf8.t" && mv "$pf8.t" "$pf8"
assert_eq "H-046: a merge gh reports but git does not show is not done (70)" 70 "$(ship_rc merge "$lane" --facts "$base/facts.json")"
assert_eq "H-046: the ticket stays open" "OPEN harness:in-progress" "$(istate "$t8")"
mkrun full
t9=$(issue "ninth")
ship push "$lane" --ticket "$t9" --title ninth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
assert_eq "H-050: under full with every condition the harness merges, and git confirms it" 0 \
  "$(HO_FAKE_GH_REMOTE="$base/remote.git" ship_rc merge "$lane" --facts "$base/facts.json")"
assert_eq "H-045: the merged ticket is done and closed" "CLOSED harness:done" "$(istate "$t9")"

# ---- H-085: a stop keeps work from reaching the remote ------------------------------------------
mkrun draft-pr
t10=$(issue "tenth")
"$h" state "$run" stop --type hard:now >/dev/null
assert_eq "H-085: under a hard stop nothing is pushed (75)" 75 "$(ship_rc push "$lane" --ticket "$t10" --title tenth)"
assert_eq "H-085: the remote has no branch" none "$(remote_sha "harness/$t10-tenth")"

# ---- home#257 (F14 of home#253): the media the PR adds are linked in its body ----------------
mkrun draft-pr
mkdir -p "$wt/shots"
printf 'png' > "$wt/shots/search page.png"; printf 'png' > "$wt/shots/search-page.png"; printf 'mp4' > "$wt/shots/walk.mp4"
git -C "$wt" add shots && git -C "$wt" commit -qm "screenshots"
git -C "$wt" commit -q --allow-empty -m "finalize($lane): done"
sha=$(git -C "$wt" rev-parse HEAD)
"$h" loop "$run" ready "$lane" --worktree "$wt" >/dev/null
# The remote reads as GitHub; git reaches it on disk through insteadOf.
git -C "$proj" config remote.origin.url https://github.com/acme/app.git
git -C "$proj" config "url.$base/remote.git.insteadOf" https://github.com/acme/app.git
t11=$(issue "eleventh")
ship push "$lane" --ticket "$t11" --title eleventh >/dev/null; pass_ok; ship pr "$lane" >/dev/null
b=$(prf "$(jq -r .pr "$run/ship/$lane.json")" .body)
assert_contains "F14: the PR body has a Media section" "$b" "### Media"
assert_contains "F14: an image shows inline from the pushed commit" "$b" "![shots/search-page.png](https://github.com/acme/app/blob/$sha/shots/search-page.png?raw=true)"
assert_contains "F14: a video is a link" "$b" "[shots/walk.mp4](https://github.com/acme/app/blob/$sha/shots/walk.mp4)"
assert_eq "F14: a file name outside the safe characters is not linked" "" "$(printf '%s' "$b" | grep -F 'search page.png' || true)"
assert_eq "F14: a file the PR does not change is not linked" "" "$(printf '%s' "$b" | grep -F 'shared.txt' || true)"

# ---- home#257 (F22 of home#253): the ship step's PR text goes into the PR body ---------------
mkrun draft-pr
t12=$(issue "twelfth")
mkdir -p "$run/orch/$t12"
printf 'pass\n\nTitle: feat: twelve\n\nBody:\n## What changed\n\nThe eval numbers: recall 0.91.\n' > "$run/orch/$t12/ship.result"
ship push "$lane" --ticket "$t12" --title twelfth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
b=$(prf "$(jq -r .pr "$run/ship/$lane.json")" .body)
assert_contains "F22: the ship step's body is in the PR" "$b" "The eval numbers: recall 0.91."
assert_eq "F22: the result line and the title line are not" "" "$(printf '%s\n' "$b" | grep -E '^(pass|Title: feat)' || true)"
assert_eq "F22: the worker's text comes before the Verification block" yes \
  "$(printf '%s\n' "$b" | awk '/recall 0.91/ { w = NR } /^## Verification/ { v = NR } END { print (w && v && w < v) ? "yes" : "no" }')"
t13=$(issue "thirteenth")
mkrun draft-pr
mkdir -p "$run/orch/$t13"
printf 'pass\nTitle: x\nNo body heading here, just text.\n' > "$run/orch/$t13/ship.result"
ship push "$lane" --ticket "$t13" --title thirteenth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
b=$(prf "$(jq -r .pr "$run/ship/$lane.json")" .body)
assert_contains "F22: with no Body line the text after the result line is used" "$b" "No body heading here, just text."
assert_eq "F22: its Title line is left out" "" "$(printf '%s\n' "$b" | grep -E '^Title: x' || true)"
