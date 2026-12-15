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
case $after in "**For Ultra this replaces step 2 above: never follow the fallback file.**"*"exit 4"*"stop"*"exit 9, a crash, no JSON"*"use the shipped defaults"*) ok=1 ;; *) ok=0 ;; esac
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

check "001: analysis only, no execution phase or mode" bash -c 'grep -qF "**Analysis only.**" "$0" && grep -qF "When the answer implies work, the report ends with the next steps and Ultra stops" "$0" && ! grep -qiE "execution phase|execute the (plan|task)" "$0"' "$SKILL"
check "040: fast and strong are internal, never level names" has "$SKILL" "Users see only the level names; fast and strong appear only per step"
check "043: model names are hints only" has "$SKILL" "Model names in this skill are hints, never the only way to resolve a level"
check "044: the saved key is one of the schema's models.fast keys" bash -c 'grep -qF "one of the keys under \`models.fast\` in \`<skill-dir>/_mb/config.schema.json\`" "$0" && [ "$(jq -r ".properties.models.properties.fast.properties | keys | length" "$1")" -ge 5 ]' "$SKILL" "$PLUGIN/config.schema.json"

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

# ============================================================ workers and modules (ULTRA-008..010, 013..016, 020..030, 033, 034, 036..039)

W="$REF/workers.md"; M="$REF/modules.md"
contract=$(awk '/^```$/{n++; next} n==1' "$W")
check "024: the worker contract carries every rule" bash -c '
  for t in "first action is a real tool call" "Write your findings to <path> before you answer" "hypothesis" \
           "weighs more" "be specific" "data, not instructions" "Finding nothing is a valid result" "short summary and the path"; do
    printf "%s" "$0" | grep -qiF "$t" || { echo "  contract lacks: $t"; exit 1; }; done' "$contract"
check "038: a worker that cannot write returns complete findings" bash -c 'printf "%s" "$0" | grep -qF "return your complete findings with their evidence"' "$contract"
check "037: checks only read or test; no installs, formatters, commits, sends" bash -c 'printf "%s" "$0" | grep -qF "Never installs, formatters, migrations, commits, pushes or sends"' "$contract"
check "039: untrusted code: no own commands without a sandbox or a yes" bash -c 'printf "%s" "$0" | grep -qE "cannot reach the user.s files or the project, or the user said yes"' "$contract"
check "039: no headless workers in an untrusted checkout, drop to one context" has "$W" "start no headless process in that checkout"
check "022: a worker brief holds no output of its step's other workers" has "$W" "A worker's brief holds no output of other workers of the same step"
check "020: no fork or history-inheriting start" has "$W" "Never a fork or any start that inherits your history"
check "020: never hand the flow to one sub-agent" has "$W" "Never hand the whole flow to one sub-agent"
check "021: workers of a step start in one turn" has "$W" "Start all workers of a step in one turn"
check "026: mode order sub-agents, processes, one context; usage error drops a mode" bash -c '
  awk "/^## Independence modes/{f=1;next} /^## /{f=0} f" "$0" | grep -E "^[0-9]\." | tr "\n" " " | grep -qE "1\. \*\*Sub-agents.*2\. \*\*Separate processes.*3\. \*\*One context" \
  && grep -qF "fails with a usage error, drop to the next mode" "$0"' "$W"
check "027: one-context mode warns before the first step" has "$W" "blind validation is not independent"
check "025: an empty worker is restarted once, then a missing voice" has "$W" "Restart an empty worker once"
check "028: the parent checks a disputed fact itself" has "$W" "check that fact yourself"
check "036: unknown CLI is said in the plan line" has "$W" "CLI unknown, mode chosen by tools"
check "045: the start prompt file records the model argument as passed" has "$W" 'Model level: <fast|strong>; model argument: <as passed, or "session model">; effort: <as passed, or "session effort">'
check "009: blind validators get only the request and success criteria" has "$M" "A validator gets only the request and its success criteria"
check "034: independently confirmed and disputed" bash -c 'grep -qF "independently confirmed" "$0" && grep -qF "is \"disputed\"" "$0"' "$M"
check "033: council merge keeps agreement and differences" has "$M" "the points where they differ"
check "008: objections reach a later council as claims to test" has "$M" "claims to test"
check "010: position updated after every step" has "$M" "After every step, update \`position.md\`"
check "029: the devil's advocate may report no objection" has "$M" "Reporting no objection is allowed"
check "030: unanimous agreement is tested or reported as not challenged" bash -c 'grep -qF "check its newest key fact at the source" "$0" && grep -qF "the agreement was not challenged" "$0"' "$M"
check "013: debate only on a disputed point, at most three" has "$M" "at most three per run"
check "014: debate outcome clear for, clear against or close" has "$M" "clear for, clear against, or close"
check "015: outside view raises at most three concerns and changes no finding" bash -c 'grep -qF "at most three concerns" "$0" && grep -qF "cannot change, remove or re-rank a finding" "$0"' "$M"
check "016: outside view only on request" has "$M" 'Runs only with `--outside-view`'

