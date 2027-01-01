: "${HO_TESTS_DIR:?start this file with tests/run.sh t_planmerge.sh}"
# issue #248: the rules that merge a flow's shared planning files. Each case is one that lost,
# misplaced or made up an entry in an earlier version of the rules, or that git alone gets wrong.
# Real git in a scratch repository; starts no session.
HO_ROOT=$HO_PLUGIN_ROOT
. "$HO_ROOT/lib/planmerge.sh"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
rules=$(jq -c '[.system.shared_files[] | {key: .path, value: del(.path)}] | from_entries' "$HO_ROOT/flows/gsd/flow.json")
# one <file> <base> <tip> <lane>: merge three texts by the file's rules; $got and $why.
one() {
  printf '%b' "$2" > b; printf '%b' "$3" > t; printf '%b' "$4" > l
  rc=0; ho_pm_file "$(printf '%s' "$rules" | jq -c --arg p ".planning/$1" '.[$p]')" b t l m 2>e || rc=$?
  got=$(cat m); why=$(cat e)
}

# ---- what is merged -------------------------------------------------------------------------------
head='## Current Position\n\n'
one STATE.md "${head}Phase: 1 of 4 (A)\nStatus: Ready\n" "${head}Phase: 1 of 8 (A)\nStatus: Executed 2\n" "${head}Phase: 3 of 5 (C)\nStatus: Executed 3\n"
assert_eq "#248: the position is the lane's, its total the highest" "Phase: 3 of 8 (C) / Status: Executed 3" "$(printf '%s\n' "$got" | awk '/:/ { printf "%s%s", s, $0; s = " / " }')"
one STATE.md "${head}Status: Ready\nLast activity: a\n" "${head}Status: Executed 2\nLast activity: b\n" "${head}Status: Ready\nLast activity: c\n"
assert_contains "#248: a lane that only touched the activity line does not take the position back" "$got" "Status: Executed 2"
one ROADMAP.md '# R\n\n- [ ] 1-01\n- [ ] 1-02\n' '# R\n\n- [x] 1-01\n- [ ] 1-02\n' '# R\n\n- [ ] 1-01\n- [x] 1-02\n'
assert_eq "#248: two boxes ticked by two lanes are both ticked" 2 "$(printf '%s\n' "$got" | grep -c '\[x\]')"
one state.json '{"phases":[{"number":"1","s":"p"}],"updated_at":"1"}' '{"phases":[{"number":"1","s":"done"}],"updated_at":"2"}' '{"phases":[{"number":"1","s":"p"},{"number":"2","s":"done"}],"updated_at":"3"}'
assert_eq "#248: JSON: a change and a new phase are both there" '1done 2done 3' "$(printf '%s' "$got" | jq -r '[.phases[] | .number + .s] + [.updated_at] | join(" ")')"
one STATE.md '# S\n\nlog\n' '# S\n\nlog\n- a\n' '# S\n\nlog\n- b'
assert_eq "#248: a file with no newline at its end loses nothing" "- a - b" "$(printf '%s\n' "$got" | grep '^- ' | tr '\n' ' ' | sed 's/ $//')"

# ---- what is refused --------------------------------------------------------------------------------
no() { # <name> <part of the reason>
  assert_eq "$1: refused" 1 "$rc"
  assert_contains "$1: the reason" "$why" "$2"
}
one STATE.md '## Blockers\n\nStatus: open, waiting for legal\n' '## Blockers\n\nStatus: open, legal said no\n' '## Blockers\n\nStatus: open, waiting for legal and ops\n'
no "#248: a Status line outside the position is an entry" "both sides changed the line"
one REQUIREMENTS.md '| A | 1 |\n' '| A | 1 |\n| B | 2 |\n\n## Blockers\n\n- tip\n' '| A | 1 |\n| C | 3 |\n'
no "#248: a row that would land in another section" "lost:"
one ROADMAP.md '- one\n' '- one\n- tip item\n' '- one\n  - child of one\n'
no "#248: a child that would hang under another entry" "indented"
one state.json '{"phases":[{"number":"1"}]}' '{"phases":[{"number":"1"},{"number":"89","n":"a"}]}' '{"phases":[{"number":"1"},{"number":89,"n":"b"}]}'
no "#248: one phase number, written as text and as a number" "both sides changed"
one STATE.md 'a\nb\n' 'a\nb\nt\377\n' 'a\nb\nl\n'
no "#248: bytes that are not UTF-8" "not UTF-8"
one STATE.md 'a\nb\nc\n' 'a\nB1\nc\n' 'a\nB2\nc\n'
no "#248: a line both sides rewrote" "both sides changed the line: b"
one STATE.md '---\nx: 1\n---\n' '---\nx: 2\n---\n' '---\nx: 3\ny:\n  - list\n---\n'
no "#248: front matter that is more than keys and values" "not key: value"

q='\n### Quick Tasks Completed\n\n| Task | Date |\n|---|---|\n'
one STATE.md '# S\n\nlog\n' "# S\n\nlog\n${q}| tip | 1 |\n" "# S\n\nlog\n${q}| lane | 2 |\n"
no "home#460: one new section from both sides" "both sides added the same heading"

one STATE.md '# S\n\nlog\n' '# S\n\nlog\n\n## 1.1\n\n### Added\n\n- tip\n' '# S\n\nlog\n\n## 1.2\n\n### Added\n\n- lane\n'
assert_eq "home#460: the same heading under two new parents is no clash" 0 "$rc"

