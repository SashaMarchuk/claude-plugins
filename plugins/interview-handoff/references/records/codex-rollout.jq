# Codex CLI session rollout: ~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl
# (a rollout-*.jsonl.zst is unpacked first: zstd -dc <file> | jq -n -r -f codex-rollout.jq).
# Recognised by: every line is an object with "type" and "payload" (most also carry an
# integer "ordinal"; where it is missing, the line number is the id).
# Run: jq -n -r -f codex-rollout.jq rollout.jsonl > turns.txt
# Prints one line per spoken or typed piece, in the order Codex wrote them, verbatim:
#   #<ordinal, else line number> <HH:MM:SS> <Me|AI> <kind>: <text>
# Me = the person, AI = the interviewer. Kinds:
#   voice    a spoken piece (realtime "transcript_segment", or a "frame" voice channel)
#   typed    a message the person typed (a text-mode interview is all typed and text lines)
#   opening  the first typed message, when nothing was spoken before it: the pasted
#            package, not an answer. Later messages are typed, spoken or not.
#   handed   text the voice layer handed the text agent (<realtime_delegation>): a copy
#            of spoken words. It matters only when its words are missing from the voice lines.
#   text     (AI) a written reply of the interviewer
#   <other>  a realtime line of a kind this filter does not know that still carries a role
#            and text: printed with its kind, never dropped.
# A message Codex writes twice (a "response_item" and an "event_msg" copy, with no other
# turn between them) is printed once; the same words said again later are printed again. Instructions Codex injects into the first message (AGENTS.md, environment
# context) are not the person's words and are left out. Nothing is cut or summarised. Whitespace runs become one space, so each piece is one line.
def who: if . == "user" then "Me" else "AI" end;
def hms: (.timestamp // "")[11:19];
def oneline: gsub("\\s+"; " ") | ltrimstr(" ");
def tag($n): (capture("<" + $n + ">(?<v>[\\s\\S]*?)</" + $n + ">") | .v) // null;
def injected: test("^\\s*(# AGENTS\\.md instructions|<environment_context>|<user_instructions>|<permissions instructions>|<INSTRUCTIONS>)");
# The person's typed text of a line, from any of the three shapes Codex has written.
def typed_text:
  if .type == "response_item" and .payload.type? == "message" and .payload.role? == "user" then
    [.payload.content[]? | select(.type == "input_text" or .type == "text") | .text | select(injected | not)] | join("")
  elif .type == "event_msg" and .payload.type? == "item_completed" and .payload.item.type? == "UserMessage" then
    [.payload.item.content[]? | select(.type == "text") | .text] | join("")
  elif .type == "event_msg" and .payload.type? == "user_message" then .payload.message // ""
  else null end;
foreach (inputs | select(type == "object")) as $l (
  {voice: false, opened: false, last: null, out: null, n: 0};
  .out = null | .n += 1
  | ($l.ordinal // .n) as $id
  | if $l.type == "realtime_item" and ($l.payload.text? // ($l.payload.channels? // null)) != null then .voice = true else . end
  | if ($l.type == "realtime_item" and ($l.payload.text? // $l.payload.channels? // null) != null)
       or ($l.type == "response_item" and $l.payload.role? == "assistant") then .last = null else . end
  | ($l | typed_text) as $t
  | if $t == null or ($t | test("^\\s*$")) then .
    elif $t == .last then .            # the second copy of one message
    elif ($t | contains("<realtime_delegation>")) then
      .last = $t
      | ($t | tag("input")) as $in
      | if $in != null and ($in | test("^\\s*$") | not) and ($t | tag("source") // "" | test("transcript_tail_flush") | not)
        then .out = "#\($id) \($l | hms) Me handed: \($in | oneline)" else . end
    else
      .last = $t
      | .out = "#\($id) \($l | hms) Me \(if .voice or .opened then "typed" else "opening" end): \($t | oneline)"
      | .opened = true
    end;
  . as $s | ($l.ordinal // $s.n) as $id | $l
  | if $s.out != null then $s.out
    elif .type == "realtime_item" and (.payload | type) == "object" then
      if .payload.type == "frame" then
        (.payload.channels // {} | to_entries[] | .value
         | select(type == "object" and (.text | type) == "string")
         | "#\($id) \($l | hms) \(.role | who) voice: \(.text | oneline)")
      elif (.payload.role | type) == "string" and (.payload.text | type) == "string" then
        "#\($id) \(hms) \(.payload.role | who) \(if .payload.type == "transcript_segment" then "voice" else .payload.type end): \(.payload.text | oneline)"
      else empty end
    elif .type == "response_item" and .payload.type? == "message" and .payload.role? == "assistant" then
      ([.payload.content[]? | select(.type == "output_text" or .type == "text") | .text] | join("")) as $a
      | select($a | test("^\\s*$") | not)
      | "#\($id) \(hms) AI text: \($a | oneline)"
    else empty end
)