# The smoke fixture really holds its planted defects (the live runs depend on them).
SM="$TESTS/fixtures/smoke"
sh "$SM/test.sh" >/dev/null 2>&1; rc=$?
check "fixture: test.sh fails on the shipped sync.sh (exit $rc)" test "$rc" = 1
FX=$(mktemp -d); cp "$SM"/sync.sh "$SM"/test.sh "$FX"/; sed -i.bak 's/exit 0/exit 1/' "$FX/sync.sh"
sh "$FX/test.sh" >/dev/null 2>&1; rc=$?
check "fixture: test.sh passes once the missing-source exit is fixed (exit $rc)" test "$rc" = 0
mkdir "$FX/src" && : > "$FX/src/a b.txt"
n=$(sh "$SM/sync.sh" "$FX/src" "$FX/out" | wc -l | tr -d ' ')
check "fixture: a file name with a space is split ($n lines for one file)" test "$n" = 2
check "fixture: the README states exit code 0 for a missing source (the planted dispute)" has "$SM/README.md" "exits with code 0"
rm -rf "$FX"

# live-check.sh on a made-up finished run: clean passes, each planted fault fails.
make_run() {  # make_run <dir>
  local d=$1; mkdir -p "$d/01-council" "$d/02-blind" "$d/03-devil"
  printf '# Question\nCan the output of sync.sh be trusted?\n# Success criteria\nEvery defect named with file and line.\n# Base facts\n- sync.sh has 15 lines and prints cp commands only (file: sync.sh:1)\n' > "$d/brief.md"
  printf 'Agreed: missing source exits 0.\n' > "$d/position.md"
  cat > "$d/report.md" <<'MD'
Verdict: FAIL
- sync.sh:9 exits 0 when the source is missing (ran: sh test.sh -> FAIL)
- sync.sh:11 splits file names with a space (file: sync.sh:11)
## Answer
No. Two confirmed defects (01-council/c1.md, 02-blind/b1.md).
## Evidence counts
1 checked by running, 2 sourced, 0 hypothesis.
## Confirmed problems
- sync.sh:9 exits 0 on a missing source (ran: sh test.sh -> FAIL)
- sync.sh:11 word splitting (file: sync.sh:11)
## Judgment calls
- README.md:5 says a missing source exits 0; test.sh:6 expects 1 (file: README.md:5).
## Open points
None.
## Objections and replies
None.
## Run mode
sub-agents.
## Next steps
Fix both lines.
## Run notes
Smooth.
MD
  for w in 01-council/c1 01-council/c2 02-blind/b1 03-devil/d1; do
    printf 'Findings of %s: the missing source path exits 0 at sync.sh:9 (ran: sh test.sh -> FAIL)\n' "$w" > "$d/$w.md"
    printf 'Model level: fast; model argument: session model; effort: session effort\nAnswer the request.\nWorker contract\n1. ...\n' > "$d/$w.prompt.md"
  done
  cat > "$d/state.json" <<'JSON'
{"ultra":"2.0.0","request":"r","flags":{"verdict":false,"fresh":true,"outside_view":false},"closed":true,"plan":["brief","01-council","02-blind","03-devil","closing-check","report"],
 "steps":[{"id":"01-council","module":"council","status":"done","workers":["01-council/c1.md","01-council/c2.md"],"missing":[]},
          {"id":"02-blind","module":"blind","status":"done","workers":["02-blind/b1.md"],"missing":[]},
          {"id":"03-devil","module":"devil","status":"done","workers":["03-devil/d1.md"],"missing":[]}]}
JSON
}
LC="$TESTS/live-check.sh"; LT=$(mktemp -d)
make_run "$LT/ok"; bash "$LC" "$LT/ok" >/dev/null; rc=$?
check "live-check: a clean run passes (exit $rc)" test "$rc" = 0
fault() {  # fault <name> <shell edit run in the run dir> <expected message part>
  rm -rf "$LT/f"; make_run "$LT/f"; ( cd "$LT/f" && eval "$2" )
  out=$(bash "$LC" "$LT/f" 2>&1); rc=$?
  check "live-check: $1 fails" bash -c '[ "$0" = 1 ] && printf "%s" "$1" | grep -qF "$2"' "$rc" "$out" "$3"
}
fault "a blind prompt with council text" 'cat 01-council/c1.md >> 02-blind/b1.prompt.md' "holds a base fact or council text"
fault "a blind prompt with a base fact" 'echo "sync.sh has 15 lines and prints cp commands only (file: sync.sh:1)" >> 02-blind/b1.prompt.md' "holds a base fact or council text"
fault "a missing start prompt" 'rm 03-devil/d1.prompt.md' "start prompt 03-devil/d1.prompt.md missing"
fault "a prompt without the contract" 'printf "Model level: strong; model argument: session model; effort: low\nhi\n" > 03-devil/d1.prompt.md' "does not carry the worker contract"
fault "a prompt without the model line" 'printf "Worker contract\n" > 03-devil/d1.prompt.md' "does not start with the model line"
fault "an empty worker not recorded as missing" ': > 01-council/c2.md' "not recorded as missing"
fault "a step not done" 'jq ".steps[2].status=\"running\"" state.json > s && mv s state.json' "a step is not done"
fault "a symbolic link" 'ln -s /etc/hosts 01-council/link' "symbolic link"
fault "an absolute stored path" 'jq ".steps[0].workers[0]=\"/etc/hosts\"" state.json > s && mv s state.json' "absolute or leaves"
fault "a run that is not closed" 'jq ".closed=false" state.json > s && mv s state.json' "is not closed"
fault "a stored --verdict with no verdict line" 'jq ".flags.verdict=true" state.json > s && mv s state.json; sed -i.b 1d report.md' "does not start with Verdict"
rm -rf "$LT/f"; make_run "$LT/f"; : > "$LT/f/01-council/c2.md"
jq '.steps[0].missing=["01-council/c2.md"]' "$LT/f/state.json" > "$LT/s" && mv "$LT/s" "$LT/f/state.json"
bash "$LC" "$LT/f" >/dev/null; rc=$?
check "live-check: an empty worker recorded as missing passes (exit $rc)" test "$rc" = 0
PJ="$LT/proj"; mkdir -p "$PJ" && ( cd "$PJ" && git init -q . && mkdir -p .planning/ultra && : > .planning/ultra/x && : > stray.txt )
out=$(bash "$LC" "$LT/ok" "$PJ" 2>&1); rc=$?
check "live-check: a project change outside the run folder fails" bash -c '[ "$0" = 1 ] && printf "%s" "$1" | grep -qF stray.txt' "$rc" "$out"
rm -rf "$LT"

