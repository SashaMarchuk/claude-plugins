# shellcheck shell=bash
# Locales: C en_US.UTF-8
: "${HO_TESTS_DIR:?start this file with tests/run.sh t_limit_reset.sh}"
# A hit limit waits for the reset and the run continues (H-114, H-113 in use; design D28c,
# D37-LIFECYCLE-1, PR-5, PR-8). The watch script, which runs no model session, looks at each
# running session of the run: a session whose screen shows the limit notice opens one wait for
# its account, until the reset time the limits reader gives (never the screen). Nothing is
# sent to a session of that account and no session of it starts before the reset. At the reset
# the session gets one "continue" instruction, with no owner action.
#
# The screen is built from a saved fixture, as t_deliver.sh does; no test prints a fixture, a
# capture or a ledger value.
. "$HO_TESTS_DIR/sessions-setup.sh"

pcfg="$proj/.harness/config.json"
jq '.limits.wait_slice_seconds = 1 | .limits.resume_margin_seconds = 0 | .limits.unknown_wait_seconds = 900
    | .watch = {limit_look_seconds: 0}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
# The delivery settings are read from the user config only.
jq '.delivery = {wait_seconds: 2, message_timeout_seconds: 1}' "$user/config.json" > "$base/c.json" && mv "$base/c.json" "$user/config.json"
export HO_FAKE_CLAUDE_TRANSCRIPT=1 HO_FAKE_TOOLS_PATH="$PATH"
ledger="$run/ledger.jsonl"
n() { jq -s --arg k "$1" --arg r "${2-}" '[.[] | select(.kind == $k and ($r == "" or .reason == $r))] | length' "$ledger"; }
fin() { printf '%s/%s.in' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
fout() { printf '%s/%s.out' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
trof() { ls "$HOME"/.claude/projects/*/"$(rec "$1" .session_id "${2:-$run}").jsonl" 2>/dev/null | head -n 1; }
start() {
  local i=0
  launch "$1" >/dev/null
  while [ -z "$(trof "$1")" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
  [ -n "$(trof "$1")" ] || bad "test setup: session $1 opened no transcript" ""
}
inbytes() { wc -c < "$(fin "$1")" 2>/dev/null | tr -d ' ' || echo 0; }
R='────────────────────────────────────────'
IC=$(printf '\033[39m')
sf="$HO_TESTS_DIR/fixtures/screen"
# limit_screen <session>: the idle screen with a limit notice right above the empty input box.
limit_screen() { { sed '$d' "$sf/limit-notice-plain.txt"; printf '%s\n%s> \n%s\n' "$R" "$IC" "$R"; } > "$(fout "$1")"; }
# reading <used> <resets_at>: the limits reader's reading of the default account.
reading() {
  mkdir -p "$run/limits"
  jq -cn --argjson u "$1" --argjson r "$2" --argjson ts "$(date +%s)" \
    '{schemaVersion: 2, account: "default", ts: $ts, windows: {five_hour: {used: $u, resets_at: $r}}}' > "$run/limits/default.json"
}

start w1
limit_screen w1
# The PR-5 checks below need the wait still open: two watch cycles, a delivery and a launch take
# about 3 s at idle, so the reset leaves room for them, and a check says when it did not. Under
# the load of a full suite beside another one, the first cycle alone took more than 10 s, the
# reset had passed when the wait opened, and the wait fell back to 900 s (home#186); 30 s of room.
reset_at=$(( $(date +%s) + 30 ))
reading 100 "$reset_at"
"$h" watch "$run" cycle >/dev/null 2>&1 || true

# ---- H-113 in use, H-114: the watch script sees the notice and waits ------------------------
assert_eq "H-113: the watch script recognises the limit notice on a running session" 1 \
  "$(jq -s '[.[] | select(.kind == "screen" and .shape == "limit" and .session == "w1")] | length' "$ledger")"
assert_eq "H-114: a session that hit the limit opens one wait for its account" 1 "$(n wait-begin limit)"
assert_eq "H-114, D28c: the wait lasts until the reset time the limits reader gives" "$reset_at" \
  "$(jq -s -r '[.[] | select(.kind == "wait-begin" and .reason == "limit")] | last | .until // "" | tostring' "$ledger")"
assert_eq "H-099: the watch typed nothing into the session" 0 "$(inbytes w1)"

# ---- PR-5: one wait, nothing sent and nothing started on that account before the reset ------
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "PR-5: a second watch cycle records no second wait" 1 "$(n wait-begin limit)"
assert_eq "PR-5: and no second notice line" 1 \
  "$(jq -s '[.[] | select(.kind == "screen" and .shape == "limit")] | length' "$ledger")"
rc=0; "$h" session "$run" deliver w1 --text "do the next step" >/dev/null 2>&1 || rc=$?
assert_eq "PR-5: no prompt goes to a session of that account before the reset (exit 74)" 74 "$rc"
rc=0; launch w2 >/dev/null 2>&1 || rc=$?
assert_eq "PR-5: no session of that account starts before the reset (exit 74)" 74 "$rc"
assert_eq "setup: the PR-5 checks ran before the reset time" yes "$([ "$(date +%s)" -lt "$reset_at" ] && echo yes || echo no)"
assert_eq "PR-8: no continue before the reset time" 0 "$(n limit-continue)"

# ---- D28c: at the reset the session continues with no owner action --------------------------
i=0; while [ "$(date +%s)" -le "$reset_at" ] && [ "$i" -lt 350 ]; do sleep 0.1; i=$((i + 1)); done
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "D28c: the wait ends at the reset time with result reset" 1 \
  "$(jq -s '[.[] | select(.kind == "wait-end" and .reason == "limit" and .result == "reset")] | length' "$ledger")"
assert_eq "H-114: the session gets one continue instruction, with no owner action" 1 "$(n limit-continue)"
assert_eq "H-114: the continue instruction was delivered (rc 0)" 0 \
  "$(jq -s -r '[.[] | select(.kind == "limit-continue")] | last | .rc // "" | tostring' "$ledger")"
assert_contains "H-114: the continue instruction reached the session's input" "$(cat "$(fin w1)" 2>/dev/null)" "Continue"
assert_eq "D28c: no owner action was needed" 0 "$(n owner-action)"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "H-114: a later cycle on the same stale notice sends no second continue" 1 "$(n limit-continue)"
assert_eq "PR-5: and opens no second wait" 1 "$(n wait-begin limit)"

# ---- PR-8: a reset time that has already passed never means "continue now" ------------------
start w3
limit_screen w3
reading 100 "$(( $(date +%s) - 60 ))"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "PR-8: a hit whose reading shows a past reset opens a new wait" 2 "$(n wait-begin limit)"
assert_eq "PR-8: that wait holds for limits.unknown_wait_seconds, not zero" yes \
  "$(jq -s -r --argjson now "$(date +%s)" '[.[] | select(.kind == "wait-begin" and .reason == "limit")] | last | if (.until | tonumber) >= ($now + 800) then "yes" else "no" end' "$ledger")"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "PR-8: no continue goes to that session before the wait ends" 1 "$(n limit-continue)"

# ---- a wait whose reset passed holds nothing back, also with no running session --------------
# (after a reboot, or when every session of the account is gone). Its own run, so the counts
# above stay as they are.
r2=$("$h" run new)
printf '{"ts":"x","run":"%s","kind":"wait-begin","reason":"limit","account":"default","until":"%s"}\n' \
  "$(basename "$r2")" "$(( $(date +%s) - 120 ))" >> "$r2/ledger.jsonl"
rc=0; "$h" session "$r2" launch --role orchestrator --name lead --cwd "$proj/src" --prompt "$base/prompt.md" >/dev/null 2>&1 || rc=$?
assert_eq "H-114: a limit wait past its reset time refuses no launch" 0 "$rc"
"$h" watch "$r2" cycle >/dev/null 2>&1 || true
assert_eq "H-114: the watch script ends that wait with result reset" 1 \
  "$(jq -s '[.[] | select(.kind == "wait-end" and .reason == "limit" and .result == "reset")] | length' "$r2/ledger.jsonl")"

# ---- the orchestrator itself stops at the limit: the watch script continues it -----------------
i=0; while [ -z "$(trof lead "$r2")" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
{ sed '$d' "$sf/limit-notice-plain.txt"; printf '%s\n%s> \n%s\n' "$R" "$IC" "$R"; } \
  > "$HO_FAKE_TERM_DIR/$(printf '%s' "$(rec lead .handle "$r2")" | tr -c 'A-Za-z0-9-' '_').out"
mkdir -p "$r2/limits"
# The reading is late (98% at the hit) and has a weekly window too: the wait is for the most used window,
# never for the latest reset of all (home#460).
# The test waits for the until the wait recorded, not for the reading's reset time: a watch
# cycle that records the hit after that reset time opens the wait for limits.unknown_wait_seconds
# instead (PR-8). The PR-8 check above is done, so that wait is short from here on.
jq '.limits.unknown_wait_seconds = 5' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
jq -cn --argjson r "$(( $(date +%s) + 3 ))" --argjson ts "$(date +%s)" \
  '{schemaVersion: 2, account: "default", ts: $ts, windows: {five_hour: {used: 98, resets_at: $r}, seven_day: {used: 40, resets_at: ($r + 400000)}}}' > "$r2/limits/default.json"
"$h" watch "$r2" cycle >/dev/null 2>&1 || true
assert_eq "H-114: a limit-stopped orchestrator opens the account's wait" 2 \
  "$(jq -s '[.[] | select(.kind == "wait-begin" and .reason == "limit")] | length' "$r2/ledger.jsonl")"
until2=$(jq -s -r '[.[] | select(.kind == "wait-begin" and .reason == "limit")] | last | .until // 0 | tostring' "$r2/ledger.jsonl")
i=0; while [ "$(date +%s)" -le "$until2" ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i + 1)); done
"$h" watch "$r2" cycle >/dev/null 2>&1 || true
assert_eq "H-114, D28c: after the reset the orchestrator gets its continue instruction (rc 0)" "1 0" \
  "$(jq -s -r '[.[] | select(.kind == "limit-continue" and .session == "lead")] | "\(length) \(last.rc // "")"' "$r2/ledger.jsonl")"

# ---- a STOP ends the wait ---------------------------------------------------------------------
"$h" state "$run" stop "test stop" >/dev/null 2>&1 || true
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "D28c: a STOP during the wait ends it" 1 \
  "$(jq -s '[.[] | select(.kind == "wait-end" and .reason == "limit" and .result == "stopped")] | length' "$ledger")"
assert_eq "D28c: a stopped wait sends no continue" 1 "$(n limit-continue)"
