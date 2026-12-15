# Codex CLI session rollout: ~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl
# (a rollout-*.jsonl.zst is unpacked first: zstd -dc <file> | jq -n -r -f codex-rollout.jq).
# Recognised by: every line is an object with "type", "payload" and an integer "ordinal".
# Run: jq -n -r -f codex-rollout.jq rollout.jsonl > turns.txt
# Prints one line per spoken or typed piece, in the order Codex wrote them, verbatim:
#   #<ordinal> <HH:MM:SS> <Me|AI> <kind>: <text>
# Me = the person, AI = the interviewer. Kinds:
#   voice    a spoken piece (realtime "transcript_segment", or a "frame" voice channel)
#   typed    a message the person typed
#   opening  a typed message before anything was spoken: the pasted package, not an answer
#   handed   text the voice layer handed the text agent (<realtime_delegation>): a copy
#            of spoken words. It matters only when its words are missing from the voice lines.
#   <other>  a realtime line of a kind this filter does not know that still carries a role
#            and text: printed with its kind, never dropped.
# Nothing is cut or summarised. Whitespace runs become one space, so each piece is one line.
def who: if . == "user" then "Me" else "AI" end;
def hms: (.timestamp // "")[11:19];
def oneline: gsub("\\s+"; " ") | ltrimstr(" ");
def tag($n): (capture("<" + $n + ">(?<v>[\\s\\S]*?)</" + $n + ">") | .v) // null;
foreach (inputs | select(type == "object")) as $l (
  {voice: false};
  if $l.type == "realtime_item" and ($l.payload.text? // ($l.payload.channels? // null)) != null then .voice = true else . end;
  . as $s | $l
  | if .type == "realtime_item" and (.payload | type) == "object" then
      if .payload.type == "frame" then
        (.payload.channels // {} | to_entries[] | .value
         | select(type == "object" and (.text | type) == "string")
         | "#\($l.ordinal) \($l | hms) \(.role | who) voice: \(.text | oneline)")
      elif (.payload.role | type) == "string" and (.payload.text | type) == "string" then
        "#\(.ordinal) \(hms) \(.payload.role | who) \(if .payload.type == "transcript_segment" then "voice" else .payload.type end): \(.payload.text | oneline)"
      else empty end
    elif .type == "event_msg" and .payload.type? == "item_completed" and .payload.item.type? == "UserMessage" then
      ([.payload.item.content[]? | select(.type == "text") | .text] | join("")) as $t
      | if ($t | contains("<realtime_delegation>")) then
          ($t | tag("input")) as $in
          | select($in != null and ($in | test("^\\s*$") | not) and ($t | tag("source") // "" | test("transcript_tail_flush") | not))
          | "#\(.ordinal) \(hms) Me handed: \($in | oneline)"
        else
          "#\(.ordinal) \(hms) Me \(if $s.voice then "typed" else "opening" end): \($t | oneline)"
        end
    else empty end
)
