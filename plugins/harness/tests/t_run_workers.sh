: "${HO_TESTS_DIR:?start this file with tests/run.sh t_run_workers.sh}"
# claude-plugins#250: `run workers` changes the worker cap of a live run. A person lowers it when the
# machine is too busy, or raises it again within the project's maximum. No working session is
# interrupted: a lower cap only holds back new workers until enough slots are free.
# shellcheck source=sessions-setup.sh
. "$HO_TESTS_DIR/sessions-setup.sh"
cfg="$proj/.harness/config.json"
cp "$cfg" "$base/config.orig.json"
setmax() { jq --argjson n "$1" '.limits.workers = $n' "$base/config.orig.json" > "$cfg"; }
setmax 2
r=$("$h" run new --workers 3)
wl() { local n=$1; shift; "$h" session "$r" launch --role worker --name "$n" --cwd "$proj/src" --prompt "$base/prompt.md" "$@"; }
cap() { jq -r .workers "$r/limits.json"; }
set_cap() { rc=0; out=$( (cd "$proj" && "$h" run workers "$@") 2>&1) || rc=$?; }
lines() { jq -r 'select(.kind == "cap-changed") | "\(.from) \(.to)"' "$r/ledger.jsonl" | tr '\n' ','; }
alive() { "$h" session "$r" status | jq -r 'select(.role == "worker" and .liveness == "working") | .name' | sort | tr '\n' ' '; }
held() { ls "$r/slots/worker" | tr '\n' ' '; }

# ---- a lower cap: nobody is interrupted, and new work waits for enough free slots ----
for n in a1 a2 a3; do wl "$n" >/dev/null || bad "setup: $n starts" ""; done
set_cap "$r" 1
assert_eq "#250: the cap of a live run is lowered" "0 1" "$rc $(cap)"
assert_contains "#250: the answer names the old and the new cap" "$out" "worker cap 3 -> 1"
assert_contains "#250: and says what happens to the workers above it" "$out" "3 workers hold a slot"
assert_eq "#250: every working session goes on" "a1 a2 a3 " "$(alive)"
assert_eq "#250: and keeps its slot" "a1.json a2.json a3.json " "$(held)"
assert_eq "#250: one ledger line with the old and the new cap" "3 1," "$(lines)"
assert_exit "#250: no new worker starts above the new cap" 73 wl b1
"$h" session "$r" close a1 >/dev/null
assert_exit "#250: one free slot is not enough while two are held" 73 wl b1
"$h" session "$r" close a2 >/dev/null
assert_exit "#250: nor while the cap is still full" 73 wl b1
st=$("$h" run status "$r" 2>/dev/null)
assert_contains "#250: run status shows the cap, the start value and the held slots" "$st" "worker cap: 1 (the run started with 3), 1 held"

# ---- a higher cap: within the maximum, and a waiting start goes on ----
sleep_marks "$base/marks"
(c=0; PATH="$base/marks:$PATH" T_SLEEP_MARK="$base/wait-b1" wl b1 --slot-wait 60 >/dev/null 2>&1 || c=$?; echo "$c" > "$base/rc-b1") &
waiter=$!
wait_mark "$base/wait-b1" 0.5 || bad "setup: b1 waits for a slot" ""
set_cap "$r" 2
wait "$waiter"
assert_eq "#250: a raised cap lets the waiting worker start" "0 0" "$rc $(cat "$base/rc-b1")"
set_cap "$r" 3
assert_eq "#250: the value the run started with is allowed, above the config" "0 3" "$rc $(cap)"
sum=$(cksum < "$r/limits.json"); n0=$(lines)
set_cap "$r" 4
assert_eq "#250: above the maximum is refused" 65 "$rc"
assert_contains "#250: the refusal names the maximum" "$out" "the maximum is 3"
assert_contains "#250: and the key that sets it" "$out" "limits.workers"
set_cap "$r" 3
assert_eq "#250: the same value changes nothing" 0 "$rc"
assert_eq "#250: neither call wrote anything" "$sum $n0" "$(cksum < "$r/limits.json") $(lines)"
setmax 5
set_cap 4
assert_eq "#250: a raised config raises the maximum; with no run folder the unfinished run is taken" "0 4" "$rc $(cap)"
assert_eq "#250: the heavy and stage limits stay" "1 1" "$(jq -r '"\(.heavy) \(.stages.browser)"' "$r/limits.json")"
assert_eq "#250: the config is never written" 5 "$(jq -r .limits.workers "$cfg")"

