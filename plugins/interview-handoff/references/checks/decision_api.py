"""Shared code for the optional decision-API helpers in this folder.

A decision API answers closed questions (yes/no, a choice) about an input and writes no
text. collect can use one for two optional jobs, each off by default:

  match     pre-fill the turns ledger: for every turn of the person, which item of the
            package it answers ("off" for something outside the list, "none" for filler).
  coverage  point at turns the written record may have missed.

Neither decides anything: collect checks every pre-filled row and re-reads every flagged
turn. The contract every helper follows (the person's own command can follow it too) is
in README.md next to this file. Each provider file is a thin wrapper that names its API;
this module holds no provider name. Standard library only.
"""
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request

TURN = re.compile(r"#(\d+) \S* (Me|AI) ([a-z_]+): (.*)")
COVER = ("The input is the written record of an interview. Is this sentence that the "
         "interviewed person said carried by the record: every request, decision and "
         "concrete detail in it (names, numbers, examples, conditions)? A question to the "
         "interviewer that was answered, or pure filler, counts as carried. Sentence: «%s»")
MATCH = ("The input is an interview transcript, one turn per line: #id time speaker kind: "
         "text (Me = the interviewed person, AI = the interviewer). Which item of the list "
         "does the person's turn #%s answer or talk about?")


def words(s):
    return " ".join(re.findall(r"\w+", s.lower()))


def read_turns(path):
    return [m for m in (TURN.match(l) for l in open(path, encoding="utf-8")) if m]


def person_turns(lines):
    """The person's turns that carry answers: no opening paste, and a handed copy only
    when its words were not spoken."""
    spoken = words(" ".join(m.group(4) for m in lines
                            if m.group(2) == "Me" and m.group(3) not in ("opening", "handed")))
    return [m for m in lines if m.group(2) == "Me" and m.group(3) != "opening"
            and not (m.group(3) == "handed" and words(m.group(4)) in spoken)]


def sentences(turns_path):
    out = []
    for m in person_turns(read_turns(turns_path)):
        # every sentence with a word in it: a short one ("No tracking.") can be a whole decision
        parts = [s.strip() for s in re.split(r"(?<=[.?!…])\s+", m.group(4))]
        out += [(m.group(1), i, s) for i, s in enumerate(p for p in parts if re.search(r"\w", p))]
    return out


def read_items(path):
    """items.tsv: one item per line, <id> TAB <short title>. Ids are kept as written
    (Cyrillic ids such as «А1» and «Б1» stay distinct); the API sees index keys only."""
    items = {}
    for line in open(path, encoding="utf-8"):
        if "\t" in line and line.strip():
            k, v = line.rstrip("\n").split("\t", 1)
            if k.strip():
                items[k.strip()] = v.strip()
    return items


class Provider:
    """What a wrapper fills in: how to reach its API and shape a request."""
    def __init__(self, url, key_env, key_file_env, auth, body, budget, pause):
        self.url, self.key_env, self.key_file_env = url, key_env, key_file_env
        self.auth, self.body, self.budget, self.pause = auth, body, budget, pause

    def key(self):
        k = os.environ.get(self.key_env, "").strip()
        f = os.environ.get(self.key_file_env)
        if not k and f and os.path.isfile(f):
            k = open(f, encoding="utf-8").read().strip()
        return k

    def ask(self, key, text, questions):
        data = json.dumps(self.body(text, questions)).encode()
        for attempt in range(4):
            req = urllib.request.Request(self.url, data=data, headers={
                **self.auth(key), "Content-Type": "application/json"})
            try:
                with urllib.request.urlopen(req, timeout=180) as r:
                    return json.load(r)["answers"]
            except urllib.error.HTTPError as e:
                if e.code == 429 and attempt < 3:
                    time.sleep(61)
                    continue
                sys.stderr.write("API answered %d: %s\n" % (e.code, e.read()[:500].decode("utf-8", "replace")))
                sys.exit(4)

    def batched(self, key, text, questions):
        """Questions in batches that keep each request under the provider's size budget."""
        room = self.budget - len(text)
        if room < 4000:
            sys.stderr.write("the input is too long for one request of this provider\n")
            sys.exit(2)
        out, batch, size = {}, {}, 0
        for q, spec in questions.items():
            n = len(json.dumps(spec, ensure_ascii=False))
            if batch and size + n > room:
                out.update(self.ask(key, text, batch))
                time.sleep(self.pause)
                batch, size = {}, 0
            batch[q] = spec
            size += n
        if batch:
            out.update(self.ask(key, text, batch))
        return out


