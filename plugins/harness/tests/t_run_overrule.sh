: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_overrule.sh}"
# claude-plugins#263: a person takes back a failed check with `run overrule`. In the Codex run a
# corrected verdict came too late, and a corrective round ran for nothing (ticket 227). Here the
# corrective worker already runs. An overruled step counts as passed and the validator still
# judges; an overruled verdict never becomes a pass: a new commit gets a fresh validator.
RUN_STEPS='["plan","execute","code-review","verify"]'
. "$HO_TESTS_DIR/run-setup.sh"
over() { (cd "$proj" && env -u HO_SESSION_NAME -u HO_SESSION_ID -u HO_SESSION_ROLE "$h" run overrule "$run" "$@" 2>&1); }
over_rc() { local rc=0; over "$@" >/dev/null || rc=$?; echo "$rc"; }
verdict() { printf '%b' "$2" | HO_SESSION_NAME=$1 HO_SESSION_ID=$(sid_of "$1") "$h" loop "$run" verdict "t$t" --sha "$(rec "$t" .sha)" >/dev/null; }
pass plan; out=$(tick)
assert_eq "#263: with no failure there is nothing to overrule" 65 "$(over_rc "$t" --reason "no")"
# The execution step does the work: its failure is no judgement.
printf 'fail: cannot do it\n' > "$run/orch/$t/execute.result"; out=$(tick)
assert_contains "setup: a round after the failed execution step" "$out" "corrective $t round 1 of 3"
assert_eq "#263: the execution step cannot be overruled" 65 "$(over_rc "$t" --reason "it is fine")"
printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
pass execute; out=$(tick)
assert_contains "setup: the review runs" "$out" "$t code-review"

at=$(git -C "$wt" rev-parse HEAD)
printf 'fail: the word hello may be a secret.\n' > "$run/orch/$t/code-review.result"; out=$(tick)
assert_contains "setup: the corrective worker runs" "$out" "launched $t execute"
w=$(printf '%s\n' "$out" | sed -n "s/^launched $t execute //p")
assert_eq "#263: a reason is needed" 64 "$(over_rc "$t")"
rc=0; (cd "$proj" && HO_SESSION_NAME=$w HO_SESSION_ID=$(sid_of "$w") "$h" run overrule "$run" "$t" --reason x >/dev/null 2>&1) || rc=$?
assert_eq "#263: a harness session cannot overrule" 77 "$rc"
printf 'half\n' > "$wt/half.txt"
assert_eq "#263: work the round has begun is never thrown away" 65 "$(over_rc "$t" --reason "greeting is public")"
rm "$wt/half.txt"
# The change went to a worker that recovery has replaced since: another name than the live one.
jq -cn --arg s "$w-before-recovery" --arg t "$t" '{kind: "change-to-worker", ticket: $t, session: $s}' > "$base/note"
cp "$run/ledger.jsonl" "$base/ledger.kept"; cat "$base/note" >> "$run/ledger.jsonl"
assert_eq "#263: a change of the ticket that the worker got is not lost" 65 "$(over_rc "$t" --reason "greeting is public")"
cp "$base/ledger.kept" "$run/ledger.jsonl"
assert_eq "#263: a refusal changes nothing" "step execute 2" "$(rec "$t" '"\(.phase) \(.step) \(.auto_rounds)"')"

o=$(over "$t" --reason "The greeting is fixed public text.")
assert_contains "#263: the step is overruled" "$o" "overruled $t code-review at ${at:0:12}; next: step verify"
assert_eq "#263: the corrective worker is ended" closed "$(jq -r .status "$run/sessions/$w.json")"
assert_eq "#263: the void round uses no budget" 1 "$(rec "$t" .auto_rounds)"
assert_eq "#263: the ledger names the check, the commit, who and why" "code-review $at person The greeting is fixed public text. " \
  "$(jq -r 'select(.kind == "orch-overrule") | "\(.what) \(.sha) \(.actor) \(.reason)"' "$run/ledger.jsonl")"
out=$(tick)
assert_contains "#263: the next step runs" "$out" "launched $t verify"
assert_eq "#263: the lane is as it was judged" "$at" "$(git -C "$wt" rev-parse HEAD)"
assert_contains "#263: the next step reads the reason" "$(cat "$run/orch/$t/verify.prompt.md")" "The greeting is fixed public text."
pass verify; out=$(tick)
v=$(printf '%s\n' "$out" | sed -n "s/^launched $t validator //p")
assert_contains "#263: the validator still judges, with the reason" "$(cat "$run/orch/$t/validator.prompt.md")" "The greeting is fixed public text."

# The validator's own failure: never a pass, a new commit and a fresh validator.
sha1=$(rec "$t" .sha)
verdict "$v" 'failed\n1. hello may be a secret.\n'; out=$(tick)
assert_contains "setup: a round after the failed verdict" "$out" "launched $t execute"
o=$(over "$t" --reason "Two fixed words are no secret.")
assert_contains "#263: the verdict is overruled" "$o" "overruled $t validator at ${sha1:0:12}; next: a fresh validator"
out=$(tick)
v2=$(printf '%s\n' "$out" | sed -n "s/^launched $t validator //p")
assert_eq "#263: a fresh validator judges" yes "$([ -n "$v2" ] && [ "$v2" != "$v" ] && echo yes || echo "no: $out")"
assert_eq "#263: nothing merged on the overruled verdict" 0 "$(ledger_n merge-confirmed)"
sha2=$(rec "$t" .sha)
assert_eq "#263: it judges a new commit with the same files" "yes $(git -C "$wt" rev-parse "$sha1^{tree}")" \
  "$([ "$sha1" != "$sha2" ] && echo yes) $(git -C "$wt" rev-parse "$sha2^{tree}")"
p=$(cat "$run/orch/$t/validator.prompt.md")
assert_contains "#263: it reads both reasons" "$p" "Two fixed words are no secret."
verdict "$v2" 'passed\nfine\n'; out=$(tick)
assert_contains "#263: its own pass merges the ticket" "$out" "merged $t t$t"