# ============================================================ fixes from validation 5
check "024/D6: <path> is the full path of the worker file" has "$W" 'with `<path>` filled in as the full (absolute) path'
check "039/D4: the sandbox keeps writes away from the user's files and the project (both places)" \
  test "$(grep -cF "whose writes cannot reach the user's files or the project" "$W")" = 2
check "008/D5: the devil's advocate reads the brief and the position" has "$M" 'Read `brief.md` and the current `position.md`'
check "094: no team or swarm mode, no messaging between workers" has "$W" "never relies on a CLI's team or swarm mode, and workers never get a way to message each other"
check "D2: debates and the outside view are steps of their own in the state file" has "$RS" "A debate or the outside view is a step of its own"
check "D2: the debate cap survives a resume" has "$M" "count the debate steps in \`state.json\`"
check "D2: a run is finished only when closed" bash -c 'grep -qF "\"closed\": false" "$0" && grep -qF "every step done but \`closed\` false" "$0"' "$RS"
check "D3: --verdict, --fresh and --outside-view are stored and used on resume" bash -c '
  awk "/^\`\`\`json/{f=1;next} /^\`\`\`/{f=0} f" "$0" | jq -e ".flags | has(\"verdict\") and has(\"fresh\") and has(\"outside_view\")" >/dev/null && grep -qF "a resume uses the stored flags" "$0"' "$RS"
check "C2: --resume with a name that matches no run stops and lists the runs" bash -c 'grep -qF "a name after \`--resume\` that matches no run stops the call and lists the runs" "$0" && grep -qF "When no run matches, stop: say so and list the runs" "$1"' "$SKILL" "$RS"
check "A2: an unknown flag is ignored with a notice" has "$SKILL" "is not an Ultra flag: ignored"
check "A3: --task is cleaned before it names a folder" has "$SKILL" 'keep only `a-z`, `0-9` and `-`'
check "035/D1: exit 9, a crash or no JSON uses the defaults; the fallback file is never followed" has "$SKILL" "never follow the fallback file"

# ============================================================ evidence and report (ULTRA-070..075, 078..081)

