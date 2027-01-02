: "${HO_TESTS_DIR:?start this file with tests/run.sh t_low_priority.sh}"
# claude-plugins#291: heavy jobs of a run slowed the terminal that the engine depends on. The engine
# starts the gate and the smoke test with a lower priority (limits.nice). Their exit code still counts.
. "$HO_TESTS_DIR/ship-setup.sh"
# ni: the priority of the shell that reads it. "nice" alone prints it on GNU only.
ni='ps -o ni= -p $$ | tr -d " "'
own=$(eval "$ni")
# lower <file>: yes when the command that wrote its priority there ran below this test's own. At
# the system's lowest priority there is nothing lower.
lower() {
  local v; v=$(cat "$1" 2>/dev/null) || v=""
  [ -n "$v" ] || { echo "did not run"; return 0; }
  if [ "$v" -gt "$own" ] || [ "$own" -ge 19 ]; then echo yes; else echo "no ($v, own $own)"; fi
}
# The default of limits.nice is 10; this test may itself run with a lower priority, so it asks for more.
want=$((own + 5 > 19 ? 19 : own + 5))
# with <gate exit code> [extra user config]
with() {
  user_cfg "$(jq -n --arg g "$ni > '$base/gate.nice'; exit $1" --arg s "$ni > '$base/smoke.nice'; test ! -e '$base/smoke-fail'" --argjson x "${2:-$E}" \
    '{gate: {use: "g", list: {g: {command: $g}}}, smoke: {use: "s", list: {s: {command: $s}}}, limits: {nice: $n}} * $x' --argjson n "$want")"
}
merge_rc() { local rc=0; "$h" loop "$run" merge "$lane" >/dev/null 2>"$base/err" || rc=$?; echo "$rc"; }

with 3
mkrun draft-pr; pass
assert_eq "#291: a gate that fails still fails the merge" 72 "$(merge_rc)"
assert_contains "#291: with the gate's own exit code" "$(cat "$base/err")" "exit 3"
assert_eq "#291: the gate runs with a lower priority" yes "$(lower "$base/gate.nice")"
with 0
assert_eq "#291: a gate that passes still merges" 0 "$(merge_rc)"
# The setting is the priority the gate gets, also when the run was started with a lower one itself.
rm -f "$base/gate.nice"
mkrun draft-pr; pass
rc=0; nice -n 2 "$h" loop "$run" merge "$lane" >/dev/null 2>&1 || rc=$?
assert_eq "#291: the priority of the run is not added to it" "0 $want" "$rc $(cat "$base/gate.nice")"
with 0 '{"limits": {"nice": 0}}'
rm -f "$base/gate.nice"
mkrun draft-pr; pass
assert_eq "#291: with limits.nice 0 the merge works too" 0 "$(merge_rc)"
assert_eq "#291: and the gate keeps the priority of the run" "$own" "$(cat "$base/gate.nice")"

with 0
# shipped: a lane of a full profile whose pull request is merged; the smoke test comes next.
shipped() {
  mkrun full '{"smoke": {"on_fail": "fix"}}'
  local t; t=$(issue "$1")
  ship push "$lane" --ticket "$t" --title "$1" >/dev/null; pass_ok; ship pr "$lane" >/dev/null
  merge_into main merge >/dev/null
}
shipped first
assert_eq "#291: a smoke test that passes completes the ticket" 0 "$(ship_rc merged "$lane")"
assert_eq "#291: the smoke test runs with a lower priority" yes "$(lower "$base/smoke.nice")"
: > "$base/smoke-fail"
shipped second
assert_eq "#291: a smoke test that fails still counts" 72 "$(ship_rc merged "$lane")"
