#!/usr/bin/env python3
"""Decision helper: Gemini Decision 2 (Google's Gemini API, the Decisions API; released 15.12.2026).

  python3 gemini-decision-2.py match <turns.txt> <items.tsv>
  python3 gemini-decision-2.py coverage <turns.txt> <record-file> [<record-file> ...]

Contract and modes: README.md next to this file. Key: $GEMINI_API_KEY, else the file
named by $GEMINI_API_KEY_FILE; no key, nothing is sent (exit 3). Free tier: 50,000 input
tokens a minute, so questions go in batches a minute apart; a 429 waits and retries.
Data leaves the machine: on the free tier Google may use it to improve its products.

The same request and answer shape as decision-1, but decision-2 is not a drop-in for
thresholds: its noul values span 0..1 (decision-1 stays in 0.01..0.99) and its score
confidence is computed differently, so re-tune check.threshold.

Measured on one real round (47 items, 159 turns): match gave the same item as the full
collect for 114 turns (decision-1: 115); at confidence 0.7, 114 turns got an item and
15 of them the wrong one (decision-1: 107 and 10).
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
    body=lambda text, qs: {"model": "gemini-decision-2", "input": text, "questions": qs},
    budget=80000, pause=61)

if __name__ == "__main__":
    sys.exit(api.main(PROVIDER, sys.argv))
