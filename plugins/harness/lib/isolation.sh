# shellcheck shell=bash
# Isolation self-test (design "Rebuild", separate state).
# The new engine must never see the 0.6.0 engine's variables or scripts.
# This is the only file allowed to name them, and only as data.

# Variables the 0.6.0 engine (bin/*.sh on main) exports or reads.
HO_OLD_VARS="HARNESS_PROJECT HARNESS_USER_DIR HARNESS_USER_CONFIG HARNESS_ROLE"

# Script names of the 0.6.0 engine.
HO_OLD_SCRIPTS="harness-run.sh harness-tickets.sh harness-spawn.sh harness-term.sh harness-limits.sh harness-state.sh harness-model.sh harness-trust.sh harness-guide.sh harness-gsd.sh harness-validate.sh hlib.sh"

# ho_isolation_hint <folder>: one "ISOLATION HINT:" line that says where such a folder comes
# from and how to take it off PATH (home#186, finding 3: a runtime session puts the bin folder of
# every plugin it has enabled on PATH, a project-scope install of 0.6.0 included, and a shell or
# another runtime's session started from it inherits that PATH).
ho_isolation_hint() {
  local d=$1 v
  case $d in
    .)
      printf 'ISOLATION HINT: PATH has an empty entry or ".", which means the current folder, and the current folder holds scripts of the 0.6.0 engine; remove that entry from PATH (a leading, trailing or doubled ":") or run from another folder.\n' ;;
    */plugins/cache/*/harness/*/bin)
      v=${d%/bin}; v=${v##*/}
      printf 'ISOLATION HINT: %s is the bin folder of the installed harness plugin %s; a runtime session puts it on PATH while that version is enabled (also by a project-scope install), and shells started from that session inherit it. Remove it from PATH in this shell: PATH=$(printf %%s "$PATH" | tr : "\\n" | grep -vxF %s | paste -sd : -), or uninstall that version with the plugin command of the runtime (/plugin).\n' "$d" "$v" "'$d'" ;;
    *)
      printf 'ISOLATION HINT: %s holds scripts of the 0.6.0 engine; remove it from PATH in this shell: PATH=$(printf %%s "$PATH" | tr : "\\n" | grep -vxF %s | paste -sd : -).\n' "$d" "'$d'" ;;
  esac
}

# Print one "ISOLATION FAIL:" line per problem. Exit 65 on any problem,
# else print "ISOLATION OK" and return 0.
ho_isolation_check() {
  local problems=0 var dir script rest seen=""
  # Every HARNESS_* variable counts: the 0.6.0 engine owns that prefix (the named list is the known set).
  for var in $HO_OLD_VARS $(env | sed -n 's/^\(HARNESS_[A-Za-z0-9_]*\)=.*/\1/p' | sort -u); do
    case " $seen " in *" $var "*) continue ;; esac
    seen="$seen $var"
    if printenv "$var" >/dev/null 2>&1; then
      printf 'ISOLATION FAIL: old variable %s is set\n' "$var"
      problems=$((problems + 1))
    fi
  done
  # Split PATH by hand: a trailing ":" is an empty component too, and
  # command substitution would drop it. An empty component means the current folder.
  rest="${PATH:-}:"
  while [ -n "$rest" ]; do
    dir=${rest%%:*}
    rest=${rest#*:}
    [ -n "$dir" ] || dir=.
    local hit=0
    for script in $HO_OLD_SCRIPTS; do
      if [ -f "$dir/$script" ]; then
        printf 'ISOLATION FAIL: old script %s on PATH in %s\n' "$script" "$dir"
        problems=$((problems + 1))
        hit=1
      fi
    done
    [ "$hit" -eq 0 ] || ho_isolation_hint "$dir"
  done
  if [ "$problems" -gt 0 ]; then
    exit 65
  fi
  echo "ISOLATION OK"
}
