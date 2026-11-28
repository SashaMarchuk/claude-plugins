# H-051 (reaction to a failed smoke test: revert or fix), H-045 (a ticket is done only after a
# confirmed merge and its post-merge steps), H-070 / D37-FLOW-8 (the selected project config is
# the one the lookup reads). A shipment whose smoke test failed never completes on a later
# "merged" call, and the ticket is blocked for a person; a project on a named config (no
# .harness/config.json) completes when it holds no smoke command. A local bare remote and the
# fake gh; nothing reaches GitHub.
. "$HO_TESTS_DIR/ship-setup.sh"
smoke_user() { user_cfg "{\"smoke\": {\"use\": \"s\", \"list\": {\"s\": {\"command\": \"test ! -e $base/smoke-fail\"}}}}"; }

# ---- H-051: a reverted shipment can never be marked done -----------------------------------------
smoke_user
: > "$base/smoke-fail"
mkrun full '{"smoke": {"on_fail": "revert"}}'
t1=$(issue "first")
ship push "$lane" --ticket "$t1" --title first >/dev/null; pass_ok; ship pr "$lane" >/dev/null
merge_into main merge >/dev/null
assert_eq "H-051: reaction revert fails the post-merge step (72)" 72 "$(ship_rc merged "$lane")"
assert_eq "H-051: the ship record keeps the failed smoke test" revert "$(jq -r '.smoke_failed // ""' "$run/ship/$lane.json")"
assert_eq "H-051: the ticket is blocked for a person, not done" "OPEN harness:blocked" "$(istate "$t1")"
# The rollback brought the base back to green: the smoke test would pass now.
rm -f "$base/smoke-fail"
assert_eq "H-051: a later merged call on the reverted shipment does not complete it (72)" 72 "$(ship_rc merged "$lane")"
assert_contains "H-051: it says the smoke test failed" "$(cat "$base/out")" "smoke test failed"
assert_eq "H-045: the reverted ticket is never done" "OPEN harness:blocked" "$(istate "$t1")"
assert_eq "H-045: no ticket-done record for it" 0 "$(jq -c --arg t "$t1" 'select(.kind == "ship-ticket-done" and .ticket == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"

# ---- H-051: reaction fix: the same shipment does not complete either -------------------------------
: > "$base/smoke-fail"
mkrun full '{"smoke": {"on_fail": "fix"}}'
t2=$(issue "second")
ship push "$lane" --ticket "$t2" --title second >/dev/null; pass_ok; ship pr "$lane" >/dev/null
merge_into main merge >/dev/null
assert_eq "H-051: reaction fix fails the post-merge step (72)" 72 "$(ship_rc merged "$lane")"
rm -f "$base/smoke-fail"
assert_eq "H-051: with a fix due, a later merged call does not complete the shipment (72)" 72 "$(ship_rc merged "$lane")"
assert_eq "H-045: the ticket with a fix due is not done" "OPEN harness:blocked" "$(istate "$t2")"

# ---- H-070: a project on a named config and no smoke command completes -----------------------------
user_cfg
mkrun full
mv "$proj/.harness/config.json" "$proj/.harness/config.team.json"; select_config "$proj" team
t3=$(issue "third")
ship push "$lane" --ticket "$t3" --title third >/dev/null; pass_ok; ship pr "$lane" >/dev/null
merge_into main merge >/dev/null
assert_eq "H-070: with only a named config and no smoke command the merged shipment completes" 0 "$(ship_rc merged "$lane")"
assert_eq "H-045: its ticket is done and closed" "CLOSED harness:done" "$(istate "$t3")"
# A smoke command in the selected named config is still refused (D37-FLOW-8).
mkrun full
jq '.smoke = {use: "s", list: {s: {command: "true"}}}' "$proj/.harness/config.json" > "$proj/.harness/config.team.json"
rm -f "$proj/.harness/config.json"; select_config "$proj" team
t4=$(issue "fourth")
ship push "$lane" --ticket "$t4" --title fourth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
merge_into main merge >/dev/null
assert_eq "D37-FLOW-8: a smoke command in the selected named config is refused (65)" 65 "$(ship_rc merged "$lane")"
assert_contains "D37-FLOW-8: the refusal names the project config" "$(cat "$base/out")" "project config holds a smoke command"

