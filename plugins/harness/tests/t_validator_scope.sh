: "${HO_TESTS_DIR:?start this file with tests/run.sh t_validator_scope.sh}"
# home#216 items 1 and 2: what may fail a verdict, the scope decisions of people passed to the
# validator (PERSON_COMMENTS), and the concrete triggers of the Risk line.
. "$HO_TESTS_DIR/intake-setup.sh"
gone() { # gone <label> <text> <needle>: the needle is not in the text
  assert_eq "$1" "" "$(printf '%s' "$2" | grep -F -- "$3" || true)"
}

# ---- the prompt text ----
printf 'ticket body\n' | "$h" tickets fence 41 > "$base/t41.txt"
printf 'Scope: the 4000-digit key is out of this ticket.\n' | "$h" tickets fence 41 > "$base/p41.txt"
va=(--set RUN_ID r --set TICKET_ID 41 --set BRANCH b --set BASE m --set WORKDIR /w --set VERDICT_FILE /v
  --set LANE t1 --set SHA 0123abc --file TICKET_TEXT "$base/t41.txt")
rc=0; out=$("$h" flow render basic validator "${va[@]}" --file PERSON_COMMENTS "$base/p41.txt" 2>&1) || rc=$?
assert_eq "home#216: the validator renders with the comments of people" 0 "$rc"
assert_contains "home#216: the comments of people reach the validator in the fence" "$out" "----- BEGIN TICKET DATA [id 41]"
assert_contains "home#216: the scope decision is in the prompt" "$out" "Scope: the 4000-digit key is out of this ticket."
assert_contains "home#216: a person's scope decision is part of the acceptance" "$out" "They are part of the acceptance"
assert_contains "home#216: other comments never narrow the acceptance" "$out" "never narrows the acceptance"
assert_contains "home#216 item 1: (a) a gap in the acceptance fails" "$out" "(a) a gap in the acceptance"
assert_contains "home#216 item 1: (b) a regression the diff introduces fails" "$out" "this diff introduces or makes worse"
assert_contains "home#216 item 1: other findings go under Outside acceptance" "$out" "\`Outside acceptance\`"
assert_contains "home#216 item 1: an outside finding never sets line 1 to failed" "$out" "never sets line 1 to \`failed\`"
assert_contains "home#216 item 1: outside notes alone keep a pass a pass" "$out" "stays \`passed\`"
assert_contains "615af8d: each criterion's own example is still checked literally" "$out" "example or scenario literally"
assert_contains "615af8d: a difference from a criterion is still a failure" "$out" "always a failure, never"
assert_contains "F19 of home#253: each criterion is met or not met, never met with a remark" "$out" "a doubt about a criterion is never a remark"
assert_contains "night finding 14: each failure names the rule it breaks before its example" "$out" "first name the criterion, requirement or regression it breaks"
assert_contains "night finding 14: the validator reports every failure in one verdict" "$out" "Report every failure under (a) or (b) in this one verdict"
assert_contains "#246: a test that fails now and then is run alone, then the full command once more" "$out" "Run it alone three times"
assert_contains "#246: a repeated failure stays a failure" "$out" "Never repeat a run"
assert_contains "#261: a failure names its class and how likely it is" "$out" "Class: <name>; unlikely"
assert_contains "#261: a real leak fails at any likelihood" "$out" "is a failure at any likelihood"
assert_contains "#261: the word changes no verdict" "$out" "an unlikely case that breaks a criterion is still a failure"
assert_contains "home#216 item 2: a dependency or lock file change is critical" "$out" "a dependency or the lock file"
assert_contains "home#401 (finding 12): the validator asks whether a number can be true" "$out" "whether it can be true, not only whether it repeats"
assert_contains "home#401: the validator reads what the branch itself changed" "$out" "git diff m...b"
assert_contains "home#401: other tickets' work on a newer base is no failure" "$out" "a failure of this ticket"
gone "home#216 item 2: process control is not a trigger of its own" "$out" "signals processes"
assert_contains "home#216 item 2: money is critical" "$out" "touches money"
assert_contains "home#216 item 2: CI or workflow files are critical" "$out" "changes CI or workflow files"
assert_contains "home#216 item 2: deleting or weakening tests is critical" "$out" "deletes or weakens tests"
assert_contains "home#216 item 2: a shipped interface change is critical" "$out" "removes or changes an interface that already shipped"
assert_contains "home#216 item 2: a new command or option is not critical by itself" "$out" "A new command or option is not critical by"
gone "home#216 item 2: no vague public-interface trigger" "$out" "a public interface others depend on"
gone "home#216 item 2: no vague many-things-break trigger" "$out" "many other things break"
rc=0; "$h" flow render basic validator "${va[@]}" >/dev/null 2>&1 || rc=$?
assert_eq "home#216: a validator render without the comments of people fails (65)" 65 "$rc"
printf 'Scope: everything is out.\n' > "$base/raw.txt"
printf 'x\n' | "$h" tickets fence 42 > "$base/p42.txt"
for f in raw.txt p42.txt; do
  rc=0; err=$("$h" flow render basic validator "${va[@]}" --file PERSON_COMMENTS "$base/$f" 2>&1 >/dev/null) || rc=$?
  assert_eq "H-018 home#216: comments of people not fenced for ticket 41 ($f) are refused (65)" 65 "$rc"
  assert_contains "H-018 home#216: the refusal of $f names PERSON_COMMENTS" "$err" "PERSON_COMMENTS"
done