# ---- who and what ----
sum=$(cksum < "$r/limits.json"); n0=$(lines)
assert_exit "#250: a session (its name) may not change the cap" 77 env HO_SESSION_NAME=w1 "$h" run workers "$r" 1
assert_exit "#250: a session (its id) may not change the cap" 77 env HO_SESSION_ID=0b7c5f2e-1d1a-4c49-9a57-3f0e8d6a2b11 "$h" run workers "$r" 1
for v in 0 -1 1.5 two 02 99999999999999999999 ''; do
  set_cap "$r" "$v"; assert_eq "#250: [$v] is no worker cap" 64 "$rc"
done
set_cap "$r"; assert_eq "#250: a call with no number is a usage error" 64 "$rc"
assert_eq "#250: no refused call changed anything" "$sum $n0" "$(cksum < "$r/limits.json") $(lines)"

# ---- a start that is on its way when the cap falls uses the new cap (H-105) ----
set_cap "$r" 3
mkdir "$r/slots/.lock"
(c=0; PATH="$base/marks:$PATH" T_SLEEP_MARK="$base/wait-c1" wl c1 >/dev/null 2>&1 || c=$?; echo "$c" > "$base/rc-c1") &
waiter=$!
wait_mark "$base/wait-c1" 0.05 || bad "setup: c1 waits for the slot lock" ""
jq '.workers = 2' "$r/limits.json" > "$base/l.json" && mv "$base/l.json" "$r/limits.json"
rm -rf "$r/slots/.lock"
wait "$waiter"
assert_eq "H-105 #250: a start that waited for the lock reads the cap again" 73 "$(cat "$base/rc-c1")"

# ---- a confirmed out-of-memory stop: its lower cap is the maximum from then on (D37-LIMITS-2) ----
mkdir -p "$base/oom"
printf '#!/bin/bash\n[ "$1" = inspect ] || exit 1\necho '"'"'[{"State": {"OOMKilled": true, "ExitCode": 137}}]'"'"'\n' > "$base/oom/docker"
chmod +x "$base/oom/docker"
set_cap "$r" 4
PATH="$base/oom:$PATH" "$h" resources "$r" oom c-oom1 >/dev/null
assert_eq "#250: an out-of-memory stop still lowers a changed cap by one" 3 "$(cap)"
set_cap "$r" 4
assert_eq "#250: no one raises the cap above it again in this run" "65 3" "$rc $(cap)"
assert_contains "#250: the refusal says why" "$out" "out-of-memory"
# Review of PR #283: the change that comes between the lower cap and its ledger line.
cp "$r/ledger.jsonl" "$base/led"; grep -v '"kind":"oom-check"' "$base/led" > "$r/ledger.jsonl"
set_cap "$r" 4
assert_eq "#250: the ceiling holds before the ledger names it" "65 3" "$rc $(cap)"
cp "$base/led" "$r/ledger.jsonl"
set_cap "$r" 1; set_cap "$r" 3
assert_eq "#250: up to it the cap still moves" "0 3" "$rc $(cap)"

# ---- a damaged stamp and an ended run ----
cp "$r/limits.json" "$base/l.json"; printf 'not json\n' > "$r/limits.json"
set_cap "$r" 1
assert_eq "#250: a damaged limits.json is not written over" "65 not json" "$rc $(cat "$r/limits.json")"
cp "$base/l.json" "$r/limits.json"
printf '{"ts":"2026-12-20T01:02:56Z","run":"%s","kind":"run-end","reason":"all-done","actor":"person"}\n' "$(basename "$r")" >> "$r/ledger.jsonl"
set_cap "$r" 1
assert_eq "#250: an ended run has no cap to change" "75 3" "$rc $(cap)"
