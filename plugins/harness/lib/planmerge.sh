# shellcheck shell=bash
# The merge of a flow's shared planning files (issue #248). Sourced by bin/harness.
#
# With several lanes in work, each lane writes the flow's shared state, so every merge made the next
# lanes conflict there, and each of those cost a reconcile session, a full test run and a new
# validation. The flow names these files as data (system.shared_files in flow.json) and this file
# merges them by rule (lib/planmerge.jq). It never guesses: what the rules do not cover is refused,
# and the conflict goes the usual way. Requires lib/common.sh, lib/flow.sh and ho_vf_flow.

HO_PM_MARK=61

# ho_pm_jq: the rules as jq text, put before a program. Never jq's include: it looks in the current
# folder first, so a project could bring rules of its own.
ho_pm_jq() { cat "$HO_ROOT/lib/planmerge.jq"; }

# ho_pm_why <file>: the reason of a refusal, from jq's own error text.
ho_pm_why() { sed -n '1s/^jq: error.*: refuse: //; 1s/^jq: error[^:]*: //; 1p' "$1"; }

# ho_pm_markdown <rules> <base> <tip> <lane>: the merged text on stdout, or 1 with why on stderr.
ho_pm_markdown() {
  local rules=$1 tmp rc=0 f src n="" front=""
  shift
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/ho-pm.XXXXXX") || return 1
  # The front matter (--- on line 1 up to the next ---) is merged by key, the rest by line.
  for f in b t l; do
    src=$1; shift
    awk -v h="$tmp/$f.front" -v r="$tmp/$f.body" 'BEGIN { printf "" > h; printf "" > r }
      NR == 1 && $0 == "---" { on = 1; next }
      on && $0 == "---" { on = 0; print "closed" > (h ".ok"); next }
      { print > (on ? h : r) }' "$src" || rc=1
    if [ "$(head -n 1 "$src")" = "---" ]; then
      n="${n}y"; [ -f "$tmp/$f.front.ok" ] || { echo "the front matter does not end" >&2; rc=1; }
    else n="${n}n"; fi
  done
  case $n in
    yyy) front=1 ;; nnn) ;;
    *) echo "not every version has front matter" >&2; rc=1 ;;
  esac
  if [ "$rc" -eq 0 ] && [ -n "$front" ]; then
    jq -nr --argjson r "$rules" --rawfile b "$tmp/b.front" --rawfile t "$tmp/t.front" --rawfile l "$tmp/l.front" \
      "$(ho_pm_jq)"' merge_front($r; $b; $t; $l)' > "$tmp/front" 2>"$tmp/err" || rc=1
  fi
  if [ "$rc" -eq 0 ]; then
    # Exit 1 to 127 is the number of conflicts, 255 an error.
    git merge-file -p -q --diff3 --marker-size="$HO_PM_MARK" -L tip -L base -L lane "$tmp/t.body" "$tmp/b.body" "$tmp/l.body" > "$tmp/marked" 2>"$tmp/err" || rc=$?
    if [ "$rc" -ge 128 ]; then rc=1; else
      rc=0
      jq -Rsr -j --argjson r "$rules" --argjson m "$HO_PM_MARK" "$(ho_pm_jq)"' merge_marked($r; $m)' \
        < "$tmp/marked" > "$tmp/body" 2>"$tmp/err" || rc=1
    fi
  fi
  if [ "$rc" -eq 0 ]; then
    [ -z "$front" ] || { echo "---"; cat "$tmp/front"; echo "---"; }
    cat "$tmp/body"
  elif [ -s "$tmp/err" ]; then ho_pm_why "$tmp/err" >&2; fi
  rm -rf "$tmp"
  return "$rc"
}

# ho_pm_json <rules> <base> <tip> <lane>
ho_pm_json() {
  local rc=0 err
  err=$(mktemp "${TMPDIR:-/tmp}/ho-pm.XXXXXX") || return 1
  jq -n --indent 2 --argjson r "$1" --slurpfile b "$2" --slurpfile t "$3" --slurpfile l "$4" \
    "$(ho_pm_jq)"' if [$b, $t, $l] | any(length != 1) then refuse("not one JSON value") else merge_json_file($r; $b[0]; $t[0]; $l[0]) end' 2>"$err" || rc=1
  [ "$rc" -eq 0 ] || ho_pm_why "$err" >&2
  rm -f "$err"
  return "$rc"
}