def coverage(p, key, turns_path, records):
    record = "".join(open(r, encoding="utf-8").read() for r in records)
    qs = sentences(turns_path)
    ans = p.batched(key, record, {"t%s_%d" % (t, i): {"type": "noul", "instructions": COVER % s}
                                  for t, i, s in qs})
    low = {}
    for t, i, s in qs:
        v = ans["t%s_%d" % (t, i)]["noul"]
        if t not in low or v < low[t][0]:
            low[t] = (v, s)
    for t, (v, s) in sorted(low.items(), key=lambda x: x[1][0]):
        print("%.2f\t#%s\t%s" % (v, t, s[:120]))


def match_input(turns_path):
    """The text a match request sends, and the turn ids it asks about."""
    lines = read_turns(turns_path)
    kept = person_turns(lines)
    keep = {id(m) for m in kept}
    # the interviewer's lines and the person's turns that are asked about, handed text included
    return ("\n".join(m.group(0) for m in lines if m.group(2) == "AI" or id(m) in keep),
            [m.group(1) for m in kept])


def match_windows(turns_path, limit):
    """match_input cut into windows of whole lines, each at most limit characters (a
    single longer line is a window of its own); each window asks only about its own turns.
    A window after the first also carries the lines just before it, up to a quarter of the
    limit and at least one line, so an answer cut off from its question still has it."""
    text, ids = match_input(turns_path)
    asked = set(ids)
    lines = text.split("\n")
    wins, start = [], 0
    while start < len(lines):
        ctx, size = start, 0
        while ctx > 0 and (ctx == start or size + len(lines[ctx - 1]) + 1 <= limit // 4):
            ctx -= 1
            size += len(lines[ctx]) + 1
        end = start
        while end < len(lines) and (end == start or size + len(lines[end]) + 1 <= limit):
            size += len(lines[end]) + 1
            end += 1
        own = [m.group(1) for m in (TURN.match(l) for l in lines[start:end])
               if m and m.group(1) in asked]
        if own:
            wins.append(("\n".join(lines[ctx:end]), own))
        start = end
    return wins


def match(p, key, turns_path, items_path):
    items = read_items(items_path)
    keys = {"i%d" % n: k for n, k in enumerate(items)}
    crit = {c: "item %s: %s" % (k, items[k]) for c, k in keys.items()}
    crit["off"] = "something outside the list: a new request, decision or remark"
    crit["none"] = "filler or a procedural remark (next question, wait, repeat that)"
    # a long round goes in windows, so it never exceeds one request of the provider
    for n, (transcript, ids) in enumerate(match_windows(turns_path, p.budget // 5)):
        if n:
            time.sleep(p.pause)
        ans = p.batched(key, transcript, {"t" + i: {"type": "choice", "instructions": MATCH % i,
                                                    "criteria": crit} for i in ids})
        for i in ids:
            a = ans["t" + i]
            c = a.get("choice", "")
            conf = a.get("confidence")
            if conf is None:
                conf = (a.get("probabilities") or {}).get(c, 0)
            print("#%s\t%s\t%.2f" % (i, keys.get(c, c), conf), flush=True)


USAGE = """usage:
  <helper> match <turns.txt> <items.tsv>
  <helper> coverage <turns.txt> <record-file> [<record-file> ...]"""


def main(p, argv):
    if len(argv) < 4 or argv[1] not in ("match", "coverage"):
        sys.stderr.write(USAGE + "\n")
        return 2
    key = p.key()
    if not key:
        sys.stderr.write("no key: set %s or %s; nothing sent\n" % (p.key_env, p.key_file_env))
        return 3
    if argv[1] == "match":
        match(p, key, argv[2], argv[3])
    else:
        coverage(p, key, argv[2], argv[3:])
    return 0
