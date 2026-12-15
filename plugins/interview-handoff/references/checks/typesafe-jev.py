#!/usr/bin/env python3
"""Decision helper: Jev (TypeSafe System One), a paid decision API.

  python3 typesafe-jev.py match <turns.txt> <items.tsv>
  python3 typesafe-jev.py coverage <turns.txt> <record-file> [<record-file> ...]

Contract and modes: README.md next to this file. Key: $TYPESAFE_API_KEY, else the file
named by $TYPESAFE_API_KEY_FILE; no key, nothing is sent (exit 3). Paid per input token.
Data leaves the machine to TypeSafe.

Measured on real rounds:
  match     27 of 29 turns of one round matched to the same item as the full collect;
            at confidence 0.7, 22 turns with no error.
  coverage  flagged 21 of 31 turns even at 0.3, so it marks almost everything as missing.
"""
import importlib.util
import os
import sys

sys.dont_write_bytecode = True  # no cache files next to the plugin
_spec = importlib.util.spec_from_file_location(
    "decision_api", os.path.join(os.path.dirname(os.path.abspath(__file__)), "decision_api.py"))
api = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(api)

PROVIDER = api.Provider(
    url="https://api.typesafe.ai/v1/systemone",
    key_env="TYPESAFE_API_KEY", key_file_env="TYPESAFE_API_KEY_FILE",
    auth=lambda k: {"Authorization": "Bearer " + k},
    body=lambda text, qs: {"model": "jev-latest", "state": {"input": text}, "questions": qs},
    budget=60000, pause=1)

if __name__ == "__main__":
    sys.exit(api.main(PROVIDER, sys.argv))
