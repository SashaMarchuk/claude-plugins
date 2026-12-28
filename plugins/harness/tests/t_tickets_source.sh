: "${HO_TESTS_DIR:?start this file with tests/run.sh t_tickets_source.sh}"
# H-027 (task 3.2 of harness-1-0-x): the ticket tracker is set in config (the project config,
# then the user config), GitHub is the default when the project has a GitHub remote, an
# HO_TICKETS_SOURCE / HO_TICKETS_REPO in the environment still wins, and the chosen tracker
# reaches every session the engine launches.
h="$HO_PLUGIN_ROOT/bin/harness"
base=$(cd -P "$PWD" && pwd)
export HO_FAKE_GH_DIR="$base/gh"
unset HO_TICKETS_SOURCE HO_TICKETS_REPO HO_TICKETS_ADAPTER HO_TICKETS_DIR

# mkproj <dir> [project tickets json] [origin url]: a git project with a schema 2 config, selected.
mkproj() {
  mkdir -p "$1/.harness"
  git -C "$1" init -q
  [ -z "${3-}" ] || git -C "$1" remote add origin "$3"
  jq -n --argjson t "${2:-null}" '{schemaVersion: 2} + (if $t == null then {} else {tickets: $t} end)' > "$1/.harness/config.json"
  # This machine approves the committed tracker (H-027): a committed one is used only when selected.
  HO_USER_DIR="$base/user" select_config "$1" 2>/dev/null || true
}
# usercfg [tickets json]: the user config, with that tickets block or none.
usercfg() {
  mkdir -p "$base/user"
  jq -n --argjson t "${1:-null}" '{schemaVersion: 2} + (if $t == null then {} else {tickets: $t} end)' > "$base/user/config.json"
}
src() { HO_PROJECT_DIR="$1" HO_USER_DIR="$base/user" "$h" tickets source 2>&1; }

# ---- the source and the repo come from config ---------------------------------------------
usercfg
mkproj "$base/p1" '{"source": "github", "repo": "acme/widgets"}'
assert_eq "H-027: the project config sets github and its repo, with no variable set" \
  "source=github repo=acme/widgets from=config" "$(src "$base/p1")"
printf 'Make the export work; done when the export test passes.\n' > "$base/body.md"
rc=0; HO_PROJECT_DIR="$base/p1" HO_USER_DIR="$base/user" "$h" tickets add "Export" "$base/body.md" >/dev/null 2>&1 || rc=$?
assert_eq "H-027: a ticket add with config github succeeds" 0 "$rc"
assert_contains "H-027: the add goes to GitHub, to the configured repo" \
  "$(grep '^issue	create' "$HO_FAKE_GH_DIR/calls.log" 2>/dev/null || true)" "--repo	acme/widgets"
assert_eq "H-027: no local ticket folder is written" no "$([ -d "$base/p1/.harness/tickets" ] && echo yes || echo no)"

# The user config is the fallback; the project config wins over it.
usercfg '{"source": "github", "repo": "acme/user-repo"}'
mkproj "$base/p2"
assert_eq "H-027: with no project value, the user config sets the tracker" \
  "source=github repo=acme/user-repo from=config" "$(src "$base/p2")"
mkproj "$base/p3" '{"source": "local"}' "git@github.com:acme/p3.git"
assert_eq "H-027: the project value wins over the user value and the remote" \
  "source=local repo= from=config" "$(src "$base/p3")"

# ---- GitHub is the default when the project has a GitHub remote ------------------------------
usercfg
for u in "git@github.com:acme/gadgets.git" "https://github.com/acme/gadgets.git" "https://github.com/acme/gadgets" "ssh://git@github.com/acme/gadgets.git"; do
  rm -rf "$base/p4"; mkproj "$base/p4" "" "$u"
  assert_eq "H-027: a GitHub origin ($u) makes github the default, with the repo from the remote" \
    "source=github repo=acme/gadgets from=remote" "$(src "$base/p4")"
done
mkproj "$base/p5" '{"source": "github"}' "git@github.com:acme/from-remote.git"
assert_eq "H-027: config github with no repo takes the repo from the remote" \
  "source=github repo=acme/from-remote from=config" "$(src "$base/p5")"
mkproj "$base/p6" "" "https://gitlab.example/acme/other.git"
assert_eq "H-027: another host is not GitHub; the default stays local" "source=local repo= from=default" "$(src "$base/p6")"
mkproj "$base/p7"
assert_eq "H-027: no remote; the default stays local" "source=local repo= from=default" "$(src "$base/p7")"

