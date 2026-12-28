: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_step_session.sh}"
# Consecutive steps of one ticket on the same runtime and model run in one worker session
# (H-165, design D81; H-081 for the close): the engine keeps the step's session open after its
# result and sends the next step into it through the normal delivery path, with its proof. Each
# step keeps its own result file, its own ledger lines and its own step record. A step on
# another runtime starts its own session, and so does a step after a block and an unblock.
# Each scenario runs in its own folder with its own project and run.

worker_sessions() { # number of worker session records of ticket $t
  local f n=0
  for f in "$run"/sessions/*.json; do
    [ -f "$f" ] || continue
    jq -e --arg t "$t" '.role == "worker" and ((.ticket // "") | tostring) == $t' "$f" >/dev/null 2>&1 && n=$((n + 1))
  done
  echo "$n"
}
# tick_until <pattern>: tick until a tick prints a line with the pattern (at most 20 ticks); every
# tick's output is kept in $base/ticks.log. One tick can make several moves of a ticket (a step's
# result and the next step), so the last tick's output counts first.
tick_until() {
  local i=0 o
  o=$(cat "$base/last-tick" 2>/dev/null || true)
  case $o in *"$1"*) printf '%s\n' "$o"; return 0 ;; esac
  while [ "$i" -lt 20 ]; do
    o=$(tick); printf '%s\n' "$o" >> "$base/ticks.log"; printf '%s\n' "$o" > "$base/last-tick"
    case $o in *"$1"*) printf '%s\n' "$o"; return 0 ;; esac
    sleep 0.3; i=$((i + 1))
  done
  printf '%s\n' "$o"
}

# ---- three steps on the main runtime: one session ----------------------------------------
mkdir a
(
  cd a
  RUN_STEPS='["plan","execute","verify"]'
  . "$HO_TESTS_DIR/run-setup.sh"
  assert_contains "setup: the first step launches its session" "$out" "launched $t plan w$t-plan"
  pass plan
  out=$(tick_until "step-done $t plan")
  out=$(tick_until "continued $t execute")
  assert_contains "H-165: the next step on the same runtime goes to the same session" "$out" "continued $t execute w$t-plan"
  assert_eq "H-165: no new session opens for it" 1 "$(worker_sessions)"
  printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
  pass execute
  out=$(tick_until "step-done $t execute")
  out=$(tick_until "continued $t verify")
  assert_contains "H-165: the third step goes to the same session too" "$out" "continued $t verify w$t-plan"
  pass verify
  out=$(tick_until "step-done $t verify")
  assert_eq "H-165: three steps on one runtime and model ran in 1 worker session" 1 "$(worker_sessions)"
  assert_eq "H-165: each step reported its own result" 3 "$(grep -c "^step-done $t " "$base/ticks.log" || true)"
  for s in plan execute verify; do
    assert_eq "H-165: step $s has its own result file" pass "$(head -n 1 "$run/orch/$t/$s.result" 2>/dev/null)"
    assert_eq "H-165: step $s has one step-begin ledger line, as with its own session" 1 \
      "$(jq -c --arg t "$t" --arg s "$s" 'select(.kind == "step-begin" and (.ticket | tostring) == $t and .step == $s)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
    assert_eq "H-165: step $s has one step-start line naming the shared session" "w$t-plan" \
      "$(jq -r --arg t "$t" --arg s "$s" 'select(.kind == "orch-step-start" and (.ticket | tostring) == $t and .step == $s) | .session' "$run/ledger.jsonl")"
  done
  assert_eq "H-165: the first step arrived by the launch, the next two by delivery" "launch deliver deliver" \
    "$(jq -r --arg t "$t" 'select(.kind == "orch-step-start" and (.ticket | tostring) == $t) | .how' "$run/ledger.jsonl" | tr '\n' ' ' | sed 's/ $//')"
  ids=$(jq -r --arg t "$t" 'select(.kind == "orch-step-start" and (.ticket | tostring) == $t and .how == "deliver") | .id' "$run/ledger.jsonl")
  assert_eq "H-165: two deliveries into the session" 2 "$(printf '%s\n' "$ids" | grep -c . || true)"
  n=0
  for id in $ids; do
    jq -e --arg i "$id" --arg n "w$t-plan" 'select(.kind == "deliver-confirmed" and .id == $i and .name == $n)' "$run/ledger.jsonl" >/dev/null 2>&1 && n=$((n + 1))
  done
  assert_eq "H-165 H-101: each delivery has its proof from the session's transcript" 2 "$n"
  id=$(printf '%s\n' "$ids" | sed -n 2p)
  assert_contains "H-165: the delivered instruction names the step's own result file" "$(cat "$run/messages/$id.txt" 2>/dev/null)" "$run/orch/$t/verify.result"
  assert_eq "H-081: the shared session closes after the last step of the group" closed "$(jq -r .status "$run/sessions/w$t-plan.json")"
  assert_eq "H-081: one task-ended line for the shared session" 1 \
    "$(jq -c --arg n "w$t-plan" 'select(.kind == "session-task-ended" and .name == $n)' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
  assert_eq "H-165: the session was marked so the launcher never starts an older step's prompt again" yes \
    "$([ -e "$run/sessions/w$t-plan.shared" ] && echo yes || echo no)"
  echo "sessions per ticket, same runtime: before 3, after $(worker_sessions)" >> "$HOME/step-session-counts.txt"
)

# ---- a step on another runtime starts its own session ------------------------------------
mkdir b
(
  cd b
  RUN_STEPS='["plan","code-review","verify"]'
  RUN_FLOW_EDIT='.steps |= map(if .id == "code-review" then . + {runtime: "codex", kind: "review"} else . end)'
  RUN_CONFIG_EDIT='.models.worker = "standard"'
  export HO_FAKE_CODEX_LOG="$PWD/codex.log"
  mkdir -p "$PWD/bin"
  real_codex=$(command -v codex)
  cat > "$PWD/bin/codex" <<SH
#!/bin/bash
"$real_codex" "\$@" || exit \$?
[ "\${1:-}" = exec ] || exit 0
printf 'pass\nthe review found nothing\n'
SH
  chmod +x "$PWD/bin/codex"
  . "$HO_TESTS_DIR/run-setup.sh"
  pass plan
  out=$(tick_until "step-done $t plan")
  out=$(tick_until "launched $t code-review")
  assert_contains "H-165 H-075: a step on another runtime starts its own session" "$out" "launched $t code-review w$t-code-review"
  assert_eq "H-165: the earlier session closed when its own last step ended" closed "$(jq -r .status "$run/sessions/w$t-plan.json")"
  out=$(tick_until "step-done $t code-review")
  out=$(tick_until "launched $t verify")
  assert_contains "H-165: the step after it, back on the main runtime, starts a new session" "$out" "launched $t verify w$t-verify"
  assert_eq "H-165: nothing was delivered into a session for a step" 0 \
    "$(jq -c 'select(.kind == "orch-step-start" and .how == "deliver")' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
  assert_eq "H-165: three steps on two runtimes ran in 3 sessions" 3 "$(worker_sessions)"
  echo "sessions per ticket, runtime switch: before 3, after $(worker_sessions)" >> "$HOME/step-session-counts.txt"
)

# ---- a block in the middle: after the unblock a new session ------------------------------
mkdir c
(
  cd c
  RUN_STEPS='["plan","execute","verify"]'
  . "$HO_TESTS_DIR/run-setup.sh"
  pass plan
  out=$(tick_until "step-done $t plan")
  out=$(tick_until "continued $t execute")
  assert_contains "setup: execute runs in the plan step's session" "$out" "continued $t execute w$t-plan"
  printf 'blocked: which greeting?\n' > "$run/orch/$t/execute.result"
  out=$(tick_until "blocked $t step execute")
  assert_contains "setup: the step in the shared session blocks" "$out" "blocked $t step execute"
  assert_eq "H-165: a step that blocks closes the shared session" closed "$(jq -r .status "$run/sessions/w$t-plan.json")"
  assert_eq "H-165: nothing more is sent to that session" "" "$(rec "$t" '.keep // ""')"
  (cd "$proj" && "$h" tickets unblock "$t" >/dev/null 2>&1)
  out=$(tick_until "launched $t execute")
  assert_contains "H-165: after the unblock the step starts in its own new session" "$out" "launched $t execute w$t-execute"
  printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
  pass execute
  out=$(tick_until "step-done $t execute")
  out=$(tick_until "continued $t verify")
  assert_contains "H-165: the step after it shares that new session" "$out" "continued $t verify w$t-execute"
  assert_eq "H-165: a block in the middle gives 2 sessions for 3 steps" 2 "$(worker_sessions)"
)
# ---- a review step never shares: it runs in its own fresh session -----------------------
# (agent decision D37 from the build lead's rule: a review never runs in the session that
# wrote the work; a review step is kind "review" or the shipped code-review and ui-check.)
mkdir d
(
  cd d
  RUN_STEPS='["plan","execute","code-review","verify","ui-check"]'
  RUN_FLOW_EDIT='.steps |= map(if .id == "verify" then . + {kind: "review"} else . end)'
  . "$HO_TESTS_DIR/run-setup.sh"
  pass plan
  out=$(tick_until "step-done $t plan")
  out=$(tick_until "continued $t execute")
  assert_contains "setup: plan and execute share a session" "$out" "continued $t execute w$t-plan"
  printf 'hello\n' > "$wt/greeting.txt"; git -C "$wt" add greeting.txt && git -C "$wt" commit -qm "add greeting"
  pass execute
  out=$(tick_until "step-done $t execute")
  assert_eq "H-165 D37: the writing session closes before the review" closed "$(jq -r .status "$run/sessions/w$t-plan.json")"
  out=$(tick_until "launched $t code-review")
  assert_contains "H-165 D37: the code review starts in its own fresh session" "$out" "launched $t code-review w$t-code-review"
  pass code-review
  out=$(tick_until "step-done $t code-review")
  out=$(tick_until "launched $t verify")
  assert_contains "H-165 D37: a step of kind review after a review gets its own session too" "$out" "launched $t verify w$t-verify"
  pass verify
  out=$(tick_until "step-done $t verify")
  out=$(tick_until "launched $t ui-check")
  assert_contains "H-165 D37: the UI check starts in its own fresh session" "$out" "launched $t ui-check w$t-ui-check"
  assert_eq "H-165 D37: no review step was delivered into a shared session" 0 \
    "$(jq -c --arg t "$t" 'select(.kind == "orch-step-start" and (.ticket | tostring) == $t and .how == "deliver" and (.step | IN("code-review", "verify", "ui-check")))' "$run/ledger.jsonl" | wc -l | tr -d ' ')"
  assert_eq "H-165: 5 steps with 3 reviews ran in 4 sessions" 4 "$(worker_sessions)"
  echo "sessions per ticket, basic-like (plan execute code-review verify ui-check, verify as review): before 5, after $(worker_sessions)" >> "$HOME/step-session-counts.txt"
)
cat "$HOME/step-session-counts.txt" 2>/dev/null || true
