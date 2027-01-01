# The merge rules for the shared planning files of a flow (issue #248), as pure functions.
# Three versions of a file: $b the common ancestor, $t the integration tip, $l the lane.
# A rule either gives the merged value or stops with error("refuse: <why>"): never a guess.

def refuse($why): error("refuse: " + $why);

# ---- lines -----------------------------------------------------------------------------------
# lcs($a; $b): the indexes of $a that a longest common subsequence with $b keeps, as [[i, j], ...].
def lcs($a; $b):
  ($a | length) as $n | ($b | length) as $m
  | if $n * $m > 90000 then refuse("a conflict of \($n) and \($m) lines is too long") else . end
  | (reduce range($n - 1; -1; -1) as $i ({rows: [], below: [range(0; $m + 1) | 0]};
      .below as $w
      | ([foreach range($m - 1; -1; -1) as $j (0;
            if $a[$i] == $b[$j] then $w[$j + 1] + 1 else ([$w[$j], .] | max) end)] | reverse + [0]) as $row
      | {rows: ([$row] + .rows), below: $row}) | .rows + [[range(0; $m + 1) | 0]]) as $w
  | [{i: 0, j: 0} | while(.i < $n and .j < $m;
        if $a[.i] == $b[.j] then {i: (.i + 1), j: (.j + 1), hit: [.i, .j]}
        elif $w[.i + 1][.j] >= $w[.i][.j + 1] then {i: (.i + 1), j: .j}
        else {i: .i, j: (.j + 1)} end), empty]
  | [.[] | .hit // empty];

# hits($a; $b): lcs with the last step included (while drops the state that ends it).
def hits($a; $b):
  if ($a | length) == 0 or ($b | length) == 0 then [] else lcs($a + ["\u0000end"]; $b + ["\u0000end"]) end;

# edits($b; $s): what side $s did to $b: {kept: [bool per base line], ins: [lines added before
# base line i; the last entry is after the end]}.
def edits($b; $s):
  hits($b; $s) as $h
  | reduce ($h[], [($b | length), ($s | length)]) as [$i, $j] (
      {kept: [$b[] | false], ins: [range(0; ($b | length) + 1) | []], pi: 0, pj: 0};
      # New lines stand where the first base line they replace stood.
      (if .pj < $j then .ins[.pi] += $s[.pj:$j] else . end)
      | (if $i < ($b | length) then .kept[$i] = true else . end)
      | .pi = $i + 1 | .pj = $j + 1);

# head_paths: each heading of some lines, with the headings of these lines that it stands under.
def head_paths: reduce .[] as $x ({at: [], out: []};
  ([$x | capture("^(?<h>#{1,6}) +\\S").h | length][0] // 0) as $n
  | if $n == 0 then . else .at = ([.at[] | select(.n < $n)] + [{n: $n, x: $x}]) | .out += [[.at[].x]] end) | .out;

# merge_lines: a line one side changed takes that side; both sides' additions stay, the tip's first.
# One new heading from both sides is refused: kept twice, the second part is a section that a reader of
# the first one misses.
# Two additions at one place, the lane's indented: it would hang under an entry of the tip.
def merge_lines($b; $t; $l):
  if $t == $b then $l elif $l == $b or $t == $l then $t
  else edits($b; $t) as $et | edits($b; $l) as $el
    | [range(0; ($b | length) + 1) as $i
        | (if $et.ins[$i] != $el.ins[$i] and any($et.ins[$i] | head_paths[]; . as $x | $el.ins[$i] | head_paths | index([$x]) != null)
           then refuse("both sides added the same heading") else empty end),
          (if $et.ins[$i] != [] and $et.ins[$i] != $el.ins[$i] and (([$el.ins[$i][] | select(test("\\S"))][0] // "") | test("^\\s"))
           then refuse("both sides added at one place, and the lane's lines are indented") else empty end),
          (if $et.ins[$i] == $el.ins[$i] then $et.ins[$i][] else ($et.ins[$i][], $el.ins[$i][]) end),
          (if $i == ($b | length) then empty
           elif $et.kept[$i] and $el.kept[$i] then $b[$i]
           elif ($et.kept[$i] or $el.kept[$i]) then empty
           elif ($b[$i] | test("^\\s*$")) then empty
           else refuse("both sides changed the line: \($b[$i][0:120])") end)]
  end;

# ---- cursor lines: where the project stands now, one value at a time --------------------------
# Both forms count: "Status: x" and "**Status:** x".
def cursor_key($keys): . as $x | [$keys[] | . as $k | select($x | startswith($k + ":") or startswith("**" + $k + ":**"))][0];

# "Phase: 80 of 88 (Name)": the total only grows, whichever side the line comes from.
def grow_total($t; $totals):
  . as $x | ($x | cursor_key($totals)) as $k
  | if $k == null then $x
    else ([$t[] | select(cursor_key([$k]) != null) | capture("^[^0-9]*[0-9]+ of (?<m>[0-9]+)")? | .m | tonumber] | max) as $m
      | ($x | capture("^(?<h>[^0-9]*[0-9]+ of )(?<m>[0-9]+)(?<r>.*)$")? // null) as $c
      | if $c == null or $m == null or $m <= ($c.m | tonumber) then $x else $c.h + ($m | tostring) + $c.r end
    end;

# heading: the text of a heading line, null for any other line.
def heading: (capture("^#{1,6} +(?<h>.*?) *$")? // null) | if . == null then null else .h end;
def cursor_under($rules; $h): ($rules.cursor_under // []) | index([$h]) != null;

# merge_hunk: one conflict of git's own text merge, under heading $h. Cursor lines that both sides
# moved are the lane's (it merges last), or the tip's when the lane did not move its leading ones.
# They are cursor lines only under the headings that the rules name; every other line follows
# merge_lines.
def merge_hunk($rules; $h; $b; $t; $l):
  ($rules.cursor // []) as $keys | ($rules.cursor_totals // []) as $totals
  | def cur: [.[] | select(cursor_key($keys) != null)];
    def rest: [.[] | select(cursor_key($keys) == null)];
    def twice: [cur[] | cursor_key($keys)] | length != (unique | length);
    ($b | cur) as $bc | ($t | cur) as $tc | ($l | cur) as $lc
  | ($rules.cursor_lead // []) as $lead
  | def leads: [.[] | select(cursor_key($lead) != null)];
    if (cursor_under($rules; $h) | not) or any(($b + $t + $l)[]; heading != null)
      or $tc == $bc or $lc == $bc or $tc == $lc or ($b | twice) or ($t | twice) or ($l | twice) then merge_lines($b; $t; $l)
    else
      (if ($lc | leads) != ($bc | leads) then [$tc, $lc] else [$lc, $tc] end) as [$tc, $lc]
      | ([$lc[] | cursor_key($keys)]) as $have
      | [$lc[] | grow_total($tc; $totals)]
        + [$tc[] | select(cursor_key($keys) as $k | ($have | index([$k])) == null)
            | select(. as $x | ($bc | index([$x])) == null)]
        + merge_lines($b | rest; $t | rest; $l | rest)
    end;

# hunks($mark): stdin is the output of git merge-file --diff3 with $mark characters per marker.
def merge_marked($rules; $mark):
  def m($c): $c * $mark;
  reduce split("\n")[] as $x ({out: [], at: "", h: ""};
    if .at == "" then (if $x == m("<") + " tip" then .at = "t" | .t = [] | .b = [] | .l = []
      else .out += [$x] | .h = (($x | heading) // .h) end)
    elif .at == "t" and $x == m("|") + " base" then .at = "b"
    elif .at == "b" and $x == m("=") then .at = "l"
    elif .at == "l" and $x == m(">") + " lane" then merge_hunk($rules; .h; .b; .t; .l) as $m
      | .out += $m | .h = (([$m[] | heading | select(. != null)] | last) // .h) | .at = ""
    else .[.at] += [$x] end)
  | if .at != "" then refuse("the text merge ended inside a conflict") else .out | join("\n") end;

# ---- front matter: "key: value" and one level of "  key: value" -------------------------------
def front_parse:
  reduce (split("\n")[] | select(test("^\\s*$") | not)) as $x ({k: [], v: {}, top: ""};
    ($x | capture("^(?<in>  )?(?<k>[A-Za-z0-9_-]+):(?<v>( .*)?)$")? // refuse("a front matter line is not key: value: \($x[0:80])")) as $c
    | (if $c.in then (if .top == "" then refuse("an indented line has no parent") else .top + "." + $c.k end) else $c.k end) as $id
    | if .v[$id] != null then refuse("the front matter names \($id) twice") else . end
    | .k += [$id] | .v[$id] = ($c.v | ltrimstr(" "))
    | if $c.in then . else .top = (if $c.v == "" then $c.k else "" end) end);

def merge_front($rules; $b; $t; $l):
  ($b | front_parse) as $b | ($t | front_parse) as $t | ($l | front_parse) as $l
  | ($rules.front_cursor // []) as $cur | ($rules.counters // {}) as $cnt | ($rules.percent // {}) as $pct
  | ($rules.added // {}) as $added
  | (any(($rules.cursor_lead // [])[]; . as $k | $l.v[$k] != $b.v[$k])) as $lead
  | (any($cur[]; . as $k | $t.v[$k] != $b.v[$k] and $l.v[$k] != $b.v[$k] and $t.v[$k] != $l.v[$k])) as $moved
  | def int: if (. // "") | test("^[0-9]+$") then tonumber else null end;
    ($t.k + [$l.k[] | select(. as $k | ($t.k | index([$k])) == null)]) as $all
  | (reduce $all[] as $k ({}; . + {($k):
      ($b.v[$k] as $x | $t.v[$k] as $y | $l.v[$k] as $z
       # A counter is derived: the tip's value and what the lane's own files add, never below a side.
       | if ($cnt | has($k)) and ($y | int) != null and ($z | int) != null
           then ([($y | int) + ($added[$k] // 0), ($y | int), ($z | int)] | max | tostring)
         elif ($cur | index([$k])) != null and $moved then (if $lead then $z // $y else $y // $z end)
         elif $y == $x then $z elif $z == $x or $y == $z then $y
         elif $z == null then $y elif $y == null then $z
         elif ($pct | has($k)) then $y
         else refuse("both sides changed \($k) in the front matter") end)})) as $v
  | (reduce ($cnt | to_entries[] | select(.value.most != null)) as $c ($v;
      (.[$c.key] | int) as $x | (.[$c.value.most] | int) as $m
      | if $x != null and $m != null and $x > $m then .[$c.key] = ($m | tostring) else . end)) as $v
  | (reduce ($pct | to_entries[]) as $p ($v;
      (.[$p.value[0]] | int) as $done | (.[$p.value[1]] | int) as $total
      | if .[$p.key] == null or $done == null or ($total // 0) == 0 then .
        else .[$p.key] = (([$done * 100 / $total | round, 100] | min) | tostring) end)) as $v
  # Children stay under their parent, a new key of the lane at the end of its level.
  | ([$all[] | select(contains(".") | not)]) as $top
  | [$top[] as $k | select($v[$k] != null)
      | ($k + ":" + (if $v[$k] == "" then "" else " " + $v[$k] end)),
        ($all[] | select(startswith($k + ".")) as $c | select($v[$c] != null)
          | "  " + ($c | ltrimstr($k + ".")) + ":" + (if $v[$c] == "" then "" else " " + $v[$c] end))]
  | join("\n");

# ---- JSON ------------------------------------------------------------------------------------
def by_id($id): type == "array" and length > 0 and all(.[]; type == "object" and has($id)) and (map(.[$id] | tostring) | length == (unique | length));

def merge_json($id; $b; $t; $l; $path):
  if $t == $b then $l elif $l == $b or $t == $l then $t
  elif ($t | type) == "object" and ($l | type) == "object" then
    (if ($b | type) == "object" then $b else {} end) as $b
    | reduce (($t | keys_unsorted) + [($l | keys_unsorted)[] | select(. as $k | $t | has($k) | not)])[] as $k ({};
        ($b | has($k)) as $hb | ($t | has($k)) as $ht | ($l | has($k)) as $hl
        | if $ht and $hl then .[$k] = merge_json($id; $b[$k]; $t[$k]; $l[$k]; $path + "." + $k)
          elif $hb | not then .[$k] = (if $ht then $t[$k] else $l[$k] end)
          elif (if $ht then $t[$k] else $l[$k] end) == $b[$k] then .
          else refuse("one side removed \($path).\($k), the other changed it") end)
  elif $id != "" and ($t | by_id($id)) and ($l | by_id($id)) and (($b | by_id($id)) or $b == [] or $b == null) then
    def tab: map({key: (.[$id] | tostring), value: .}) | from_entries;
    ($b // [] | tab) as $bm | ($t | tab) as $tm | ($l | tab) as $lm
    | ($t | map(.[$id] | tostring)) + [$l[] | .[$id] | tostring | select(in($tm) | not)]
    | map(. as $k
        | if ($tm | has($k)) and ($lm | has($k)) then merge_json($id; $bm[$k]; $tm[$k]; $lm[$k]; $path + "[" + $k + "]")
          elif $bm | has($k) | not then $tm[$k] // $lm[$k]
          elif ($tm[$k] // $lm[$k]) == $bm[$k] then empty
          else refuse("one side removed \($path)[\($k)], the other changed it") end)
  else refuse("both sides changed \($path)") end;

def merge_json_file($rules; $b; $t; $l):
  ($rules.id // "") as $id
  | reduce ($rules.cursor // [])[] as $k ({b: $b, t: $t, l: $l};
      if (.t | type) == "object" and (.l | type) == "object" and (.l | has($k)) and .t[$k] != .b[$k] and .l[$k] != .b[$k]
      then .t[$k] = .l[$k] | .b[$k] = .l[$k] else . end)
  | merge_json($id; .b; .t; .l; "");

# flat($id): one line per value, for the loss check.
def flat($id):
  def go($p): if type == "object" and length > 0 then to_entries[] | .key as $k | .value | go($p + "." + $k)
    elif by_id($id) then .[] | (.[$id] | tostring) as $k | go($p + "[" + $k + "]")
    elif type == "array" and length > 0 then to_entries[] | .value | go($p + "[]")
    else $p + ": " + tojson end;
  go("");
