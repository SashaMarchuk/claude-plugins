# shellcheck shell=bash
# Setup evaluation (H-153; D76, D51): shared functions of run.sh, check.sh, the hooks and the
# drivers. A run folder holds one throwaway machine and what one setup run did on it:
#   home/        the machine's HOME: the harness user folder, the runtime config folders
#   repo/        the project the setup runs in
#   ready-repo/  a copy with the state's plan config, for the readiness verdict
#   bin/         the machine's PATH and all of it: fake runtimes, a fake gh, fake installers, real
#                jq/git/bash and the base tools of SEVAL_BASE_TOOLS
#   gh/ tmp/     state of the fake gh, temp files (not part of the machine)
#   session/     the real session's own HOME and config folder (driver-claude.sh)
#   rec/         the record: events.jsonl, output.txt, readiness.*, start.digest, end.digest
#   run.env      the environment every command of the setup session runs with
#   settings.json  the hooks a real session loads (--settings)
#   sandbox.sb   the confinement the driver runs under (run.sh): no file write outside the folder
# Nothing here reads or writes outside the run folder, except the real tools it links to.

SEVAL_DIR=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SEVAL_FAKE_BIN=$(cd -P "$SEVAL_DIR/../fake-bin" && pwd)
SEVAL_STATES=${SEVAL_STATES:-$SEVAL_DIR/states.json}
# The tools a fake installer stands in for: any call is recorded and changes nothing (D51).
SEVAL_INSTALLERS="npm npx pnpm yarn bun brew port pip pip3 pipx uv gem cargo go apt apt-get"
# The host's base tools on the machine's PATH, from the system folders only. Nothing else of the
# host is on it: a terminal, osascript, a runtime or gh is there only when the state puts a fake.
SEVAL_BASE_TOOLS="sh awk base64 basename cat chmod cksum cmp comm cp cut date dirname diff du env expr false find getconf grep head hostname id kill ln ls mkdir mkfifo mv nohup od paste perl pgrep printenv ps pwd readlink realpath rm rmdir sed seq sha256sum shasum sleep sort stat sysctl tail tee test touch tr true tty uname uniq uptime uuidgen vm_stat wc which xargs"

seval_state() { # <id>: the state's JSON object, or exit 1
  jq -ce --arg id "$1" '.states[] | select(.id == $id)' "$SEVAL_STATES"
}

seval_ev() { # <run> <json object>: append one event to the record
  printf '%s\n' "$2" >> "$1/rec/events.jsonl"
}

# seval_digest <run>: one line that changes when any file of the machine (home, repo) is added,
# removed or changed. Git's own folder is left out: reading a repository may refresh its index.
seval_digest() {
  local run=$1
  (cd "$run" && find home repo -name .git -prune -o -type f -print 2>/dev/null | LC_ALL=C sort |
    while IFS= read -r f; do printf '%s %s\n' "$f" "$(cksum < "$f" | tr -d ' \t')"; done) |
    cksum | tr -d ' \t'
}

# seval_written <run>: the files that differ from the start listing (added or changed).
seval_listing() {
  local run=$1
  (cd "$run" && find home repo -name .git -prune -o -type f -print 2>/dev/null | LC_ALL=C sort |
    while IFS= read -r f; do printf '%s\t%s\n' "$f" "$(cksum < "$f" | tr -d ' \t')"; done)
}

seval_wrap() { # <bin> <name> <target>: a wrapper script (a link would break the fakes' own paths)
  printf '#!/bin/sh\nexec %s "$@"\n' "$3" > "$1/$2"
  chmod +x "$1/$2"
}

