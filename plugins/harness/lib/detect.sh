# shellcheck shell=bash
# harness config detect (H-175, home#261): the detection of the first setup, in one read-only
# command with no model, so it costs the person almost no tokens. It prints what the setup
# recommends from: the committed configs, this machine's selection, the user default, the
# runtimes on PATH, the flow systems in use, the requirements format, the tracker, and tracker
# signs among the MCP servers the runtimes are set up with. It writes no file, starts no
# runtime, logs nothing in and reaches no network.
#
# Data, so the code names no runtime and no tracker:
#   - runtimes/<rt>.json "mcp_configs": the files where that runtime keeps its MCP servers, each
#     {"path": "{project}/... | {config_dir}/... | {home}/...", "format": "json-mcp" | "toml-mcp"}.
#     json-mcp reads the keys of .mcpServers and of .projects[<project>].mcpServers; toml-mcp
#     reads the [mcp_servers.<name>] table headers. Only server names are read, never a value.
#   - trackers.json: tracker names and the pattern a server name matches (case ignored).
#   - flows/<flow>/flow.json "system.project_signs": project paths that show the system is in use;
#     "system.version_paths": where it is installed for a runtime.
#
# Output: one line per fact, "<topic>: <text>". Only names of letters, digits and . _ - are
# printed; any other server name is skipped. Exit 0, 64 on a usage error.

ho_detect_safe() { printf '%s' "${1-}" | grep -Eq '^[A-Za-z0-9._-]{1,64}$'; }

# ho_detect_mcp_names <file> <format> <project>: the MCP server names one runtime file holds.
ho_detect_mcp_names() {
  local f=$1 fmt=$2 proj=$3
  [ -f "$f" ] && [ ! -L "$f" ] || return 0
  case $fmt in
    json-mcp)
      jq -r --arg p "$proj" '[(.mcpServers // {} | objects | keys[]),
        (.projects // {} | objects | .[$p] // {} | .mcpServers // {} | objects | keys[])] | unique[]' "$f" 2>/dev/null || true ;;
    toml-mcp)
      sed -n 's/^[[:space:]]*\[mcp_servers\.\([A-Za-z0-9_-]*\)\][[:space:]]*$/\1/p' "$f" 2>/dev/null | sort -u || true ;;
  esac
}

# ho_detect_where <path pattern>: a short, home-free name for where a server is set up.
ho_detect_where() {
  case $1 in
    '{project}/'*) printf "the project's %s" "${1#\{project\}/}" ;;
    *) printf 'its user config' ;;
  esac
}

