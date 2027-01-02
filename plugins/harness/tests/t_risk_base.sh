: "${HO_TESTS_DIR:?start this file with tests/run.sh t_risk_base.sh}"
# F27 of home#253 (home#278): a PR is held as "critical: it holds ticket N" only while ticket N's
# commit is part of the PR's change. Seen on PRs #108 and #110: ticket 100 (critical) was already
# merged into main, yet every later PR built on it was held. A merge the remote base holds is no
# longer in the PR; a squash merge, a base that cannot be fetched or no base at all still hold it
# (security review of PR #187). Real git, a local bare remote; starts no session.
HO_ROOT=$HO_PLUGIN_ROOT
for l in common isolation tickets files config select run term sessions deliver liveness slots flow loop autonomy runtime screen permission intake ship verify stop lifecycle orch; do
  . "$HO_PLUGIN_ROOT/lib/$l.sh"
done
HO_RUN_DIR="$PWD/run" HO_RUN_ID=r1
mkdir -p "$HO_RUN_DIR/orch" "$HO_RUN_DIR/ship"
: > "$HO_RUN_DIR/ledger.jsonl"

g() { git -C "$wt" "$@"; }
commit() { printf '%s\n' "$1" > "$wt/$1" && g add "$1" && g commit -qm "$1" && g rev-parse HEAD; }
# ticket <id> <sha> <risk line>: the orchestrator record, ship record and verdict of a ticket.
ticket() {
  jq -n --arg t "$1" --arg s "$2" --arg w "$wt" '{ticket: $t, lane: ("t" + $t), sha: $s, worktree: $w}' > "$HO_RUN_DIR/orch/$1.json"
  jq -n --arg r "$remote" '{remote: $r, base: "main"}' > "$HO_RUN_DIR/ship/t$1.json"
  mkdir -p "$HO_RUN_DIR/verdicts/t$1"
  jq -n --arg x "$(printf 'passed\n%s\n' "$3")" '{text: $x}' > "$HO_RUN_DIR/verdicts/t$1/$2.json"
}
push_main() { g push -q origin "$1:refs/heads/main"; }

remote="$PWD/remote.git" wt="$PWD/wt"
git init -q --bare -b main "$remote"
git init -q -b main "$wt"
g config user.email t@example.invalid; g config user.name t
g remote add origin "$remote"
commit base >/dev/null; push_main main
start=$(g rev-parse HEAD)

# Ticket 100 (critical) and ticket 104 (safe) built on top of it, as on the integration branch.
g checkout -qb integ
a=$(commit a100)
b=$(commit b104)
ticket 100 "$a" 'Risk: critical - changes the store schema'
ticket 104 "$b" 'Risk: safe - docs only'

assert_contains "F27: while ticket 100 is not on the remote base, ticket 104 holds it" \
  "$(ho_orch_risk 104)" "critical: it holds ticket 100"

# A person merged ticket 100 into main (a merge commit, as on PR #106).
g checkout -q -b m main; g merge -q --no-ff -m "merge 100" "$a"; push_main m
assert_eq "F27: once the remote base holds ticket 100's commit, ticket 104 is judged on its own" safe "$(ho_orch_risk 104)"
assert_eq "F27: and its PR paths no longer list ticket 100's file" '["b104"]' "$(ho_orch_pr_paths 104 t104 "$b")"

# The merge was reverted on main later: the commit stays in the base, so the PR still does not
# carry it, and merging ticket 104 keeps the revert.
g revert --no-edit -m 1 HEAD >/dev/null; push_main m
assert_eq "F27: a later revert on main does not bring ticket 100 back into ticket 104's PR" safe "$(ho_orch_risk 104)"

# Squash merge: main holds ticket 100's change, not its commit, so ticket 104 still waits.
g checkout -q -b sq "$start"; g merge -q --squash "$a"; g commit -qm "squash 100"; g push -q -f origin sq:refs/heads/main
assert_contains "F27: after a squash merge ticket 104 still holds ticket 100 (security review of PR #187)" \
  "$(ho_orch_risk 104)" "critical: it holds ticket 100"

# The base cannot be read: nothing is skipped.
g push -q -f origin m:refs/heads/main
jq '.remote = "/nonexistent/remote.git"' "$HO_RUN_DIR/ship/t104.json" > x.json && mv x.json "$HO_RUN_DIR/ship/t104.json"
assert_contains "F27: a base that cannot be fetched skips nothing" "$(ho_orch_risk 104)" "critical: it holds ticket 100"
jq 'del(.base)' "$HO_RUN_DIR/ship/t104.json" > x.json && mv x.json "$HO_RUN_DIR/ship/t104.json"
assert_contains "F27: a ship record with no base skips nothing" "$(ho_orch_risk 104)" "critical: it holds ticket 100"

# The usual order in a run (review of home#278): ticket 104 reaches its PR while ticket 100 still
# waits for a person, so 104 is held too. Each tick judges 104 again; once a person merges 100,
# the hold ends and the engine's merge decides. A ticket judged critical itself stays held.
jq -n --arg r "$remote" '{remote: $r, base: "main"}' > "$HO_RUN_DIR/ship/t104.json"
mkdir -p "$HO_RUN_DIR/orch/104" "$HO_RUN_DIR/orch/100"
g push -q -f origin "$start:refs/heads/main"
ho_au_profile() { printf '{"merge": "always"}\n'; } # the profile the run started with
ho_orch_h() { # ship merge, ship merged and the ticket, as the wait-merge pass calls them
  case "$1 ${3-}" in
    "ship merge") echo "merge $4" >> "$PWD/merges.log"; return 0 ;;
    "ship merged") return 1 ;;
    "intake text") printf '### Ticket %s (state: in-progress)\ntext\n' "$4"; return 0 ;; # read before the merge (home#468)
  esac
}
jq '.phase = "wait-merge" | .human_merge = true | .risk = "critical"' "$HO_RUN_DIR/orch/104.json" > x.json && mv x.json "$HO_RUN_DIR/orch/104.json"
assert_eq "F27: while ticket 100 is unmerged, ticket 104 waits for a person" "wait 104 merge by a person" "$(ho_orch_wait_merge 104)"
assert_eq "F27: and the engine did not merge it" no "$([ -f "$PWD/merges.log" ] && echo yes || echo no)"
g push -q -f origin m:refs/heads/main
assert_eq "F27: once a person merged ticket 100, the engine merges ticket 104 itself" "end 104 done" "$(ho_orch_wait_merge 104)"
assert_eq "F27: its hold is recorded as ended" 1 "$(grep -c '"critical-hold-ended"' "$HO_RUN_DIR/ledger.jsonl")"
jq '.phase = "wait-merge" | .human_merge = true' "$HO_RUN_DIR/orch/100.json" > x.json && mv x.json "$HO_RUN_DIR/orch/100.json"
rm -f "$PWD/merges.log"
assert_eq "F27: a ticket judged critical itself still waits for a person" "wait 100 merge by a person" "$(ho_orch_wait_merge 100)"
