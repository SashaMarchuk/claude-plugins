# interview-handoff

Prepares an interview that somebody else runs, then collects the result back.

You do not want to be interviewed inside a coding session. You want to be interviewed by voice, elsewhere, and then have the answers collected and merged. That is the split this plugin makes.

```
you ──grill──> plugin ──package──> a separate interviewer ──session──> you
                  ^                                                     │
                  └──────────────── the result ─────────────────────────┘
```

The plugin never conducts the interview. It prepares and it analyses.

## Commands

| Command | What it does |
|---|---|
| `/interview-handoff:run [topic]` | Grills you until the design tree is exhausted, then writes the package: the questions, a short context document, and a prompt. |
| `/interview-handoff:collect [path]` | Reads what the interview produced, matches answers to questions, classifies them, flags contradictions, offers the next round. |
| `/interview-handoff:config` | Sets where results come from, where output lands, and which language each artifact uses. |

## What it writes

Three files, always separate. The questions drive the session. The context document lets the interviewer explain a question that did not land, and stops it proposing things you already rejected. The prompt is what you paste.

Every question has its own section in the context document, with the exact files, commands or links that hold the details, and the prompt carries a block of standing rules (yours from the config, or sensible defaults). Before you get the package, two checks run: a script confirms that every named file exists, and a fresh reader plays you and lists each "which one, whose, who" that the text leaves open. What can be found is found and written in, so you are asked only what you alone know.

A fourth file for answers is added only if you turn it on. It is off because interviewers told to write into one have, in practice, written nothing.

## Rounds

Run it again on the same topic and nothing is overwritten. It shows what is settled and what is open, and builds the next package from the open part only. Each round's analysis is written once and never rewritten; the context document points at them rather than absorbing them, so the words you actually said stay recoverable.

## The resource

Whatever holds the result of an interview. A session record, a file the interviewer wrote into, a requirements document you happen to have, or something you paste. None is more legitimate than the others, and a resource that has nothing to do with the questions can still be worth processing: whatever it already answers is dropped from the open set, and the round you were going to run is offered without it.

Noisy voice records are compressed before analysis, with your say-so, losslessly, and the original is always kept whole.

**Your words are taken from the record, not from anyone's notes.** When a session record exists, `collect` reads it even if the interviewer also wrote an answers file. Your turns are pulled out verbatim into a turns file (filters for Codex rollouts and Claude Code sessions ship in `references/records/`), every turn gets a row in the analysis with a stated count, each request is filed with your own words, and the analysis ends with every request and its state: started, queued or not filed. In three real rounds the notes-only analysis lost or thinned 27 of 156 statements without showing it; the ledger makes such a gap countable.

**Optional decision helpers.** Any decision API (one that answers yes/no or a choice about a text) can help `collect`: `check.match` drafts which item each of your turns answers, and `check.coverage` points at turns the written record may have missed. Gemini Decision 1 (free tier) and Jev (TypeSafe) ship, or plug in your own command by the contract in `references/checks/README.md`. Both are off by default, and the plugin works fully without them: turning one on sends the interview to that provider.

## Configuration

Nothing is required. With no configuration at all it asks what it needs and writes the answers down. Three settings are shared with your other plugins, because they are useful beyond this one: the language to talk to you in, where your session records live, and how you like to be questioned. Everything else stays in this plugin's own file. See `references/config.md`.

## How you are questioned

The grill runs on an **interview method**, and the method is yours to choose. Any method installed in your environment can answer for it, whichever way you installed it — it is found by **name**, not by the place a particular install happens to put it. One obvious method and it is simply used, named out loud along with the copy that was read, and you are offered the chance to settle it so the question does not come back. Several, or none, and you are asked, with your installed methods shown next to the ones the plugin knows of. You can always name a method of your own instead.

Nothing is copied: the method is read fresh on every run, so an update to it takes effect immediately. If nothing is available at all, the plugin uses the small method it ships and says so. It never depends on a method it did not ship.

## Requirements formats

If your project keeps its requirements in a structured format, `collect` can also carry your **confirmed** decisions into it, next to the analysis, never instead of it. OpenSpec is supported: confirmed behaviour becomes delta specs in the change you link to the topic, technical choices go to its design notes, and `run` can start a round from that change. Every write is shown to you first and made only on your yes, nothing unconfirmed is written, and the project's main specs, archive and task list are never touched. This is off by default (`requirements.format` is `none`): nothing is detected, asked or written, which suits interviews that produce no requirements. Turn it on by naming a template (OpenSpec ships) or `custom` with your own instruction. If the project does not have the chosen format, you are asked before it is used there. See `references/formats/`.

## Where the rules live

- `references/interviewer-prompt.md` — how questions are written, and every rule the generated prompt must carry.
- `references/reader-check.md` — the fresh reader who plays you before the hand-over.
- `references/analysis.md` — classification, ratification, contradictions, and reversals.
- `references/config.md` — every key, and which file it is written to.
- `references/formats/` — one file per requirements format, with what is eligible and where it goes.
- `openspec/specs/interview-handoff/` (repository root) — the requirements this plugin is built to, IDs `IH-NNN`.
