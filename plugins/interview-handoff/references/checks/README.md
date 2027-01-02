# Decision helpers (optional)

A decision API answers closed questions (yes/no, a choice) about an input and writes no text. There are many on the market. `collect` can use one for two jobs. **Both are off by default, and the plugin works fully without them**: they only give the language model a draft or a pointer, never a decision.

| Job | Config key | What it gives collect |
|---|---|---|
| match | `check.match` | A draft of the turns ledger: for each turn of the person, the item it answers, `off` (outside the list) or `none` (filler), with a confidence. |
| coverage | `check.coverage` | A score per turn: how likely everything in it is carried by the written record. |

## The contract

Any helper, shipped here or the person's own command, follows it:

```
<helper> match    <turns.txt> <items.tsv>
<helper> coverage <turns.txt> <record-file> [<record-file> ...]
```

- `turns.txt` is the turns file from `references/records/` (`#<id> <time> <Me|AI> <kind>: <text>`). The opening paste is never asked about. A `handed` copy is asked about only when its words were not spoken.
- `items.tsv` has one item of the package per line: `<item id> TAB <short title>`. collect writes it from the package before the call.
- Output of `match`, one line per turn of the person: `#<id> TAB <item id | off | none> TAB <confidence 0.00-1.00>`.
- Output of `coverage`, one line per turn, lowest first: `<score> TAB #<id> TAB <the lowest-scoring sentence>`.
- Exit codes: 0 ok, 2 usage, 3 no key (nothing was sent), 4 the API refused.
- A helper sends data out of the machine only when its key is set, and says in its own file where the data goes.

## Shipped helpers

- `gemini-decision-2.py`: Google's Decisions API, the newer model (15.12.2026). Free tier, key in `GEMINI_API_KEY`. Re-tune `check.threshold`: its values span 0 to 1.
- `gemini-decision-1.py`: Google's Decisions API, the first model. Free tier, key in `GEMINI_API_KEY`.
- `typesafe-jev.py`: TypeSafe Jev. Paid, key in `TYPESAFE_API_KEY`.

Both use `decision_api.py`, which holds the shared code and names no provider. To add another decision API, copy one wrapper and change its URL, key variables and request body. Or set the config key to your own command that follows the contract above.

## Measured on three real rounds

| Helper | match: turns matched as the full collect | at confidence 0.7 | coverage |
|---|---|---|---|
| Gemini Decision 1 | 26 of 29 | 25 turns, 2 wrong | weak: at 0.7 flags most turns |
| Jev | 27 of 29 | 22 turns, 0 wrong | very weak: flags almost every turn |

The cost they save is small. The record filters already cut a 1-2.6 MB session record to 35-124 KB without any model. match saves part of the matching work, not the reading: collect still reads every turn and copies whole turns into the tasks.
