: "${HO_TESTS_DIR:?start this file with tests/run.sh t_ledger_actor.sh}"
# home#216 item 7: every ledger line names who wrote it, in the field "actor": "engine" for the
# engine's own loops (the watch script, the detached lifecycle check), "<role>:<name>" for a
# command run inside a harness session, "person" for a command run from a shell with neither.
# A label for reading only; the line's own fields (such as a tracker "by") are kept as given.
# shellcheck source=sessions-setup.sh
. "$HO_TESTS_DIR/sessions-setup.sh"
mkdir -p "$base/bin"
cat > "$base/bin/curl" <<'SH'
#!/bin/bash
case $(cat "$FAKE_HTTP_STATE" 2>/dev/null) in
  up) printf '200' ;;
  *) printf '000'; exit 7 ;;
esac
SH
chmod +x "$base/bin/curl"
export PATH="$base/bin:$PATH" FAKE_HTTP_STATE="$base/http"
pcfg="$proj/.harness/config.json"
jq '.watch = {service_url: "https://service.invalid/", internet_url: "https://net.invalid/", back_wait_seconds: 0} | .keep_awake.run = false' \
  "$pcfg" > "$base/c.json" && mv "$base/c.json" "$pcfg"
actor() { jq -r --arg k "$2" 'select(.kind == $k) | .actor // "none"' "$1/ledger.jsonl" | tr '\n' ' ' | sed 's/ $//'; }

# ---- a command from a plain shell: a person ----------------------------------------------
r=$("$h" run new)
"$h" state "$r" decision "by hand" "a person typed it" > /dev/null
assert_eq "item 7: a verb run from a shell with no session is written by a person" person "$(actor "$r" decision)"
echo down > "$FAKE_HTTP_STATE"
"$h" watch "$r" outage-check --now > /dev/null
assert_eq "item 7: a watch verb run by hand is a person's too" person "$(actor "$r" outage-begin)"

# ---- a command inside a harness session: <role>:<name> -----------------------------------
r=$("$h" run new)
HO_SESSION_NAME=w7 HO_SESSION_ROLE=worker HO_SESSION_ID=x "$h" state "$r" decision "in a session" "a worker wrote it" > /dev/null
assert_eq "item 7: a verb run inside a session names its role and name" worker:w7 "$(actor "$r" decision)"

# ---- the engine's own watch loop: engine, also when it inherited a session's identity -------
r=$("$h" run new)
echo down > "$FAKE_HTTP_STATE"
HO_SESSION_NAME=orch1 HO_SESSION_ROLE=orchestrator HO_SESSION_ID=x "$h" watch "$r" loop --cycles 1 > /dev/null 2>&1 || true
assert_eq "item 7: a line from the watch script is written by the engine" engine "$(actor "$r" outage-begin)"

# ---- every line has the field; a caller's own "by" is kept --------------------------------
assert_eq "item 7: no ledger line lacks the actor" "" \
  "$(cat "$proj"/.harness/runs/*/ledger.jsonl | jq -r 'select(has("actor") | not) | .kind')"
r=$("$h" run new)
HO_SESSION_NAME=w8 HO_SESSION_ROLE=worker "$h" state "$r" decision "kept" "x" > /dev/null
assert_eq "item 7: the field does not change the line's other fields" "kept x" \
  "$(jq -r 'select(.kind == "decision") | "\(.title) \(.reason)"' "$r/ledger.jsonl")"

# ---- a session the engine launches does not inherit the engine's label --------------------
HO_ACTOR=engine launch a7 > /dev/null
assert_eq "item 7: the launcher clears the engine's label, so the session's own lines name it" 1 \
  "$(grep -cE '^unset ([A-Za-z0-9_]+ )*HO_ACTOR( |$)' "$(rec a7 .launcher)")"
