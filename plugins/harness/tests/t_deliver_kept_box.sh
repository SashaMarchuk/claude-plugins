: "${HO_TESTS_DIR:?start this file with tests/run.sh t_deliver_kept_box.sh}"
# Locales: C en_US.UTF-8
# home#408: the input box of the session's start that a terminal kept on screen, half drawn, with
# the status line over its closing rule. In a real run it read as a second input line, so every close
# and instruction of the session was held all night as a person's draft. The screen reader itself is
# asked here, on screens in the form of that run.
HO_ROOT=$HO_PLUGIN_ROOT HO_RUN_DIR="$PWD/run"
mkdir -p "$HO_RUN_DIR/sessions" "$HO_RUN_DIR/screen"
for l in common config sessions screen deliver; do . "$HO_ROOT/lib/$l.sh"; done
rec="$HO_RUN_DIR/sessions/w1.json"
printf '{"role": "worker", "name": "w1", "runtime": "claude-code", "backend": "iterm2"}\n' > "$rec"
ho_term_capture() { cat "$HO_RUN_DIR/shot"; }
W=80
rule() { local s="" i=0; while [ "$i" -lt "$1" ]; do s="${s}─"; i=$((i + 1)); done; printf '%s' "$s"; }
NAMED="$(rule $((W - 15))) ho-worker-w1 ─"
PLAIN=$(rule "$W")
P=$(printf '\342\235\257\302\240 ') # the prompt as the real capture holds it, with a no-break space
issue="home#408"
MODE="  ⏵⏵ bypass permissions on (shift+tab to cycle) · ← 2 agents"
MODEL="  Opus (medium) [█████░░░░░] 26% 131.8k branch t1"
OPEN="unknown the screen shows no colour, so idle is not proven"
DRAFT="draft (more than one input line on the screen)"
# is <label> <want> <opening rule> <its input line> <its closing line> <live opening rule> <live input line>
is() {
  printf '%s\n' "✻ Working…" " " "$3" "$4" "$5" "  36  a line of output" " " "✻ Worked for 2s" " " "$6" "$7" "$PLAIN" "$MODEL" "$MODE" > "$HO_RUN_DIR/shot"
  assert_eq "$issue: $1" "$2" "$(ho_deliver_screen "$rec" "$HO_ROOT/runtimes/claude-code.json")"
}
over() { printf '%s%s' "$1" "$(rule "$2")"; } # <text> <rule characters after it>
is "a plain live box alone is not a draft (setup)" "$OPEN" "text" "text" "text" "$NAMED" "$P"
is "the mode line over the start of the closing rule" "$OPEN" "$NAMED" "$P" "$(over "  ⏵⏵ bypass permissions on" $((W - 26)))" "$NAMED" "$P"
is "the model line over it" "$OPEN" "$NAMED" "$P" "$(over "  Opus (medium) [░░░░░░░░░░] 0%" $((W - 31)))" "$NAMED" "$P"
is "status text over the whole of it" "$OPEN" "$NAMED" "$P" "  Opus (medium) [░░░░░░░░░░] 0% 0 branch t1" "$NAMED" "$P"
is "the whole of it, above a live box with no name" "$DRAFT" "$PLAIN" "$P" "  Opus (medium) [░░░░░░░░░░] 0% 0 branch t1" "$PLAIN" "$P"
is "one column too narrow" "$DRAFT" "$NAMED" "$P" "$(over "  ⏵⏵ bypass permissions on" $((W - 27)))" "$NAMED" "$P"
is "one column too wide" "$DRAFT" "$NAMED" "$P" "$(over "  ⏵⏵ bypass permissions on" $((W - 25)))" "$NAMED" "$P"
is "a person's words over the rule" "$DRAFT" "$NAMED" "$P" "$(over "  owner draft text" $((W - 18)))" "$NAMED" "$P"
is "a person's words on the whole line" "$DRAFT" "$NAMED" "$P" "  owner draft text" "$NAMED" "$P"
is "text in the kept box" "$DRAFT" "$NAMED" "${P}on" "$(over "  ⏵⏵ bypass permissions on" $((W - 26)))" "$NAMED" "$P"
is "text in the live box" "draft owner text" "$NAMED" "$P" "$(over "  ⏵⏵ bypass permissions on" $((W - 26)))" "$NAMED" "${P}owner text"

# claude-plugins#318: two more empty boxes from a real run at 180 columns. Drawn over the closing rule, the
# status line left single rule characters where it has a space.
issue="#318"
one="  ⏵⏵ bypass permissions on─(shift+tab to cycle) · ← 2 agents"
is "one rule character left inside the status line" "$OPEN" "$NAMED" "$P" "$one" "$NAMED" "$P"
is "more than one of them" "$OPEN" "$NAMED" "$P" "  ⏵⏵ bypass─permissions on─(shift+tab to cycle)" "$NAMED" "$P"
is "text in that kept box" "$DRAFT" "$NAMED" "${P}on" "$one" "$NAMED" "$P"
is "text in the live box under it" "draft owner text" "$NAMED" "$P" "$one" "$NAMED" "${P}owner text"
is "a person's words with a rule character" "$DRAFT" "$NAMED" "$P" "  owner draft─text here" "$NAMED" "$P"
is "two rule characters side by side are a rule" "$DRAFT" "$NAMED" "$P" "  ⏵⏵ bypass permissions on──(shift+tab to cycle)" "$NAMED" "$P"
is "the same above a live box with no name" "$DRAFT" "$PLAIN" "$P" "$one" "$PLAIN" "$P"
# The live box shows a hint in its top rule in place of the name, and a list of agents under its status.
W=180; NAMED="$(rule $((W - 15))) ho-worker-w1 ─"; PLAIN=$(rule "$W")
HINT='View teammates: `tmux -L claude-swarm-1 a`'
TEAM="$(rule $((W - ${#HINT} - 3))) $HINT ─"
AGENTS="$(printf '\n  ⏺ main\n  ◯ general-purpose  Check the build')"
MODE="$MODE
$AGENTS"
is "a hint in place of the name" "$OPEN" "$NAMED" "$P" "$PLAIN" "$TEAM" "$P"
is "text in that live box" "draft owner text" "$NAMED" "$P" "$PLAIN" "$TEAM" "${P}owner text"
is "text in the kept box above it" "$DRAFT" "$NAMED" "${P}on" "$PLAIN" "$TEAM" "$P"
is "another title there is no frame, so its text is a draft" "draft (no frame)" "text" "text" "text" "${TEAM/View teammates/Owner notes}" "${P}on"
# A title is ASCII only: a look-alike letter in the hint makes it another title, under every locale.
is "a hint with a letter outside ASCII is no hint" "draft (no frame)" "text" "text" "text" "${TEAM/teammates/tеammates}" "${P}on"