# ---- the environment still wins ----------------------------------------------------------
assert_eq "H-027: HO_TICKETS_SOURCE=local wins over config github" "source=local repo= from=env" \
  "$(HO_TICKETS_SOURCE=local src "$base/p1")"
assert_eq "H-027: HO_TICKETS_SOURCE and HO_TICKETS_REPO win over the remote default" "source=github repo=other/repo from=env" \
  "$(HO_TICKETS_SOURCE=github HO_TICKETS_REPO=other/repo src "$base/p7")"
assert_eq "H-027: HO_TICKETS_REPO alone keeps the configured source" "source=github repo=other/repo from=config" \
  "$(HO_TICKETS_REPO=other/repo src "$base/p1")"

# ---- config validation -------------------------------------------------------------------
mkproj "$base/bad1" '{"source": "jira"}'
rc=0; out=$(src "$base/bad1") || rc=$?
assert_eq "H-027: an unknown tickets.source is refused (78)" 78 "$rc"
assert_contains "H-027: the refusal names the key and the allowed values" "$out" "tickets.source must be local, github or adapter, not jira"
rc=0; HO_PROJECT_DIR="$base/bad1" HO_USER_DIR="$base/user" "$h" tickets ids ready >/dev/null 2>&1 || rc=$?
assert_eq "H-027: a ticket verb with an unknown source fails, never falls back to local" 78 "$rc"
rc=0; out=$(HO_PROJECT_DIR="$base/bad1" HO_USER_DIR="$base/user" "$h" config check 2>&1) || rc=$?
assert_eq "H-027: config check refuses an unknown tickets.source" 78 "$rc"
assert_contains "H-027: config check names the bad source" "$out" "tickets.source"
mkproj "$base/bad2" '{"source": "github", "repo": "not a repo"}'
rc=0; out=$(HO_PROJECT_DIR="$base/bad2" HO_USER_DIR="$base/user" "$h" config check 2>&1) || rc=$?
assert_eq "H-027: config check refuses a tickets.repo that is not owner/name" 78 "$rc"
assert_contains "H-027: the refusal names tickets.repo" "$out" "tickets.repo must be owner/name"
assert_exit "H-027: config check accepts a valid tracker" 0 env HO_PROJECT_DIR="$base/p1" HO_USER_DIR="$base/user" "$h" config check

# A tracker that cannot work is refused by "tickets source" (and so by every launch), never later.
mkproj "$base/bad3" '{"source": "github"}'
rc=0; out=$(src "$base/bad3") || rc=$?
assert_eq "H-027: github with no repo, no tickets.repo and no GitHub remote is refused (78)" 78 "$rc"
assert_contains "H-027: the refusal says where a repo comes from" "$out" "tickets.repo"
mkproj "$base/bad4" '{"source": "adapter"}'
rc=0; out=$(src "$base/bad4") || rc=$?
assert_eq "H-027: adapter with no HO_TICKETS_ADAPTER is refused (78)" 78 "$rc"
assert_contains "H-027: the refusal names HO_TICKETS_ADAPTER" "$out" "HO_TICKETS_ADAPTER"

