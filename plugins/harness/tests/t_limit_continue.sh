# shellcheck shell=bash
# Locales: C en_US.UTF-8
: "${HO_TESTS_DIR:?start this file with tests/run.sh t_limit_continue.sh}"
# The continue instruction after a limit reset (H-114, D28c, S8-24; external review of the
# limit wait): its id is unique per session and attempt, so a continuation of another session
# in the same second never blocks it; it is sent again only when delivery proves nothing was
# sent; an uncertain outcome (typed or queued with no proof) gets no new continue and one owner
# action.
#
# The screen is built from a saved fixture, as t_limit_reset.sh does; no test prints a fixture,
# a capture or a ledger value.
. "$HO_TESTS_DIR/sessions-setup.sh"

pcfg="$proj/.harness/config.json"
jq '.limits.wait_slice_seconds = 1 | .limits.resume_margin_seconds = 0 | .limits.unknown_wait_seconds = 5
    | .watch = {limit_look_seconds: 0}' "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
jq '.delivery = {wait_seconds: 2, message_timeout_seconds: 1}' "$user/config.json" > "$base/c.json" && mv "$base/c.json" "$user/config.json"
export HO_FAKE_CLAUDE_TRANSCRIPT=1 HO_FAKE_TOOLS_PATH="$PATH"
ledger="$run/ledger.jsonl"
conts() { jq -s --arg s "$1" '[.[] | select(.kind == "limit-continue" and .session == $s)] | length' "$ledger"; }
lastrc() { jq -s -r --arg s "$1" '[.[] | select(.kind == "limit-continue" and .session == $s)] | last | .rc // "" | tostring' "$ledger"; }
limit_owner() { jq -s --arg s "$1" '[.[] | select(.kind == "owner-action" and (.title | tostring | contains("session " + $s + " did not continue")))] | length' "$ledger"; }
fout() { printf '%s/%s.out' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
trof() { ls "$HOME"/.claude/projects/*/"$(rec "$1" .session_id).jsonl" 2>/dev/null | head -n 1; }
# wait_over: until the newest limit wait has passed.
wait_over() {
  local u i=0
  u=$(jq -s -r '[.[] | select(.kind == "wait-begin" and .reason == "limit" and .account == "default")] | last | .until // 0 | tostring' "$ledger" 2>/dev/null) || u=0
  while [ "$(date +%s)" -le "${u:-0}" ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i + 1)); done
}
start() {
  local i=0
  # The case before may have opened a new wait; a launch inside it is refused (74), and that ended
  # this file in a full suite on a busy machine.
  wait_over
  launch "$1" >/dev/null
  while [ -z "$(trof "$1")" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
  [ -n "$(trof "$1")" ] || bad "test setup: session $1 opened no transcript" ""
}
R='────────────────────────────────────────'
IC=$(printf '\033[39m')
sf="$HO_TESTS_DIR/fixtures/screen"
# limit_screen <session> [input text]: a limit notice right above the input box.
limit_screen() { { sed '$d' "$sf/limit-notice-plain.txt"; printf '%s\n%s> %s\n%s\n' "$R" "$IC" "${2-}" "$R"; } > "$(fout "$1")"; }
reading() {
  mkdir -p "$run/limits"
  jq -cn --argjson u "$1" --argjson r "$2" --argjson ts "$(date +%s)" \
    '{schemaVersion: 2, account: "default", ts: $ts, windows: {five_hour: {used: $u, resets_at: $r}}}' > "$run/limits/default.json"
}
# hit_and_reset <session...>: the sessions show the notice, the account waits, the reset passes.
# The test waits for the until the wait recorded, not for the reading's reset time: a watch
# cycle that records the hit after that reset time opens the wait for limits.unknown_wait_seconds
# instead (PR-8; kept short in this file; t_limit_reset.sh proves the until is the reset time).
hit_and_reset() {
  local s
  for s in "$@"; do limit_screen "$s"; done
  # The reset sits well past one slow watch cycle, so the hit cycle never sees it pass (a full
  # suite under load once delivered the continue inside the hit cycle, before the case set its screen).
  reading 100 "$(( $(date +%s) + 10 ))"
  "$h" watch "$run" cycle >/dev/null 2>&1 || true
  wait_over
}

# ---- S8-24: a continuation of another session in the same second never blocks this one ------
# Another session's continuation took the plain per-second ids of the next half minute.
start c1
mkdir -p "$run/messages"
now=$(date +%s); k=0
while [ "$k" -lt 40 ]; do : > "$run/messages/ho-limit-$((now + k)).txt"; k=$((k + 1)); done
hit_and_reset c1
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "S8-24, H-114: the continue id is unique per session, so it is delivered (rc 0)" "1 0" "$(conts c1) $(lastrc c1)"
assert_eq "S8-24: two continues of one session never share an id" 1 \
  "$(jq -s '[.[] | select(.kind == "deliver-request" and (.id | startswith("ho-limit-")))] | group_by(.id) | map(length) | max // 1' "$ledger")"

# ---- H-114: an uncertain outcome is never sent again; one owner action instead --------------
# The session records nothing that is typed: the instruction was typed, with no proof either way.
HO_FAKE_CLAUDE_DEAF=1 start d1
hit_and_reset d1
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "H-114: the first continue had no proof (rc 1)" "1 1" "$(conts d1) $(lastrc d1)"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "S8-24, H-114: a continue whose outcome is uncertain is not sent again" 1 "$(conts d1)"
assert_eq "H-114: the uncertain continue gets one owner action" 1 "$(limit_owner d1)"

# ---- H-114: a delivery that proves nothing was sent is tried again --------------------------
# The input line holds a person's text at the reset: nothing is typed, so a later look tries again.
start p1
hit_and_reset p1
limit_screen p1 "half a line"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "H-114: nothing was sent the first time (rc 1)" "1 1" "$(conts p1) $(lastrc p1)"
assert_eq "H-114: no owner action yet; nothing was sent" 0 "$(limit_owner p1)"
limit_screen p1
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "H-114: the next look tries again and the continue is delivered" "2 0" "$(conts p1) $(lastrc p1)"

# ---- #155: the same notice after the session went on is a new hit ---------------------------
# Before, a notice was matched against every hit of the session in the whole run ledger, so the
# same limit text a second time (a session limit with only a time) was ignored and no wait
# opened. Once the session went on after a delivered continue (a hook event after it), its hit's
# episode ends (one limit-cleared line): the same notice after that is a new hit with its own wait.
hits() { jq -s --arg s "$1" '[.[] | select(.kind == "limit-hit" and .session == $s)] | length' "$ledger"; }
waits() { jq -s '[.[] | select(.kind == "wait-begin" and .reason == "limit" and .account == "default")] | length' "$ledger"; }
cleared() { jq -s --arg s "$1" '[.[] | select(.kind == "limit-cleared" and .session == $s)] | length' "$ledger"; }
noscreen() { printf 'Working on the next step.\n%s\n%s> \n%s\n' "$R" "$IC" "$R" > "$(fout "$1")"; }
hook() { jq -cn --arg s "$(rec "$1" .session_id)" --arg e "$2" --argjson t "$(date +%s)" '{session_id: $s, event: $e, t: $t}' >> "$run/hooks.jsonl"; }
start e1
limit_screen e1
reading 100 "$(( $(date +%s) + 10 ))"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "setup #155: the first notice is one hit" 1 "$(hits e1)"
# During the wait, before any continue, a hook event and a screen read with no notice end nothing.
hook e1 StopFailure; noscreen e1
"$h" watch "$run" cycle >/dev/null 2>&1 || true
limit_screen e1
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "#155: before a delivered continue nothing ends the episode" "0 1" "$(cleared e1) $(hits e1)"
u=$(jq -s -r '[.[] | select(.kind == "wait-begin" and .reason == "limit" and .account == "default")] | last | .until // 0 | tostring' "$ledger")
i=0; while [ "$(date +%s)" -le "$u" ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i + 1)); done
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "setup #155: the continue after the first reset is delivered" "1 0" "$(conts e1) $(lastrc e1)"
h0=$(hits e1); w0=$(waits)
# The notice stays after the continue, and one read sees no notice (a half-drawn screen), with no
# hook event from the session: still the same hit (review of PR #233, case A).
noscreen e1
"$h" watch "$run" cycle >/dev/null 2>&1 || true
limit_screen e1
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "#155: with no hook event after the continue a stale notice stays the same hit" "0 $h0 $w0" "$(cleared e1) $(hits e1) $(waits)"
# The session runs a turn after the continue and the limit refuses it at once, with the same
# text and no look in between that saw no notice (case B): a new hit with its own wait.
sleep 1; hook e1 StopFailure
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "#155: a session that went on after its continue ends the episode once" 1 "$(cleared e1)"
assert_eq "#155: the same notice in a new episode is a new limit hit with its own wait" "$((h0 + 1)) $((w0 + 1))" "$(hits e1) $(waits)"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "#155: the notice that stays is still one hit, cleared once" "$((h0 + 1)) 1" "$(hits e1) $(cleared e1)"
# Let the new wait end and the session continue, so the next block starts its own session.
hit_and_reset e1
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "#155: the new episode gets its own continue after its reset" "2 0" "$(conts e1) $(lastrc e1)"

# ---- #155: the hook boundary of a continue is taken before it is sent ------------------------
# Review of PR #233: the end of an episode was judged by the continue's ledger time, written after
# delivery returned, at one-second resolution. A hook event the continued turn wrote during
# delivery (its time before that ledger time) was missed, and an older event stamped in the same
# second counted. The continue now records the hook log's size before the send (hookpos), and only
# events after it count. Each case stamps its event on the wrong side of the ledger time, so only
# the position decides.
hookt() { jq -cn --arg s "$(rec "$1" .session_id)" --arg e "$2" --argjson t "$3" '{session_id: $s, event: $e, t: $t}' >> "$run/hooks.jsonl"; }
cont_at() { jq -s -r --arg s "$1" '[.[] | select(.kind == "limit-continue" and .session == $s)] | last | .ts | fromdateiso8601 | tostring' "$ledger"; }
# Case 1: an event written once the send began, stamped before the continue's ledger time (a
# delivery that crossed a second boundary).
start b2
hit_and_reset b2
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "setup #155 boundary: the first boundary continue is delivered" "1 0" "$(conts b2) $(lastrc b2)"
hookt b2 StopFailure "$(( $(cont_at b2) - 1 ))"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "#155: a hook event written during delivery ends the episode; the same notice is a new hit" "1 2" "$(cleared b2) $(hits b2)"
# Case 2: an event written before the send, stamped at or after the continue's ledger time.
start b1
hit_and_reset b1
hookt b1 StopFailure "$(( $(date +%s) + 30 ))"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "setup #155 boundary: the second continue is delivered" "1 0" "$(conts b1) $(lastrc b1)"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "#155: a hook event written before the continue was sent ends no episode" "0 1" "$(cleared b1) $(hits b1)"

# Case 3: the event lands in the hook log while delivery waits for its proof (the runtime holds
# the typed line until the busy mark goes), stamped with its real time.
fin() { printf '%s/%s.in' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
fbusy() { printf '%s/%s.busy' "$HO_FAKE_TERM_DIR" "$(printf '%s' "$(rec "$1" .handle)" | tr -c 'A-Za-z0-9-' '_')"; }
jq '.delivery.wait_seconds = 20' "$user/config.json" > "$base/c.json" && cp "$user/config.json" "$base/user-c.json" && mv "$base/c.json" "$user/config.json"
start b3
hit_and_reset b3
: > "$(fbusy b3)"
"$h" watch "$run" cycle >/dev/null 2>&1 &
cyc=$!
i=0; while ! grep -q 'Continue your task' "$(fin b3)" 2>/dev/null && [ "$i" -lt 300 ]; do sleep 0.05; i=$((i + 1)); done
typed=$(grep -q 'Continue your task' "$(fin b3)" 2>/dev/null && echo typed || echo not-typed)
pending=$(conts b3)
hook b3 StopFailure
rm -f "$(fbusy b3)"
wait "$cyc" || true
mv "$base/user-c.json" "$user/config.json"
assert_eq "setup #155 boundary: the hook event lands while the third continue is in delivery" "typed 0 1 0" "$typed $pending $(conts b3) $(lastrc b3)"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "#155: a hook event written while delivery waits for proof ends the episode" "1 2" "$(cleared b3) $(hits b3)"

# ---- H-114: a stale notice with a redrawn status area is not a new limit hit -----------------
# After a delivered continue the notice may stay on the screen while the runtime's status area
# under the box redraws (external review of the limit wait). A new hit is told by the notice
# itself, never by the status area: only a different notice opens a new wait.
real="$HO_TESTS_DIR/fixtures/screens-real"
plain() { LC_ALL=C sed "s/$(printf '\033')\[[0-9;]*m//g" "$1"; }
rtail() { plain "$real/idle-status.txt" | awk '/^────/ { t = 1 } t { print }'; }
# status_screen <session> <digit map>: the same notice above the real box; the digits of the
# status area under the box are mapped (tr 0-8 to 1-9 changes them, a same map keeps them).
status_screen() {
  { sed '$d' "$sf/limit-notice-plain.txt"; rtail | awk -v m="$2" 'NR <= 3 { print; next } { print | ("tr 0-8 " m) }'; } > "$(fout "$1")"
}
hits() { jq -s --arg s "$1" '[.[] | select(.kind == "limit-hit" and .session == $s)] | length' "$ledger"; }
waits() { jq -s '[.[] | select(.kind == "wait-begin" and .reason == "limit" and .account == "default")] | length' "$ledger"; }
start s1
hit_and_reset s1
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "setup: the continue after the reset is delivered" "1 0" "$(conts s1) $(lastrc s1)"
status_screen s1 0-8; cp "$(fout s1)" "$base/st-a"
status_screen s1 1-9; cp "$(fout s1)" "$base/st-b"
assert_eq "setup: the two screens differ only in the status area" "differ limit limit" \
  "$(cmp -s "$base/st-a" "$base/st-b" && echo same || echo differ) $("$h" screen "$run" classify "$base/st-a" 2>/dev/null) $("$h" screen "$run" classify "$base/st-b" 2>/dev/null)"
h0=$(hits s1); w0=$(waits)
status_screen s1 0-8
"$h" watch "$run" cycle >/dev/null 2>&1 || true
status_screen s1 1-9
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "H-114: the stale notice under a redrawn status area is no new limit hit" "$h0 $w0" "$(hits s1) $(waits)"
assert_eq "H-114: the stale notice opens no new wait" "clear" "$("$h" limits "$run" look s1 2>/dev/null)"
# A different notice is a new hit and opens a new wait.
{ sed '$d' "$sf/limit-notice-short.txt"; printf '%s\n%s> \n%s\n' "$R" "$IC" "$R"; } > "$(fout s1)"
"$h" watch "$run" cycle >/dev/null 2>&1 || true
assert_eq "H-114: a different notice is a new limit hit with its own wait" "$((h0 + 1)) $((w0 + 1))" "$(hits s1) $(waits)"

# home#460: the screen is read with the patterns of the session's own runtime, also when the main runtime
# is another one: a limit of a Claude session was missed in a run whose main runtime is Codex.
start mix1
limit_screen mix1
jq '.runtime.main = "codex"' "$user/config.json" > "$base/mix.json" && mv "$base/mix.json" "$user/config.json"
assert_eq "home#460: a limit notice of a session on another runtime is seen" limit "$("$h" screen "$run" watch mix1 --no-wait 2>/dev/null | head -n 1 | awk '{ print $1 }')"
