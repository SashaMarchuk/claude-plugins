: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_path_vote.sh}"
# home#173 (owner 07.12, Q6: «Оркестратор визначає, методом голосування. Де будуть 3 моделі
# голосувати. Тобто три незалежні агенти.»): when the flow has "quick" or "full" steps, the
# orchestrator picks each ticket's path at pickup by a vote of three judges on three models; two
# quick votes make the quick path, anything else (a failed or unreadable vote included) the full
# path. A step's "model" role reaches its session (Q8: the owner's GSD model profile).
RUN_STEPS='["classify","plan","execute"]'
RUN_FLOW_EDIT='.steps |= (map(if .id == "classify" then . + {model: "strong"} elif .id == "plan" or .id == "execute" then . + {when: "full"} else . end)
  | .[0:1] + [{id: "quick", title: "Quick task", when: "quick", prompt: "steps/execute.md", model: "standard"}] + .[1:])'
# A voter list that is not three different roles is ignored (Codex security review of #187).
# Without automatic corrective rounds (home#216 item 3): a failed step ends each ticket at once.
RUN_CONFIG_EDIT='.path_vote.voters = ["strong", "strong", "standard", "strongest", "checker"]
  | .autonomy = {profile: "custom", custom: {gates: {}, push: true, pr: "ready", pr_open: "after-validator", merge: "always", post_merge: true, deploy_production: false, remarks: "note", allow_zero_tests: false, corrective_rounds: 0}}'
. "$HO_TESTS_DIR/run-setup.sh"

# ---- the first ticket: the judges answer no path (the fake readiness answer), so it is full ----
assert_eq "home#173: a vote with no readable answer gives the full path" full "$(rec "$t" .path)"
assert_eq "home#173: the vote is in the ledger, one line per ticket" 1 "$(ledger_n path-vote)"
assert_contains "home#173: the ledger names each voter and its model; a list of five is ignored, three judges run" \
  "$(jq -r 'select(.kind == "path-vote") | .votes' "$run/ledger.jsonl")" "checker (haiku): none, standard (sonnet): none, strong (opus): none"
assert_contains "home#173: the first step runs" "$out" "launched $t classify w$t-classify"
assert_contains "home#173: the step's model role reaches its session" "$(grep -v "^-p$(printf '\t')" "$base/claude.log" | tail -n 1)" "opus"
assert_contains "home#173: the step prompt names the path the vote chose" "$(cat "$run/orch/$t/classify.prompt.md")" "chose the full path"
# home#460: the tick was cut off during the vote, so the record names no step. Before, that read as
# "every step passed", and a lane with no work went to the validator.
"$h" session "$run" close "w$t-classify" >/dev/null 2>&1 || true
jq '.step = "" | .session = "" | del(.path, .path_votes)' "$run/orch/$t.json" > "$base/o.json" && mv "$base/o.json" "$run/orch/$t.json"
out=$(tick)
assert_contains "home#460: a claim that was cut off in its vote goes on with the first step" "$out" "launched $t classify"
assert_eq "home#460: the vote runs again" "full 2" "$(rec "$t" .path) $(ledger_n path-vote)"
assert_eq "home#460: nothing is ready without a worker" "" "$(printf '%s\n' "$out" | grep "ready $t" || true)"
pass classify; out=$(tick)
assert_contains "home#173: on the full path the quick step is skipped" "$out" "launched $t plan"