# ho_pm_lines <kind> <rules> <file>: the entries of a file, one per line, for the loss check. An
# entry is a line with the heading it stands under, so a row that ends up in another section is
# lost there. Values the rules may replace (counters; cursor lines under their headings) are left out.
ho_pm_lines() {
  if [ "$1" = json ]; then
    jq -r --argjson r "$2" "$(ho_pm_jq)"' ($r.cursor // []) as $c
      | flat($r.id // "") | select(. as $x | any($c[]; . as $k | ($x | startswith("." + $k)) and ($x | ltrimstr("." + $k) | test("^[.:\\[]"))) | not)' "$3"
  else
    jq -Rsr --argjson r "$2" "$(ho_pm_jq)"'
      (($r.cursor // [])) as $c
      | (($r.front_cursor // []) + (($r.counters // {}) | keys) + (($r.percent // {}) | keys) | map(split(".") | last)) as $f
      | split("\n") | (if .[0] == "---" then (.[1:] | index(["---"])) + 1 else 0 end) as $end
      | foreach to_entries[] as $e ({h: ""}; ($e.value | if $e.key < $end then null else heading end) as $new
          | .h = ($new // .h) | .out = (if $new != null then $e.value else .h + " | " + $e.value end) | .e = $e;
          if (.e.value | test("\\S") | not) then empty
          elif .e.key < $end then (if (.e.value | ltrimstr("  ") | cursor_key($f)) == null then .out else empty end)
          elif (.e.value | cursor_key($c)) != null and cursor_under($r; .h) then empty
          else .out end)' "$3"
  fi
}

# ho_pm_check <kind> <rules> <base> <tip> <lane> <merged>: 0 when no entry was lost and none was
# made up. It does not use the merge's own steps: it only counts the entries of the four files.
#   - an entry a side added since the base is there at least as often as on that side;
#   - an entry the base and both sides have is there;
#   - every entry comes from the tip or the lane.
ho_pm_check() {
  local kind=$1 rules=$2 tmp rc=0 i=0 f
  shift 2
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/ho-pm.XXXXXX") || return 1
  for f in "$@"; do i=$((i + 1)); ho_pm_lines "$kind" "$rules" "$f" > "$tmp/$i" 2>/dev/null || rc=1; done
  if [ "$rc" -ne 0 ]; then echo "the loss check cannot read the files" >&2
  else
    awk '{ c[FILENAME, $0]++; all[$0] = 1 }
      function n(i, x) { return c[ARGV[i], x] + 0 }
      END { for (x in all) { b = n(1, x); t = n(2, x); l = n(3, x); m = n(4, x)
        need = 0; if (t > b && t > need) need = t; if (l > b && l > need) need = l
        if (b > 0 && t > 0 && l > 0 && need == 0) need = 1
        if (m < need) { printf "lost: %s\n", substr(x, 1, 160); bad = 1 }
        if (m > 0 && t == 0 && l == 0) { printf "made up: %s\n", substr(x, 1, 160); bad = 1 } }
        exit bad }' "$tmp/1" "$tmp/2" "$tmp/3" "$tmp/4" >&2 || rc=1
  fi
  rm -rf "$tmp"
  return "$rc"
}

# ho_pm_file <rules> <base> <tip> <lane> <out>: merge one file and check it. Rules: {merge:
# "markdown" | "json", ...}. 1 with the reason on stderr when the rules do not cover it.
ho_pm_file() {
  local kind f
  # Text that jq would change on the way (not UTF-8) is not merged here.
  for f in "$2" "$3" "$4"; do jq -Rsj . < "$f" 2>/dev/null | cmp -s - "$f" || { echo "it is not UTF-8 text" >&2; return 1; }; done
  kind=$(printf '%s' "$1" | jq -r .merge) || return 1
  case $kind in
    markdown) ho_pm_markdown "$1" "$2" "$3" "$4" > "$5" || return 1 ;;
    json) ho_pm_json "$1" "$2" "$3" "$4" > "$5" || return 1 ;;
    *) echo "unknown merge kind $kind" >&2; return 1 ;;
  esac
  ho_pm_check "$kind" "$1" "$2" "$3" "$4" "$5"
}

# ho_pm_rules: the shared files of the run's flow, as {path: rules, ...} in the flow's order, or {}.
# They are read only from a flow shipped with the engine: this list says which conflicts need no new
# validation, so a project (its lanes write there) must never extend it. A flow that was copied from
# a shipped one uses that one's list: copied_from chooses among shipped lists and adds nothing.
ho_pm_rules() {
  local flow f src
  flow=$(ho_vf_flow) || return 1
  case $flow in '' | -* | *[!a-z0-9-]*) echo '{}'; return 0 ;; esac
  f="$(ho_flows_dir)/$flow/flow.json"
  if [ ! -f "$f" ]; then
    src=$(jq -r '.copied_from // "" | strings' "$(ho_flow_project_dir)/$flow/flow.json" 2>/dev/null) || src=""
    case $src in '' | -* | *[!a-z0-9-]*) echo '{}'; return 0 ;; esac
    f="$(ho_flows_dir)/$src/flow.json"
  fi
  [ -f "$f" ] || { echo '{}'; return 0; }
  jq -c '[(.system.shared_files // [])[] | {key: .path, value: del(.path)}] | from_entries' "$f"
}

# ho_pm_added <rules of one file> <tip tree> <new tree>: {counter: how many more files or
# lines it counts in the new tree than in the tip's}.
ho_pm_added() {
  local rules=$1 a=$2 b=$3 k kind arg re n m
  printf '%s' "$rules" | jq -r '.counters // {} | to_entries[] | [.key, (if .value.files then "files" else "lines" end), (.value.lines // "-"), (.value.files // .value.match)] | join("\u001f")' \
    | while IFS=$'\037' read -r k kind arg re; do
        if [ "$kind" = files ]; then
          n=$(ho_pm_git ls-tree -r --name-only "$b" | grep -cE -- "$re" || true)
          m=$(ho_pm_git ls-tree -r --name-only "$a" | grep -cE -- "$re" || true)
        else
          n=$(ho_pm_git cat-file blob "$b:$arg" 2>/dev/null | grep -cE -- "$re" || true)
          m=$(ho_pm_git cat-file blob "$a:$arg" 2>/dev/null | grep -cE -- "$re" || true)
        fi
        jq -nc --arg k "$k" --argjson d "$((n - m))" '{($k): $d}'
      done | jq -sc 'add // {}'
}

# ho_pm_git <git args...>: git in the bare probe repository $HO_PM_PROBE only. It has no config,
# attributes, drivers, filters or hooks of the project or the user, and reads the project's objects
# through an alternates file: a merge driver set in the shared repository could otherwise put
# content into the merge that no validator saw. With HO_PM_STORE it writes its objects there.
ho_pm_git() {
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES \
    -u GIT_CONFIG -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT -u GIT_ATTR_SOURCE \
    HOME="$HO_PM_PROBE" XDG_CONFIG_HOME="$HO_PM_PROBE" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ATTR_NOSYSTEM=1 \
    GIT_TEMPLATE_DIR="" LC_ALL=C ${HO_PM_STORE:+GIT_OBJECT_DIRECTORY="$HO_PM_STORE"} git --git-dir="$HO_PM_PROBE/probe.git" "$@"
}

# ho_pm_value <kind> <blob spec> <key>: a top-level value of the file: front matter, or JSON.
ho_pm_value() {
  if [ "$1" = json ]; then ho_pm_git cat-file blob "$2" 2>/dev/null | jq -c --arg k "$3" '.[$k]?' 2>/dev/null
  else ho_pm_git cat-file blob "$2" 2>/dev/null | awk -v k="$3:" 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } index($0, k) == 1 { print; exit }'; fi
}

