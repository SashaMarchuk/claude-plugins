: "${HO_TESTS_DIR:?start this file with tests/run.sh t_ship_pin.sh}"
# H-055 (a merge needs an independent validator pass for the change), H-047 / S8-08b (a path on
# the always-a-human list refuses the merge), H-046 (every merge is confirmed through git). The
# remote merge is pinned to the verified commit: a PR head that moved after the pass is never
# merged and never closes the ticket as done. A local bare remote and the fake gh; nothing reaches
# GitHub.
. "$HO_TESTS_DIR/ship-setup.sh"
printf '{"validator": "passed", "tests": {"total": 1, "failed": 0}, "ci": "green", "review": "none", "open_questions": 0, "paths": ["f.txt"], "risk": "safe"}\n' > "$base/facts.json"

# late_commit <file> <text>: someone (a worker, a bot, a person) pushes one more commit to the PR
# branch after the validator pass.
late_commit() {
  local x="$base/x$n" br
  br=$(jq -r .branch "$run/ship/$lane.json")
  git clone -q "$base/remote.git" "$x" 2>/dev/null; git -C "$x" checkout -q "$br"
  mkdir -p "$x/$(dirname "$1")"; printf '%s\n' "$2" > "$x/$1"
  git -C "$x" add "$1"; git -C "$x" commit -qm late; git -C "$x" push -q origin "$br"
}
on_main() { git -C "$proj" fetch -q origin; git -C "$proj" cat-file -e "origin/main:$1" 2>/dev/null && echo yes || echo no; }

# ---- H-055: an unverified commit on the PR head does not reach main -----------------------------
mkrun full
t1=$(issue "first")
ship push "$lane" --ticket "$t1" --title first >/dev/null; pass_ok; ship pr "$lane" >/dev/null
late_commit unverified.txt evil
rc=$(HO_FAKE_GH_REMOTE="$base/remote.git" ship_rc merge "$lane" --facts "$base/facts.json")
assert_eq "H-055: a PR head that moved after the pass is not merged (72)" 72 "$rc"
assert_contains "H-055: the refusal names the moved head" "$(cat "$base/out")" "head moved"
assert_eq "H-055: an unverified commit on the PR head does not reach main" no "$(on_main unverified.txt)"
assert_eq "H-055: the ticket is not done" "OPEN harness:in-progress" "$(istate "$t1")"
assert_contains "H-055: the ledger records the moved head" "$(jq -r .kind "$run/ledger.jsonl")" ship-head-moved
assert_eq "H-055: the ship record keeps the moved head for the orchestrator" "$(remote_sha "$(jq -r .branch "$run/ship/$lane.json")")" "$(jq -r .head_moved "$run/ship/$lane.json")"
assert_eq "H-055: gh is never asked to merge a moved head" "" "$(grep '^pr	merge' "$HO_FAKE_GH_DIR/calls.log" || true)"

# ---- H-047: an always-a-human path added after the pass does not reach main ----------------------
mkrun full '{"autonomy": {"profile": "full", "always_human_paths": [".github/*"]}}'
t2=$(issue "second")
ship push "$lane" --ticket "$t2" --title second >/dev/null; pass_ok; ship pr "$lane" >/dev/null
# the facts as the engine builds them: changed paths from the base to the verified commit
paths=$(git -C "$wt" diff --name-only origin/main "$sha" | jq -Rsc 'split("\n") | map(select(length > 0))')
printf '{"validator":"passed","tests":{"total":1,"failed":0},"ci":"green","review":"none","open_questions":0,"paths":%s,"risk":"safe"}\n' "$paths" > "$base/facts2.json"
late_commit .github/deploy.yml 'on: push'
rc=$(HO_FAKE_GH_REMOTE="$base/remote.git" ship_rc merge "$lane" --facts "$base/facts2.json")
assert_eq "H-047: a late commit with an always-a-human path is not merged (72)" 72 "$rc"
assert_eq "H-047: the always-a-human path does not reach main" no "$(on_main .github/deploy.yml)"
assert_eq "H-047: the ticket is not done" "OPEN harness:in-progress" "$(istate "$t2")"

# ---- the pin itself: a head that moves between the check and the merge --------------------------
# The fake gh honours --match-head-commit as GitHub does: a different head fails the merge.
mkrun full
t3=$(issue "third")
ship push "$lane" --ticket "$t3" --title third >/dev/null; pass_ok; ship pr "$lane" >/dev/null
assert_eq "H-055: under full with an unmoved head the harness merges, and git confirms it" 0 \
  "$(HO_FAKE_GH_REMOTE="$base/remote.git" ship_rc merge "$lane" --facts "$base/facts.json")"
assert_contains "H-055: the merge is pinned to the verified commit" "$(grep '^pr	merge' "$HO_FAKE_GH_DIR/calls.log")" "--match-head-commit	$sha"
assert_eq "H-045: the merged ticket is done and closed" "CLOSED harness:done" "$(istate "$t3")"
mkrun full
t4=$(issue "fourth")
ship push "$lane" --ticket "$t4" --title fourth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
late_commit race.txt late
# the head read before the merge still shows the verified commit; only the merge sees the new head
pr4=$(jq -r .pr "$run/ship/$lane.json")
rc=$(HO_FAKE_GH_REMOTE="$base/remote.git" HO_FAKE_GH_STALE_HEAD="$sha" ship_rc merge "$lane" --facts "$base/facts.json")
assert_eq "H-055: a head that moved between the check and the merge fails the pinned merge (70)" 70 "$rc"
assert_eq "H-055: the raced commit does not reach main" no "$(on_main race.txt)"
assert_eq "H-055: the raced PR stays open" OPEN "$(prf "$pr4" .state)"
assert_eq "H-055: the raced ticket is not done" "OPEN harness:in-progress" "$(istate "$t4")"

# ---- an unreadable PR head fails closed ----------------------------------------------------------
mkrun full
t5=$(issue "fifth")
ship push "$lane" --ticket "$t5" --title fifth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
assert_eq "H-055: a PR head gh cannot report is not merged (70)" 70 "$(ship_rc merge "$lane" --facts "$base/facts.json")"
assert_eq "H-055: the ticket stays open" "OPEN harness:in-progress" "$(istate "$t5")"
assert_eq "H-055: an unreadable head is a retry, not a moved head" null "$(jq -r '.head_moved // null' "$run/ship/$lane.json")"