# ---- the second ticket: two of three judges answer quick ----
real=$(command -v "$HO_TESTS_DIR/fake-bin/claude")
cat > "$base/bin/claude" <<SH
#!/bin/bash
p=0; m=""
prev=""
for a in "\$@"; do [ "\$a" = -p ] && p=1; [ "\$prev" = --model ] && m=\$a; prev=\$a; done
if [ "\$p" = 1 ]; then
  unset HO_FAKE_CLAUDE_HOLD
  case \$m in opus | sonnet) v=quick ;; *) v=full ;; esac
  export HO_FAKE_CLAUDE_STDOUT="{\"path\": \"\$v\", \"why\": \"test\"}
{\"ready\": true, \"questions\": []}"
fi
exec "$real" "\$@"
SH
chmod +x "$base/bin/claude"
printf 'fail: the test ends this ticket\n' > "$run/orch/$t/plan.result"
out=$(tick)
assert_contains "setup: the first ticket leaves the run" "$out" "blocked $t"
t2=$(cd "$proj" && "$h" tickets add "Fix a typo" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
i=0
while [ ! -f "$run/orch/$t2.json" ] && [ "$i" -lt 10 ]; do out=$(tick); i=$((i + 1)); done
assert_eq "home#173: two quick votes of three give the quick path" quick "$(rec "$t2" .path)"
assert_contains "home#173: the ledger keeps the minority vote too" \
  "$(jq -r 'select(.kind == "path-vote") | .votes' "$run/ledger.jsonl" | tail -n 1)" "checker (haiku): full"
i=0
while [ ! -s "$run/orch/$t2/classify.prompt.md" ] && [ "$i" -lt 10 ]; do out=$(tick); i=$((i + 1)); done
printf 'pass\nclassify done\n' > "$run/orch/$t2/classify.result"
i=0; o=""
while [ "$i" -lt 10 ]; do o=$(tick); case $o in *"launched $t2"*) break ;; esac; i=$((i + 1)); done
assert_contains "home#173: on the quick path the quick step follows classification (plan is skipped)" "$o" "launched $t2 quick w$t2-quick"
assert_contains "home#173: the quick step runs on its own model role" "$(grep -v "^-p$(printf '\t')" "$base/claude.log" | tail -n 1)" "sonnet"

# ---- a judge that fails has no vote, whatever it printed (Codex review of PR #187) ----
cat > "$base/bin/claude" <<SH
#!/bin/bash
p=0; m=""; vote=0
prev=""
for a in "\$@"; do [ "\$a" = -p ] && p=1; [ "\$prev" = --model ] && m=\$a; prev=\$a; done
if [ "\$p" = 1 ]; then
  in=\$(cat); case \$in in *'"path"'*) vote=1 ;; esac
  unset HO_FAKE_CLAUDE_HOLD
  case \$m in opus | sonnet) v=quick ;; *) v=full ;; esac
  [ "\$vote" = 1 ] && [ "\$m" = opus ] && export HO_FAKE_CLAUDE_EXIT=1
  [ "\$vote" = 1 ] && pwd -P >> "$base/vote-cwd.log"
  export HO_FAKE_CLAUDE_STDOUT="{\"path\": \"\$v\", \"why\": \"test\"}
{\"ready\": true, \"questions\": []}"
fi
[ "\$p" != 1 ] || exec "$real" "\$@" <<< "\$in"
exec "$real" "\$@"
SH
chmod +x "$base/bin/claude"
for f in "$run/orch/$t2/"*.prompt.md; do s=$(basename "$f" .prompt.md); [ -f "$run/orch/$t2/$s.result" ] || printf 'fail: the test ends this ticket\n' > "$run/orch/$t2/$s.result"; done
i=0; while [ "$(rec "$t2" .phase)" != blocked ] && [ "$i" -lt 10 ]; do out=$(tick); i=$((i + 1)); done
t3=$(cd "$proj" && "$h" tickets add "Rename a file" "$base/body.md" ready 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
i=0
while [ ! -f "$run/orch/$t3.json" ] && [ "$i" -lt 10 ]; do out=$(tick); i=$((i + 1)); done
assert_contains "home#173: the failed judge's answer is not counted" \
  "$(jq -r 'select(.kind == "path-vote") | .votes' "$run/ledger.jsonl" | tail -n 1)" "strong (opus): none"
assert_eq "home#173: one quick vote of the two that ran gives the full path" full "$(rec "$t3" .path)"
# PR #192 review (lib/orch.sh:358): like the readiness judge, each voter runs in an empty folder
# outside the project, so the runtime finds no project config above its working folder.
assert_eq "PR #192: three voters ran" 3 "$(wc -l < "$base/vote-cwd.log" | tr -d ' ')"
assert_eq "PR #192: no voter's working folder lies inside the project" "" \
  "$(grep -F "$(cd -P "$proj" && pwd)" "$base/vote-cwd.log" || true)"
assert_eq "PR #192: the voters' folders are removed after the vote" "" \
  "$(while IFS= read -r c; do [ ! -e "$c" ] || printf '%s\n' "$c"; done < "$base/vote-cwd.log")"
