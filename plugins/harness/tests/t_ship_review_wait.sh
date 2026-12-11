# home#216 item 5: the reviewer wait of design D69 (H-145 to H-147, task 1.4), minimal core. With
# external_review.reviewer naming a bot of review/review-bots.json, and external_review react or
# ask, "ship merge" merges only after the bot's done sign for the PR head says it found nothing.
# Findings, a sign that cannot be read, no sign within the first limit and no done sign within
# the total limit hold the merge for a person (exit 76, .review_held in the ship record). The
# review-comments step (task 1.5) is not built, so the merge is the only reader of the review.
# The bot's comment below has the shape of a real summary comment (10.12; its edit history shows
# code_review naming the head with status "running" 2 s after the trigger, then "completed").
. "$HO_TESTS_DIR/ship-setup.sh"
printf '{"validator": "passed", "tests": {"total": 1, "failed": 0}, "ci": "green", "open_questions": 0, "paths": ["f.txt"], "risk": "safe"}\n' > "$base/facts.json"
bot=chatgpt-codex-connector
RV='{"external_review": {"mode": "react", "reviewer": "codex"}}'
# summary <sha> <status> <has_any_findings>: the bot's summary comment body
summary() {
  printf '<!-- codex-pull-request-review-summary -->\n<!-- codex-review-state:v1 {"code_review":{"commit_sha":"%s","has_any_findings":%s,"has_unresolved_findings":%s,"status":"%s"},"security_review":{"commit_sha":"%s","has_any_findings":null,"has_unresolved_findings":null,"status":"completed"}} -->\n<!-- codex-security-review:v1 {"blockingSeverityThreshold":"P0","headSha":"%s","mergeGateEnabled":false,"pullRequestNumber":1,"repository":"fake/repo","status":"completed"} -->\n<details>\n<summary><strong>Codex Review Summary</strong>: Completed</summary>\n\nThis comment shows the latest Codex review activity on this pull request.\n</details>\n' \
    "$1" "$3" "$3" "$2" "$1" "$1"
}
comment() { # <login> <body>: a PR comment as gh pr view prints it
  local f="$HO_FAKE_GH_DIR/prs/$pr.json"
  jq --arg l "$1" --arg b "$2" '.comments += [{author: {login: $l}, body: $b}]' "$f" > "$f.t" && mv "$f.t" "$f"
}
review() { # <login> <commit>: a PR review object on that commit
  local f="$HO_FAKE_GH_DIR/prs/$pr.json"
  jq --arg l "$1" --arg c "$2" '.reviews += [{author: {login: $l}, state: "COMMENTED", body: "", commit: {oid: $c}}]' "$f" > "$f.t" && mv "$f.t" "$f"
}
backdate() { # <seconds>: the wait for this head began that long ago
  local f="$run/ship/$lane.json"
  jq --argjson s "$1" '.review_wait.since -= $s' "$f" > "$f.t" && mv "$f.t" "$f"
}
merge_rc() { HO_FAKE_GH_REMOTE="$base/remote.git" ship_rc merge "$lane" --facts "$base/facts.json"; }
merges() { grep -c "^pr	merge	$pr	" "$HO_FAKE_GH_DIR/calls.log" || true; }
held() { jq -r '.review_held.why // ""' "$run/ship/$lane.json"; }
lane_up() { # <config extra>: a run with a PR under full
  mkrun full "$1"
  tk=$(issue "ticket $n")
  ship push "$lane" --ticket "$tk" --title "t$n" >/dev/null; pass_ok; ship pr "$lane" >/dev/null
  pr=$(jq -r .pr "$run/ship/$lane.json")
}

# ---- the data file ------------------------------------------------------------------------------
df="$HO_PLUGIN_ROOT/review/review-bots.json"
assert_eq "D69: review-bots.json ships and holds the bot's account" "$bot" "$(jq -r '.bots.codex.login' "$df")"

# ---- no reviewer (the default): no wait, as before ----------------------------------------------
lane_up '{"external_review": {"mode": "react"}}'
assert_eq "D69: with no reviewer the merge does not wait" 0 "$(merge_rc)"