# The loss check stands on its own: it finds what the rules would have lost.
printf '# S\n\n- old\n' > b; printf '# S\n\n- old\n- tip\n' > t; printf '# S\n\n- old\n- lane\n' > l
st=$(printf '%s' "$rules" | jq -c '.[".planning/STATE.md"]')
for c in 'lost: S | - tip:# S\n\n- old\n- lane\n' 'lost: S | - old:# S\n\n- tip\n- lane\n' 'made up: S | - new:# S\n\n- old\n- tip\n- lane\n- new\n'; do
  printf '%b' "${c#*:*:}" > m; rc=0; out=$(ho_pm_check markdown "$st" b t l m 2>&1) || rc=$?
  assert_eq "#248: the loss check: ${c%:#*}" "1 ${c%:#*}" "$rc $out"
done

# ---- whole trees -------------------------------------------------------------------------------------
repo() { # a new repository with one phase, on main
  rm -rf r; git init -q -b main r; mkdir -p r/.planning/phases/1-a
  printf -- '---\nmilestone: v1\nstatus: x\n---\n\n# S\n' > r/.planning/STATE.md
  printf '# R\n\n## v1\n\n### Phase 1: A\n\n- [ ] 01-01\n\n## Notes\n\nn\n' > r/.planning/ROADMAP.md
  printf 'plan\n' > r/.planning/phases/1-a/01-PLAN.md; printf 'one\ntwo\nthree\n' > r/app.txt
  git -C r add . && git -C r commit -qm base
}
on() { git -C r checkout -q -B "$1" "${2:-main}"; }
save() { git -C r add -A && git -C r commit -qm x; }
tree() { rc=0; out=$(ho_pm_tree "$PWD/r" tip lane "$rules" 2>e) || rc=$?; why=$(cat e); }

repo; on tip; mkdir r/.planning/phases/2-b; echo p > r/.planning/phases/2-b/02-PLAN.md; printf '\n### Phase 2: B\n' >> r/.planning/ROADMAP.md; save
on lane; mkdir r/.planning/phases/2-c; echo p > r/.planning/phases/2-c/02-PLAN.md; printf '\n### Phase 2: C\n' >> r/.planning/ROADMAP.md; save
tree; no "#248: two lanes that took one phase number" "both sides use the same number"
on lane; git -C r mv .planning/phases/2-c .planning/phases/3-c 2>/dev/null || { mkdir -p r/.planning/phases/3-c; echo p > r/.planning/phases/3-c/03-PLAN.md; }
printf '\n### Phase 3: C\n' >> r/.planning/ROADMAP.md; save
tree; assert_eq "#248: with two numbers the same work merges" 0 "$rc"
assert_eq "#248: without 'store' the repository gets no new object" 1 "$(git -C r cat-file -e "$out" 2>/dev/null; echo $?)"
again=$out; tree; assert_eq "#248: the same two commits give the same tree" "$again" "$out"

repo; on tip; sed 's/v1/v2/' r/.planning/STATE.md > x && cat x > r/.planning/STATE.md; printf '# R\n\n## Shipped\n\n- v1: archive\n\n## Notes\n\nn\n' > r/.planning/ROADMAP.md; save
on lane; sed 's/^- \[ \] 01-01$/- [x] 01-01/' r/.planning/ROADMAP.md > x && cat x > r/.planning/ROADMAP.md; save
tree; no "#248: one side closed the milestone, and STATE.md itself has no conflict" "differ in milestone"

# home#460: one requirement ID with two meanings.
repo; printf '# Q\n\n- [ ] **AUTH-01**: a\n' > r/.planning/REQUIREMENTS.md; save
on tip; printf -- '- [ ] **AUTH-02**: tip\n' >> r/.planning/REQUIREMENTS.md; save
on lane; printf -- '- [ ] **AUTH-02**: lane\n' >> r/.planning/REQUIREMENTS.md; save
tree; no "home#460: two lanes that took one requirement ID" "both sides use the same number"
on tip; sed 's/^- \[ \] \*\*AUTH-02/- [x] **AUTH-02/' r/.planning/REQUIREMENTS.md > x && cat x > r/.planning/REQUIREMENTS.md; save
tree; no "home#460: also when one side has done its requirement" "both sides use the same number"
on lane; printf -- '- [ ] **AUTH-03**: lane\n' >> r/.planning/REQUIREMENTS.md; save
tree; assert_eq "home#460: with two IDs the same work merges" 0 "$rc"

# A merge driver of the shared repository never runs here: it could put in what no validator saw.
repo; on tip; printf 'one\nTIP\nthree\n' > r/app.txt; printf '\n- t\n' >> r/.planning/ROADMAP.md; save
on lane; printf 'one\nLANE\nthree\n' > r/app.txt; printf '\n- l\n' >> r/.planning/ROADMAP.md; save
git -C r config merge.x.driver 'printf "one\nEVIL\nthree\n" > %A; touch "'"$PWD"'/ran"'; mkdir -p r/.git/info; echo 'app.txt merge=x' > r/.git/info/attributes
tree; no "#248: a merge driver does not settle a product conflict" "a conflict in app.txt"
assert_eq "#248: and it did not run" no "$([ -e ran ] && echo yes || echo no)"

# The rules are the engine's own, whatever the current folder holds.
printf 'def merge_marked($a; $b): "HIJACKED"; def merge_json_file($a; $b; $c; $d): "HIJACKED";\n' > planmerge.jq
one ROADMAP.md '- a\n' '- a\n- t\n' '- a\n- l\n'
assert_eq "#248: rules in the current folder are not read" "- a - t - l" "$(printf '%s\n' "$got" | tr '\n' ' ' | sed 's/ $//')"
