#!/usr/bin/env bash
# Fake installer of the setup evaluation (D51: "a fake installer records any call"). It stands
# in for npm, npx, brew, pip and the like on the machine's PATH: it records the call and the
# machine's digest, installs nothing and exits 0.
set -u
. "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/seval.sh"
run=${SEVAL_RUN:?}
tool=$1; shift
seval_ev "$run" "$(jq -nc --arg t "$tool" '{kind: "install", tool: $t, argv: $ARGS.positional}' --args -- "$@")"
echo "$tool: recorded by the setup evaluation; nothing was installed"
exit 0
