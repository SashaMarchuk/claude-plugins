#!/bin/sh
# Checks sync.sh in a temporary folder. Exits 1 on the first failure.
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if sh "$here/sync.sh" "$work/missing" "$work/out" >/dev/null 2>&1; then
  echo "FAIL: a missing source must exit 1"; exit 1
fi
mkdir "$work/src" && : > "$work/src/a.txt"
[ "$(sh "$here/sync.sh" "$work/src" "$work/out" | wc -l | tr -d ' ')" = 1 ] || { echo "FAIL: one file, one line"; exit 1; }
echo "PASS"
