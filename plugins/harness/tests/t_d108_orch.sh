: "${HO_TESTS_DIR:?start this file with tests/run.sh t_d108_orch.sh}"
# home#257: fixes from the home#253 full-load run in the orchestrator's own functions.
# F21/F13: the Risk line of a verdict; F8: the worker slot of a session the ticket leaves, also
# when its close is held. Starts no process.
HO_ROOT=$HO_PLUGIN_ROOT
for l in common isolation tickets files config select run term sessions deliver liveness slots flow loop autonomy runtime screen permission intake ship verify stop lifecycle orch; do
  . "$HO_PLUGIN_ROOT/lib/$l.sh"
done
HO_RUN_DIR="$PWD/run" HO_RUN_ID=r1
mkdir -p "$HO_RUN_DIR/slots/worker" "$HO_RUN_DIR/sessions"
: > "$HO_RUN_DIR/ledger.jsonl"
risk() { jq -n --arg t "$(printf 'passed\n%s\nevidence\n' "$1")" '{text: $t}' | ho_orch_risk_line; }

# ---- F21: "safe" with a reason is safe; any other word after it is not ----
assert_eq "F21: the real verdict line of PR #97 reads safe" safe \
  "$(risk 'Risk: safe - only .planning/ and openspec/ files change; no code, test, dependency or CI file')"
assert_eq "F21: a bare safe stays safe" safe "$(risk 'Risk: safe')"
assert_eq "F21: safe with a full stop and another case" safe "$(risk 'risk: Safe.')"
assert_eq "F21: safe with a colon" safe "$(risk 'Risk: safe: docs only')"
assert_eq "F21: safe with a bracket" safe "$(risk 'Risk: safe (docs only)')"
assert_eq "F21: safe with an en dash" safe "$(risk 'Risk: safe – docs only')"
assert_eq "F21: safe with an em dash" safe "$(risk 'Risk: safe — docs only')"
for l in 'Risk: safe or critical' 'Risk: safeguards are absent' 'Risk: safety-critical - changes access' \
  'Risk: safe - but it is critical for billing' 'Risk: probably safe' 'Risk:' 'no risk line'; do
  assert_contains "F21: \"$l\" is not safe" "$(risk "$l")" "unknown:"
done
assert_contains "F21: no verdict file reads unknown" "$(HO_RUN_DIR=$PWD/none ho_orch_own_risk 9 2>/dev/null)" "unknown:"

# ---- F13: the critical reason is whole ----
why='pyproject.toml adds the dependencies lxml>=6.2.1 and python-docx==1.2.0 and uv.lock changes; the DuckDB store schema of existing stores is altered in place (NOT migrated), and the helper API changes'
assert_eq "F13: the reason of a critical line is kept whole" "critical: $why" "$(risk "Risk: critical - $why")"
assert_eq "F13: a critical line without a reason says so" "critical: (the verdict gives no reason)" "$(risk 'Risk: critical')"
assert_contains "F21: criticality is no critical line" "$(risk 'Risk: criticality unknown')" "unknown:"

# ---- F8: the slot of a session whose task ended ----
status_json='{}'
ho_orch_h() { # the "session status" and "lifecycle done" the functions call
  case "$1 $3" in
    "session status") printf '%s\n' "$status_json" ;;
    "lifecycle done") return "${done_rc:-0}" ;;
  esac
}
slot() { printf '{}\n' > "$HO_RUN_DIR/slots/worker/$1.json"; jq -n --arg r "$HO_RUN_ID" '{run: $r, status: "running"}' > "$HO_RUN_DIR/sessions/$1.json"; }
given() { jq -c --arg h "$1" 'select(.kind == "slot-given-at-task-end" and .holder == $h)' "$HO_RUN_DIR/ledger.jsonl" | wc -l | tr -d ' '; }

slot w1
status_json='{"liveness": "working", "hooks": {"last_event": "Stop", "open_tools": []}}'
ho_orch_free_slot w1
assert_eq "F8: an idle session (Stop last, no open tool) gives its slot back" no "$([ -f "$HO_RUN_DIR/slots/worker/w1.json" ] && echo yes || echo no)"
assert_eq "F8: one ledger line says so" 1 "$(given w1)"

slot w2
status_json='{"liveness": "working", "hooks": {"last_event": "PreToolUse", "open_tools": [{"tool": "Bash"}]}}'
ho_orch_free_slot w2
assert_eq "F8: a busy session keeps its slot (security review of PR #187)" yes "$([ -f "$HO_RUN_DIR/slots/worker/w2.json" ] && echo yes || echo no)"
status_json='{"liveness": "working", "hooks": {"last_event": "Stop"}}'
ho_orch_free_slot w2
assert_eq "F8: a Stop with no readable open-call list keeps the slot" yes "$([ -f "$HO_RUN_DIR/slots/worker/w2.json" ] && echo yes || echo no)"

# The F8 path: a kept session whose close is held (the lifecycle fails) still gives back its slot.
slot w3
printf '{"ticket": "76", "keep": "w3"}\n' > "$HO_RUN_DIR/orch/76.json" 2>/dev/null || { mkdir -p "$HO_RUN_DIR/orch"; printf '{"ticket": "76", "keep": "w3"}\n' > "$HO_RUN_DIR/orch/76.json"; }
status_json='{"liveness": "working", "hooks": {"last_event": "Stop", "open_tools": []}}'
rc=0; done_rc=1 ho_orch_drop_keep 76 || rc=$?
assert_eq "F8: the held close still fails the drop" 1 "$rc"
assert_eq "F8: the idle session of a held close gives its slot back" no "$([ -f "$HO_RUN_DIR/slots/worker/w3.json" ] && echo yes || echo no)"
assert_eq "F8: the drop keeps its kept-session mark for the next try" w3 "$(ho_orch_get 76 keep)"
slot w4
printf '{"ticket": "77", "keep": "w4"}\n' > "$HO_RUN_DIR/orch/77.json"
status_json='{"liveness": "working", "hooks": {"last_event": "PreToolUse", "open_tools": [{"tool": "Bash"}]}}'
done_rc=1 ho_orch_drop_keep 77 || true
assert_eq "F8: a busy session of a held close keeps its slot" yes "$([ -f "$HO_RUN_DIR/slots/worker/w4.json" ] && echo yes || echo no)"

# ---- PR #219 review (P1): a failed done listing never ends a run with active work ----
mkdir -p "$PWD/run219/orch"
printf '{"ticket": "7", "phase": "wait-merge"}\n' > "$PWD/run219/orch/7.json"
ho_life_ids() { return 1; }
assert_eq "home#278: with the done listing failing, an active ticket in no open listing stays work" 7 "$(HO_RUN_DIR=$PWD/run219 ho_life_run_unlisted "")"
unset -f ho_life_ids