# ---- a clean done sign for the head merges --------------------------------------------------------
lane_up "$RV"
assert_eq "H-146: with no sign yet the merge waits (70)" 70 "$(merge_rc)"
assert_contains "H-146: the wait names the reviewer" "$(cat "$base/out")" "waits for the reviewer codex"
assert_eq "H-146: nothing is merged while it waits" 0 "$(merges)"
assert_eq "H-146: the wait starts for the PR head" "$sha" "$(jq -r .review_wait.head "$run/ship/$lane.json")"
comment someone-else "$(summary "$sha" completed false)"
assert_eq "H-146: a done sign from another account is no sign" 70 "$(merge_rc)"
comment "$bot" "$(summary "$sha" running null)"
assert_eq "H-146: a review in progress waits" 70 "$(merge_rc)"
comment "$bot" "$(summary "$sha" completed false)"
assert_eq "H-146: a clean done sign for the head merges" 0 "$(merge_rc)"
assert_eq "H-146: the merge ran once" 1 "$(merges)"
assert_eq "H-146: one review-done ledger line" 1 "$(jq -s '[.[] | select(.kind == "review-done")] | length' "$run/ledger.jsonl")"

# ---- a done sign for an older commit is not for the head --------------------------------------
lane_up "$RV"
comment "$bot" "$(summary 0123456789abcdef0123456789abcdef01234567 completed false)"
assert_eq "H-146: a clean sign for another commit waits" 70 "$(merge_rc)"
assert_eq "H-146: no merge on another commit's sign" 0 "$(merges)"

# ---- findings, or a result that cannot tell, hold the merge for a person ------------------------
lane_up "$RV"
comment "$bot" "$(summary "$sha" completed true)"
assert_eq "D69 (1.5 not built): a review with findings holds the merge (76)" 76 "$(merge_rc)"
assert_contains "D69: the hold names the findings" "$(held)" "findings"
assert_eq "D69: nothing is merged with findings" 0 "$(merges)"
lane_up "$RV"
comment "$bot" "$(summary "$sha" completed null)"
assert_eq "D69: a done sign that cannot tell holds the merge" 76 "$(merge_rc)"
assert_eq "D69: nothing is merged on an unclear sign" 0 "$(merges)"
lane_up "$RV"
comment "$bot" "$(summary "$sha" completed false)"
review "$bot" "$sha"
assert_eq "D69: a review object by the bot on the head holds the merge" 76 "$(merge_rc)"
lane_up "$RV"
comment "$bot" "<!-- codex-review-state:v1 {not json} -->"
assert_eq "D69: an unreadable state block is no sign: it waits" 70 "$(merge_rc)"

# ---- the limits -------------------------------------------------------------------------------
lane_up "$RV"
assert_eq "setup: it waits" 70 "$(merge_rc)"
backdate 50
assert_eq "H-146: within the first limit (60 s) it still waits" 70 "$(merge_rc)"
backdate 11
assert_eq "H-146: no sign within the first limit holds the merge" 76 "$(merge_rc)"
assert_contains "H-146: the hold says no sign came" "$(held)" "no sign"
assert_eq "H-146: nothing is merged after the silent first limit" 0 "$(merges)"
lane_up "$RV"
comment "$bot" "$(summary "$sha" running null)"
assert_eq "setup: it waits" 70 "$(merge_rc)"
backdate 1180
assert_eq "H-146: a started review within the total limit (20 min) waits" 70 "$(merge_rc)"
backdate 21
assert_eq "H-146: a started review not done within the total limit holds the merge" 76 "$(merge_rc)"
assert_contains "H-146: the hold names the total limit" "$(held)" "20 minutes"
lane_up '{"external_review": {"mode": "react", "reviewer": "codex", "wait": {"first_signal_seconds": 5, "total_minutes": 1}}}'
assert_eq "setup: it waits" 70 "$(merge_rc)"
backdate 6
assert_eq "H-146: the first limit is a setting" 76 "$(merge_rc)"
# A late clean sign still merges after the hold was handled (a person's new ready label).
jq 'del(.review_held)' "$run/ship/$lane.json" > "$run/ship/$lane.json.t" && mv "$run/ship/$lane.json.t" "$run/ship/$lane.json"
comment "$bot" "$(summary "$sha" completed false)"
assert_eq "H-146: a clean sign that came late merges" 0 "$(merge_rc)"

# ---- no wait when review is ignored, or for a reviewer with no entry --------------------------
lane_up '{"external_review": {"mode": "ignore", "reviewer": "codex"}}'
assert_eq "H-146: external review set to ignore does not wait" 0 "$(merge_rc)"
lane_up '{"external_review": {"mode": "react", "reviewer": "ci-reviewer"}}'
assert_eq "H-145: a reviewer with no entry (a check-run reviewer) waits only for the checks" 0 "$(merge_rc)"
assert_eq "H-145: one ledger line says so" 1 "$(jq -s '[.[] | select(.kind == "review-wait-checks")] | length' "$run/ledger.jsonl")"
