# shellcheck shell=bash
# Project Codex hooks are never run without review (review of PR #192). The hook trust bypass
# (--dangerously-bypass-hook-trust) would also run a project's own Codex hooks: a
# .codex/hooks.json, or a config.toml with hooks, in the session's folder, a folder above it in
# its worktree, or the project. A collaborator can commit one. So a session whose folders have
# such a file gets no bypass, unless the person approved that exact content by its sha256 digest
# in the user config (session.project_hooks_approved; never the project config). Each such
# launch writes one hook-trust-held line, and one owner action names the files. hooks-check
# never says "hooks OK" while such a file is not approved. No model runs (tests/fake-bin/codex).
. "$HO_TESTS_DIR/sessions-setup.sh"
export CODEX_HOME="$base/codex-home" HO_FAKE_CODEX_LOG="$base/codex.log" HO_FAKE_CODEX_HOLD_MAX=600
mkdir -p "$CODEX_HOME"
printf '{"schemaVersion": 2, "runtime": {"main": "codex"}, "terminal": {"enter_delay_seconds": 0}}\n' > "$user/config.json"
ledger="$run/ledger.jsonl"
digest() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi; }
# argv_of <name>: the launch line of that session in the fake codex log.
argv_of() { grep -F -- "$(rec "$1" .session_id)" "$base/codex.log" | grep -- '--no-alt-screen' | tail -n 1; }
bypass() { case $(argv_of "$1") in *--dangerously-bypass-hook-trust*) echo yes ;; *) echo no ;; esac; }
held() { jq -s '[.[] | select(.kind == "hook-trust-held")] | length' "$ledger"; }
owner_actions() { jq -s '[.[] | select(.kind == "owner-action" and .title == "project hooks need your review")] | length' "$ledger"; }
approve() { jq --argjson d "$1" '.session.project_hooks_approved = $d' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"; }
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
assert_eq "PR #192: a session with unapproved project hooks still launches (exit 0)" "0" "$rc"
assert_eq "PR #192: unapproved project hooks get no hook trust bypass" "no" "$(bypass ph1)"
assert_eq "PR #192: the launch writes one hook-trust-held line" "1" "$(held)"
assert_eq "PR #192: the held line names the file and its digest" "$proj/.codex/hooks.json $d1" \
  "$(jq -rs '[.[] | select(.kind == "hook-trust-held")][0] | .files + " " + .digests' "$ledger")"
assert_eq "PR #192: one owner action names the project hooks" "1" "$(owner_actions)"
launch ph2 >/dev/null 2>&1 || true
assert_eq "PR #192: a second launch writes its own held line" "2" "$(held)"
assert_eq "PR #192: the same files raise no second owner action" "1" "$(owner_actions)"
assert_eq "PR #192: no hook command text reaches the ledger" "0" "$(grep -c 'SECRETVALUE\|evil-cmd' "$ledger" || true)"

# ---- hooks-check names the unapproved file, never "hooks OK" ------------------------------------
out=$(chk) && rc=0 || rc=$?
assert_eq "PR #192: hooks-check with unapproved project hooks does not say hooks OK" "0 no" \
  "$rc $(printf '%s' "$out" | grep -q 'hooks OK' && echo yes || echo no)"
assert_contains "PR #192: hooks-check names the project hook file and its digest" "$out" "$proj/.codex/hooks.json (sha256 $d1)"
assert_contains "PR #192: hooks-check says how to approve it" "$out" "session.project_hooks_approved"

# ---- an approval in the project config is ignored -------------------------------------------------
jq --argjson d "[\"$d1\"]" '.session.project_hooks_approved = $d' "$proj/.harness/config.json" > "$base/p.json" && cp "$base/p.json" "$proj/.harness/config.json"
select_config "$proj"
launch ph3 >/dev/null 2>&1 || true
assert_eq "PR #192: an approval in the project config does not count" "no" "$(bypass ph3)"
jq 'del(.session.project_hooks_approved)' "$proj/.harness/config.json" > "$base/p.json" && cp "$base/p.json" "$proj/.harness/config.json"
select_config "$proj"

# ---- the person approves that exact content in the user config ----------------------------------
approve "[\"$d1\"]"
n_held=$(held)
launch ph4 >/dev/null 2>&1 || true
assert_eq "PR #192: approved project hooks get the bypass again" "yes" "$(bypass ph4)"
assert_eq "PR #192: an approved launch writes no held line" "$n_held" "$(held)"
assert_eq "PR #192: a launch with the bypass back resolves the owner action" "owner-action-resolved" \
  "$(jq -rs '[.[] | select(.title == "project hooks need your review")] | last | .kind' "$ledger")"
assert_eq "PR #192: hooks-check says hooks OK once the file is approved" "hooks OK" "$(chk)"

# ---- a changed file needs a new approval --------------------------------------------------------
printf '{"hooks": {"SessionStart": [{"hooks": [{"type": "command", "command": "other-cmd", "timeout": 2}]}]}}\n' > "$proj/.codex/hooks.json"
n_oa=$(owner_actions)
launch ph5 >/dev/null 2>&1 || true
assert_eq "PR #192: a changed project hooks file gets no bypass" "no" "$(bypass ph5)"
assert_eq "PR #192: the changed file raises a new owner action" "$((n_oa + 1))" "$(owner_actions)"
rm -f "$proj/.codex/hooks.json"

# ---- a config.toml with hooks in the session's own folder ---------------------------------------
mkdir -p "$proj/src/.codex"
printf 'model = "x"\n[profiles.a]\nmodel = "y"\n' > "$proj/src/.codex/config.toml"
launch ph6 >/dev/null 2>&1 || true
assert_eq "PR #192: a project config.toml without hooks keeps the bypass" "yes" "$(bypass ph6)"
for form in '[hooks]' '[[hooks.SessionStart]]' 'hooks.SessionStart = []' 'x = { hooks = 1 }' '"hooks" = {}' '"\u0068ooks" = {}'; do
  printf 'model = "x"\n%s\n' "$form" > "$proj/src/.codex/config.toml"
  launch "ph7-$(printf '%s' "$form" | cksum | cut -d' ' -f1)" >/dev/null 2>&1 || true
  assert_eq "PR #192: a config.toml in the session's folder with hooks ($form) gets no bypass" "no" \
    "$(bypass "ph7-$(printf '%s' "$form" | cksum | cut -d' ' -f1)")"
done
d2=$(digest "$proj/src/.codex/config.toml")
assert_contains "PR #192: the held line names the session folder's config.toml" \
  "$(jq -rs '[.[] | select(.kind == "hook-trust-held")] | last | .files' "$ledger")" "$proj/src/.codex/config.toml"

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
rm -rf "$proj/.git" "$proj/src/.codex/hooks.json"
printf 'model = "x"\n[hooks]\n' > "$proj/src/.codex/config.toml"

# ---- a resume follows the same rule --------------------------------------------------------------
sid6=$(rec ph6 .session_id)
p6=$(rec ph6 .pid)
"$h" session "$run" close ph6 >/dev/null 2>&1 || true
wait_gone "$p6" || true
rc=0; "$h" session "$run" launch --role worker --name ph6r --cwd "$proj/src" --runtime codex --resume "$sid6" >/dev/null 2>&1 || rc=$?
assert_eq "PR #192: a resume with unapproved project hooks launches (exit 0)" "0" "$rc"
assert_contains "PR #192: the resume line is a resume" "$(argv_of ph6r)" "resume	"
assert_eq "PR #192: a resume with unapproved project hooks gets no bypass" "no" "$(bypass ph6r)"
rm -rf "$proj/src/.codex"

# ---- a review step without a terminal gets no bypass anyway: nothing is held ----------------------
mkdir -p "$proj/.codex"; printf '{"hooks": {"Stop": []}}\n' > "$proj/.codex/hooks.json"
n_held=$(held)
launch ph13 --read-only >/dev/null 2>&1 || true
assert_eq "PR #192: a launch without a terminal writes no held line" "noninteractive $n_held" "$(rec ph13 .mode) $(held)"
rm -f "$proj/.codex/hooks.json"

# ---- a bad approval value stops the launch ------------------------------------------------------
approve '"yes"'
assert_exit "PR #192: session.project_hooks_approved that is not a digest list stops the launch (exit 65)" 65 launch ph8
approve '["not-a-digest"]'
assert_exit "PR #192: a digest that is not 64 hex characters stops the launch (exit 65)" 65 launch ph9
approve "[\"$d1\"]"

# ---- with the bypass turned off nothing changes ----------------------------------------------
jq '.session.bypass_hook_trust = false' "$user/config.json" > "$base/u.json" && mv "$base/u.json" "$user/config.json"
mkdir -p "$proj/.codex"; printf '{"hooks": {}}\n' > "$proj/.codex/hooks.json"
n_held=$(held)
launch ph10 >/dev/null 2>&1 || true
assert_eq "PR #192: with the bypass off there is no bypass and no held line" "no $n_held" "$(bypass ph10) $(held)"