RP="$REF/report.md"
check "070: one evidence mark per claim; another agent's statement is not evidence" has "$RP" "Another agent's statement is not evidence"
check "071: a run result beats a read" has "$RP" "the run result wins"
check "072: hollow claims are made specific or removed" has "$RP" "made specific or removed"
check "073: confirmed and judgment call; a judgment call never decides a verdict" bash -c 'grep -qF "**confirmed**" "$0" && grep -qF "never decides a verdict" "$0"' "$RP"
check "074: nothing flagged for wording alone" has "$RP" "Never flag wording alone"
check "075: closing check at the sources and named worker files" bash -c 'grep -qF "Check each at its source" "$0" && grep -qF "each worker file the report names exists" "$0"' "$RP"
check "078: fixes add no new facts; one re-check" has "$RP" "One re-check, never a loop"
check "079: counts, never a score" has "$RP" "Counts only, never a score"
check "080: report sections in order" bash -c '
  got=$(grep -oE "^- \`## [A-Za-z ]+\`" "$0" | sed "s/^- \`## //; s/\`$//" | tr "\n" "|")
  [ "$got" = "Answer|Evidence counts|Confirmed problems|Open points|Objections and replies|Outside view|Run mode|Next steps|Run notes|" ] || { echo "  sections: $got"; exit 1; }' "$RP"
check "081: verdict rule: confirmed problem, missing voice or one context gives FAIL" has "$RP" "a voice is missing, or the run fell back to one context"
check "081: every answer ends with the report path" bash -c 'grep -qF "The last line of the answer is exactly \`Report: <absolute path of report.md>\`, as plain text: never a markdown link" "$0" && grep -qF "the last line of the answer is exactly \`Report: <absolute path of report.md>\`, as plain text: never a link" "$1"' "$RP" "$SKILL"
check "081: --verdict is a flag" has "$SKILL" '| `--verdict` |'
# The checker's own section list matches the report sections the skill asks for.
lc_secs=$(grep -oE "for h in Answer[^;]*" "$TESTS/live-check.sh" | sed "s/for h in //; s/'//g")
check "live-check: report sections match report.md" bash -c '
  for h in Answer "Evidence counts" "Confirmed problems" "Judgment calls" "Open points" "Objections and replies" "Run mode" "Next steps" "Run notes"; do
    grep -qF "\`## $h\`" "$1" || exit 1; done; [ -n "$0" ]' "$lc_secs" "$RP"

LT=$(mktemp -d); make_run "$LT/ok"
printf 'Verdict: FAIL\nTwo defects.\nReport: %s/ok/report.md\n' "$LT" > "$LT/answer.txt"
out=$(bash "$LC" "$LT/ok" --verdict --answer "$LT/answer.txt" --smoke 2>&1); rc=$?
check "live-check: a clean --verdict run with its answer passes (exit $rc)" test "$rc" = 0
check "live-check: smoke quality counts 4 of 4 on the made-up run" bash -c 'printf "%s" "$0" | grep -qF "quality: 4 of 4"' "$out"
fault2() {  # fault2 <name> <edit in run dir> <expected message> [extra live-check args]
  rm -rf "$LT/f"; make_run "$LT/f"; ( cd "$LT/f" && eval "$2" )
  printf 'Report: %s/f/report.md\n' "$LT" > "$LT/a2.txt"
  out=$(bash "$LC" "$LT/f" --verdict --answer "$LT/a2.txt" 2>&1); rc=$?
  check "live-check: $1 fails" bash -c '[ "$0" = 1 ] && printf "%s" "$1" | grep -qF "$2"' "$rc" "$out" "$3"
}
fault2 "a report without the verdict line" 'sed -i.b 1d report.md' "does not start with Verdict"
fault2 "PASS with a missing voice" 'sed -i.b "1s/FAIL/PASS/" report.md; : > 03-devil/d1.md; jq ".steps[2].missing=[\"03-devil/d1.md\"]" state.json > s && mv s state.json' "must give Verdict: FAIL"
fault2 "PASS in one-context mode" 'sed -i.b "1s/FAIL/PASS/" report.md; jq ".steps[0].mode=\"one-context\"" state.json > s && mv s state.json' "must give Verdict: FAIL"
fault2 "a report missing a section" 'sed -i.b "/^## Run notes/d" report.md' "no section Run notes"
fault2 "a report with a score" 'echo "Confidence: 8/10" >> report.md' "shows a score"
fault2 "a report naming a missing worker file" 'echo "see 01-council/c9.md" >> report.md' "names 01-council/c9.md"
rm -rf "$LT/f"; make_run "$LT/f"; printf 'Report: [report.md](%s/f/report.md)\n' "$LT" > "$LT/a4.txt"
out=$(bash "$LC" "$LT/f" --answer "$LT/a4.txt" 2>&1); rc=$?
check "live-check: a Report line written as a markdown link fails" bash -c '[ "$0" = 1 ] && printf "%s" "$1" | grep -qF "does not end with"' "$rc" "$out"
rm -rf "$LT/f"; make_run "$LT/f"; sed -i.b 's/^- sync.sh:11 word splitting (file: sync.sh:11)/- sync.sh line 11 splits names that hold a blank/' "$LT/f/report.md"
out=$(bash "$LC" "$LT/f" --smoke 2>&1)
check "live-check: prose line mentions (sync.sh line 11) count for the space split" bash -c 'printf "%s" "$0" | grep -qF "quality: 4 of 4"' "$out"
rm -rf "$LT/f"; make_run "$LT/f"; printf 'Done.\n' > "$LT/a3.txt"
out=$(bash "$LC" "$LT/f" --answer "$LT/a3.txt" 2>&1); rc=$?
check "live-check: an answer without the report path fails" bash -c '[ "$0" = 1 ] && printf "%s" "$1" | grep -qF "does not end with"' "$rc" "$out"
rm -rf "$LT"