# ---- H-070, D37-FLOW-8: a project on the confirmed default, with no project config at all ----------
# The smoke command comes from the user config and runs; nothing in the project can hold one.
user_cfg "{\"autonomy\": {\"profile\": \"full\"}, \"smoke\": {\"use\": \"s\", \"list\": {\"s\": {\"command\": \"touch $base/smoke-ran; test ! -e $base/smoke-fail\"}}}}"
cfg() { rm -f "$proj/.harness/config.json" "$proj/.harness/config.team.json"; (cd "$proj" && "$h" config select --default >/dev/null); }
mkrun full
assert_eq "H-070 setup: the project holds no config file" "" "$(ls "$proj/.harness"/config*.json 2>/dev/null || true)"
t8=$(issue "eighth")
ship push "$lane" --ticket "$t8" --title eighth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
merge_into main merge >/dev/null
rm -f "$base/smoke-ran" "$base/smoke-fail"
assert_eq "H-070: on the confirmed default the merged shipment completes after its smoke test" 0 "$(ship_rc merged "$lane")"
assert_eq "H-070: the user config's smoke command ran" yes "$([ -e "$base/smoke-ran" ] && echo yes || echo no)"
assert_eq "H-051: the smoke test passed in the ledger" 1 "$(jq -c --arg l "$lane" 'select(.kind == "smoke-passed" and .lane == $l)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
assert_eq "H-045: its ticket is done and closed" "CLOSED harness:done" "$(istate "$t8")"
# The same default with a failing smoke test: the ticket is not done.
: > "$base/smoke-fail"
mkrun full
t9=$(issue "ninth")
ship push "$lane" --ticket "$t9" --title ninth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
merge_into main merge >/dev/null
assert_eq "H-051: on the confirmed default a failed smoke test gives 72" 72 "$(ship_rc merged "$lane")"
assert_eq "H-045: that ticket is blocked, not done" "OPEN harness:blocked" "$(istate "$t9")"
rm -f "$base/smoke-fail"

# ---- Codex P2 (issue #133 item 5): the rollback of a fast-forward merge ---------------------------
# A person fast-forwards the base to the pushed commit. The rollback reverts the lane's commits from
# the base kept before the merge (.pre_merge_base), not the empty range S_SHA..S_SHA.
# The project config again (the confirmed-default case above replaced cfg).
cfg() { jq -n --arg p "$1" --argjson extra "${2:-$E}" '{schemaVersion: 2, autonomy: {profile: $p}} * $extra' > "$proj/.harness/config.json"; select_config "$proj"; }
ff_main() { git -C "$base/remote.git" update-ref refs/heads/main "$1"; }
on_main() { git -C "$base/remote.git" cat-file -e "main:$1" 2>/dev/null && echo yes || echo no; }
reverted() { jq -c --arg l "$lane" 'select(.kind == "smoke-reverted" and .lane == $l)' "$run/ledger.jsonl" | wc -l | tr -d ' '; }
smoke_user
: > "$base/smoke-fail"
mkrun full '{"smoke": {"on_fail": "revert"}}'
t5=$(issue "fifth")
ship push "$lane" --ticket "$t5" --title fifth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
s5=$(jq -r .sha "$run/ship/$lane.json"); old5=$(remote_sha main)
assert_eq "H-051 setup: the base can fast-forward to the pushed commit" 0 "$(git -C "$base/remote.git" merge-base --is-ancestor "$old5" "$s5" && echo 0 || echo 1)"
ff_main "$s5"
assert_eq "H-051: after a fast-forward merge the failed smoke test still gives 72" 72 "$(ship_rc merged "$lane")"
assert_eq "H-051: the fast-forward merge is reverted" 1 "$(reverted)"
assert_eq "H-051: the lane's file is gone from the base" no "$(on_main "f$n.txt")"
assert_eq "H-051: the files from before the merge stay" yes "$(on_main shared.txt)"
assert_eq "H-051: the revert sits on top of the merged commit" 0 "$(git -C "$base/remote.git" merge-base --is-ancestor "$s5" main && echo 0 || echo 1)"

# A fast-forward, then one more commit on the base: that commit is not the one reverted.
: > "$base/smoke-fail"
mkrun full '{"smoke": {"on_fail": "revert"}}'
t6=$(issue "sixth")
ship push "$lane" --ticket "$t6" --title sixth >/dev/null; pass_ok; ship pr "$lane" >/dev/null
s6=$(jq -r .sha "$run/ship/$lane.json")
ff_main "$s6"
git clone -q "$base/remote.git" "$base/o6" 2>/dev/null
printf 'other\n' > "$base/o6/other6.txt"; git -C "$base/o6" add other6.txt; git -C "$base/o6" commit -qm other; git -C "$base/o6" push -q origin main
assert_eq "H-051: a fast-forward followed by another commit: 72" 72 "$(ship_rc merged "$lane")"
assert_eq "H-051: that shipment is reverted" 1 "$(reverted)"
assert_eq "H-051: the lane's file is gone from the base" no "$(on_main "f$n.txt")"
assert_eq "H-051: the later commit's file stays" yes "$(on_main other6.txt)"

# With no base kept from before the merge, the rollback is left to a person.
: > "$base/smoke-fail"
mkrun full '{"smoke": {"on_fail": "revert"}}'
t7=$(issue "seventh")
ship push "$lane" --ticket "$t7" --title seventh >/dev/null; pass_ok; ship pr "$lane" >/dev/null
s7=$(jq -r .sha "$run/ship/$lane.json")
jq 'del(.pre_merge_base)' "$run/ship/$lane.json" > "$base/r7.json" && mv "$base/r7.json" "$run/ship/$lane.json"
ff_main "$s7"
assert_eq "H-051: no kept base: still 72" 72 "$(ship_rc merged "$lane")"
assert_eq "H-051: no kept base: nothing is reverted, the base is unchanged" "0 $s7" "$(reverted) $(remote_sha main)"
assert_eq "H-051: no kept base: a person is asked to revert" 1 \
  "$(jq -c --arg t "revert of ticket $t7 failed" 'select(.kind == "owner-action" and .title == $t)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
rm -f "$base/smoke-fail"