# ho_pm_apart <tip> <lane> <rules>: prints why the two sides must not be merged by rule at all: they
# are in different milestones, one of them closed or opened one, and that rewrites these files.
# It reads every file that has such a key, in conflict or not.
ho_pm_apart() {
  local p kind k
  printf '%s' "$3" | jq -r 'to_entries[] | .key as $p | .value.merge as $m | (.value.same // [])[] | [$p, $m, .] | @tsv' \
    | while IFS=$'\t' read -r p kind k; do
        [ "$(ho_pm_value "$kind" "$1:$p" "$k")" = "$(ho_pm_value "$kind" "$2:$p" "$k")" ] || { echo "$p: the two sides differ in $k"; break; }
      done
}

# ho_pm_twice <tree> <rules>: the numbers that stand in more than one folder or heading, one a line.
ho_pm_twice() {
  local p re
  printf '%s' "$2" | jq -r 'to_entries[] | select(.value.unique_dirs) | .value.unique_dirs' | while IFS= read -r re; do
    ho_pm_git ls-tree -r --name-only "$1" 2>/dev/null | awk -v re="$re" 'match($0, re) { n = substr($0, RSTART, RLENGTH); r = substr($0, RLENGTH + 1); sub(/\/.*/, "", r); if (!((n, r) in s)) { s[n, r] = 1; if (++c[n] == 2) print n } }'
  done
  printf '%s' "$2" | jq -r 'to_entries[] | select(.value.unique_lines) | [.key, .value.unique_lines] | join("\u001f")' | while IFS=$'\037' read -r p re; do
    ho_pm_git cat-file blob "$1:$p" 2>/dev/null | awk -v re="$re" 'match($0, re) { n = substr($0, RSTART, RLENGTH); sub(/^[-*] +([[][ xX][]] +)?/, "", n); if (++c[n] == 2) print n }'
  done
}

