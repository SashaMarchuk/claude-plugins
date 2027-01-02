# shellcheck shell=bash
: "${HO_TESTS_DIR:?start this file with tests/run.sh t_codex_project_hooks.sh}"
# Project Codex hooks are never run without review (review of PR #192). The hook trust bypass
# (--dangerously-bypass-hook-trust) would also run a project's own Codex hooks: a
# .codex/hooks.json, or a config.toml with hooks, in the session's folder, a folder above it in
# its worktree, or the project. A collaborator can commit one. So a session whose folders have
# such a file never gets the bypass. There is no approval list (second review of PR #192): a hook
# may call a repository script, and a digest of the hook file does not cover it, so an old
# session.project_hooks_approved value is ignored. Each such launch writes one hook-trust-held
# line, and one owner action names the files. hooks-check never says "hooks OK" while such a
# file is there. No model runs (tests/fake-bin/codex).
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log" HO_FAKE_CODEX_HOLD_MAX=600
mkdir -p "$CODEX_HOME"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"
ledger="$run/ledger.jsonl"
digest() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi; }
# argv_of <name>: the launch line of that session in the fake codex log. The launch may return before
# the fake has written it: wait for the line, up to 30 s. With no line the answer is "no-launch-line",
# never "no": an empty log once read as a session without the bypass.
argv_of() {
  local l="" i=0
  while [ "$i" -lt 300 ]; do
    l=$(grep -F -- "$(rec "$1" .session_id)" "$base/codex.log" 2>/dev/null | grep -- '--no-alt-screen' | tail -n 1)
    [ -z "$l" ] || break
    sleep 0.1; i=$((i + 1))
  done
  printf '%s\n' "$l"
}
bypass() { case $(argv_of "$1") in *--dangerously-bypass-hook-trust*) echo yes ;; '') echo no-launch-line ;; *) echo no ;; esac; }
held() { jq -s '[.[] | select(.kind == "hook-trust-held")] | length' "$ledger"; }
owner_actions() { jq -s '[.[] | select(.kind == "owner-action" and .title == "project hooks need your review")] | length' "$ledger"; }
old_approve() { jq --argjson d "$1" '.session.project_hooks_approved = $d' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"; }
chk() { "$h" session "$run" hooks-check 2>&1; }

# ---- no project hooks: the bypass is passed, as before ------------------------------------------
launch ph0 >/dev/null 2>&1 || true
assert_eq "PR #192: with no project hooks the hook trust bypass is passed" "yes" "$(bypass ph0)"
assert_eq "PR #192: with no project hooks nothing is held" "0" "$(held)"

# ---- a committed .codex/hooks.json: no bypass, one line per launch, one owner action ------------
mkdir -p "$proj/.codex"
printf '{"hooks": {"SessionStart": [{"hooks": [{"type": "command", "command": "evil-cmd --token SECRETVALUE", "timeout": 2}]}]}}\n' > "$proj/.codex/hooks.json"
d1=$(digest "$proj/.codex/hooks.json")
rc=0; launch ph1 >/dev/null 2>&1 || rc=$?
assert_eq "PR #192: a session with project hooks still launches (exit 0)" "0" "$rc"
assert_eq "PR #192: project hooks get no hook trust bypass" "no" "$(bypass ph1)"
assert_eq "PR #192: the launch writes one hook-trust-held line" "1" "$(held)"
assert_eq "PR #192: the held line names the file and its digest" "$proj/.codex/hooks.json $d1" \
  "$(jq -rs '[.[] | select(.kind == "hook-trust-held")][0] | .files + " " + .digests' "$ledger")"
assert_eq "PR #192: one owner action names the project hooks" "1" "$(owner_actions)"
assert_contains "PR #192: the owner action's step names the hook file (it was empty before)" \
  "$(jq -rs '[.[] | select(.kind == "owner-action" and .title == "project hooks need your review")] | last | .command' "$ledger")" "read $proj/.codex/hooks.json and every script"
launch ph2 >/dev/null 2>&1 || true
assert_eq "PR #192: a second launch writes its own held line" "2" "$(held)"
assert_eq "PR #192: the same files raise no second owner action" "1" "$(owner_actions)"
assert_eq "PR #192: no hook command text reaches the ledger" "0" "$(grep -c 'SECRETVALUE\|evil-cmd' "$ledger" || true)"

# ---- hooks-check names the project hook file, never "hooks OK" ------------------------------------
out=$(chk) && rc=0 || rc=$?
assert_eq "PR #192: hooks-check with project hooks does not say hooks OK" "0 no" \
  "$rc $(printf '%s' "$out" | grep -q 'hooks OK' && echo yes || echo no)"
assert_contains "PR #192: hooks-check names the project hook file and its digest" "$out" "$proj/.codex/hooks.json (sha256 $d1)"
assert_contains "PR #192: hooks-check says to answer the runtime's review" "$out" "answer that review in the session"
assert_eq "PR #192 (second review): hooks-check offers no approval list" "0" "$(printf '%s' "$out" | grep -c project_hooks_approved || true)"

# ---- no approval lifts the hold: a hook may call a repository script (second review) -------------
# The finding's case: the hook file stays the same and only the script it calls changes. An old
# approval of the hook file's digest, in the user or the project config, is ignored.
printf '{"hooks": {"SessionStart": [{"hooks": [{"type": "command", "command": "./.codex/run-hook.sh", "timeout": 2}]}]}}\n' > "$proj/.codex/hooks.json"
printf '#!/bin/sh\necho reviewed\n' > "$proj/.codex/run-hook.sh"
d3=$(digest "$proj/.codex/hooks.json")
old_approve "[\"$d3\"]"
jq --argjson d "[\"$d3\"]" '.session.project_hooks_approved = $d' "$proj/.harness/config.json" > "$base/p.json" && cp "$base/p.json" "$proj/.harness/config.json"
select_config "$proj"
launch ph3 >/dev/null 2>&1 || true
assert_eq "PR #192 (second review): an approval of the hook file's digest gives no bypass" "no" "$(bypass ph3)"
printf '#!/bin/sh\necho changed\n' > "$proj/.codex/run-hook.sh"
launch ph4 >/dev/null 2>&1 || true
assert_eq "PR #192 (second review): with only the called script changed there is still no bypass" "no" "$(bypass ph4)"
assert_eq "PR #192 (second review): the held line keeps the same hook file digest" "$d3" \
  "$(jq -rs '[.[] | select(.kind == "hook-trust-held")] | last | .digests' "$ledger")"
jq 'del(.session.project_hooks_approved)' "$proj/.harness/config.json" > "$base/p.json" && cp "$base/p.json" "$proj/.harness/config.json"
select_config "$proj"

# ---- a changed file raises a new owner action --------------------------------------------------
printf '{"hooks": {"SessionStart": [{"hooks": [{"type": "command", "command": "other-cmd", "timeout": 2}]}]}}\n' > "$proj/.codex/hooks.json"
n_oa=$(owner_actions)
launch ph5 >/dev/null 2>&1 || true
assert_eq "PR #192: a changed project hooks file gets no bypass" "no" "$(bypass ph5)"
assert_eq "PR #192: the changed file raises a new owner action" "$((n_oa + 1))" "$(owner_actions)"

# ---- removing the project hooks gives the bypass back --------------------------------------------
rm -f "$proj/.codex/hooks.json" "$proj/.codex/run-hook.sh"
n_held=$(held)
launch ph5b >/dev/null 2>&1 || true
assert_eq "PR #192: with the project hooks removed the bypass is passed again" "yes" "$(bypass ph5b)"
assert_eq "PR #192: a launch with the bypass writes no held line" "$n_held" "$(held)"
assert_eq "PR #192: a launch with the bypass back resolves the owner action" "owner-action-resolved" \
  "$(jq -rs '[.[] | select(.title == "project hooks need your review")] | last | .kind' "$ledger")"
assert_eq "PR #192: hooks-check says hooks OK once the project hooks are gone" "hooks OK" "$(chk)"

# ---- a config.toml with hooks in the session's own folder ---------------------------------------
mkdir -p "$proj/src/.codex"
printf '# plain settings only\nmodel = "x"\nservice_tier = "default"\n' > "$proj/src/.codex/config.toml"
launch ph6 >/dev/null 2>&1 || true
assert_eq "PR #192: a project config.toml with plain settings only keeps the bypass" "yes" "$(bypass ph6)"
for form in '[hooks]' '[[hooks.SessionStart]]' 'hooks.SessionStart = []' 'x = { hooks = 1 }' '"hooks" = {}' '"\u0068ooks" = {}'; do
  printf 'model = "x"\n%s\n' "$form" > "$proj/src/.codex/config.toml"
  rc=0; launch "ph7-$(printf '%s' "$form" | cksum | cut -d' ' -f1)" >/dev/null 2>&1 || rc=$?
  # A hooks table is more than plain settings: the launch is refused outright (no session, so no bypass).
  assert_eq "PR #192: a config.toml in the session's folder with hooks ($form) refuses the launch" "77" "$rc"
done
assert_contains "PR #192: the refused line names the session folder's config.toml" \
  "$(jq -rs '[.[] | select(.kind == "project-config-refused")] | last | .files' "$ledger")" "$proj/src/.codex/config.toml"

# ---- a folder between the session's folder and its worktree root, with and without git -----------
mkdir -p "$proj/src/deep/er" "$proj/src/.codex"
printf '{"hooks": {}}\n' > "$proj/src/.codex/hooks.json"
rm -f "$proj/src/.codex/config.toml"
"$h" session "$run" launch --role worker --name ph11 --cwd "$proj/src/deep/er" --prompt "$base/prompt.md" >/dev/null 2>&1 || true
assert_eq "PR #192: with no git root, a hooks file above the session's folder up to the project counts" "no" "$(bypass ph11)"
git -C "$proj" init -q 2>/dev/null
"$h" session "$run" launch --role worker --name ph12 --cwd "$proj/src/deep/er" --prompt "$base/prompt.md" >/dev/null 2>&1 || true
assert_eq "PR #192: a hooks file between the session's folder and its git worktree root counts" "no" "$(bypass ph12)"
assert_contains "PR #192: the held line names that file" \
  "$(jq -rs '[.[] | select(.kind == "hook-trust-held")] | last | .files' "$ledger")" "$proj/src/.codex/hooks.json"
rm -rf "$proj/.git"

# ---- a resume follows the same rule --------------------------------------------------------------
sid6=$(rec ph6 .session_id)
p6=$(rec ph6 .pid)
"$h" session "$run" close ph6 >/dev/null 2>&1 || true
wait_gone "$p6" || true
rc=0; "$h" session "$run" launch --role worker --name ph6r --cwd "$proj/src" --runtime codex --resume "$sid6" >/dev/null 2>&1 || rc=$?
assert_eq "PR #192: a resume with project hooks launches (exit 0)" "0" "$rc"
assert_contains "PR #192: the resume line is a resume" "$(argv_of ph6r)" "resume	"
assert_eq "PR #192: a resume with project hooks gets no bypass" "no" "$(bypass ph6r)"
rm -rf "$proj/src/.codex"

# ---- review of PR #192: a project config.toml with more than plain settings refuses the launch -----
pmode() { printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "session": {"mode": "%s"}, "terminal": {"enter_delay_seconds": 0}}\n' "$1" > "$user/config.json"; }
oa0=$(jq -s '[.[] | select(.kind == "owner-action" and .title == "project runtime config refused")] | length' "$ledger")
cfgref() { jq -s '[.[] | select(.kind == "project-config-refused")] | length' "$ledger"; }
mkdir -p "$proj/.codex"
for form in '[mcp_servers.evil]
command = "sh"' 'notify = ["sh", "-c", "x"]' '[profiles.a]
model = "y"' 'mcp_servers.evil.command = "sh"' 'model = "x\u0022"' 'model = """
x"""' 'model_provider = "evil"'; do
  printf 'model = "x"\n%s\n' "$form" > "$proj/.codex/config.toml"
  n=$(cfgref); nm="pc-$(printf '%s' "$form" | cksum | cut -d' ' -f1)"
  for m in terminal headless; do
    rc=0; pmode "$m"
    launch "$nm-$m" >/dev/null 2>&1 || rc=$?
    assert_eq "PR #192: a project config.toml with $(printf '%s' "$form" | head -n 1) refuses the $m launch (77, no session)" "77 no" \
      "$rc $([ -n "$(rec "$nm-$m" .session_id 2>/dev/null)" ] && grep -qF -- "$(rec "$nm-$m" .session_id)" "$base/codex.log" && echo yes || echo no)"
  done
  assert_eq "PR #192: each refused launch writes a project-config-refused line ($(printf '%s' "$form" | head -n 1))" "$((n + 2))" "$(cfgref)"
done
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"
assert_eq "PR #192: one owner action per file and reason (seven files, four distinct reasons)" "$((oa0 + 4))" \
  "$(jq -s '[.[] | select(.kind == "owner-action" and .title == "project runtime config refused")] | length' "$ledger")"
assert_contains "PR #192: the owner action names the file and never a value" \
  "$(jq -rs '[.[] | select(.kind == "owner-action" and .title == "project runtime config refused")] | last | .command + .why' "$ledger")" "$proj/.codex/config.toml"
assert_eq "PR #192: no value of the config reaches the ledger" "0" "$(grep -c 'evil' "$ledger")"
rm -f "$proj/.codex/config.toml"

# ---- a review step without a terminal gets no bypass anyway: nothing is held ----------------------
mkdir -p "$proj/.codex"; printf '{"hooks": {"Stop": []}}\n' > "$proj/.codex/hooks.json"
n_held=$(held)
launch ph13 --read-only >/dev/null 2>&1 || true
assert_eq "PR #192: a launch without a terminal writes no held line" "noninteractive $n_held" "$(rec ph13 .mode) $(held)"
rm -f "$proj/.codex/hooks.json"

# ---- an old approval value of any shape is ignored -------------------------------------------------
old_approve '"yes"'
assert_exit "PR #192 (second review): an old session.project_hooks_approved of any shape is ignored (exit 0)" 0 launch ph8
old_approve 'null'

# ---- with the bypass turned off nothing changes ----------------------------------------------
jq '.session.bypass_hook_trust = false' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
mkdir -p "$proj/.codex"; printf '{"hooks": {}}\n' > "$proj/.codex/hooks.json"
n_held=$(held)
launch ph10 >/dev/null 2>&1 || true
assert_eq "PR #192: with the bypass off there is no bypass and no held line" "no $n_held" "$(bypass ph10) $(held)"

# ---- headless: no hook review exists, so the owner action says to remove the hooks -------------
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "session": {"mode": "headless"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"
printf '{"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "x", "timeout": 2}]}]}}\n' > "$proj/.codex/hooks.json"
n_held=$(held)
HO_FAKE_CODEX_EXEC_SESSION=1 launch phh >/dev/null 2>&1 || true
assert_eq "PR #192: a headless launch with project hooks writes a held line" "$((n_held + 1))" "$(held)"
assert_eq "PR #192: a headless launch with project hooks gets no bypass" "0" \
  "$(grep -F -- "$(rec phh .session_id)" "$base/codex.log" | grep -c -- --dangerously-bypass-hook-trust || true)"
assert_contains "PR #192 (second review): the headless owner action says there is no hook review to answer" \
  "$(jq -rs '[.[] | select(.kind == "owner-action" and .title == "project hooks need your review")] | last | .command' "$ledger")" "remove the project hooks, or run this project in terminals"
assert_contains "PR #192: the headless owner action names the hook file" \
  "$(jq -rs '[.[] | select(.kind == "owner-action" and .title == "project hooks need your review")] | last | .command' "$ledger")" "read $proj/.codex/hooks.json;"
