# Claude Code session: <config-root>/projects/<project>/<session id>.jsonl
# Recognised by: lines with "type" ("user", "assistant", ...), "uuid" and "sessionId".
# Prints one line per turn, in file order:
#   #<line> <HH:MM:SS> <Me|AI> <typed|text>: <text, verbatim>
# Me = what the person typed or dictated. Tool results, system notes (isMeta), compaction
# summaries (isCompactSummary) and command wrappers are not the person's words and are left out. AI = the assistant's text.
# Run: jq -n -r -f claude-code.jq session.jsonl > turns.txt   (#<line> is the line number)
def hms: (.timestamp // "")[11:19];
def oneline: gsub("\\s+"; " ") | ltrimstr(" ");
def text_of: if type == "string" then . else ([.[]? | select(.type? == "text") | .text] | join("\n")) end;
foreach inputs as $l (0; . + 1; . as $n | $l
  | select(.isMeta != true and .isSidechain != true and .isCompactSummary != true)
  | if .type == "user" then
      (.message.content | text_of) as $t
      | select(($t | length) > 0 and ($t | test("^\\s*<(command-|local-command-|system-reminder)") | not))
      | "#\($n) \(hms) Me typed: \($t | oneline)"
    elif .type == "assistant" then
      (.message.content | text_of) as $t | select(($t | length) > 0)
      | "#\($n) \(hms) AI text: \($t | oneline)"
    else empty end)
