#!/usr/bin/env bash
# Regression tests for the ultra plugin (2.x).
# Usage: bash plugins/ultra/tests/run.sh
# Needs bash, grep, awk, jq, git; node 20+ for the settings group (skipped with a notice without it).
# Behaviour checks first (settings resolver, level sizes, fixtures); text checks only for IDs the
# verification map marks "T". Exit 0 on all-pass, 1 on any FAIL.

set -uo pipefail

TESTS=$(cd "$(dirname "$0")" && pwd)
PLUGIN=$(cd "$TESTS/.." && pwd)
SKILL_DIR="$PLUGIN/skills/ultra"
SKILL="$SKILL_DIR/SKILL.md"
REF="$SKILL_DIR/references"
MKT=sashamarchuk-plugins

PASS=0
FAIL=0
FAIL_MSGS=()
pass() { PASS=$((PASS+1)); printf 'PASS  %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); FAIL_MSGS+=("$1: $2"); printf 'FAIL  %s - %s\n' "$1" "$2"; }
check() { local name=$1; shift; if "$@"; then pass "$name"; else fail "$name" "check failed"; fi; }
has() { grep -qF -- "$2" "$1"; }          # has <file> <fixed text>
hasre() { grep -qE -- "$2" "$1"; }        # hasre <file> <ERE>

# Skill text = SKILL.md + references/**/*.md, never the generated _mb/ kit.
skill_files() { { echo "$SKILL"; [ -d "$REF" ] && find "$REF" -name '*.md' -type f; } | sort; }

# ============================================================ shape and size (ULTRA-090, 099)

files_ok=1
for f in "$SKILL_DIR"/*; do
  case $(basename "$f") in SKILL.md|references|_mb) ;; *) files_ok=0; echo "  stray: $f" ;; esac
done
check "090: skill folder holds only SKILL.md, references/ and the generated _mb/" test $files_ok = 1

total=0
while read -r f; do
  n=$(wc -l < "$f" | tr -d ' '); total=$((total + n))
  case $f in
    "$SKILL") cap=170 ;; */hosts/*) cap=25 ;; */run-state.md) cap=80 ;; */report.md) cap=60 ;; *) cap=70 ;;
  esac
  [ "$n" -le "$cap" ] || echo "  note: ${f#$PLUGIN/} has $n lines (target $cap)"
done < <(skill_files)
echo "  skill text: $total lines"
check "size: all skill text <= 600 lines (has $total)" test "$total" -le 600

fm=$(awk 'NR==1&&/^---$/{f=1;next} f&&/^---$/{exit} f' "$SKILL")
keys=$(printf '%s\n' "$fm" | grep -oE '^[a-z-]+:' | tr -d ':' | sort | tr '\n' ' ')
check "090: frontmatter keys are name and description only (got: $keys)" test "$keys" = "description name "
check "090: no host variables or absolute home paths in skill text" \
  bash -c '! grep -nE "\\\$\\{?(CLAUDE_|CODEX_|PLUGIN_ROOT|CLAUDE_SKILL_DIR)|/Users/|/home/[a-z]" $(echo "$0")' "$(skill_files | tr '\n' ' ')"

# ULTRA-099: no CLI or vendor name outside references/hosts/ (model-name hints are allowed).
vendor=$(skill_files | grep -v '/references/hosts/' | xargs grep -niE '\b(claude|codex|anthropic|openai|gemini|google|antigravity|agy|opencode|open code|pi coding|cursor|copilot)\b' 2>/dev/null)
[ -z "$vendor" ] || printf '%s\n' "$vendor" | sed 's/^/  /'
check "099: no CLI or vendor name in skill text outside the tips files" test -z "$vendor"

ver_src=$(jq -r .version "$PLUGIN/plugin.src.json")
check "090: SKILL.md title carries the plugin version ($ver_src)" has "$SKILL" "# Ultra $ver_src"
check "095: version is 2.x" hasre "$PLUGIN/plugin.src.json" '"version": "2\.'
check "run-state: state example carries the plugin version" has "$REF/run-state.md" "\"ultra\": \"$ver_src\""