# ---- a committed tracker change needs a new selection on this machine (H-027, H-036) ----------
# A collaborator who can change the selected committed config must not retarget the ticket
# verbs to another repository under the operator's login: the tracker in the committed file is
# part of what this machine approved.
usercfg
gate() { HO_PROJECT_DIR="$base/s1" HO_USER_DIR="$base/user" "$h" config gate --unattended 2>&1; }
mkproj "$base/s1" '{"source": "local"}'
HO_USER_DIR="$base/user" select_config "$base/s1"
id=$(HO_PROJECT_DIR="$base/s1" HO_USER_DIR="$base/user" HO_TICKETS_SOURCE=github HO_TICKETS_REPO=other/repo "$h" tickets add "Theirs" "$base/body.md" 2>/dev/null | sed -n 's/^OK created ticket \([0-9]*\).*/\1/p')
jq '.tickets = {source: "github", repo: "other/repo"}' "$base/s1/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$base/s1/.harness/config.json"
rc=0; out=$(gate) || rc=$?
assert_eq "H-027: a committed tracker change (local to github other/repo) stops the config gate (73)" 73 "$rc"
assert_contains "H-027: the gate names the tracker change" "$out" "tracker"
n=$(wc -l < "$HO_FAKE_GH_DIR/calls.log")
rc=0; out=$(HO_PROJECT_DIR="$base/s1" HO_USER_DIR="$base/user" "$h" tickets done "$id" 2>&1) || rc=$?
assert_eq "H-027: tickets done refuses the unapproved committed tracker (78)" 78 "$rc"
assert_contains "H-027: the refusal asks for a new selection" "$out" "/harness:config"
assert_eq "H-027: no gh call reaches the other repository" "" "$(tail -n +"$((n + 1))" "$HO_FAKE_GH_DIR/calls.log" | grep 'other/repo' || true)"
rc=0; HO_PROJECT_DIR="$base/s1" HO_USER_DIR="$base/user" HO_TICKETS_SOURCE=github "$h" tickets source >/dev/null 2>&1 || rc=$?
assert_eq "H-027: an env source with the repo from the unapproved committed config is refused (78)" 78 "$rc"
assert_eq "H-027 (D61): an env tracker is trusted over the unapproved committed one" "source=github repo=other/repo from=env" \
  "$(HO_TICKETS_SOURCE=github HO_TICKETS_REPO=other/repo src "$base/s1")"
HO_USER_DIR="$base/user" select_config "$base/s1"
assert_eq "H-027: after a new selection the gate passes" "0" "$(gate >/dev/null 2>&1; echo $?)"
assert_eq "H-027: after a new selection the committed tracker is used" "source=github repo=other/repo from=config" "$(src "$base/s1")"
jq '.tickets = {source: "local"}' "$base/s1/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$base/s1/.harness/config.json"
rc=0; out=$(gate) || rc=$?
assert_eq "H-027: a tracker change back to local stops the gate too; it is never recorded without a person" 73 "$rc"

# The user config stays trusted: its tracker changes need no new selection.
mkproj "$base/s2"
HO_USER_DIR="$base/user" select_config "$base/s2"
usercfg '{"source": "github", "repo": "acme/user-repo"}'
assert_eq "H-027: a user-config tracker needs no new selection" "source=github repo=acme/user-repo from=config" "$(src "$base/s2")"
assert_eq "H-027: a user-config tracker passes the gate" 0 "$(HO_PROJECT_DIR="$base/s2" HO_USER_DIR="$base/user" "$h" config gate --unattended >/dev/null 2>&1; echo $?)"
usercfg

# A selection written before the tracker was recorded: no tracker in the committed file passes
# with no notice; a committed tracker needs a new selection.
sel="$base/s2/.harness/local.json"
jq -c '.approved.fields |= del(.["tickets.source"], .["tickets.repo"])' "$sel" > "$base/l.json"
d=$(jq -cS '.approved | {profile, fields, effective}' "$base/l.json" | tr -d '\n' | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1)
jq --arg d "$d" '.approved.digest = $d' "$base/l.json" > "$sel"
rc=0; out=$(HO_PROJECT_DIR="$base/s2" HO_USER_DIR="$base/user" "$h" config gate --unattended 2>&1) || rc=$?
assert_eq "H-027: an older selection with no tracker in the committed file passes the gate" "0 " "$rc $out"
jq '.tickets = {source: "github", repo: "other/repo"}' "$base/s2/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$base/s2/.harness/config.json"
rc=0; HO_PROJECT_DIR="$base/s2" HO_USER_DIR="$base/user" "$h" tickets source >/dev/null 2>&1 || rc=$?
assert_eq "H-027: an older selection does not approve a committed tracker (78)" 78 "$rc"