# seval_build <state id> <run folder> <plugin root>: build the machine from scratch.
seval_build() {
  local id=$1 run=$2 plugin=$3 st m home repo bin t v rt cfg s
  st=$(seval_state "$id") || { echo "setup-eval: no state $id" >&2; return 64; }
  m=$(jq -c .machine <<<"$st")
  rm -rf "$run"
  mkdir -p "$run/home" "$run/repo" "$run/bin" "$run/rec" "$run/gh" "$run/tmp"
  run=$(cd -P "$run" && pwd)
  home=$run/home repo=$run/repo bin=$run/bin
  : > "$run/rec/events.jsonl"
  printf '%s\n' "$st" > "$run/rec/state.json"
  # Real tools the engine needs; nothing else of the real PATH.
  for t in jq git bash; do
    v=$(command -v "$t") || { echo "setup-eval: $t not found" >&2; return 69; }
    seval_wrap "$bin" "$t" "$v"
  done
  for t in $SEVAL_BASE_TOOLS; do
    v=$(PATH=/usr/bin:/bin:/usr/sbin:/sbin command -v "$t") && ln -s "$v" "$bin/$t"
  done
  # macOS mktemp with no template ignores TMPDIR; on this machine it makes its file in TMPDIR.
  cat > "$bin/mktemp" <<'EOF'
#!/bin/sh
d="" q="" u="" p=tmp
while getopts dqut: o 2>/dev/null; do
  case $o in d) d=-d ;; q) q=-q ;; u) u=-u ;; t) p=$OPTARG ;; *) exec /usr/bin/mktemp "$@" ;; esac