# Every relative link and backticked references/ path in skill text exists.
links_ok=1
while read -r f; do
  d=$(dirname "$f")
  for t in $(grep -oE '\]\([^)#]+\)' "$f" | sed 's/^](//; s/)$//' | grep -vE '^[a-z]+:'); do
    [ -e "$d/$t" ] || { links_ok=0; echo "  dangling link in ${f#$PLUGIN/}: $t"; }
  done
  for t in $(grep -oE '`references/[^` ]+`' "$f" | tr -d '`'); do
    [ -e "$SKILL_DIR/$t" ] || { links_ok=0; echo "  missing path in ${f#$PLUGIN/}: $t"; }
  done
done < <(skill_files)
check "links: every link and references/ path in skill text exists" test $links_ok = 1

# ============================================================ settings (ULTRA-002, 012, 035, 044)

# The sentence that overrides the no-runtime fallback sits right after the generated block (S8 replaces
# it with the base key config.noRuntime).
after=$(awk '/<!-- mb:config:end -->/{f=1;next} f&&NF{print;exit}' "$SKILL")
case $after in "If that command cannot run"*"use the shipped defaults"*"Exit 4"*) ok=1 ;; *) ok=0 ;; esac
check "035: no-runtime sentence follows the generated Configuration block" test $ok = 1

RESOLVE="$SKILL_DIR/_mb/resolve.mjs"
if command -v node >/dev/null 2>&1 && [ -f "$RESOLVE" ]; then
  T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
  ( cd "$T" && git init -q . )
  r() { ( cd "$T" && XDG_CONFIG_HOME="$T/xdg" node "$RESOLVE" "$@" 2>/dev/null ); }
  out=$(r --plugin ultra); rc=$?
  mods=$(printf '%s' "$out" | jq -c '.settings.modules | to_entries | map(select(.value==true)) | map(.key) | sort')
  check "002/035: defaults resolve with every module allowed (exit $rc)" \
    test "$rc:$mods" = '0:["blind","council","debate","devil","outside-view"]'
  check "035: no saved fast model by default" test "$(printf '%s' "$out" | jq -c .settings.models.fast)" = '{}'
  r set --plugin ultra --layer user /modules/debate false >/dev/null
  out=$(r --plugin ultra)
  check "035: debate switched off in the user layer stays off" \
    test "$(printf '%s' "$out" | jq -r '"\(.settings.modules.debate) \(.provenance["/modules/debate"])"')" = "false user"
  r set --plugin ultra --layer user /models/fast/pi '"prov/small"' >/dev/null; rc=$?
  check "044: a fast-model answer is saved per CLI under models.fast (exit $rc)" \
    test "$(r --plugin ultra | jq -r '.settings.models.fast.pi')" = prov/small
  r set --plugin ultra --layer user /modules/devil '"no"' >/dev/null; rc=$?
  check "035: a non-boolean module switch is refused by the schema (exit $rc)" test "$rc" = 3
  mkdir -p "$T/.$MKT" && printf '%s\n' '{"plugins":{"ultra":{"enabled":false}}}' > "$T/.$MKT/config.json"
  r --plugin ultra >/dev/null; rc=$?
  check "035: a disabled plugin resolves to exit 4 (the run stops)" test "$rc" = 4
else
  echo "  note: node 20+ or the generated _mb/ kit missing: settings group skipped"
fi

# Shipped defaults and the skill text name the same five module switches.
dm=$(jq -r '.modules | keys | sort | join(",")' "$PLUGIN/config.defaults.json")
check "012: defaults ship the five module switches ($dm)" test "$dm" = "blind,council,debate,devil,outside-view"
check "012: the skill names every switch" bash -c 'for m in council blind devil debate outside-view; do grep -qF "\`$m\`" "$0" || exit 1; done' "$SKILL"

# ============================================================ levels and flows (ULTRA-003..007, 011, 019, 031, 032, 065)

