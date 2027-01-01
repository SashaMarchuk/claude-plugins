#!/usr/bin/env python3
"""check-package.py <project folder> <context file> <question file>...

Checks this round's files before the hand-over. Every item (a heading "## <id>. <title>", the id holds a digit) has a
section "## <id>." in the context, that section ends with a "Sources:" list, and every file named there exists.
A source is one list line: "- file: <path>", "- command: <command>", "- link: <URL>" or "- none: <why>". A path is
relative to the project folder; ":<line>" or "#<anchor>" may follow it. Commands and links are counted, never run or
opened. Prints one line per problem. Exit 0: nothing wrong. 1: problems. 2: wrong use.
"""
import os
import re
import sys

ITEM = re.compile(r"^##\s+(\S*\d\S*?)[.:)](?:\s|$)")
LOOSE = re.compile(r"^\s*[#*]*\s*[^\W\d_]{1,4}-?\d+\w?[.:)]\**\s")  # looks like an item, is no heading "## <id>."
SOURCE = re.compile(r"^\s*[-*]\s+(file|command|link|none):\s*(.*?)\s*$", re.I)


def sections(path):
    """[(id, or None for another heading; heading; lines)] for every "#" and "##" heading outside a code block."""
    found, fenced = [(None, "", [])], False
    with open(path, encoding="utf-8") as h:
        for line in h:
            if re.match(r"^\s*(```|~~~)[^`~]*$", line):
                fenced = not fenced
            elif not fenced and re.match(r"^#{1,2}\s", line):
                m = ITEM.match(line)
                found.append((m.group(1) if m else None, line.strip(), []))
                continue
            if not fenced:
                found[-1][2].append(line)
    return found


def sources(lines):
    """(the sources after "Sources:", the lines there that are none); None when there is no such line."""
    for n, line in enumerate(lines):
        if re.match(r"^\W*sources\W*$", line, re.I):
            rest = [entry for entry in lines[n + 1:] if entry.strip()]
            matches = [(SOURCE.match(entry), entry.strip()) for entry in rest]
            return [(m.group(1).lower(), m.group(2)) for m, _ in matches if m], [e for m, e in matches if not m]
    return None


def exists(path, root):
    bare = path.strip("`")
    cut = re.sub(r"(#[^/]*|:\d+(-\d+)?)$", "", bare).strip("`")
    return any(p and os.path.isfile(os.path.join(root, os.path.expanduser(p))) for p in (path, bare, cut))


def main(argv):
    if len(argv) < 4 or not os.path.isdir(argv[1]) or not all(os.path.isfile(f) for f in argv[2:]):
        print(__doc__, file=sys.stderr)
        return 2
    root, context, questions = argv[1], argv[2], argv[3:]
    problems, ids, counts = [], [], {"file": 0, "command": 0, "link": 0, "none": 0}
    for f in questions:
        for i, heading, lines in sections(f):
            if i:
                ids.append(i)
            bad = [heading] if not i and (heading.startswith("##") or LOOSE.match(heading + " ")) else []
            problems += [f"{os.path.basename(f)}: not an item heading '## <id>. <title>': {line}"
                         for line in bad + [x.strip() for x in lines if LOOSE.match(x)]]
    if not ids:
        problems.append("no item in the question files")
    explained = [(i, lines) for i, _, lines in sections(context) if i]
    for name, seen in (("question files", ids), ("context", [i for i, _ in explained])):
        problems += [f"{i}: this id stands more than once in the {name}" for i in dict.fromkeys(seen) if seen.count(i) > 1]
    for i in dict.fromkeys(ids):
        if i not in dict(explained):
            problems.append(f"{i}: no section in the context")
        for lines in [lines for k, lines in explained if k == i]:
            named, strange = sources(lines) or ([], [])
            if not named:
                problems.append(f"{i}: no Sources list in its context section")
            problems += [f"{i}: not a source line: {entry}" for entry in strange]
            for kind, value in named:
                counts[kind] += 1
                if not value:
                    problems.append(f"{i}: an empty '{kind}' source")
                elif kind == "file" and not exists(value, root):
                    problems.append(f"{i}: no such file: {value}")
    for p in problems:
        print(p)
    print(f"{len(ids)} items; {counts['file']} files checked; not checked: {counts['command']} commands, "
          f"{counts['link']} links; {counts['none']} without a source; {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
