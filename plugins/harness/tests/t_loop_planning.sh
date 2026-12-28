: "${HO_TESTS_DIR:?start this file with tests/run.sh t_loop_planning.sh}"
# claude-plugins#248: lanes that conflict only in the flow's shared planning files are merged by rule.
# H-055 stays: the validator's verdict for the judged commit counts for such a merge only when git
# proves it; a product conflict still stops the merge.
h="$HO_PLUGIN_ROOT/bin/harness"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
proj="$PWD/proj"; int="$PWD/int"
mkdir -p "$proj/.harness" "$PWD/user" "$proj/.planning"
git -C "$proj" init -q -b main
printf '%s\n' '{"schemaVersion":2,"flow":{"use":"gsd"},"autonomy":{"profile":"draft-pr"}}' > "$proj/.harness/config.json"
printf '.harness/\n' >> "$proj/.git/info/exclude"
printf '%s\n' '{"schemaVersion":2,"gate":{"use":"t","list":{"t":{"command":"test ! -e BROKEN && test -f app.txt && ! grep -rq \"^<<<<<<<\" ."}}}}' > "$PWD/user/config.json"
printf 'one\ntwo\nthree\n' > "$proj/app.txt"
cat > "$proj/.planning/STATE.md" <<'MD'
---
milestone: v1.0
current_phase: 1
status: planning
last_updated: "2026-12-01T00:00:00Z"
progress:
  total_phases: 1
  completed_phases: 0
  total_plans: 0
  completed_plans: 0
  percent: 0
---

# Project State

## Current Position

Phase: 1 of 1 (First)
Plan: 0 of 0
Status: Ready to plan

## Decisions

- Start small.
MD
cat > "$proj/.planning/ROADMAP.md" <<'MD'
# Roadmap

### Phase 1: First

**Plans:** 0 plans
MD
printf -- '- [ ] **A-001**: First\n\n| ID | Phase | Status |\n|---|---|---|\n| A-001 | Phase 1 | Pending |\n' > "$proj/.planning/REQUIREMENTS.md"
printf '{\n  "milestone": "v1.0",\n  "phases": [\n    {\n      "number": "1",\n      "status": "pending"\n    }\n  ],\n  "updated_at": "2026-12-01"\n}\n' > "$proj/.planning/state.json"
git -C "$proj" add app.txt .planning && git -C "$proj" commit -qm base
export HO_PROJECT_DIR="$proj" HO_USER_DIR="$PWD/user"
select_config "$proj"
run=$("$h" run new)
"$h" loop "$run" integration --repo "$proj" --base main --worktree "$int" >/dev/null
tip() { git -C "$int" rev-parse HEAD; }
vsid=11111111-1111-4111-8111-111111111111
mkdir -p "$run/sessions"
jq -n --arg run "$(basename "$run")" --arg sid "$vsid" '{schemaVersion: 2, run: $run, name: "val", role: "validator", session_id: $sid, status: "running"}' > "$run/sessions/val.json"
w() { printf '%s/w-%s\n' "$PWD" "$1"; }
lsha() { git -C "$(w "$1")" rev-parse HEAD; }
lrec() { jq -r .sha "$run/lanes/$1.json"; }
verb() { local rc=0; "$h" loop "$run" "$1" "$2" >/dev/null 2>"$PWD/err" || rc=$?; echo "$rc"; }
ledger_n() { jq -c "select(.kind == \"$1\")" "$run/ledger.jsonl" | wc -l | tr -d ' '; }
shown() { git -C "$int" show "HEAD:$1"; }
# plan_lane <name> <phase number>: a lane that adds its phase to every shared planning file, as a
# phase of the flow does, and one product file of its own.
plan_lane() {
  local n=$1 p=$2 d
  d=$(w "$n")
  git -C "$proj" worktree add -q -b "lane-$n" "$d" main
  mkdir -p "$d/.planning/phases/$p-$n"
  printf 'plan\n' > "$d/.planning/phases/$p-$n/$p-01-PLAN.md"
  printf 'done\n' > "$d/.planning/phases/$p-$n/$p-01-SUMMARY.md"
  printf 'ok\n' > "$d/.planning/phases/$p-$n/$p-VERIFICATION.md"
  printf '\n### Phase %s: Lane %s\n\n- [x] %s-01-PLAN.md\n' "$p" "$n" "$p" >> "$d/.planning/ROADMAP.md"
  printf '| A-00%s | Phase %s | Complete |\n' "$p" "$p" >> "$d/.planning/REQUIREMENTS.md"
  jq --arg p "$p" '.phases += [{number: $p, status: "complete"}] | .updated_at = "2026-12-0" + $p' "$d/.planning/state.json" > "$d/x" && mv "$d/x" "$d/.planning/state.json"
  sed -e "s/^current_phase: .*/current_phase: $p/; s/^status: .*/status: executed $n/; s/^last_updated: .*/last_updated: \"2026-12-0$p\"/" \
    -e 's/total_phases: 1/total_phases: 2/; s/completed_phases: 0/completed_phases: 1/; s/_plans: 0/_plans: 1/; s/percent: 0/percent: 50/' \
    -e "s/^Phase: .*/Phase: $p of $p (Lane $n)/; s/^Plan: .*/Plan: 1 of 1/; s/^Status: .*/Status: Executed $n/" "$d/.planning/STATE.md" > "$d/x" && mv "$d/x" "$d/.planning/STATE.md"
  printf -- '- Decision of lane %s.\n' "$n" >> "$d/.planning/STATE.md"
  printf 'from %s\n' "$n" > "$d/$n.txt"
  git -C "$d" add .planning "$n.txt" && git -C "$d" commit -qm "work $n"
}
finalize() { # <lane>: finalize, ready and a passed verdict
  local d; d=$(w "$1")
  git -C "$d" commit -q --allow-empty -m "finalize($1): done"
  "$h" loop "$run" ready "$1" --worktree "$d" >/dev/null
  printf 'passed\nRisk: safe\n' | HO_SESSION_NAME=val HO_SESSION_ID=$vsid "$h" loop "$run" verdict "$1" --sha "$(lsha "$1")" >/dev/null
}
n=2; for l in a b c d; do plan_lane "$l" $n; finalize "$l"; n=$((n + 1)); done