# Read the level table and count workers per level: the spec's plan-line counts are 4, 6, 9, 12.
level_count() {
  awk -F'|' -v L="$1" '{gsub(/ /,"",$2)} $2==L {n=0; s=$3; while (match(s,/[0-9]+/)) {n+=substr(s,RSTART,RLENGTH); s=substr(s,RSTART+RLENGTH)} print n; exit}' "$SKILL"
}
level_debate() { awk -F'|' -v L="$1" '{gsub(/ /,"",$2)} $2==L {gsub(/ /,"",$4); print $4; exit}' "$SKILL"; }
for lv in low:4:off medium:6:auto high:9:auto xhigh:12:auto; do
  IFS=: read -r name want deb <<<"$lv"
  got=$(level_count "$name"); gd=$(level_debate "$name")
  check "005/019/031/032: level $name has $want workers, debate $deb (got $got, $gd)" test "$got:$gd" = "$want:$deb"
done
row() { awk -F'|' -v L="$1" '{gsub(/ /,"",$2)} $2==L {print $3; exit}' "$SKILL"; }
check "005: low runs every step on fast" test "$(row low | grep -o strong)" = ""
check "019: medium = council fast, blind and devil strong" \
  bash -c '[[ "$0" == *"council 3 fast"*"blind 2 strong"*"devil 1 strong"* ]]' "$(row medium)"
check "031/032: high and xhigh run on strong only" test -z "$({ row high; row xhigh; } | grep -o fast)"
max=$(for l in low medium high xhigh; do level_count $l; done | sort -n | tail -1)
check "065: the cap equals the largest level ($max)" has "$SKILL" "more than $max workers"
check "065: the cap also covers a resumed run's stored plan" has "$SKILL" "the plan stored in a run you resume"
check "003: --extra-high alias and the printed words extra high" \
  bash -c 'grep -qF -- "--extra-high" "$0" && grep -qF "\"extra high\"" "$0"' "$SKILL"
check "003: a level never changes the session effort or rises mid-run" has "$SKILL" "never raises the level during a run"
check "004: two level flags stop before any worker, naming them" has "$SKILL" '`--large` and `--low` cannot be combined'
check "007: levels are built-in flows" has "$SKILL" "The levels are built-in flows"
check "011: inline flow syntax and the valid module names" \
  bash -c 'grep -qF "module[:count][:fast|strong]" "$0" && grep -qF "names the valid ones: \`council\`, \`blind\`, \`devil\`" "$0"' "$SKILL"
check "012: neither blind nor devil left stops the run" has "$SKILL" 'neither `blind` nor `devil` left'
check "017: fixed frame brief first, closing check and report last" has "$SKILL" "Nothing moves or removes the brief, the closing check or the report"

# ============================================================ flags (ULTRA-059, 062, 096, 097)

for m in "--small:--low" "--large:--high" "--xl:--xhigh" "--extralarge:--xhigh"; do
  o=${m%%:*}; n=${m#*:}
  check "096: $o maps to $n" hasre "$SKILL" "\`$o\`[^.]*now \`$n\`"
done
check "097: every removed option is ignored with a notice" bash -c '
  for o in --agents --focus --mode --terminal --ask=critical --ask=all --i-know-the-cost; do
    grep -E "^- Ignored" "$0" | grep -qF -- "\`$o\`" || { echo "  not listed: $o"; exit 1; }; done' "$SKILL"
check "097: --task stays as the run name" has "$SKILL" '`--task=<name>` | the run name'
check "059: --ask with no user present is ignored with a notice" has "$SKILL" "--ask ignored: no user to ask"
check "062: --fresh skips the earlier-run check" has "$REF/run-state.md" 'the call has `--fresh`'

# ============================================================ models (ULTRA-040..045)

check "041: strong is the session model, never a costlier pick" has "$SKILL" "Never pick a stronger or costlier model"
order=$(awk '/^- \*\*Fast\*\*/{f=1;next} f&&/^  [0-9]\./{print} f&&/^- /{exit}' "$SKILL" | cut -c1-60)
case $order in *"1. the saved setting"*"2. the CLI's own lighter tier"*"3. a lighter model of the session's own provider"*"4. the session model"*) ok=1 ;; *) ok=0 ;; esac
check "042: fast order saved > CLI tier > provider list > session model" test $ok = 1
check "042: mode first, no mode change for a cheaper model" has "$SKILL" "Never change the independence mode to get a cheaper model"
check "042: a failed fast start retries once on the session model" has "$SKILL" "started once more on the session model"
check "044: the answer is saved at /models/fast/<cli> in the user layer" has "$SKILL" 'path `/models/fast/<cli>`, user layer'
check "045: the plan line shows the argument as passed, never a guess" has "$SKILL" "Never print a guessed name"