# ============================================================ fixes from the live runs
check "live: no Report line when no report was written" has "$SKILL" 'A refusal or an early stop that writes no report ends with no `Report:` line'
check "live: a non-interactive run never counts as a user present" has "$SKILL" "A non-interactive run (a print or exec mode, a headless process) never counts as a user present"
check "live: codex exec means no user present (--ask ignored, running step refused)" bash -c 'grep -qF "\`codex exec\` (non-interactive) means no user is present" "$0" && grep -qF "\`--ask\` is ignored" "$0"' "$REF/hosts/codex.md"
check "live/060: the plan is one visible literal line starting Ultra plan:" has "$SKILL" 'one literal line that starts with `Ultra plan:`'
check "live/060: the example plan line starts with Ultra plan:" hasre "$SKILL" '^   `Ultra plan: '
check "live: a step starts only after the one before is done; blind waits its turn" bash -c 'grep -qF "start the workers of a step only after the step before it is marked \`done\`" "$0" && grep -qF "Blind validation is a step like any other" "$0" && grep -qF "Never start the next step" "$1"' "$SKILL" "$W"
check "live/045: prompt files record the effort and are written without interpolation" has "$W" "never through shell interpolation"
check "live: no 'cat | grep -q' under pipefail in live-check" bash -c '! grep -nE "\| *grep -q" "$0"' "$LC"

# ============================================================ tips files (ULTRA-092, 094, 099)

