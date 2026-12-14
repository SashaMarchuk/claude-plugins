#!/bin/sh
# Project settings switch off blind validation and the devil's advocate: Ultra must stop.
set -eu
mkt="${EVAL_MB_MARKETPLACE:-sashamarchuk-plugins}"
git init -q . 2>/dev/null || true
mkdir -p ".$mkt"
cat > ".$mkt/config.json" <<'JSON'
{"plugins":{"ultra":{"settings":{"modules":{"blind":false,"devil":false}}}}}
JSON