# ho_pm_tree <repo> <tip> <lane commit> <rules> [store]: the tree of their merge, the shared files
# merged by rule and everything else as git's own text merge gives it. Prints the tree. 1 with why
# on stderr when a conflict is not covered; 2 when the two merge with no conflict (the tree of that
# clean merge is printed). With "store" the
# new objects go into the repository; without, into a folder that is removed. It depends on the two
# commits and the rules only, so the same call later gives the same tree.
ho_pm_tree() {
  local tmp objs tip lane rc=0 HO_PM_PROBE HO_PM_STORE=""
  # The probe repository has no refs, so it gets commit IDs.
  tip=$(git -C "$1" rev-parse -q --verify "$2^{commit}" 2>/dev/null) && lane=$(git -C "$1" rev-parse -q --verify "$3^{commit}" 2>/dev/null) \
    || { echo "a commit cannot be read" >&2; return 1; }
  objs=$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/objects
  [ -d "$objs" ] || { echo "the repository cannot be read" >&2; return 1; }
  tmp=$(umask 077 && mktemp -d "${TMPDIR:-/tmp}/ho-pm.XXXXXX") || return 1
  HO_PM_PROBE=$tmp
  if ho_pm_git init -q --bare "$tmp/probe.git" >/dev/null 2>&1 && printf '%s\n' "$objs" > "$tmp/probe.git/objects/info/alternates"; then
    [ "${5:-}" != store ] || HO_PM_STORE=$objs
    ho_pm_tree_in "$tmp" "$tip" "$lane" "$4" || rc=$?
  else echo "the probe repository cannot be made" >&2; rc=1; fi
  rm -rf "$tmp"
  return "$rc"
}

