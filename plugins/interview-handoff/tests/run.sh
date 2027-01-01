#!/usr/bin/env bash
# Regression harness for the /interview-handoff plugin.
# Contract assertions over the plugin source — verifies the method-resolution
# contract, the config-layer contract and plugin agnosticism survive in the
# published files.
#
# SCOPE: these are file contracts, not behaviour tests. They cannot run a grill,
# resolve a real skill, or reproduce the two-copies incident that produced 0.4.1
# (see IH-041..IH-044 and IH-051..IH-053 in openspec/specs/interview-handoff/). What they do is stop the written contract
# from silently regressing. Behavioural coverage is still owed.
#
# Exits 0 on all-pass, 1 on any FAIL. Final line matches the master-runner
# grep: "PASS=<N>  FAIL=<M>".
#
# Usage:  bash plugins/interview-handoff/tests/run.sh
# Deps:   POSIX shell + grep + (jq if present, else python3 for JSON checks).

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
PLUGIN_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
REPO_ROOT=$(cd "$PLUGIN_DIR/../.." && pwd)

SKILL="$PLUGIN_DIR/skills/interview-handoff/SKILL.md"
CONFIG_REF="$PLUGIN_DIR/references/config.md"
PROMPT_REF="$PLUGIN_DIR/references/interviewer-prompt.md"
METHOD_REF="$PLUGIN_DIR/references/interview-method.md"
ANALYSIS_REF="$PLUGIN_DIR/references/analysis.md"
RECOMMENDED="$PLUGIN_DIR/config/recommended.json"
MANIFEST="$PLUGIN_DIR/.claude-plugin/plugin.json"
SPECS="$REPO_ROOT/openspec/specs/interview-handoff"
CMD_RUN="$PLUGIN_DIR/commands/run.md"
CMD_COLLECT="$PLUGIN_DIR/commands/collect.md"
CMD_CONFIG="$PLUGIN_DIR/commands/config.md"
MARKET="$REPO_ROOT/.claude-plugin/marketplace.json"
RUNALL="$REPO_ROOT/tests/run-all.sh"

PASS=0
FAIL=0
FAIL_MSGS=()