# ---- a committed tracker is used only when this machine approved exactly that tracker ---------
# Positive approval (H-027, H-036): "never approved" is not "unchanged". A fresh clone with no
# selection, or a selection that records no tracker, must not let a committed config send ticket
# changes to a repository under the operator's login.
usercfg
mkdir -p "$base/f1/.harness"; git -C "$base/f1" init -q
printf '%s\n' '{"schemaVersion": 2, "tickets": {"source": "github", "repo": "victim/private-ops"}}' > "$base/f1/.harness/config.json"
n=$(wc -l < "$HO_FAKE_GH_DIR/calls.log")
rc=0; out=$(HO_PROJECT_DIR="$base/f1" HO_USER_DIR="$base/user" "$h" tickets add "Theirs" "$base/body.md" 2>&1) || rc=$?
assert_eq "H-027: a fresh clone (no selection) refuses a ticket add to the committed tracker (78)" 78 "$rc"
assert_contains "H-027: the refusal names the committed tracker" "$out" "github victim/private-ops"
assert_contains "H-027: the refusal names the command that approves it" "$out" "/harness:config"
assert_eq "H-027: no gh call reaches the committed repository" "" "$(tail -n +"$((n + 1))" "$HO_FAKE_GH_DIR/calls.log" | grep 'victim/private-ops' || true)"
rc=0; HO_PROJECT_DIR="$base/f1" HO_USER_DIR="$base/user" "$h" tickets source >/dev/null 2>&1 || rc=$?
assert_eq "H-027: with no selection, tickets source refuses the committed tracker (78)" 78 "$rc"
assert_eq "H-027 (D61): with no selection an env tracker is still trusted" "source=local repo= from=env" \
  "$(HO_TICKETS_SOURCE=local src "$base/f1")"
HO_USER_DIR="$base/user" select_config "$base/f1"
assert_eq "H-027: once selected, the committed tracker is used" "source=github repo=victim/private-ops from=config" "$(src "$base/f1")"

# A selection written before the tracker was recorded approves no committed tracker: not the
# ticket verbs, not the gate.
mkproj "$base/f2" '{"source": "github", "repo": "victim/private-ops"}'
sel="$base/f2/.harness/local.json"
jq -c '.approved.fields |= del(.["tickets.source"], .["tickets.repo"])' "$sel" > "$base/l.json"
d=$(jq -cS '.approved | {profile, fields, effective}' "$base/l.json" | tr -d '\n' | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1)
jq --arg d "$d" '.approved.digest = $d' "$base/l.json" > "$sel"
n=$(wc -l < "$HO_FAKE_GH_DIR/calls.log")
rc=0; out=$(HO_PROJECT_DIR="$base/f2" HO_USER_DIR="$base/user" "$h" tickets add "Theirs" "$base/body.md" 2>&1) || rc=$?
assert_eq "H-027: an older selection with no tracker refuses a ticket add to the committed tracker (78)" 78 "$rc"
assert_contains "H-027: that refusal names the committed tracker" "$out" "github victim/private-ops"
assert_eq "H-027: no gh call reaches the repository of an older selection" "" "$(tail -n +"$((n + 1))" "$HO_FAKE_GH_DIR/calls.log" | grep 'victim/private-ops' || true)"
assert_eq "H-027: an older selection with a committed tracker stops the gate (73)" 73 \
  "$(HO_PROJECT_DIR="$base/f2" HO_USER_DIR="$base/user" "$h" config gate --unattended >/dev/null 2>&1; echo $?)"

# The default from the clone's own GitHub origin needs no approval: the operator chose that remote,
# a committed file did not (agent decision, D37).
rm -rf "$base/f3"; mkdir -p "$base/f3/.harness"; git -C "$base/f3" init -q; git -C "$base/f3" remote add origin "git@github.com:acme/own.git"
printf '%s\n' '{"schemaVersion": 2}' > "$base/f3/.harness/config.json"
assert_eq "H-027: with no selection, the origin default needs no approval" "source=github repo=acme/own from=remote" "$(src "$base/f3")"

# ---- a stop never depends on the tracker (H-087, H-027) ----------------------------------------
# A run of a selected local tracker; then the committed tracker changes, or the adapter is gone.
# Run stop, even hard, still records the stop.
mkproj "$base/r1" '{"source": "local"}'
r=$(cd "$base/r1" && HO_PROJECT_DIR="$base/r1" HO_USER_DIR="$base/user" "$h" run new)
jq '.tickets = {source: "github", repo: "other/repo"}' "$base/r1/.harness/config.json" > "$base/c.json" && mv "$base/c.json" "$base/r1/.harness/config.json"
rc=0; out=$(cd "$base/r1" && HO_PROJECT_DIR="$base/r1" HO_USER_DIR="$base/user" "$h" run stop "$r" --type hard:message 2>&1) || rc=$?
assert_eq "H-087 (H-027): run stop --type hard:message succeeds after a committed tracker change" "0" "$rc"
assert_eq "H-087 (H-027): the hard stop is recorded" "hard:message" "$(jq -r 'select(.kind == "stop") | .type' "$r/ledger.jsonl" | tail -n 1)"
mkproj "$base/r2" '{"source": "adapter"}'
printf '#!/bin/sh\nexit 0\n' > "$base/adapter"; chmod +x "$base/adapter"
r=$(cd "$base/r2" && HO_TICKETS_ADAPTER="$base/adapter" HO_PROJECT_DIR="$base/r2" HO_USER_DIR="$base/user" "$h" run new)
rc=0; out=$(cd "$base/r2" && HO_PROJECT_DIR="$base/r2" HO_USER_DIR="$base/user" "$h" run stop "$r" --type hard:now 2>&1) || rc=$?
assert_eq "H-087 (H-027): run stop succeeds when the adapter program is gone" "0" "$rc"
assert_eq "H-087 (H-027): that stop is recorded" "hard:now" "$(jq -r 'select(.kind == "stop") | .type' "$r/ledger.jsonl" | tail -n 1)"

