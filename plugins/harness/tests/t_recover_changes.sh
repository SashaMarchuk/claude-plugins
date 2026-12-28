: "${HO_TESTS_DIR:?start this file with tests/run.sh t_recover_changes.sh}"
# The recovery context pack carries the ticket text a session gets (H-022, H-144; D14): a
# writer's accepted change is in it, and a change the run did not accept (here one its author
# sent to a new ticket) never is. GitHub backend on the fake gh.
. "$HO_TESTS_DIR/sessions-setup.sh"
pcfg="$proj/.harness/config.json"
jq '.recovery = {waits_seconds: [0, 0, 0], late_hours: 0}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
export HO_FAKE_GH_DIR="$base/gh" HO_TICKETS_SOURCE=github HO_TICKETS_REPO=fake/repo
mkdir -p "$HO_FAKE_GH_DIR"
printf '{"harness-bot": "write", "alice": "write"}\n' > "$HO_FAKE_GH_DIR/perms.json"
# The readiness judge answers at once (no hold for it).
itick() { [ ! -f "$run/intake/poll.json" ] || touch -t 200001010000 "$run/intake/poll.json"
  HO_FAKE_CLAUDE_HOLD= HO_FAKE_CLAUDE_STDOUT='{"ready": true, "questions": []}' "$h" intake "$run" tick; }
printf '## Outcome\nExport reports as CSV.\n\n## Scope\nsrc/report.sh\n\n## Acceptance criteria\nA test exports one report.\n' > "$base/body.md"
t=$("$h" tickets add "Recover with changes" "$base/body.md" ready | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
out=$(itick)
assert_contains "setup: the ticket is taken" "$out" "start $t"
printf 'harness:new-ticket\nNot for this work: a PDF export.\n' > "$base/c1.md"
HO_FAKE_GH_USER=alice gh issue comment "$t" --repo fake/repo --body-file "$base/c1.md" >/dev/null
printf 'Also export the totals row.\n' > "$base/c2.md"
HO_FAKE_GH_USER=alice gh issue comment "$t" --repo fake/repo --body-file "$base/c2.md" >/dev/null
out=$(itick)
assert_contains "setup: one change became a new ticket" "$out" "change-ticket $t"
assert_contains "setup: one change was accepted" "$out" "change-applied $t"

launch w1 --ticket "$t" >/dev/null
p=$(rec w1 .pid); ho_test_kill "$p"; wait_gone "$p" || true
i=0; while [ "$("$h" session "$run" status w1 | jq -r .liveness)" != dead ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
out=$("$h" recover "$run" tick)
assert_contains "setup: a new session starts with the context pack" "$out" "new"
pack="$run/recovery/$t.pack.md"
assert_contains "H-020: the recovery pack carries the accepted change" "$(cat "$pack")" "Also export the totals row."
assert_eq "H-022 H-144: the recovery pack never carries the change that was not accepted" "" "$(grep -F 'a PDF export' "$pack" || true)"