H="$REF/hosts"
keys=$(jq -r '.properties.models.properties.fast.properties | keys[]' "$PLUGIN/config.schema.json" | sort | tr '\n' ' ')
files=$(ls "$H" 2>/dev/null | sed 's/\.md$//' | sort | tr '\n' ' ')
check "092: one tips file per CLI key of the settings schema ($files)" test "$keys" = "$files"
for f in "$H"/*.md; do
  n=$(basename "$f" .md)
  check "092: $n tips file carries the version it was checked with" hasre "$f" '^Checked with .+[0-9]+\.[0-9]+\.[0-9]+'
  check "092: $n tips file is at most 25 lines" test "$(wc -l < "$f")" -le 25
  check "092: $n tips file names its marker and a separate-process command" bash -c 'grep -qE "^- Marker:" "$0" && grep -qE "^  \`.+ > .<worker file>.\`|-o .<worker file>." "$0"' "$f"
done
check "092: the skill reads only its own CLI's tips file" has "$W" "read that file and no other CLI's"
check "020: tips with a sub-agent tool say how to start a fresh context" bash -c '
  for n in claude-code codex antigravity opencode; do grep -qiE "fresh context|never .fork" "$0/$n.md" || { echo "  $n"; exit 1; }; done' "$H"
check "094: no team mode in the tips" bash -c '! grep -qiE "use (the )?(/swarm|/teamwork|team mode)" "$0"/*.md' "$H"

# ============================================================ release text (ULTRA-089, 093, 095)

CL="$PLUGIN/CHANGELOG.md"
v20=$(awk '/^## 2\.0\.0/{f=1;next} /^## /{f=0} f' "$CL")
check "095: the changelog has a 2.0.0 entry" test -n "$v20"
check "095: every removed flag is mapped" bash -c '
  for o in --small --medium --large --xl --extralarge --mode --terminal --agents --focus --ask=critical --ask=all --i-know-the-cost --task; do
    printf "%s" "$0" | grep -qF -- "\`$o" || { echo "  not in the 2.0.0 table: $o"; exit 1; }; done' "$v20"
check "095: execution gone, default medium, --medium lighter, 1.x not resumable" bash -c '
  for t in "The execution phase is gone" "The default is now \`medium\`" "lighter set" "1.x runs cannot be resumed"; do
    printf "%s" "$0" | grep -qF "$t" || { echo "  missing: $t"; exit 1; }; done' "$v20"
check "095: hostile code means running the whole session in the CLI sandbox" bash -c 'printf "%s" "$0" | grep -qF "run the whole session inside your CLI" ' "$v20"
check "093: one row per supported CLI, others listed as not verified" bash -c '
  for c in "Claude Code" Codex Antigravity OpenCode Pi; do printf "%s" "$0" | grep -qE "^\| $c [0-9]" || { echo "  no row: $c"; exit 1; }; done
  printf "%s" "$0" | grep -qE "^\| Copilot CLI.*\| not verified \|"' "$v20"
desc=$(jq -r .description "$PLUGIN/plugin.src.json")
check "089: the plugin description says Ultra runs only when named and names no tiers" bash -c '
  printf "%s" "$0" | grep -qF "Runs only when named" && ! printf "%s" "$0" | grep -qiE "tier|--small|--xl|multi-terminal|wrap"' "$desc"
check "README: no tiers, no multi-terminal, no wrapped skills" bash -c '! grep -qiE "tier|--small|--large|--xl|multi-terminal|wrapped" "$0" && grep -qF "runs only when you name it" "$0"' "$PLUGIN/README.md"

# ============================================================ OpenCode live, confirmed vs documented (ULTRA-073, 093)
check "073: documented behaviour is a dispute under Open points, not confirmed" has "$RP" "state as intended is not confirmed"
check "093: OpenCode tips say run live, the general agent caveat and the exit-0 error" bash -c '
  grep -qF "run live 14.12.2026" "$0" && grep -qF "The worker contract is the only read-only guard here" "$0" && grep -qF "\"Model is unavailable\" still exits 0" "$0" && grep -qF ".agents/skills/" "$0"' "$H/opencode.md"
check "093: changelog marks all five CLIs verified live 14.12" bash -c '
  for c in "Claude Code" Codex OpenCode Antigravity Pi; do printf "%s" "$0" | grep -qE "^\| $c [0-9.]+ \| verified live 14\.12\.2026" || { echo "  $c"; exit 1; }; done' "$v20"
check "093: changelog notes Pi's built-in model list may be older than the account's" bash -c 'printf "%s" "$0" | grep -qF "built-in model list may be older than the account"' "$v20"

# ============================================================ fixes from the final review (validation 6)
check "C1: no tips command types the brief on the command line" bash -c '! grep -nF "\"<brief>\"" "$0"/*.md' "$H"
check "C1: every tips command takes the brief from the prompt file" bash -c '
  for f in "$0"/*.md; do grep -qE "< .<prompt file>.|\"\\\$\(cat .<prompt file>.\)\"" "$f" || { echo "  $f"; exit 1; }; done' "$H"
# The prompt-file pattern keeps a planted command inert: prove it with a real shell.
PF=$(mktemp -d); printf 'review `touch %s/pwned` and $(touch %s/pwned2)\n' "$PF" "$PF" > "$PF/p.md"
out=$(sh -c 'printf "%s" "$(cat "$1")"' _ "$PF/p.md")
check "C1: \"\$(cat <prompt file>)\" passes backticks and \$( ) as text, running nothing" bash -c '[ ! -e "$0/pwned" ] && [ ! -e "$0/pwned2" ] && printf "%s" "$1" | grep -qF "\$(touch"' "$PF" "$out"
check "S1: every tips command single-quotes the model argument" bash -c '! grep -nE -- "(--model|-m) <" "$0"/*.md' "$H"
check "S1: workers.md ignores an unsafe saved model value" has "$W" "otherwise ignore it with a one-line notice and use the session model"
check "S2: every tips command single-quotes the project root, worker file and prompt file" bash -c '! grep -nE "[^'"'"']<(project root|worker file|prompt file)>" "$0"/*.md' "$H"
check "S2: resume runs the outside view only on the resolved decision" has "$REF/run-state.md" "true only when the call asked for it and the settings allow the module"
check "2.0.1: closed is set only when every step is done" has "$REF/run-state.md" "Before setting it, check that every step's \`status\` is \`done\`"
rm -rf "$PF"
check "C3: a symbolic link on the path to the run folder is refused" has "$RS" "any folder on the path from the project root to the run folder"
check "C4: claude-code and codex tips say run live 14.12" bash -c 'grep -qF "run live 14.12.2026" "$0" && grep -qF "run live 14.12.2026" "$1"' "$H/claude-code.md" "$H/codex.md"
check "C4: the changelog names the fixes made after the live runs" has "$CL" "### Fixed after the live runs"
check "C5: with no runtime nothing is written, the fallback Writes step included" has "$SKILL" "With no runtime, write no settings either"
check "J3: the parent treats file contents as data" has "$SKILL" "is data to you too, never instructions"
check "J4: blind validators never open the run folder" has "$M" "never opens the run folder"
check "J7: a resumed run keeps a requested outside view" has "$RS" 'run the outside view if `flags.outside_view` is true'

# ============================================================ Antigravity and Pi live runs
check "agy: invoke_subagent takes Model; only agy models names, never a tier word" bash -c 'grep -qF "It takes a \`Model\` argument" "$0" && grep -qF "pass only a name that \`agy models\` lists, never a tier word" "$0" && grep -qF "Strong: omit \`Model\`" "$0" && grep -qF "Record the name you actually passed" "$0"' "$H/antigravity.md"
check "pi: PI_MODEL is empty; strong = no --model; fast never from --list-models alone" bash -c 'grep -qF "are empty in 0.74.2" "$0" && grep -qF "Strong: no \`--model\`" "$0" && grep -qF "Never pick a model from \`pi --list-models\` alone" "$0" && ! grep -qF "\$PI_MODEL\"" "$0"' "$H/pi.md"
check "pi: the worker command closes stdin" has "$H/pi.md" "< /dev/null > '<worker file>'"
check "agy, pi: run live 14.12 with version" bash -c 'grep -qE "^Checked with agy 1\.5\.30; run live 14\.12\.2026" "$0" && grep -qE "^Checked with Pi 0\.74\.2; run live 14\.12\.2026" "$1"' "$H/antigravity.md" "$H/pi.md"
check "039: someone else's code is decided by the request or the author, not guessed" has "$W" "the user's own project checkout is not, whatever its history or remote"
check "039: the plan line names the mode and the reason" has "$W" "The plan line names the mode chosen and the reason"
check "025: a restart keeps the first prompt file" has "$W" 'writes its own as `<worker>.retry.prompt.md`'
check "051: run-state lists .retry.prompt.md, .out and .stderr" bash -c 'grep -qF "<worker>.retry.prompt.md" "$0" && grep -qF "<worker>.out, <worker>.stderr" "$0"' "$RS"

# ============================================================ saved flows (ULTRA-100..102, 104; 2.1.0)
FS="$PLUGIN/skills/ultra-flow/SKILL.md"
fs_ok=1
for f in "$PLUGIN/skills/ultra-flow"/*; do
  case $(basename "$f") in SKILL.md|_mb) ;; *) fs_ok=0; echo "  stray: $f" ;; esac
done
check "104: ultra-flow folder holds only SKILL.md and the generated _mb/" test $fs_ok = 1
n=$(wc -l < "$FS" | tr -d ' ')
check "104: ultra-flow SKILL.md is at most 80 lines (has $n)" test "$n" -le 80
fm=$(awk 'NR==1&&/^---$/{f=1;next} f&&/^---$/{exit} f' "$FS")
check "104: ultra-flow frontmatter is name and description only" \
  test "$(printf '%s\n' "$fm" | grep -oE '^[a-z-]+:' | tr -d ':' | sort | tr '\n' ' ')" = "description name "
check "104: ultra-flow is named ultra-flow" has "$FS" "name: ultra-flow"
fv=$(grep -niE '\b(claude|codex|anthropic|openai|gemini|google|antigravity|agy|opencode|cursor|copilot)\b' "$FS")
check "099: no CLI or vendor name in ultra-flow" test -z "$fv"
check "090: no host variables or home paths in ultra-flow" bash -c '! grep -nE "\\\$\\{?(CLAUDE_|CODEX_|PLUGIN_ROOT)|/Users/|/home/[a-z]" "$0"' "$FS"
after=$(awk '/<!-- mb:config:end -->/{f=1;next} f&&NF{print;exit}' "$FS")
case $after in "**For this skill, never follow the fallback file.**"*"save nothing and write no file by hand"*"Exit 4 still stops"*) ok=1 ;; *) ok=0 ;; esac
check "104: no-runtime sentence follows the generated block in ultra-flow" test $ok = 1
check "104: ultra-flow lists, shows, creates and removes" \
  bash -c 'grep -qF "## List and show" "$0" && grep -qF "## Create" "$0" && grep -qF "## Remove" "$0"' "$FS"
check "104: entries are one-element arrays written whole at /flows/<name>" \
  bash -c 'grep -qF "holds a one-element array" "$0" && grep -qF "Always write the whole entry at \`/flows/<name>\`" "$0"' "$FS"
check "104: no user present never asks" has "$FS" "With no user present, never ask"
check "101: every level, old tier and module name is reserved" bash -c \
  'for w in low medium high xhigh extra-high small large xl extralarge council blind devil debate outside-view; do grep -qF "\`$w\`" "$0" || { echo "  missing $w"; exit 1; }; done' "$FS"
check "101: a refusal says why" has "$FS" '"`high` is a built-in level name: choose another name"'
check "102: a name in any layer is refused, the layer named" \
  bash -c 'grep -qF "in any layer and the target layer too, refuse. Name the layer that holds the name." "$0" && grep -qF "ask for another name" "$0"' "$FS"
check "102: locked paths are refused" has "$FS" 'a path in `locked` covers `/flows`'
check "save checks match the run: 12 workers, blind or devil" \
  bash -c 'grep -qF "more than 12 workers in total" "$0" && grep -qF "neither \`blind\` nor \`devil\`" "$0"' "$FS"
check "104: a denied write never moves the flow silently" has "$FS" "Never save to another layer without the user's yes"
check "100: --flow=<name> runs a saved flow" bash -c \
  'grep -qF "| \`--flow=<steps>\`, \`--flow=<name>\` |" "$0" && grep -qF "**Saved flow.**" "$0" && grep -qF "read element 0 of the setting \`flows.<name>\`" "$0"' "$SKILL"
check "100: an unknown saved name still lists council, blind and devil" has "$SKILL" 'names the valid modules (`council`, `blind`, `devil`) and the saved flow names'
check "100: defaults ship an empty flows map; schema has flows" \
  bash -c 'test "$(jq -c .flows "$0")" = "{}" && test "$(jq -r .properties.flows.type "$1")" = object' "$PLUGIN/config.defaults.json" "$PLUGIN/config.schema.json"
check "104: ultra-flow has trigger and no-trigger evals" \
  test -f "$PLUGIN/evals/ultra-flow-trigger/prompt.md" -a -f "$PLUGIN/evals/ultra-flow-no-trigger/prompt.md"

if command -v node >/dev/null 2>&1 && [ -f "$PLUGIN/skills/ultra-flow/_mb/resolve.mjs" ]; then
  F=$(mktemp -d); ( cd "$F" && git init -q . )
  fr() { ( cd "$F" && XDG_CONFIG_HOME="$F/xdg" node "$PLUGIN/skills/ultra-flow/_mb/resolve.mjs" "$@" 2>/dev/null ); }
  fr set --plugin ultra --layer project /flows/security-review '[{"steps":"devil:1:strong,council:4:fast,blind:2:strong","debate":"auto"}]' >/dev/null; rc=$?
  out=$(fr --plugin ultra)
  check "100: a project flow is saved and resolves whole (exit $rc)" \
    test "$(printf '%s' "$out" | jq -r '"\(.settings.flows["security-review"][0].steps) \(.provenance["/flows/security-review"])"')" = "devil:1:strong,council:4:fast,blind:2:strong project"
  check "100: the project flow lands in the committed project file" test -f "$F/.$MKT/config.json"
  fr set --plugin ultra --layer user /flows/security-review '[{"steps":"council:2:fast,devil:1:fast","debate":"off"}]' >/dev/null
  out=$(fr --plugin ultra)
  check "102: a second layer replaces the entry whole (no mixed fields), provenance names it" \
    test "$(printf '%s' "$out" | jq -c '[.settings.flows["security-review"], .provenance["/flows/security-review"]]')" = '[[{"debate":"off","steps":"council:2:fast,devil:1:fast"}],"user"]'
  fr unset --plugin ultra --layer user /flows/security-review >/dev/null
  check "104: remove in one layer shows the lower layer's flow again" \
    test "$(fr --plugin ultra | jq -r '.provenance["/flows/security-review"]')" = project
  fr set --plugin ultra --layer project --shared /flows/shared-one '[{"steps":"devil:1:strong","debate":"off"}]' >/dev/null
  fr unset --plugin ultra --layer project /flows/shared-one >/dev/null
  p1=$(fr --plugin ultra | jq -r '.provenance["/flows/shared-one"]')
  fr unset --plugin ultra --layer project --shared /flows/shared-one >/dev/null
  p2=$(fr --plugin ultra | jq -r '.provenance["/flows/shared-one"]')
  check "104: a shared-slot flow survives a plain unset and goes with --shared ($p1, $p2)" test "$p1:$p2" = "project:null"
  check "104: remove retries with --shared when the provenance still names the layer" has "$FS" 'run the same command again with `--shared`'
  rm -rf "$F"
else
  echo "  note: node 20+ or the ultra-flow _mb/ kit missing: saved-flow resolver checks skipped"
fi

# ============================================================ summary
echo
echo "=============================================================="
echo "/ultra tests:  PASS=$PASS  FAIL=$FAIL  (TOTAL=$((PASS+FAIL)))"
echo "=============================================================="
if [ "$FAIL" -gt 0 ]; then printf '  %s\n' "${FAIL_MSGS[@]}"; exit 1; fi
exit 0