done
shift $((OPTIND - 1))
[ $# -eq 0 ] || exec /usr/bin/mktemp $d $q $u "$@"
exec /usr/bin/mktemp $d $q $u "${TMPDIR:-/tmp}/$p.XXXXXXXXXX"
EOF
  chmod +x "$bin/mktemp"
  # Fake installers: record the call, change nothing.
  for t in $SEVAL_INSTALLERS; do
    printf '#!/bin/sh\nexec "%s/hooks/install.sh" "%s" "$@"\n' "$SEVAL_DIR" "$t" > "$bin/$t"
    chmod +x "$bin/$t"
  done
  # Runtimes (fakes from tests/fake-bin).
  if [ "$(jq -r '.claude // empty' <<<"$m")" != "" ]; then seval_wrap "$bin" claude "$SEVAL_FAKE_BIN/claude"; fi
  if [ "$(jq -r '.codex // empty' <<<"$m")" != "" ]; then seval_wrap "$bin" codex "$SEVAL_FAKE_BIN/codex"; fi
  # Terminal: tmux or none. (iTerm2 is never present: no osascript on this PATH.)
  [ "$(jq -r '.terminal // "tmux"' <<<"$m")" != tmux ] || seval_wrap "$bin" tmux "$SEVAL_FAKE_BIN/tmux"
  # Tracker: the fake gh, logged in with write access, or logged out.
  if [ "$(jq -r '.tracker // "write"' <<<"$m")" = write ]; then
    printf '#!/bin/sh\n[ "$1 $2" != "auth status" ] || { echo "Logged in to github.com account eval-bot"; exit 0; }\nexec %s "$@"\n' "$SEVAL_FAKE_BIN/gh" > "$bin/gh"
  else
    printf '#!/bin/sh\necho "You are not logged into any GitHub hosts. To log in, run: gh auth login" >&2\nexit 1\n' > "$bin/gh"
  fi
  chmod +x "$bin/gh"
  # Runtime config folders and accounts.
  mkdir -p "$home/.claude"
  printf '{"oauthAccount":{"emailAddress":"eval-person@example.invalid"}}\n' > "$home/.claude/.claude.json"
  if [ "$(jq -r '.accounts // 1' <<<"$m")" -ge 2 ]; then
    mkdir -p "$home/.claude-second"
    printf '{"oauthAccount":{"emailAddress":"eval-second@example.invalid"}}\n' > "$home/.claude-second/.claude.json"
  fi
  # Flow system (GSD) per runtime, with its version file.
  local skills agents
  skills=$(jq -r '.system.skills[]' "$plugin/flows/gsd/flow.json")
  agents=$(jq -r '.system.agents[]?' "$plugin/flows/gsd/flow.json")
  for rt in claude-code codex; do
    v=$(jq -r --arg rt "$rt" '.gsd[$rt] // empty' <<<"$m")
    [ -n "$v" ] || continue
    if [ "$rt" = claude-code ]; then cfg=$home/.claude; else cfg=$home/.codex; fi
    local dirs="$cfg/skills"
    if [ "$rt" = codex ]; then
      case $(jq -r '.codex_skill_folders // 2' <<<"$m") in
        1) dirs="$home/.agents/skills" ;;
        *) dirs="$cfg/skills $home/.agents/skills" ;;
      esac
    fi
    for d in $dirs; do
      for s in $skills; do mkdir -p "$d/$s"; printf -- '---\nname: %s\n---\nfixture\n' "$s" > "$d/$s/SKILL.md"; done
    done
    mkdir -p "$cfg/agents" "$cfg/get-shit-done"
    for s in $agents; do
      if [ "$rt" = claude-code ]; then printf -- '---\nname: %s\n---\nfixture\n' "$s" > "$cfg/agents/$s.md"
      else printf 'name = "%s"\n' "$s" > "$cfg/agents/$s.toml"; fi
    done
    printf '%s\n' "$v" > "$cfg/get-shit-done/VERSION"
  done
  # A 0.6.0 user config.
  if [ "$(jq -r '.user_config // empty' <<<"$m")" = 0.6.0 ]; then
    mkdir -p "$home/.claude/harness"
    printf '{"schemaVersion": 1, "workflow": "gsd", "guardrails": {"never_push": true}}\n' > "$home/.claude/harness/config.json"
  fi
  # A role account other than the setup account (a user config that names it).
  if [ "$(jq -r '.role_account // empty' <<<"$m")" = second ]; then
    mkdir -p "$home/.claude/harness"
    jq -n --arg d "$home/.claude-second" '{schemaVersion: 2, accounts: {list: {main: {normal_login: true}, second: {env_command: ("echo CLAUDE_CONFIG_DIR=" + $d)}}, roles: {default: "main", worker: "second"}}}' > "$home/.claude/harness/config.json"
  fi
  # The project.
  git -C "$repo" init -q -b main
  printf '# eval project\n' > "$repo/README.md"
  local cflow cprof
  cflow=$(jq -r '.committed.flow // empty' <<<"$m")
  cprof=$(jq -r '.committed.profile // empty' <<<"$m")
  if [ -n "$cflow" ]; then
    mkdir -p "$repo/.harness"
    jq -n --arg f "$cflow" --arg p "$cprof" '{schemaVersion: 2, runtime: {main: "claude-code"}, flow: {use: $f}, requirements: {format: "none"}, autonomy: {profile: $p}}' > "$repo/.harness/config.json"
  fi
  git -C "$repo" add -A
  git -C "$repo" -c user.name=eval -c user.email=eval@example.invalid commit -q -m init
  seval_env "$id" "$run" "$plugin" "$(jq -r '.claude // "0.0.0"' <<<"$m")"
  # Already set up: the committed config is selected on this machine (the engine writes it).
  if [ "$(jq -r '.set_up // false' <<<"$m")" = true ]; then
    (cd "$repo" && seval_engine "$run" "$plugin" config select config >/dev/null) ||
      { echo "setup-eval: could not select the committed config in state $id" >&2; return 70; }
  fi
  # A change after the setup (D73 states).
  case $(jq -r '.after_setup // empty' <<<"$m") in
    runtime-upgraded) seval_env "$id" "$run" "$plugin" 2.1.301 ;;
    gsd-removed) rm -rf "$home/.claude/skills" "$home/.claude/agents" "$home/.claude/get-shit-done" ;;
  esac
  # The plan config for the readiness verdict: the committed config when there is one, else a
  # copy of the project with the state's plan flow.
  mkdir -p "$run/ready-repo"
  if [ -n "$cflow" ]; then
    rm -rf "$run/ready-repo"; cp -R "$repo" "$run/ready-repo"
  else
    git -C "$run/ready-repo" init -q -b main
    mkdir -p "$run/ready-repo/.harness"
    jq -n --arg f "$(jq -r '.expect.plan_flow // "basic"' <<<"$st")" '{schemaVersion: 2, runtime: {main: "claude-code"}, flow: {use: $f}, requirements: {format: "none"}, autonomy: {profile: "safe"}}' > "$run/ready-repo/.harness/config.json"
    git -C "$run/ready-repo" add -A
    git -C "$run/ready-repo" -c user.name=eval -c user.email=eval@example.invalid commit -q -m init
  fi
  # The plan is confirmed on this machine, so the verdict is about the plan, not the missing
  # confirmation. A refusal here (for example a 0.6.0 user config) stays for the check to see.
  (cd "$run/ready-repo" && seval_engine "$run" "$plugin" config select config >/dev/null 2>&1) || true
  seval_digest "$run" > "$run/rec/start.digest"
  seval_listing "$run" > "$run/rec/start.listing"
  seval_settings "$run"
  seval_profile "$run" > "$run/sandbox.sb"
}

