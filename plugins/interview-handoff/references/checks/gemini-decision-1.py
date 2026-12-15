#!/usr/bin/env python3
"""Optional coverage check with Gemini Decision 1 (Google's Gemini API, the Decisions API).

  python3 gemini-decision-1.py <turns.txt> <record-file> [<record-file> ...]

Asks one yes/no question per sentence the person said ("Me" lines of a turns file made
by a filter under references/records/; the opening paste is skipped, and a handed copy
only when its words are already in the spoken lines):
is this sentence carried by the written record (the analysis plus the texts of the tasks
it filed)? The model writes no text; it returns a probability per question. A turn's
score is its lowest sentence. Output, one line per turn, lowest first:
  <p 0.00-1.00> TAB #<id> TAB <the sentence that scored lowest, first 120 characters>
Turns below the threshold (check.threshold, default 0.7) are the ones to re-read. The
check only points; it never marks anything as carried.

Calibration on real rounds, against losses labelled by hand: at 0.7 it caught 5 of 5
lost turns in one round while flagging 20 of 31 turns, and 8 of 10 in another while
flagging 53 of 66. It narrows the reading only a little and misses some losses; the turns
ledger (references/analysis.md) is the real guard. One question per whole turn did worse.

Key: $GEMINI_API_KEY, else the file named by $GEMINI_API_KEY_FILE. No key: exit 3 and
nothing is sent. The key is never printed. Data leaves the machine: the turns and the
record go to Google; on the free tier Google may use them to improve its products.
Free tier: 50,000 input tokens a minute, so questions go in batches a minute apart, and
a 429 waits a minute and tries again. Standard library only.
Exit: 0 ok, 2 usage, 3 no key, 4 the API refused (its answer on standard error).
"""
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request

URL = "https://generativelanguage.googleapis.com/v1beta/decisions"
ASK = ("The input is the written record of an interview. Is this sentence that the "
       "interviewed person said carried by the record: every request, decision and "
       "concrete detail in it (names, numbers, examples, conditions)? A question to the "
       "interviewer that was answered, or pure filler, counts as carried. Sentence: «%s»")
BUDGET = 80000  # characters per request (about 40,000 tokens), under the 50,000 a minute


def key():
    k = os.environ.get("GEMINI_API_KEY", "").strip()
    f = os.environ.get("GEMINI_API_KEY_FILE")
    if not k and f and os.path.isfile(f):
        k = open(f, encoding="utf-8").read().strip()
    return k


def words(s):
    return " ".join(re.findall(r"\w+", s.lower()))


def sentences(turns_path):
    lines = [m for m in (re.match(r"#(\d+) \S* Me ([a-z_]+): (.*)", l)
                         for l in open(turns_path, encoding="utf-8")) if m]
    spoken = words(" ".join(m.group(3) for m in lines if m.group(2) not in ("opening", "handed")))
    out = []
    for m in lines:
        # a handed line is a copy of speech; it is checked only when its words are not spoken
        if m.group(2) == "opening" or (m.group(2) == "handed" and words(m.group(3)) in spoken):
            continue
        # every sentence with a word in it: a short one ("No tracking.") can be a whole decision
        parts = [s.strip() for s in re.split(r"(?<=[.?!…])\s+", m.group(3))]
        out += [(m.group(1), i, s) for i, s in enumerate(p for p in parts if re.search(r"\w", p))]
    return out


def ask(k, record, batch):
    body = {"model": "gemini-decision-1", "input": record,
            "questions": {"t%s_%d" % (t, i): {"type": "noul", "instructions": ASK % s}
                          for t, i, s in batch}}
    data = json.dumps(body).encode()
    for attempt in range(4):
        req = urllib.request.Request(URL, data=data, headers={
            "x-goog-api-key": k, "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                return {q: a["noul"] for q, a in json.load(r)["answers"].items()}
        except urllib.error.HTTPError as e:
            if e.code == 429 and attempt < 3:
                time.sleep(61)
                continue
            sys.stderr.write("API answered %d: %s\n" % (e.code, e.read()[:500].decode("utf-8", "replace")))
            sys.exit(4)


def main(argv):
    if len(argv) < 3:
        sys.stderr.write(__doc__.split("\n\n")[1] + "\n")
        return 2
    k = key()
    if not k:
        sys.stderr.write("no key: set GEMINI_API_KEY or GEMINI_API_KEY_FILE; nothing sent\n")
        return 3
    record = "".join(open(p, encoding="utf-8").read() for p in argv[2:])
    room = BUDGET - len(record)
    if room < 4000:
        sys.stderr.write("the record is too long for one free-tier request; check a shorter record\n")
        return 2
    qs = sentences(argv[1])
    p, batch, size = {}, [], 0
    for q in qs:
        n = len(ASK % q[2])
        if batch and size + n > room:
            p.update(ask(k, record, batch))
            time.sleep(61)
            batch, size = [], 0
        batch.append(q)
        size += n
    if batch:
        p.update(ask(k, record, batch))
    low = {}
    for t, i, s in qs:
        v = p["t%s_%d" % (t, i)]
        if t not in low or v < low[t][0]:
            low[t] = (v, s)
    for t, (v, s) in sorted(low.items(), key=lambda x: x[1][0]):
        print("%.2f\t#%s\t%s" % (v, t, s[:120]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