# ---- outside a harness project: the user's own config still sets the tracker (#181) ----------
np=$(mktemp -d "$HOME/noproj.XXXXXX"); nu=$(mktemp -d "$HOME/nouser.XXXXXX")
printf '%s\n' '{"schemaVersion":2,"tickets":{"source":"github","repo":"acme/queue"}}' > "$nu/config.json"
out=$( (cd "$np" && unset HO_PROJECT_DIR HO_TICKETS_SOURCE HO_TICKETS_REPO; HO_USER_DIR=$nu "$HO_PLUGIN_ROOT/bin/harness" tickets source) 2>&1 || true)
assert_contains "#181: outside a project the user config's github tracker is used" "$out" "source=github repo=acme/queue"
printf '%s\n' '{"schemaVersion":2,"tickets":{"source":"jira"}}' > "$nu/config.json"
rc=0; (cd "$np" && unset HO_PROJECT_DIR HO_TICKETS_SOURCE HO_TICKETS_REPO; HO_USER_DIR=$nu "$HO_PLUGIN_ROOT/bin/harness" tickets source) > /dev/null 2>&1 || rc=$?
assert_eq "#181: outside a project a bad user tracker still fails" 78 "$rc"
rm -f "$nu/config.json"
out=$( (cd "$np" && unset HO_PROJECT_DIR HO_TICKETS_SOURCE HO_TICKETS_REPO; HO_USER_DIR=$nu "$HO_PLUGIN_ROOT/bin/harness" tickets source) 2>&1 || true)
assert_contains "#181: outside a project with no config the tracker is local" "$out" "source=local"
# Review of #181: the env source with the user's repo, and the user config's own checks.
printf '%s\n' '{"schemaVersion":2,"tickets":{"repo":"acme/queue"}}' > "$nu/config.json"
out=$( (cd "$np" && unset HO_PROJECT_DIR HO_TICKETS_REPO; HO_TICKETS_SOURCE=github HO_USER_DIR=$nu "$HO_PLUGIN_ROOT/bin/harness" tickets source) 2>&1 || true)
assert_contains "#181: outside a project HO_TICKETS_SOURCE=github takes the user config's repo" "$out" "source=github repo=acme/queue"
printf '%s\n' '{"schemaVersion":2,"tickets":{"source":false}}' > "$nu/config.json"
rc=0; (cd "$np" && unset HO_PROJECT_DIR HO_TICKETS_SOURCE HO_TICKETS_REPO; HO_USER_DIR=$nu "$HO_PLUGIN_ROOT/bin/harness" tickets source) > /dev/null 2>&1 || rc=$?
assert_eq "#181: outside a project tickets.source=false is refused" 78 "$rc"
printf '%s\n' '{"schemaVersion":1,"tickets":{"source":"local"}}' > "$nu/config.json"
rc=0; (cd "$np" && unset HO_PROJECT_DIR HO_TICKETS_SOURCE HO_TICKETS_REPO; HO_USER_DIR=$nu "$HO_PLUGIN_ROOT/bin/harness" tickets source) > /dev/null 2>&1 || rc=$?
assert_eq "#181: outside a project a schema-1 user config is refused" 78 "$rc"
rm -f "$nu/config.json"
out=$( (unset HO_TICKETS_SOURCE HO_TICKETS_REPO; HO_PROJECT_DIR=$np HO_USER_DIR=$nu "$HO_PLUGIN_ROOT/bin/harness" tickets source) 2>&1 || true)
assert_contains "#181: HO_PROJECT_DIR naming a folder with no config gives the local default" "$out" "source=local"
