#!/usr/bin/env python3
"""Decision helper: Gemini Decision 1 (Google's Gemini API, the Decisions API).

  python3 gemini-decision-1.py match <turns.txt> <items.tsv>
  python3 gemini-decision-1.py coverage <turns.txt> <record-file> [<record-file> ...]

Contract and modes: README.md next to this file. Key: $GEMINI_API_KEY, else the file
named by $GEMINI_API_KEY_FILE; no key, nothing is sent (exit 3). Free tier: 50,000 input
tokens a minute, so questions go in batches a minute apart; a 429 waits and retries.
Data leaves the machine: on the free tier Google may use it to improve its products.

Measured on three real rounds (losses and items labelled by a full collect):
  match     26 of 29 turns of one round matched to the same item as the full collect;
            at confidence 0.7, 25 turns with 2 errors (both off-list turns).
  coverage  at 0.7 caught 5 of 5 lost turns while flagging 20 of 31, and 8 of 10 while
            flagging 53 of 66: a weak pointer.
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
    url="https://generativelanguage.googleapis.com/v1beta/decisions",
    key_env="GEMINI_API_KEY", key_file_env="GEMINI_API_KEY_FILE",
    auth=lambda k: {"x-goog-api-key": k},
    body=lambda text, qs: {"model": "gemini-decision-1", "input": text, "questions": qs},
    budget=80000, pause=61)

if __name__ == "__main__":
    sys.exit(api.main(PROVIDER, sys.argv))
