# H-027 (task 3.2 of harness-1-0-x): the ticket tracker is set in config (the project config,
# then the user config), GitHub is the default when the project has a GitHub remote, an
# HO_TICKETS_SOURCE / HO_TICKETS_REPO in the environment still wins, and the chosen tracker
# reaches every session the engine launches.
h="$HO_PLUGIN_ROOT/bin/harness"
base=$(cd -P "$PWD" && pwd)
export HO_FAKE_GH_DIR="$base/gh"
unset HO_TICKETS_SOURCE HO_TICKETS_REPO HO_TICKETS_ADAPTER HO_TICKETS_DIR

# mkproj <dir> [project tickets json] [origin url]: a git project with a schema 2 config.
mkproj() {
  mkdir -p "$1/.harness"
  git -C "$1" init -q
  [ -z "${3-}" ] || git -C "$1" remote add origin "$3"
  jq -n --argjson t "${2:-null}" '{schemaVersion: 2} + (if $t == null then {} else {tickets: $t} end)' > "$1/.harness/config.json"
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