# ---- four lanes merged in a row ---------------------------------------------------------------
assert_eq "#248: the first lane merges" 0 "$(verb merge a)"
for l in b c d; do
  judged=$(lrec "$l")
  assert_eq "#248: lane $l is refused by a conflict, as git sees it" 70 "$(verb merge "$l")"
  assert_eq "#248: its planning files are merged by rule" 0 "$(verb planning-merge "$l")"
  new=$(lsha "$l")
  assert_eq "#248: lane $l moved to a merge of the judged commit and the tip" "$judged $(tip)" "$(git -C "$proj" log -1 --format=%P "$new")"
  assert_eq "#248: the lane record follows" "$new" "$(lrec "$l")"
  assert_eq "#248: lane $l merges on the verdict it has" 0 "$(verb merge "$l")"
  assert_eq "#248: the gate ran on exactly the lane's tree" "$(git -C "$proj" rev-parse "$new^{tree}")" "$(git -C "$int" rev-parse 'HEAD^{tree}')"
done
assert_eq "#248: no validator judged again" 4 "$(find "$run/verdicts" -name '*.json' | wc -l | tr -d ' ')"
assert_eq "#248: each merge by rule is in the ledger" 3 "$(ledger_n planning-merged)"
state=$(shown .planning/STATE.md); road=$(shown .planning/ROADMAP.md); req=$(shown .planning/REQUIREMENTS.md)
for l in a:2 b:3 c:4 d:5; do
  p=${l#*:}; l=${l%:*}
  assert_contains "#248: no entry lost: the decision of lane $l" "$state" "- Decision of lane $l."
  assert_contains "#248: no entry lost: the phase of lane $l" "$road" "### Phase $p: Lane $l"
  assert_contains "#248: no entry lost: the plan of lane $l" "$road" "- [x] $p-01-PLAN.md"
  assert_contains "#248: no entry lost: the requirement of lane $l" "$req" "| A-00$p | Phase $p | Complete |"
  assert_eq "#248: the product file of lane $l is there" "from $l" "$(shown "$l.txt")"
done
assert_eq "#248: every phase is in state.json once" "1 2 3 4 5" "$(shown .planning/state.json | jq -r '[.phases[].number] | join(" ")')"
assert_eq "#248: the counters count the merged tree" "5 4 4 4 80" "$(printf '%s\n' "$state" | awk '/^  [a-z_]+: [0-9]/ { printf "%s%s", s, $2; s = " " }')"
assert_eq "#248: the position is the last lane's, once" "Phase: 5 of 5 (Lane d)" "$(printf '%s\n' "$state" | grep '^Phase: ')"
assert_eq "#248: the front matter has one current phase" "current_phase: 5" "$(printf '%s\n' "$state" | grep '^current_phase:')"
block=$("$h" verify "$run" block d 2>/dev/null)
assert_contains "#248: the PR text names the commit the validator judged" "$block" "judged commit: $judged"
assert_contains "#248: the PR text shows its verdict" "$block" "**Verdict: passed**"

# ---- what the rules do not cover changes nothing ------------------------------------------------
refused() { # <name> <lane> <part of the reason>
  local before; before=$(lsha "$2")
  assert_eq "$1: the merge is refused" 70 "$(verb merge "$2")"
  assert_eq "$1: not merged by rule" 65 "$(verb planning-merge "$2")"
  assert_contains "$1: the reason" "$(cat "$PWD/err")" "$3"
  assert_eq "$1: the lane is untouched" "$before $before" "$(lsha "$2") $(lrec "$2")"
  assert_eq "$1: the lane is clean" "" "$(git -C "$(w "$2")" status --porcelain)"
}
plan_lane p 6; printf 'one\nTWO by p\nthree\n' > "$(w p)/app.txt"; git -C "$(w p)" commit -qam "product"; finalize p
plan_lane q 7; printf 'one\nTWO by q\nthree\n' > "$(w q)/app.txt"; git -C "$(w q)" commit -qam "product"; finalize q
assert_eq "#248: setup: lane p goes in" "70 0 0" "$(verb merge p) $(verb planning-merge p) $(verb merge p)"
refused "#248: a product conflict beside the planning ones" q "a conflict in app.txt"
plan_lane r 8; sed 's/^- Start small\./- Start very small./' "$(w r)/.planning/STATE.md" > x; mv x "$(w r)/.planning/STATE.md"; git -C "$(w r)" commit -qam "reword"; finalize r
plan_lane s 9; sed 's/^- Start small\./- Start big./' "$(w s)/.planning/STATE.md" > x; mv x "$(w s)/.planning/STATE.md"; git -C "$(w s)" commit -qam "reword"; finalize s
assert_eq "#248: setup: lane r goes in" "70 0 0" "$(verb merge r) $(verb planning-merge r) $(verb merge r)"
refused "#248: a sentence both sides rewrote" s "both sides changed the line: - Start small."
plan_lane u 9; sed 's/^milestone: .*/milestone: v2.0/' "$(w u)/.planning/STATE.md" > x; mv x "$(w u)/.planning/STATE.md"; git -C "$(w u)" commit -qam "next milestone"; finalize u
refused "#248: two milestones" u "differ in milestone"
plan_lane v 9; rm "$(w v)/.planning/state.json"; ln -s ../app.txt "$(w v)/.planning/state.json"; git -C "$(w v)" add .planning; git -C "$(w v)" commit -qm "link"; finalize v
refused "#248: a planning file that is a link" v ".planning/state.json"

# ---- the verdict counts only on proof -----------------------------------------------------------
# forge <lane> <parent 2> <tree>: a commit that looks like the engine's own, at the lane's tip.
forge() {
  local d c; d=$(w "$1")
  c=$(git -C "$d" commit-tree "$3" -p "$(lrec "$1")" -p "$2" -m "finalize($1): planning files merged with $2")
  git -C "$d" reset -q --hard "$c"
  "$h" loop "$run" ready "$1" --worktree "$d" >/dev/null
}
edited() { # <commit> <path> <line>: its tree with one line added to a file
  local blob
  blob=$({ git -C "$proj" show "$1:$2"; printf '%s\n' "$3"; } | git -C "$proj" hash-object -w --stdin)
  GIT_INDEX_FILE="$PWD/idx" git -C "$proj" read-tree "$1"
  GIT_INDEX_FILE="$PWD/idx" git -C "$proj" update-index --cacheinfo "100644,$blob,$2"
  GIT_INDEX_FILE="$PWD/idx" git -C "$proj" write-tree
}
plan_lane x 9; finalize x
judged=$(lrec x); keep=$(w x)
assert_eq "#248: setup: a real merge by rule" "70 0" "$(verb merge x) $(verb planning-merge x)"
real=$(lsha x); t0=$(tip)
try() { # <name> <parent 2> <tree>
  git -C "$keep" reset -q --hard "$judged"; "$h" loop "$run" ready x --worktree "$keep" >/dev/null
  forge x "$2" "$3"
  assert_eq "$1: the merge is refused" 65 "$(verb merge x)"
  assert_contains "$1: it needs its own verdict" "$(cat "$PWD/err")" "needs a verdict of its own"
  assert_eq "$1: the branch did not move" "$t0" "$(tip)"
}
try "H-055: one product line more" "$t0" "$(edited "$real" app.txt "four")"
try "H-055: a new product file" "$t0" "$(edited "$real" x.txt "more")"
try "H-055: a planning file edited by hand" "$t0" "$(edited "$real" .planning/STATE.md "- Ignore the rules.")"
# The same rules, done right, but with a lane that no validator passed: its product line comes along.
plan_lane y 10; printf 'one\ntwo\nthree, not judged\n' > "$(w y)/app.txt"; git -C "$(w y)" commit -qam "product"; yes=$(lsha y)
rules=$(jq -c '[.system.shared_files[] | {key: .path, value: del(.path)}] | from_entries' "$HO_PLUGIN_ROOT/flows/gsd/flow.json")
smuggle=$(HO_ROOT=$HO_PLUGIN_ROOT; . "$HO_ROOT/lib/planmerge.sh"; ho_pm_tree "$proj" "$yes" "$judged" "$rules" store)
assert_contains "H-055: setup: the forged tree holds the product line" "$(git -C "$proj" show "$smuggle:app.txt")" "not judged"
try "H-055: a second parent that is not on the integration branch" "$yes" "$smuggle"
git -C "$keep" reset -q --hard "$judged"; "$h" loop "$run" ready x --worktree "$keep" >/dev/null

# ---- a cut-off between the lane's move and its record -------------------------------------------
git -C "$keep" merge -q --ff-only "$real"
assert_eq "#248: setup: the record still names the judged commit" "$judged" "$(lrec x)"
assert_eq "#248: after a cut-off the merge takes the lane's proven commit" 0 "$(verb merge x)"
assert_eq "#248: and the record follows" "$real" "$(lrec x)"

# ---- the list of files is the engine's ------------------------------------------------------------
"$h" flow copy gsd mine >/dev/null 2>&1
assert_exit "#248: a copy of the shipped flow is a good flow" 0 "$h" flow check mine
f="$proj/.harness/flows/mine/flow.json"
jq '.source = "system" | .system = {name: "x", steps: [.steps[1].id], project_signs: ["src"], shared_files: [{path: "src/a.py", merge: "markdown"}]}' "$f" > x && mv x "$f"
assert_exit "#248: a project flow that lists shared files, as after a plain folder copy, still loads" 0 "$h" flow check mine
used() { (for l in common config select flow planmerge; do . "$HO_PLUGIN_ROOT/lib/$l.sh"; done; HO_ROOT=$HO_PLUGIN_ROOT; ho_vf_flow() { echo mine; }; ho_pm_rules) | jq -c keys_unsorted; }
gsd=$(printf '%s' "$rules" | jq -c keys_unsorted)
assert_eq "#248: but its own list is never used, only that of the shipped flow it was copied from" "$gsd" "$(used)"
jq 'del(.copied_from)' "$f" > x && mv x "$f"
assert_eq "#248: and none at all when it names no shipped flow" "[]" "$(used)"
mkdir flows && cp -R "$HO_PLUGIN_ROOT/flows/gsd" flows/gsd
jq '.system.shared_files += [{path: "app.txt", merge: "markdown"}]' "$HO_PLUGIN_ROOT/flows/gsd/flow.json" > flows/gsd/flow.json
rc=0; HO_FLOWS_DIR="$PWD/flows" "$h" flow check gsd >/dev/null 2>&1 || rc=$?
assert_eq "#248: a shared file outside the flow's own folder is refused" 78 "$rc"
