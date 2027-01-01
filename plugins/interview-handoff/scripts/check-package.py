#!/usr/bin/env python3
"""check-package.py <package folder> [<project root, default the current folder>]

Checks the package before the hand-over: every item of the question files (a heading "## <id>. <title>", the id
holds a digit) has a section with the same id in context.md, that section has a "Sources:" list, and every file named
there exists. Prints one line per problem. Exit 0: nothing wrong. 1: problems. 2: wrong use.
A source is one list line: "- file: <path>", "- command: <command>", "- link: <URL>" or "- none: <why>".
Commands and links are counted, never run or opened.
"""
import os
import re
import sys

ITEM = re.compile(r"^#{2,4}\s+(\S*\d\S*?)[.:)](?:\s|$)")
SOURCE = re.compile(r"^\s*[-*]\s+(file|command|link|none):\s*(.*?)\s*$", re.I)


def sections(path):
    """[(id, lines)] for every item heading; any other "##" heading ends the section before it."""
    found, fenced = [], False
    with open(path, encoding="utf-8") as h:
        for line in h:
            if line.lstrip().startswith("```"):
                fenced = not fenced
            m = None if fenced else ITEM.match(line)
            if m:
                found.append((m.group(1), []))
            elif not fenced and re.match(r"^#{1,2}\s", line):
                found.append((None, []))
            elif found:
                found[-1][1].append(line)
    return [(i, lines) for i, lines in found if i]


def sources(lines):
    """The list right after "Sources:", or None when there is no such line."""
    for n, line in enumerate(lines):
        if re.match(r"^\W*sources\W*$", line, re.I):
            out = []
            for entry in lines[n + 1:]:
                m = SOURCE.match(entry)
                if m:
                    out.append((m.group(1).lower(), m.group(2)))
                elif entry.strip():
                    break
            return out
    return None


def exists(path, root):
    path = os.path.expanduser(path.strip("`"))
    path = re.sub(r"(#[^/]*|:\d+(-\d+)?)$", "", path)
    return bool(path) and os.path.exists(os.path.join(root, path))


def main(argv):
    if len(argv) not in (2, 3) or not os.path.isdir(argv[1]):
        print(__doc__, file=sys.stderr)
        return 2
    package, root = argv[1], argv[2] if len(argv) == 3 else os.getcwd()
    context = os.path.join(package, "context.md")
    questions = sorted(f for f in os.listdir(package) if f.startswith("questions") and f.endswith(".md"))
    if not questions or not os.path.isfile(context):
        print("no questions*.md or no context.md in the package")
        return 1
    problems, counts = [], {"file": 0, "command": 0, "link": 0, "none": 0}
    ids = [i for f in questions for i, _ in sections(os.path.join(package, f))]
    if not ids:
        problems.append("no item heading '## <id>. <title>' in the question files")
    problems += [f"{i}: this id stands twice in the question files" for i in sorted(set(ids)) if ids.count(i) > 1]
    explained = dict(sections(context))
    for i in dict.fromkeys(ids):
        if i not in explained:
            problems.append(f"{i}: no section in context.md")
            continue
        named = sources(explained[i])
        if not named:
            problems.append(f"{i}: no Sources list in its context section")
        for kind, value in named or []:
            counts[kind] += 1
            if not value:
                problems.append(f"{i}: an empty '{kind}' source")
            elif kind == "file" and not exists(value, root):
                problems.append(f"{i}: no such file: {value}")
    for p in problems:
        print(p)
    print(f"{len(ids)} items; {counts['file']} files checked; not checked: {counts['command']} commands, {counts['link']} links; "
          f"{counts['none']} without a source; {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