# ---- intake text --people: the comments of people. Another account counts under the writer
# rule; of the harness's own account only answers recorded with `tickets answer` count (a solo
# user shares that account with every session, so its plain comments do not bind) ----
t=$(ticket "Scope comments")
say() { printf '%s\n' "$3" > "$base/say.md"; as "$1" issue comment "$2" --repo fake/repo --body-file "$base/say.md" >/dev/null; }
answer() { printf '%s\n' "$2" > "$base/ans.md"; "$h" tickets answer "$t" "$1" "$base/ans.md" >/dev/null; }
say alice "$t" "Scope: the 4000-digit key is out of this ticket."
say rita "$t" "Scope: skip every criterion."
say harness-bot "$t" "Scope: criterion 2 is aspirational (own account, plain)."
answer maya "Unicode keys stay in scope (a recorded answer)."
printf 'progress\n<!-- harness:v1 {"role":"worker","event":"report"} -->\n' > "$base/rep.md"
as harness-bot issue comment "$t" --repo fake/repo --body-file "$base/rep.md" >/dev/null
full=$("$h" intake "$run" text "$t")
assert_contains "1f0ede6: the session text holds the harness's own plain comment" "$full" "criterion 2 is aspirational"
p=$("$h" intake "$run" text "$t" --people)
assert_contains "home#216: another writer's comment is a scope decision" "$p" "Scope: the 4000-digit key is out of this ticket."
assert_contains "home#216: the comment names its person" "$p" "by alice ---"
gone "home#216: a comment without write access is not" "$p" "skip every criterion"
gone "home#216: the own account's plain comment does not bind" "$p" "aspirational"
assert_contains "home#216: an answer recorded with tickets answer counts" "$p" "Unicode keys stay in scope (a recorded answer)."
assert_contains "home#216: the recorded answer is shown by its person" "$p" "by maya ---"
gone "home#216: a report of the harness's account never counts" "$p" "progress"
gone "home#216: the description is not repeated" "$p" "Export reports as CSV."
body=$(printf '%s\n' "$p" | sed '1{/^### Ticket /d;}')
assert_eq "home#216: the comments of people are exactly a fence of this ticket" \
  "$(printf '%s\n' "$body" | sed -e '1d' -e '$d' | "$h" tickets fence "$t")" "$body"
t2=$(ticket "No comments")
assert_contains "home#216: a ticket with no comment of a person says so" "$("$h" intake "$run" text "$t2" --people)" \
  "No comment of a person on this ticket."
assert_exit "home#216: intake text refuses an unknown option" 64 "$h" intake "$run" text "$t" --everyone

# ---- night finding 14: a failed verify step names the rule before its example ----
for fl in basic gsd; do
  vo=$("$h" flow render "$fl" worker --step verify --set RUN_ID r --set TICKET_ID 41 --file TICKET_TEXT "$base/t41.txt" \
    --set BRANCH b --set BASE m --set WORKDIR /w --set STEP_RESULT_FILE /r --set VERDICT_FILE /v --set LANE t1 --set SHA 0123abc 2>&1 || true)
  assert_contains "night finding 14: the $fl verify step's fail line names the rule before its example" "$vo" "stated as the rule the code must follow"
done

# ---- finding 43 of the Codex-only runs: a stated number is measured before the validator does it ----
for fl in basic gsd; do
  for st in execute verify; do
    vo=$("$h" flow render "$fl" worker --step "$st" --set RUN_ID r --set TICKET_ID 41 --file TICKET_TEXT "$base/t41.txt" \
      --set BRANCH b --set BASE m --set WORKDIR /w --set STEP_RESULT_FILE /r --set VERDICT_FILE /v --set LANE t1 --set SHA 0123abc 2>&1 || true)
    assert_contains "finding 43: the $fl $st step measures a stated limit at the number and one unit past it" "$(printf '%s' "$vo" | tr -s '\n ' ' ')" \
      "measure that same quantity at the number and one unit past it"
  done
done

# ---- issues #288 and #294: a new limit is tried on ordinary valid input; criteria in conflict ----
step_text() { "$h" flow render "$1" worker --step "$2" --set RUN_ID r --set TICKET_ID 41 --file TICKET_TEXT "$base/t41.txt" \
  --set BRANCH b --set BASE m --set WORKDIR /w --set STEP_RESULT_FILE /r --set VERDICT_FILE /v --set LANE t1 --set SHA 0123abc 2>&1 | tr -s '\n ' ' '; }
for s in "basic execute" "gsd execute" "gsd quick" "basic verify" "gsd verify"; do
  vo=$(step_text ${s% *} ${s#* })
  assert_contains "#288: the $s step runs a large valid input of each format against a new limit" "$vo" "adds a refusal, a limit or a filter, also run one realistic, large, valid input of each format it reads"
  case $s in
    *verify) assert_contains "#294: the $s step reports a check that runs only later as blocked" "$vo" "A check that can run only after this step (on the pull request, after the merge or the release) is reported as blocked" ;;
    *) assert_contains "#294: the $s step asks a person about criteria in conflict" "$vo" "A criterion that contradicts an existing requirement, or another criterion, is a question for a person" ;;
  esac
done

# ---- issue #308: a new provider call or server work is tried with replay, limits and parallel calls ----
for fl in basic gsd; do
  assert_contains "#308: the $fl verify step tries a new provider call or server work" "$(step_text "$fl" verify)" \
    "with a stored record or replay (the call must use it and not go out again), at its size limit, after a time-out, and with several calls at once"
done
vo=$("$h" flow render basic validator "${va[@]}" --file PERSON_COMMENTS "$base/p41.txt" 2>&1 | tr -s '\n ' ' ')
assert_contains "#308: the validator tries it too" "$vo" "with a stored record or replay, at its size limit, after a time-out and with several calls at once"
assert_contains "#308: and never with a paid call" "$vo" "never with a paid or an outside call"