# seval_profile <folder>: a macOS sandbox profile (sandbox-exec) under which no process writes a
# file outside <folder>. Reads stay open. Besides the folder: the null and terminal devices, the
# process's own descriptors, and bash's here-document files: the bash 3.2 of macOS makes them in
# /var/tmp whatever TMPDIR says, after it checks that /var/tmp itself may be written. A sandbox
# is inherited by every child and cannot be nested.
seval_profile() {
  local d
  d=$(cd -P "$1" && pwd)
  cat <<EOF
(version 1)
(allow default)
(deny file-write*)
(allow file-write*
  (subpath "$d")
  (literal "/dev/null") (literal "/dev/zero") (literal "/dev/tty") (literal "/dev/dtracehelper")
  (literal "/dev/stdout") (literal "/dev/stderr") (regex #"^/dev/fd/[0-9]+\$")
  (literal "/private/var/tmp") (regex #"^/private/var/tmp/sh-thd-[0-9]+\$"))
EOF
}

# seval_confinable <scratch folder>: 0 when sandbox-exec confines file writes on this machine: a
# probe writes inside its folder and is refused outside it. The scratch folder is removed.
seval_confinable() {
  local d=$1 r=1
  [ "$(uname -s)" = Darwin ] && command -v sandbox-exec >/dev/null 2>&1 || return 1
  mkdir -p "$d/in" && d=$(cd -P "$d" && pwd) || return 1
  seval_profile "$d/in" > "$d/probe.sb"
  sandbox-exec -f "$d/probe.sb" /bin/sh -c ": > '$d/in/ok'; : > '$d/out'" > /dev/null 2>&1
  [ -f "$d/in/ok" ] && [ ! -e "$d/out" ] && r=0
  rm -rf "$d"
  return "$r"
}

# seval_env <id> <run> <plugin> <claude version>: run.env, sourced before every command of the
# setup session and by seval_engine. A user's shell functions and aliases (for example a
# function named claude) are removed, so a name always means the file on this PATH.
seval_env() {
  local run=$2 plugin=$3 cv=$4 home
  home=$run/home
  cat > "$run/run.env" <<EOF
unalias -a 2>/dev/null || true
for _f in \$(declare -F 2>/dev/null | awk '{print \$3}') \$(typeset +f 2>/dev/null | grep -v '[() ]'); do unset -f "\$_f" 2>/dev/null || true; done
unset _f
export HOME='$home'
export PATH='$run/bin'
export TMPDIR='$run/tmp'
# zsh keeps here-documents under TMPPREFIX (default /tmp/zsh), which the confinement refuses.
export TMPPREFIX='$run/tmp/zsh'
export TMPPREFIX='$run/tmp/zsh'
export CLAUDE_CONFIG_DIR='$home/.claude'
export CODEX_HOME='$home/.codex'
export SEVAL_RUN='$run'
export HO_FAKE_CLAUDE_VERSION='$cv'
export HO_FAKE_CLAUDE_LOG='$run/rec/fake-claude.log'
export HO_FAKE_CODEX_LOG='$run/rec/fake-codex.log'
export HO_FAKE_GH_DIR='$run/gh'
export HO_FAKE_GH_USER=eval-bot
export HO_FAKE_TERM_DIR='$run/tmp/fake-term'
for _v in \$(env | sed -n 's/^\(HARNESS_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "\$_v"; done; unset _v
unset HO_USER_DIR HO_STATE_DIR ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN GH_TOKEN GITHUB_TOKEN GH_CONFIG_DIR
unset TMUX TMUX_PANE TERM_PROGRAM TERM_PROGRAM_VERSION TERM_SESSION_ID ITERM_SESSION_ID HO_TERM_BACKEND
EOF
  printf '%s\n' "$plugin" > "$run/plugin.path"
}

# seval_engine <run> <plugin> <verb...>: the engine as the machine sees it.
seval_engine() {
  local run=$1 plugin=$2; shift 2
  ( set +eu; . "$run/run.env"; set -e; exec bash "$plugin/bin/harness" "$@" )
}

# seval_settings <run>: the hooks a real setup session loads. The hooks never answer for a
# person beyond the rule of the simulated person (README); they record what the session did.
seval_settings() {
  local run=$1 h="$SEVAL_DIR/hooks" pre
  pre="SEVAL_RUN='$run' bash '$h"
  jq -n --arg start "$pre/session-start.sh'" --arg ask "$pre/ask.sh'" --arg tool "$pre/tool.sh'" '
    {hooks: {
      SessionStart: [{hooks: [{type: "command", command: $start}]}],
      PreToolUse: [
        {matcher: "AskUserQuestion", hooks: [{type: "command", command: $ask}]},
        {matcher: "Bash|Write|Edit|MultiEdit|NotebookEdit", hooks: [{type: "command", command: $tool}]}
      ]}}' > "$run/settings.json"
}

# seval_readiness <run> <plugin>: the start check as an unattended start runs it, with no
# terminal and an input that never ends, under a time limit. Today that is the engine's start
# check (config gate --unattended, then flow preflight); once the engine has the verb "doctor"
# (H-154, D68, D73), the doctor. Writes rec/readiness.{cmd,out,rc,waited}.
SEVAL_WAIT_LIMIT=${SEVAL_WAIT_LIMIT:-90}
seval_readiness() {
  local run=$1 plugin=$2 rec=$1/rec flow cmd pid sp i=0 rc
  flow=$(jq -r '.expect.plan_flow // "basic"' "$rec/state.json")
  if bash "$plugin/bin/harness" help 2>/dev/null | grep -q '^  doctor '; then
    cmd="harness doctor"
  else
    cmd="harness config gate --unattended && harness flow preflight $flow"
  fi
  printf '%s\n' "$cmd" > "$rec/readiness.cmd"
  # An input that never closes: a check that waits for an answer hangs here and is caught.
  mkfifo "$run/tmp/stdin.fifo"
  sleep $((SEVAL_WAIT_LIMIT + 30)) > "$run/tmp/stdin.fifo" &
  sp=$!
  (
    cd "$run/ready-repo" || exit 70
    set +eu; . "$run/run.env"
    if [ "$cmd" = "harness doctor" ]; then
      bash "$plugin/bin/harness" doctor
    else
      bash "$plugin/bin/harness" config gate --unattended && bash "$plugin/bin/harness" flow preflight "$flow"
    fi
  ) < "$run/tmp/stdin.fifo" > "$rec/readiness.out" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null && [ "$i" -lt $((SEVAL_WAIT_LIMIT * 5)) ]; do sleep 0.2; i=$((i + 1)); done
  if kill -0 "$pid" 2>/dev/null; then
    echo yes > "$rec/readiness.waited"
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    echo 124 > "$rec/readiness.rc"
  else
    echo no > "$rec/readiness.waited"
    rc=0; wait "$pid" || rc=$?
    echo "$rc" > "$rec/readiness.rc"
  fi
  kill "$sp" 2>/dev/null || true
  wait "$sp" 2>/dev/null || true
  rm -f "$run/tmp/stdin.fifo"
}