ho_pm_tree_in() {
  local tmp=$1 tip=$2 lane=$3 rules=$4 out rc=0 tree why p r s1 s2 s3 x
  export GIT_INDEX_FILE="$tmp/index"
  out=$(ho_pm_git merge-tree --write-tree --messages "$tip" "$lane" 2>/dev/null) || rc=$?
  case $rc in 0) printf '%s\n' "$out" | head -n 1; return 2 ;; 1) ;; *) echo "git merge-tree cannot merge them (exit $rc; it needs git 2.38 or later)" >&2; return 1 ;; esac
  tree=$(printf '%s\n' "$out" | head -n 1)
  ho_pm_git cat-file -e "$tree^{tree}" 2>/dev/null || { echo "git merge-tree gave no tree" >&2; return 1; }
  # Each conflict must be one of content in a listed file; its three versions plain files.
  why=$(printf '%s\n' "$out" | awk -v rules="$(printf '%s' "$rules" | jq -r 'keys_unsorted | join("\n")' | tr '\n' '\037')" '
    BEGIN { n = split(rules, a, "\037"); for (i = 1; i <= n; i++) if (a[i] != "") ok[a[i]] = 1 }
    NR == 1 { next }
    !msg && $0 == "" { msg = 1; next }
    !msg { split($0, h, "\t"); split(h[1], m, " "); f = substr($0, length(h[1]) + 2)
      if (!(f in ok)) { print "a conflict in " f; bad = 1; exit }
      if (m[1] != "100644") { print f " is not a plain file on every side"; bad = 1; exit }
      seen[f] = seen[f] m[3]; next }
    /^CONFLICT/ { if ($0 !~ /^CONFLICT \((content|add\/add)\): Merge conflict in /) { print "a conflict of another kind: " substr($0, 1, 120); bad = 1; exit } }
    END { if (!bad) for (f in seen) if (seen[f] != "123") { print f " was added or removed on one side"; exit } }') || return 1
  [ -n "$why" ] || why=$(ho_pm_apart "$tip" "$lane" "$rules")
  [ -z "$why" ] || { printf '%s\n' "$why" >&2; return 1; }
  ho_pm_git read-tree "$tree" 2>/dev/null || return 1
  while IFS= read -r p; do
    s1=$(printf '%s\n' "$out" | awk -v p="$p" '$0 == "" { exit } { i = index($0, "\t") } i && substr($0, i + 1) == p { split($0, m, " "); printf "%s ", m[2] }')
    [ -n "$s1" ] || continue
    read -r s1 s2 s3 <<EOF_STAGES
$s1
EOF_STAGES
    r=$(printf '%s' "$rules" | jq -c --arg p "$p" '.[$p]')
    if printf '%s' "$r" | jq -e 'has("counters")' >/dev/null; then
      tree=$(ho_pm_git write-tree) || return 1
      r=$(printf '%s' "$r" | jq -c --argjson a "$(ho_pm_added "$r" "$tip^{tree}" "$tree")" '.added = $a') || return 1
    fi
    ho_pm_git cat-file blob "$s1" > "$tmp/b" && ho_pm_git cat-file blob "$s2" > "$tmp/t" && ho_pm_git cat-file blob "$s3" > "$tmp/l" || return 1
    ho_pm_file "$r" "$tmp/b" "$tmp/t" "$tmp/l" "$tmp/m" 2>"$tmp/why" \
      || { printf '%s: %s\n' "$p" "$(head -n 3 "$tmp/why" | tr '\n' ' ')" >&2; return 1; }
    s1=$(ho_pm_git hash-object -w --no-filters "$tmp/m") && ho_pm_git update-index --add --cacheinfo "100644,$s1,$p" || return 1
  done <<EOF_PATHS
$(printf '%s' "$rules" | jq -r 'keys_unsorted[]')
EOF_PATHS
  tree=$(ho_pm_git write-tree) || return 1
  # Two lanes that took the same number for different work: a person or a worker must renumber.
  for x in tree tip lane; do ho_pm_twice "${!x}" "$rules" | LC_ALL=C sort -u > "$tmp/twice.$x"; done
  why=$(LC_ALL=C sort -u "$tmp/twice.tip" "$tmp/twice.lane" | LC_ALL=C comm -23 "$tmp/twice.tree" - | head -n 1)
  [ -z "$why" ] || { echo "both sides use the same number: $why" >&2; return 1; }
  printf '%s\n' "$tree"
}