pass() { PASS=$((PASS+1)); printf 'PASS  %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); FAIL_MSGS+=("$1: $2"); printf 'FAIL  %s — %s\n' "$1" "$2"; }

json_valid() {
  local f="$1"
  if command -v jq >/dev/null 2>&1; then jq -e . "$f" >/dev/null 2>&1; return $?; fi
  if command -v python3 >/dev/null 2>&1; then python3 -c "import json,sys; json.load(open(sys.argv[1]))" >/dev/null 2>&1 <<<"" && python3 -c "import json,sys; json.load(open(sys.argv[1]))" "$f" >/dev/null 2>&1; return $?; fi
  return 0
}

json_query() { # $1=file $2=jq-expr $3=python-expr
  local f="$1" jqe="$2" pye="$3"
  if command -v jq >/dev/null 2>&1; then jq -r "$jqe" "$f" 2>/dev/null; return; fi
  if command -v python3 >/dev/null 2>&1; then python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print($pye)" "$f" 2>/dev/null; return; fi
  echo ""
}

# ============================================================ Files exist
for pair in \
  "SKILL:$SKILL" \
  "config.md:$CONFIG_REF" \
  "interviewer-prompt.md:$PROMPT_REF" \
  "interview-method.md:$METHOD_REF" \
  "analysis.md:$ANALYSIS_REF" \
  "recommended.json:$RECOMMENDED" \
  "plugin.json:$MANIFEST" \
  "spec plugin-shape:$SPECS/plugin-shape/spec.md" \
  "spec interview-method:$SPECS/interview-method/spec.md" \
  "commands/run.md:$CMD_RUN" \
  "commands/collect.md:$CMD_COLLECT" \
  "commands/config.md:$CMD_CONFIG" ; do
  label="${pair%%:*}"; path="${pair#*:}"
  if [[ -f "$path" ]]; then pass "file exists: $label"
  else fail "file exists: $label" "missing at $path"; fi
done

# ============================================================ recommended.json contract
if json_valid "$RECOMMENDED"; then pass "recommended.json: valid JSON"
else fail "recommended.json: valid JSON" "does not parse"; fi

STRENGTHS=$(json_query "$RECOMMENDED" '[.connectors[].strength] | join(" ")' \
  '" ".join(v.get("strength","MISSING") for v in d["connectors"].values())')
if [[ -n "$STRENGTHS" ]] && ! grep -qvE '^(weak|strong)( (weak|strong))*$' <<<"$STRENGTHS"; then
  pass "recommended.json: every source has strength weak|strong"
else fail "recommended.json: strength" "got '$STRENGTHS'"; fi

REF_KEYS=$(json_query "$RECOMMENDED" '[.connectors[] | select(.references) | .references | keys[]] | join(" ")' \
  '" ".join(k for v in d["connectors"].values() for k in (v.get("references") or {}))')
CAND=$(json_query "$RECOMMENDED" '[.connectors[].candidates[]?] | join(" ")' \
  '" ".join(c for v in d["connectors"].values() for c in v.get("candidates",[]))')
ORPHAN=""
for k in $REF_KEYS; do grep -qw -- "$k" <<<"$CAND" || ORPHAN="$ORPHAN $k"; done
if [[ -z "$ORPHAN" ]]; then pass "recommended.json: every reference key is a declared candidate"
else fail "recommended.json: reference keys" "not in candidates:$ORPHAN"; fi

NOURL=$(json_query "$RECOMMENDED" '[.connectors[] | select(.references) | .references | to_entries[] | select(.value.url == null) | .key] | join(" ")' \
  '" ".join(k for v in d["connectors"].values() for k,r in (v.get("references") or {}).items() if not r.get("url"))')
if [[ -z "$NOURL" ]]; then pass "recommended.json: every reference carries a url"
else fail "recommended.json: reference url" "missing url for:$NOURL"; fi

# IH-043: the marketplace-relative local hint pointed into <config-root>/plugins/,
# which SKILL.md forbids touching. It must not come back.
if ! grep -q '"local"' "$RECOMMENDED"; then pass "recommended.json: no 'local' path hint (IH-043)"
else fail "recommended.json: local hint" "'local' key is back; it pointed into <config-root>/plugins/"; fi

if ! grep -q 'fetched from the URL when it is not' "$RECOMMENDED"; then
  pass "recommended.json: no path-implies-fetch wording (IH-042)"
else fail "recommended.json: fetch wording" "a missing hint path must not imply a network fetch"; fi

# ============================================================ Agnosticism
HITS=$(grep -ril 'grilling\|mattpocock' "$PLUGIN_DIR/commands" "$PLUGIN_DIR/skills" 2>/dev/null || true)
if [[ -z "$HITS" ]]; then pass "agnosticism: no method named under commands/ or skills/"
else fail "agnosticism: method name leaked" "$HITS"; fi

# ============================================================ SKILL.md method resolution
if grep -q 'where you actually read it from' "$SKILL"; then
  pass "SKILL: IH-048 transparency rule survives"
else fail "SKILL: IH-048" "'where you actually read it from' is gone"; fi

if grep -qi 'name first' "$SKILL" && grep -qi 'built-in' "$SKILL"; then
  pass "SKILL: IH-041 name-first order with built-in fallback"
else fail "SKILL: IH-041" "resolution order not stated as name-first with a built-in fallback"; fi

if grep -qi 'matched exactly' "$SKILL" || grep -qi 'never match loosely' "$SKILL"; then
  pass "SKILL: IH-044 names matched exactly, never loosely"
else fail "SKILL: IH-044 exact match" "no rule against loose name matching"; fi

if grep -qi 'offer to settle it' "$SKILL"; then
  pass "SKILL: IH-051 one obvious method is taken and offered for settling"
else fail "SKILL: IH-051" "the take-say-offer rule is missing from the not-configured branch"; fi

if grep -qi 'The user picks' "$SKILL"; then
  pass "SKILL: IH-052 ambiguity still goes to the person"
else fail "SKILL: IH-052 ask branch" "'The user picks' is gone; ambiguity must not be decided for them"; fi

if grep -q 'references/interview-method.md' "$SKILL"; then
  pass "SKILL: IH-027 built-in method is named as the last fallback"
else fail "SKILL: IH-027" "references/interview-method.md not named in the skill"; fi

if grep -q 'never read to interpret a method already configured' "$SKILL"; then
  pass "SKILL: recommended.json is choose-time only"
else fail "SKILL: recommended.json scope" "the skill does not confine that file to the choosing branch"; fi

if grep -q 'Never touch `<config-root>/plugins/`' "$SKILL"; then
  pass "SKILL: <config-root>/plugins/ stays off limits"
else fail "SKILL: config-root" "the rule against touching <config-root>/plugins/ is gone"; fi

# ============================================================ config.md contract
if grep -q 'recommended.json' "$CONFIG_REF" && grep -q 'contributes nothing to the resolved config' "$CONFIG_REF"; then
  pass "config.md: recommended.json declared advisory, not a slot"
else fail "config.md: recommended.json" "not documented as outside the six slots"; fi

if grep -q '"name"' "$CONFIG_REF" && grep -q '"url"' "$CONFIG_REF" && grep -q '"path"' "$CONFIG_REF"; then
  pass "config.md: stored method binding documents name, path and url"
else fail "config.md: binding shape" "the stored value's shape is still undocumented (the 0.4.1 root cause)"; fi

if grep -q 'at the moment the value is written' "$CONFIG_REF"; then
  pass "config.md: url is copied in at write time"
else fail "config.md: url at write time" "nothing says the url is persisted when the value is written"; fi

SLOTS=$(grep -cE '^\| [1-6] \| ' "$CONFIG_REF" || true)
if [[ "$SLOTS" -eq 6 ]]; then pass "config.md: six config slots still declared"
else fail "config.md: slots" "expected 6 slot rows, found $SLOTS"; fi

# ============================================================ interviewer prompt (IH-031 + IH-046)
if grep -q '<method>' "$PROMPT_REF"; then pass "interviewer-prompt: <method> slot present (IH-046)"
else fail "interviewer-prompt: <method>" "the method slot is gone"; fi

if grep -qi 'inline the method' "$PROMPT_REF" || grep -qi "inline the method's text" "$PROMPT_REF"; then
  pass "interviewer-prompt: inline package carries the method (IH-031)"
else fail "interviewer-prompt: IH-031" "the inline block still omits the method"; fi

# ============================================================ Requirements (OpenSpec) freshness
SHAPE="$SPECS/plugin-shape/spec.md"
if grep -q 'declare two sources' "$SHAPE" && grep -q 'interview-method' "$SHAPE" && grep -q 'session-logs' "$SHAPE"; then
  pass "REQUIREMENTS: agnosticism requirement names the real sources"
else fail "REQUIREMENTS: agnosticism" "still stale (one source / transcripts)"; fi

for id in IH-041 IH-043 IH-044 IH-051 IH-052 IH-053; do
  if grep -q "^### Requirement: $id " "$SPECS/interview-method/spec.md"; then pass "REQUIREMENTS: $id recorded"
  else fail "REQUIREMENTS: $id" "method-resolution requirement not written down"; fi
done

if [[ ! -e "$PLUGIN_DIR/REQUIREMENTS.md" ]]; then pass "REQUIREMENTS.md: gone, requirements live only in openspec/"
else fail "REQUIREMENTS.md" "back in the plugin folder (two sources of truth)"; fi

# ============================================================ Requirements format (IH-073)
OPENSPEC_REF="$PLUGIN_DIR/references/formats/openspec.md"
if [[ -f "$OPENSPEC_REF" ]]; then pass "file exists: references/formats/openspec.md"
else fail "file exists: formats/openspec.md" "missing at $OPENSPEC_REF"; fi

HITS=$(grep -ril 'openspec' "$PLUGIN_DIR/commands" "$PLUGIN_DIR/skills" 2>/dev/null || true)
if [[ -z "$HITS" ]]; then pass "agnosticism: no requirements format named under commands/ or skills/"
else fail "agnosticism: format name leaked" "$HITS"; fi

if grep -q 'references/formats/' "$SKILL" && grep -q 'requirements.format' "$SKILL"; then
  pass "SKILL: collect delegates to references/formats/ via requirements.format"
else fail "SKILL: format step" "collect does not route through requirements.format and references/formats/"; fi

if grep -q 'This step runs last' "$SKILL" && grep -q 'never replaces the analysis' "$SKILL"; then
  pass "SKILL: format step runs last and never replaces the analysis"
else fail "SKILL: format step order" "the analysis-first / never-instead rule is gone"; fi

if grep -q 'Autopilot never skips the preview' "$SKILL"; then
  pass "SKILL: autopilot never skips the format preview (IH-035, IH-073)"
else fail "SKILL: autopilot preview" "nothing stops autopilot from writing requirements unseen"; fi

if grep -q "with the person's yes on each write, the requirements-format files" "$SKILL"; then
  pass "SKILL: Never line amended for format writes, gated by a yes"
else fail "SKILL: Never line" "the edit limit no longer matches IH-069"; fi

for pair in \
  "eligible only when settled + confirmed:labelled \`settled\`, ratified \`confirmed\`" \
  "autopilot never skips preview:Autopilot never skips this" \
  "never writes main specs or archive:Write into \`openspec/specs/\`, \`openspec/changes/archive/\`" \
  "never sets skip_specs:Never set \`skip_specs: true\`" \
  "never archives or syncs:Archive or sync a change" \
  "round-2 edit in place, never ADDED+MODIFIED:Never ADDED and MODIFIED for the same name" \
  "MODIFIED copies the whole block:with the \*\*whole\*\* existing block copied in" \
  "rejected list never filled from OpenSpec:The rejected list is never filled from OpenSpec" \
  "ledger prevents double writes:Nothing is written twice" \
  "scenarios carry no dates:Scenarios carry no dates" \
  "IDs follow the project, never reused:An ID is never reused" \
  "analysis never replaced:Replace the analysis" ; do
  label="${pair%%:*}"; needle="${pair#*:}"
  if grep -q -- "$needle" "$OPENSPEC_REF" 2>/dev/null; then pass "formats/openspec.md: $label"
  else fail "formats/openspec.md: $label" "rule missing"; fi
done

if grep -q '"requirements"' "$CONFIG_REF" && grep -q '^| `requirements.format` |' "$CONFIG_REF"; then
  pass "config.md: requirements.format documented and in the deferred table (IH-047)"
else fail "config.md: requirements.format" "key not documented or not enumerable"; fi

if grep -q 'Fourteen more settings exist' "$CONFIG_REF" && grep -q "requirements format" "$CONFIG_REF"; then
  pass "config.md: wizard close enumerates the new setting"
else fail "config.md: wizard close" "closing line does not list requirements format"; fi

# IH-074: formats are opt-in. Off by default, never detected, custom allowed, explicit ask when absent.
if grep -q '^| `requirements.format` | `none` |' "$CONFIG_REF" && grep -q '"format": "none"' "$CONFIG_REF"; then
  pass "config.md: requirements.format defaults to none (IH-074)"
else fail "config.md: format default" "default is not none in the deferred table and the example block"; fi
if grep -q 'does not look for a requirements format, does not ask about one and does not mention one' "$CONFIG_REF" \
   && grep -q 'nothing is detected and formats are not mentioned' "$SKILL"; then
  pass "config.md + SKILL: no detection, no question, no mention by default (IH-074)"
else fail "format off by default" "detection or an unprompted question is back"; fi
if grep -q '`requirements.custom`' "$CONFIG_REF" && grep -q '`requirements.custom`' "$SKILL"; then
  pass "config.md + SKILL: custom instruction option (IH-074)"
else fail "format custom option" "requirements.custom not documented in config.md and SKILL"; fi
if grep -q 'ask explicitly before using it' "$CONFIG_REF" && grep -q 'ask explicitly before using it here' "$SKILL" \
   && grep -q 'Autopilot never answers this question' "$CONFIG_REF" && grep -q 'autopilot never answers that question' "$SKILL"; then
  pass "config.md + SKILL: explicit ask when the template is absent, never by autopilot (IH-074)"
else fail "format ask-first" "absent-template ask or its autopilot guard is missing"; fi
if grep -q 'ask explicitly whether to use OpenSpec here' "$OPENSPEC_REF"; then
  pass "formats/openspec.md: asks before using OpenSpec in a project without it"
else fail "formats/openspec.md: ask-first" "rule missing"; fi

# IH-073 and its amendments live in the pending change until it is archived, then in the
# main specs. Search both, never the archive, so the check survives `openspec archive`.
REQ_TREES=("$SPECS" "$REPO_ROOT/openspec/changes")
req_grep() { grep -rq --exclude-dir=archive -- "$1" "${REQ_TREES[@]}" 2>/dev/null; }
if req_grep '^### Requirement: IH-073 '; then pass "OpenSpec: IH-073 requirements-format requirement recorded"
else fail "OpenSpec: IH-073" "requirement not written down in specs or an active change"; fi
if req_grep '^### Requirement: IH-074 '; then pass "OpenSpec: IH-074 formats-opt-in requirement recorded"
else fail "OpenSpec: IH-074" "requirement not written down in specs or an active change"; fi
if req_grep 'named only inside its own file under `references/formats/`'; then
  pass "OpenSpec: IH-058 amended for the references/formats/ exception"
else fail "OpenSpec: IH-058" "agnosticism requirement does not allow references/formats/"; fi
if req_grep 'the files of the one requirements-format change the person linked to the topic'; then
  pass "OpenSpec: IH-069 lists what the plugin may write, including the format change"
else fail "OpenSpec: IH-069" "edit limit does not cover requirements-format writes"; fi

# ============================================================ Pace, confirmation, technical context (IH-075..077)
# IH-075: no pause after a number of questions, in the rules or the skeleton.
if grep -qiE 'three to five questions|then stop and wait' "$PROMPT_REF"; then
  fail "interviewer-prompt: IH-075" "a pause-after-N-questions rule is back"
elif grep -q 'no pause after any number of questions' "$PROMPT_REF"; then
  pass "interviewer-prompt: no pause after N questions (IH-075)"
else fail "interviewer-prompt: IH-075" "the no-pause rule is missing from the skeleton"; fi
# IH-076: a yes inside the answer is the confirmation, in the rules and the skeleton.
if grep -q 'A yes inside the answer is the confirmation' "$PROMPT_REF" \
   && grep -q 'that is the yes: state it and move on' "$PROMPT_REF"; then
  pass "interviewer-prompt: a yes inside the answer is not re-asked (IH-076)"
else fail "interviewer-prompt: IH-076" "the no-re-confirmation rule is missing"; fi
if grep -q 'their answer itself already said yes' "$ANALYSIS_REF"; then
  pass "analysis: a yes inside the answer counts as confirmed (IH-061)"
else fail "analysis: IH-061" "a yes inside the answer is not counted as confirmed"; fi
# IH-077: technical items carry researched context; the interviewer never researches live.
if grep -q 'Every item that touches a technical system' "$SKILL" \
   && grep -q 'never research live' "$PROMPT_REF"; then
  pass "SKILL + prompt: technical context researched before the round (IH-077)"
else fail "SKILL + prompt: IH-077" "technical-context rule missing"; fi
for id in 075 076 077; do
  if req_grep "^### Requirement: IH-$id "; then pass "OpenSpec: IH-$id recorded"
  else fail "OpenSpec: IH-$id" "requirement not written down in specs or an active change"; fi
done

# ============================================================ Verbatim turns, ledger, requests, optional check (IH-078..082)
RECORDS="$PLUGIN_DIR/references/records"
CHECKS="$PLUGIN_DIR/references/checks"
FIX="$SCRIPT_DIR/fixtures"
# IH-078: the notes never replace the record.
if grep -q 'Do not go looking for anything else' "$SKILL"; then
  fail "SKILL: IH-078" "collect again treats the answers file as the only resource"
elif grep -q "its notes, not the person's words" "$SKILL" && grep -q 'never instead of it' "$ANALYSIS_REF" "$CONFIG_REF"; then
  pass "SKILL + analysis + config: the record is read, the notes never replace it (IH-078)"
else fail "SKILL: IH-078" "record-first rule missing"; fi
# IH-079: filters exist and produce the person's turns verbatim (fixtures cover every kind).
if command -v jq >/dev/null 2>&1; then
  for f in codex-rollout codex-text claude-code; do
    rec=${f/codex-text/codex-rollout}
    if [[ -f "$RECORDS/$rec.jq" ]] && diff <(jq -n -r -f "$RECORDS/$rec.jq" "$FIX/$f.jsonl" 2>&1) "$FIX/$f.expected" >/dev/null; then
      pass "records/$rec.jq: fixture $f turns verbatim (IH-079)"
    else fail "records/$rec.jq: IH-079" "output differs from tests/fixtures/$f.expected"; fi
  done
else pass "records filters: jq not installed, fixture check skipped"; fi
if grep -q 'turns file' "$SKILL" && grep -q 'references/records/' "$SKILL"; then
  pass "SKILL: collect writes and reads a turns file (IH-079)"
else fail "SKILL: IH-079" "turns-file step missing"; fi
# IH-080: ledger with a stated count.
if grep -q 'Turns of the person: N; accounted for: N' "$ANALYSIS_REF"; then pass "analysis: turns ledger with a stated count (IH-080)"
else fail "analysis: IH-080" "ledger count rule missing"; fi
# IH-081: words travel with the request; requests list with states.
if grep -q 'Writing "launched" is not evidence' "$ANALYSIS_REF" && grep -q 'not a pointer ("full words in the notes" is not enough' "$ANALYSIS_REF" \
   && grep -q "the person's \*\*whole turns\*\* for it, copied from the turns file by their ids" "$ANALYSIS_REF" \
   && grep -q 'requests list' "$SKILL"; then
  pass "analysis + SKILL: requests keep their words and show their state (IH-081)"
else fail "analysis: IH-081" "requests rule missing"; fi
# IH-082: optional check, off by default, never asked, sends nothing without a key.
if grep -q '"coverage": null' "$CONFIG_REF" && grep -q '^| `check.coverage` | off |' "$CONFIG_REF"; then
  pass "config.md: check.coverage off by default and never asked (IH-082)"
else fail "config.md: IH-082" "check.coverage not documented as off"; fi
# IH-082/IH-083: helpers are optional, follow one contract, and send nothing without a key.
if command -v python3 >/dev/null 2>&1; then
  for h in gemini-decision-2 gemini-decision-1 typesafe-jev; do
    for mode in match coverage; do
      out=$(env -u GEMINI_API_KEY -u GEMINI_API_KEY_FILE -u TYPESAFE_API_KEY -u TYPESAFE_API_KEY_FILE \
        python3 -I -B "$CHECKS/$h.py" $mode "$FIX/check-turns.txt" "$FIX/check-turns.txt" 2>&1); rc=$?
      if [[ $rc -eq 3 && "$out" == *"nothing sent"* ]]; then pass "checks/$h.py $mode: no key, nothing sent (IH-082, IH-083)"
      else fail "checks/$h.py $mode" "without a key it exited $rc"; fi
    done
  done
  got=$(python3 -I -B -c 'import importlib.util,sys
sp=importlib.util.spec_from_file_location("g",sys.argv[1]);g=importlib.util.module_from_spec(sp);sp.loader.exec_module(g)
print("|".join(s for _,_,s in g.sentences(sys.argv[2])))' "$CHECKS/decision_api.py" "$FIX/check-turns.txt" 2>&1)
  if [[ "$got" == "Keep comments optional.|Add a Maybe button.|No tracking.|Keep the comment field on the page." ]]; then
    pass "checks/decision_api.py: short sentences and unspoken handed words are asked"
  else fail "checks/decision_api.py: sentences" "got: $got"; fi
else fail "checks" "python3 not installed"; fi
  mi=$(python3 -I -B -c 'import importlib.util,sys
sp=importlib.util.spec_from_file_location("g",sys.argv[1]);g=importlib.util.module_from_spec(sp);sp.loader.exec_module(g)
t,ids=g.match_input(sys.argv[2]);print(",".join(ids)+"|"+str("Add a Maybe button." in t)+"|"+str(t.count("Keep comments optional")))' "$CHECKS/decision_api.py" "$FIX/check-turns.txt" 2>&1)
  if [[ "$mi" == "1,3,4|True|1" ]]; then pass "checks/decision_api.py: match sends the text of every turn it asks about, no duplicate copies"
  else fail "checks/decision_api.py: match input" "got: $mi"; fi
  mw=$(python3 -I -B -c 'import importlib.util,sys
sp=importlib.util.spec_from_file_location("g",sys.argv[1]);g=importlib.util.module_from_spec(sp);sp.loader.exec_module(g)
w=g.match_windows(sys.argv[2],60);print(";".join(",".join(i) for _,i in w)+"|"+str(all(t.split("\n")[-1].startswith("#"+i[-1]+" ") for t,i in w)))' "$CHECKS/decision_api.py" "$FIX/check-turns.txt" 2>&1)
  if [[ "$mw" == "1;3;4|True" ]]; then pass "checks/decision_api.py: a long round is sent in windows, each asks only about its own turns"
  else fail "checks/decision_api.py: match windows" "got: $mw"; fi
  TMP_TURNS=$(mktemp); mq=$(printf '#1 00:00:01 AI voice: Should the page keep the comment field for every answer?\n#2 00:00:02 Me voice: Yes.\n' > "$TMP_TURNS" && python3 -I -B -c 'import importlib.util,sys
sp=importlib.util.spec_from_file_location("g",sys.argv[1]);g=importlib.util.module_from_spec(sp);sp.loader.exec_module(g)
w=g.match_windows(sys.argv[2],80);print(";".join(",".join(i) for _,i in w)+"|"+str(all("comment field" in t for t,_ in w)))' "$CHECKS/decision_api.py" "$TMP_TURNS" 2>&1); rm -f "$TMP_TURNS"
  if [[ "$mq" == "2|True" ]]; then pass "checks/decision_api.py: an answer cut off from its question gets the question in its window"
  else fail "checks/decision_api.py: match window context" "got: $mq"; fi
  TMP_ITEMS=$(mktemp); ri=$(printf 'А1\tfirst\nБ1\tsecond\nB 2\tthird\n' > "$TMP_ITEMS" && python3 -I -B -c 'import importlib.util,sys
sp=importlib.util.spec_from_file_location("g",sys.argv[1]);g=importlib.util.module_from_spec(sp);sp.loader.exec_module(g)
print("|".join(g.read_items(sys.argv[2])))' "$CHECKS/decision_api.py" "$TMP_ITEMS" 2>&1)
  if [[ "$ri" == "А1|Б1|B 2" ]]; then pass "checks/decision_api.py: item ids kept as written, Cyrillic ids stay distinct"
  else fail "checks/decision_api.py: read_items" "got: $ri"; fi; rm -f "$TMP_ITEMS"
HITS=$(grep -il 'gemini\|typesafe\|jev\|google' "$CHECKS/decision_api.py" 2>/dev/null || true)
if [[ -z "$HITS" ]]; then pass "checks/decision_api.py: names no provider (IH-083)"
else fail "checks/decision_api.py: IH-083" "a provider is named in the shared code"; fi
if grep -q '<helper> match    <turns.txt> <items.tsv>' "$CHECKS/README.md" && grep -q 'the plugin works fully without them' "$CHECKS/README.md" \
   && grep -q '"match": null' "$CONFIG_REF" && grep -q '^| `check.match` | off |' "$CONFIG_REF" && grep -q 'Treat every pre-filled row as a draft' "$ANALYSIS_REF"; then
  pass "checks/README.md + config + analysis: match is optional, off, and follows the contract (IH-083)"
else fail "match: IH-083" "contract, default or analysis rule missing"; fi
# IH-058: record formats and checks named only in their own files.
HITS=$(grep -ril 'codex\|rollout\|gemini' "$PLUGIN_DIR/commands" "$PLUGIN_DIR/skills" 2>/dev/null || true)
if [[ -z "$HITS" ]]; then pass "agnosticism: no record format or check named under commands/ or skills/"
else fail "agnosticism: record/check name leaked" "$HITS"; fi
for id in 078 079 080 081 082 083; do
  if req_grep "^### Requirement: IH-$id "; then pass "OpenSpec: IH-$id recorded"
  else fail "OpenSpec: IH-$id" "requirement not written down in specs or an active change"; fi
done
if req_grep 'a session record format only inside its own file under `references/records/`'; then
  pass "OpenSpec: IH-058 amended for references/records/ and references/checks/"
else fail "OpenSpec: IH-058" "agnosticism requirement does not allow references/records/"; fi

# ============================================================ Reader check, sources, standing rules (IH-084..088)
if grep -q '^### 4. Check it, always' "$SKILL" && grep -q 'references/reader-check.md' "$SKILL" && grep -q 'lists no open point' "$PLUGIN_DIR/references/reader-check.md"; then
  pass "SKILL: a fresh reader checks the package before the hand-over (IH-084)"
else fail "SKILL: IH-084" "the reader check is not a required step"; fi
if command -v python3 >/dev/null 2>&1; then
  CHECK_PACKAGE="$PLUGIN_DIR/scripts/check-package.py"
  out=$(python3 -I -B "$CHECK_PACKAGE" "$FIX/package-ok" "$FIX/package-ok/context.md" "$FIX/package-ok/questions.md" 2>&1); rc=$?
  if [[ $rc -eq 0 && "$out" == "2 items; 1 files checked; "* ]]; then pass "check-package.py: a whole package passes, an earlier round next to it is left alone (IH-085)"
  else fail "check-package.py: IH-085 good package" "exit $rc: $out"; fi
  out=$(python3 -I -B "$CHECK_PACKAGE" "$FIX/package-bad" "$FIX/package-bad/context.md" "$FIX/package-bad/questions.md" 2>&1); rc=$?
  want="questions.md: not an item heading '## <id>. <title>': Q5. Before any heading
questions.md: not an item heading '## <id>. <title>': ## Q4 - Which room?
questions.md: not an item heading '## <id>. <title>': ### Q6. Too deep
Q1: not a source line: - lists/plain.md
Q1: no such file: lists/gone.md:12
Q2: no section in the context
Q3: no Sources list in its context section
3 items; 2 files checked; not checked: 0 commands, 0 links; 0 without a source; 7 problems"
  if [[ $rc -eq 1 && "$out" == "$want" ]]; then pass "check-package.py: each problem is named, none is skipped (IH-085)"
  else fail "check-package.py: IH-085 bad package" "exit $rc: $out"; fi
else fail "check-package.py" "python3 not installed"; fi
if grep -q 'scripts/check-package.py' "$SKILL"; then pass "SKILL: the source check runs before the hand-over (IH-085)"
else fail "SKILL: IH-085" "check-package.py is not called"; fi
if grep -q '"standingRules": null' "$CONFIG_REF" && grep -q '^## Standing rules' "$PROMPT_REF" && grep -q '^| `prompt.standingRules` |' "$CONFIG_REF"; then
  pass "prompt + config: every prompt carries the standing rules (IH-086)"
else fail "prompt: IH-086" "standing rules block, default or table row missing"; fi
if grep -q '"openSources": false' "$CONFIG_REF" && grep -q 'session.openSources' "$PROMPT_REF" && grep -q 'session.openSources' "$SKILL"; then
  pass "prompt + config + SKILL: opening the sources is a setting, off by default (IH-087)"
else fail "prompt: IH-087" "session.openSources missing"; fi
if grep -q '"closingReadback": true' "$CONFIG_REF" && grep -q 'session.closingReadback' "$PROMPT_REF"; then
  pass "prompt + config: the closing read-back can be turned off (IH-088)"
else fail "prompt: IH-088" "session.closingReadback missing"; fi
for id in 084 085 086 087 088; do
  if req_grep "^### Requirement: IH-$id "; then pass "OpenSpec: IH-$id recorded"
  else fail "OpenSpec: IH-$id" "requirement not written down in specs or an active change"; fi
done

# ============================================================ Manifest / registry
if json_valid "$MANIFEST"; then pass "plugin.json: valid JSON"
else fail "plugin.json: valid JSON" "does not parse"; fi

VER=$(json_query "$MANIFEST" '.version' 'd["version"]')
if [[ -n "$VER" ]]; then pass "plugin.json: version present ($VER)"
else fail "plugin.json: version" "no version field"; fi

if grep -q '"name": "interview-handoff"' "$MARKET"; then
  pass "marketplace.json: interview-handoff listed"
else fail "marketplace.json: listing" "plugin not in the marketplace registry"; fi

if grep -q 'interview-handoff' "$RUNALL"; then
  pass "run-all.sh: interview-handoff in the PLUGINS array"
else fail "run-all.sh: registration" "plugin not registered with the master runner"; fi

# ============================================================ Summary
TOTAL=$((PASS + FAIL))
echo
echo "=============================================================="
echo "/interview-handoff tests:  PASS=$PASS  FAIL=$FAIL  (TOTAL=$TOTAL)"
echo "=============================================================="
if [[ "$FAIL" -gt 0 ]]; then
  printf '  %s\n' "${FAIL_MSGS[@]}"
  exit 1
fi
exit 0