# ============================================================ run state (ULTRA-050..064)

RS="$REF/run-state.md"
check "050: a folder that exists gets another name" has "$RS" "two runs never share a folder"
check "050: writability test and fallback folder" bash -c 'grep -qF "test that you can write there" "$0" && grep -qF "If neither can be written" "$0"' "$RS"
state_example_ok() {
  awk '/^```json/{f=1;next} /^```/{f=0} f' "$RS" |
    jq -e '([.steps[].workers[] | select(startswith("/") or contains(".."))] | length == 0) and (.plan | any(. == "closing-check"))' >/dev/null
}
check "052: state example is valid JSON with relative worker paths and the closing steps" state_example_ok
check "053: done is proven by files, missing voices are not restarted" has "$RS" "A resume never restarts a worker listed in \`missing\`"
check "054: only the parent writes the state file" has "$RS" 'Only the parent writes `state.json`'
check "056: several unfinished runs are listed and asked" has "$RS" "when several are unfinished and a user is present, list them"
check "057: a running step needs a yes or --takeover" has "$RS" "resume with --takeover to continue"
check "061: earlier runs: 20 newest 2.x runs, asked once" has "$RS" "the 20 newest runs"
check "063: blind validators never get the earlier report" has "$RS" "Blind validators never get the earlier report"
check "064: symlinks and paths outside the run folder are refused" bash -c 'grep -qF "find <run-folder> -type l" "$0" && grep -qF "resolves outside the run folder" "$0"' "$RS"

# ============================================================ aliases and trigger (ULTRA-089, 091)

check "091: /ultra:run passes its arguments to the ultra skill" has "$PLUGIN/commands/run.md" 'Run the `ultra` skill with these arguments, unchanged: $ARGUMENTS'
check "091: /ultra:resume passes --resume and its arguments" has "$PLUGIN/commands/resume.md" '--resume $ARGUMENTS'
check "091: aliases name no skill-folder variable" bash -c '! grep -q "CLAUDE_SKILL_DIR\|CLAUDE_PLUGIN_ROOT" "$0" "$1"' "$PLUGIN/commands/run.md" "$PLUGIN/commands/resume.md"
check "089: the description says Ultra runs only when named" bash -c 'printf "%s" "$0" | grep -qF "Use only when a user or a calling skill names Ultra"' "$fm"
for c in ultra-trigger ultra-no-trigger ultra-two-levels ultra-both-off ultra-unknown-module; do
  check "evals: case $c has a prompt and a grader" bash -c '[ -f "$0/prompt.md" ] && ls "$0"/graders/*.md >/dev/null 2>&1' "$PLUGIN/evals/$c"
done
check "evals: the both-off scaffold switches off blind and devil" has "$PLUGIN/evals/ultra-both-off/scaffold.sh" '"modules":{"blind":false,"devil":false}'

# ============================================================ summary
echo
echo "=============================================================="
echo "/ultra tests:  PASS=$PASS  FAIL=$FAIL  (TOTAL=$((PASS+FAIL)))"
echo "=============================================================="
if [ "$FAIL" -gt 0 ]; then printf '  %s\n' "${FAIL_MSGS[@]}"; exit 1; fi
exit 0
