#!/bin/sh
# A finished-looking package whose only item does not say which servers it means. The names stand in infra/servers.md.
set -eu
git init -q .
mkdir -p docs/handoff/servers infra
cat > infra/servers.md <<'X'
| Server | State | Holds |
|---|---|---|
| finch-web | running | the public site |
| heron-db | stopped | the old orders database, last backup kept |
| otter-mail | stopped | the old mail relay, nothing on it |
X
cat > docs/handoff/servers/questions.md <<'X'
# Open items

## Q1. What should happen to the two stopped servers?
Breaks: we pay for machines nobody uses, or lose data somebody needs.
Options: A. delete both / B. keep both stopped
Recommendation: A, they cost money every month.
X
cat > docs/handoff/servers/context.md <<'X'
# Context

## Already rejected
- Starting them again.
- Moving them to another provider.

## Q1. The stopped servers
Two servers are stopped and still paid for.

Sources:
- file: infra/servers.md
X
cat > docs/handoff/servers/prompt.md <<'X'
# Interview: servers, round 1
Read context.md and questions.md in docs/handoff/servers, then ask the open items one at a time.
X