ho_config_detect() {
  [ $# -eq 0 ] || { ho_config_usage; exit "$HO_EXIT_USAGE"; }
  local proj name path sel sname shipped f v line rt cmd d home pat fmt n tr hit
  local ucfg cpath trackers="$HO_ROOT/trackers.json" found="" rts="" signs="" installed="" tab
  tab=$(printf '\t')
  proj=$(ho_project_root 2>/dev/null) || proj=$(git rev-parse --show-toplevel 2>/dev/null) || proj=$(pwd -P)
  shipped=$(ho_sel_shipped)
  # The PATH a session gets: the project's own folders kept out, as the start check does.
  cpath=$(HO_PROJECT_DIR=$proj ho_session_clean_path)
  echo "harness config detect: read-only, no model; nothing was written, installed or started"

  # The committed configs (H-128, H-176): the project's own profile comes first. A value the
  # file leaves out comes from the user config, else the shipped default, as config get reads it.
  ucfg=$(ho_user_config 2>/dev/null) || ucfg=""
  [ -f "$ucfg" ] || ucfg=/dev/null
  line=""
  while IFS="$(printf '\t')" read -r name path; do
    [ -n "$name" ] || continue
    f="$proj/$path"
    # Every value is the repository's text: only a plain name is printed, so a value cannot add
    # a line of its own to this output.
    v=$(jq -r --slurpfile d "$shipped" --slurpfile u "$ucfg" '
      def n: if type == "string" and test("\\A[A-Za-z0-9._/-]{1,80}\\z") then . else "(not a plain name)" end;
      def v($k; $def): (getpath($k) // null) as $p | ($u[0] // {} | getpath($k) // null) as $q
        | if $p != null then ($p | n) elif $q != null then ($q | n) + " (your user config)" else $def + " (default)" end;
      "flow \(v(["flow","use"]; $d[0].flow.use)), requirements \(v(["requirements","format"]; $d[0].requirements.format)), autonomy \(v(["autonomy","profile"]; "safe"))"
        + (if .runtime.main then ", runtime \(.runtime.main | n)" else "" end)
        + (if .tickets.source or .tickets.repo then ", tracker \(.tickets.source // "default" | n)\(if .tickets.repo then " " + (.tickets.repo | n) else "" end)" else "" end)' "$f" 2>/dev/null) \
      || v="cannot be read (config check names the fault)"
    printf 'committed config: %s (%s): %s\n' "$name" "$path" "$v"
    line=1
  done <<EOF_L
$(ho_sel_list "$proj" 2>/dev/null)
EOF_L
  [ -n "$line" ] || echo "committed config: none"

  # This machine's selection and the user default.
  if sel=$(ho_sel_read "$proj" 2>/dev/null) && [ -n "$sel" ]; then
    sname=$(printf '%s' "$sel" | jq -r 'if .config then "the committed config \(.config)" else "the default (flow \(.default.flow // "?"), requirements \(.default.requirements_format // "?"))" end')
    printf 'this machine: uses %s\n' "$sname"
  else
    echo "this machine: no config selected"
  fi
  v=$(ho_cfg_user_default 2>/dev/null) || v=""
  if [ -n "$v" ]; then printf 'user default: %s\n' "$(printf '%s' "$v" | jq -r '"flow \(.flow), requirements \(.requirements_format)"')"
  else echo "user default: none"; fi

  # Runtimes on PATH (the login is checked by doctor, which starts each runtime's own check).
  for rt in $( { ls "$HO_ROOT"/runtimes/ "$(dirname "$(ho_user_config)")"/runtimes/ 2>/dev/null || true; } \
      | sed -n 's/^\([a-z0-9][a-z0-9-]*\)\.json$/\1/p' | sort -u); do
    f=$(ho_rt_file "$rt" 2>/dev/null) || continue
    cmd=$(jq -r '.command // empty' "$f" 2>/dev/null)
    [ -n "$cmd" ] || continue
    PATH=$cpath command -v "$cmd" >/dev/null 2>&1 || continue
    rts="$rts $rt"
  done
  if [ -n "$rts" ]; then printf 'runtimes on PATH:%s (logins: harness doctor)\n' "$(printf '%s' "$rts" | sed 's/ /, /g; s/^,//')"
  else echo "runtimes on PATH: none"; fi

  # Flow systems in use in the project, and installed for a runtime on PATH.
  # The shipped flows and the project's own (.harness/flows), as harness flow list names them.
  for name in $(ho_flow_list 2>/dev/null || true); do
    ho_detect_safe "$name" || continue
    d=$( (ho_flow_locate "$name") 2>/dev/null ) || continue
    f="$d/flow.json"
    [ -f "$f" ] || continue
    while IFS= read -r pat; do
      [ -n "$pat" ] || continue
      [ -e "$proj/$pat" ] && signs="$signs; $name (the project has $pat)"
    done <<EOF_S
$(jq -r '.system.project_signs // [] | .[] | strings | select((startswith("/") or test("\\.\\.")) | not)' "$f" 2>/dev/null)
EOF_S
    for rt in $rts; do
      tr=$(ho_rt_file "$rt" 2>/dev/null) || continue
      d=$(ho_rt_config_dir "$tr" "")
      home=$(ho_rt_home "")
      while IFS= read -r pat; do
        [ -n "$pat" ] || continue
        pat=${pat//\{config_dir\}/"$d"}; pat=${pat//\{home\}/"$home"}
        if [ -f "$pat" ] && [ ! -L "$pat" ]; then installed="$installed; $name for $rt"; break; fi
      done <<EOF_V
$(jq -r '.system.version_paths // [] | .[] | strings | select(test("\\A\\{(config_dir|home)\\}/") and (test("\\.\\.") | not))' "$f" 2>/dev/null)
EOF_V
    done
  done
  printf 'flow systems in use: %s\n' "$( [ -n "$signs" ] && printf '%s' "${signs#; }" || printf 'none found')"
  printf 'flow systems installed: %s (skills: harness doctor --flow <flow>)\n' "$( [ -n "$installed" ] && printf '%s' "${installed#; }" || printf 'none found')"

  # Requirements: an openspec/ folder, and the CLI (the install stays behind its own yes, D49).
  v="no openspec/ folder"
  [ -d "$proj/openspec" ] && v="an openspec/ folder"
  if [ -n "$(HO_PROJECT_DIR=$proj ho_config_openspec_path)" ]; then v="$v; openspec CLI present"; else v="$v; openspec CLI missing"; fi
  printf 'requirements: %s\n' "$v"

  # The tracker the harness would use, and tracker signs among the MCP servers.
  if v=$( (ho_tk_source_resolve >/dev/null && printf '%s|%s|%s' "$HO_TICKETS_SOURCE" "$HO_TICKETS_REPO" "$HO_TK_FROM") 2>/dev/null ); then
    IFS='|' read -r name path sname <<EOF_T || true
$v
EOF_T
    # Not a harness project yet: the setup's config makes GitHub the default when the origin
    # remote is on github.com (H-027), so say what the tracker will be.
    if [ "$sname" = default ] && ! ho_project_root >/dev/null 2>&1 \
      && n=$(git -C "$proj" remote get-url origin 2>/dev/null) && n=$(ho_tk_remote_repo "$n" 2>/dev/null); then
      name=github path=$n sname="the origin remote, once a config exists"
    fi
    printf 'tracker: %s%s (from %s)\n' "$name" "${path:+ $path}" "$sname"
  else
    # The engine's own reason, for example a committed tracker this machine has not approved.
    v=$( { (ho_tk_source_resolve >/dev/null) 2>&1 || true; } | head -n 1 | sed 's/^harness[a-z ]*: //' | tr -d '[:cntrl:]' | cut -c1-400) || v=""
    printf 'tracker: not usable yet: %s\n' "${v:-the tracker settings cannot be read}"
  fi
  if [ -f "$trackers" ]; then
    for rt in $rts; do
      tr=$(ho_rt_file "$rt" 2>/dev/null) || continue
      d=$(ho_rt_config_dir "$tr" "")
      home=$(ho_rt_home "")
      while IFS="$(printf '\t')" read -r pat fmt; do
        [ -n "$pat" ] || continue
        f=${pat//\{project\}/"$proj"}; f=${f//\{config_dir\}/"$d"}; f=${f//\{home\}/"$home"}
        while IFS= read -r n; do
          ho_detect_safe "$n" || continue
          hit=$(jq -r --arg n "$n" '[.trackers[] | select(.match as $m | $n | test($m; "i"))] | first // empty
            | "\(.name)\t\(.source // "")"' "$trackers" 2>/dev/null) || hit=""
          [ -n "$hit" ] || continue
          line="${hit%%"$tab"*} (MCP server $n, $rt, $(ho_detect_where "$pat"))"
          case $found in *"$line"*) ;; *) found="$found
$line$tab${hit#*"$tab"}" ;; esac
        done <<EOF_N
$(ho_detect_mcp_names "$f" "$fmt" "$proj")
EOF_N
      done <<EOF_C
$(jq -r '.mcp_configs // [] | .[] | select((.path | type) == "string" and (.path | test("\\A\\{(project|config_dir|home)\\}/[^[:cntrl:]]+\\z")) and (.path | test("\\.\\.") | not)) | "\(.path)\t\(.format)"' "$tr" 2>/dev/null)
EOF_C
    done
  fi
  if [ -z "$found" ]; then
    echo "tracker signs (MCP): none found"
  else
    printf '%s\n' "$found" | while IFS="$(printf '\t')" read -r line v; do
      [ -n "$line" ] || continue
      if [ -n "$v" ]; then printf 'tracker sign (MCP): %s; the harness reads it as tickets.source %s\n' "$line" "$v"
      else printf 'tracker sign (MCP): %s; the harness cannot read it directly: it needs an adapter program (README: Trackers without labels), else GitHub issues or local tickets\n' "$line"; fi
    done
  fi
}
