# Analysing what came back

## What an answer is matched to

By default no written question exists: the plugin wrote **open items** and the interviewer worded the questions live. So an answer is matched to its **item**, not to a sentence.

Two anchors, in this order. The interviewer names the item id aloud in each confirmation and reads the list back at the end, so **match on the stated id first**. Fall back to matching on meaning only where an id is missing, and say in the analysis which items were matched that way, because those are the ones most likely to be wrong.

An item nobody named and nobody discussed is `untouched`. That is what makes the open set countable and the next round buildable.

## Classify every question

Five labels, as a recommendation rather than a closed set. Add one of your own when there is a real reason, and say why you added it.

| Label | When |
|---|---|
| settled | A clear answer you can build from. |
| partial | Answered, but something load-bearing is missing: a number, a condition, an exception, what happens on failure. Name exactly what is missing. |
| untouched | Not asked, or asked and not answered. |
| premise rejected | They denied the question's premise rather than answering inside it. |
| deferred | They put it off on purpose, and said so. |

Two labels carry more than they look like.

**Premise rejected is not a missing answer.** It means the question was broken, and usually the requirement underneath it is broken the same way. In real use these produced the largest decisions in the whole corpus. Never file one as untouched.

**Partial is not a soft settled.** "Yes, that sounds right" said to a recommendation is settled. "Something like that", with no detail, is partial. Be strict about the difference.

## Ratification: did they actually say yes

An interviewer restating something is not the person deciding it. In one real session, four of eight closures were the interviewer saying "so I am recording it as..." followed by "great, recorded" with no word from the person in between.

So every recorded answer carries how it was confirmed:

- **confirmed**: they said yes to the restatement, or their answer itself already said yes or clearly picked an option, so the interviewer rightly asked for no second yes.
- **not ratified**: the interviewer formulated it and moved on without a yes, or they asked for a repeat and never got one.

A `not ratified` item is never treated as settled. It goes into the next package as a short ratification block at the very front: the sentence as recorded, and a yes-or-a-correction. That block is quick, and it comes before the new questions.

## Later beats earlier, inside one resource too

People reverse themselves mid-session, deliberately, out loud. Look for the marks: "ignore what I just said", "do not write that down yet", "actually, no", "that is my final word".

- Record both versions. Mark which is final and which is withdrawn.
- The later one is the requirement. The withdrawn one is kept as a struck line so the change is visible as a change.
- When it is genuinely unclear which came last, that is `partial`, not a guess.

## Decisions that arrive outside any question

The largest decisions often are not answers to anything asked. Somebody starts talking and rewrites a whole model.

Sweep for these separately from the question matching. Anything that reads as a decision, a constraint, a rejection or a rule goes into the analysis as its own item, with the verbatim words, whether or not it maps to a question.

## Every turn of the person is accounted for

The interviewer's notes and the analysis are both summaries, and a summary drops things without saying so. In three real rounds the notes kept almost every statement, but the analysis built from them dropped or thinned 27 of 156, and none of the 27 showed as missing. So the analysis carries a **turns ledger**, built from the turns file (collect step 2):

- One row per `Me` line, by its id: what it is (an answer to item N, a request outside the list, a decision, a fact, a question to the interviewer, filler) and where it goes. Consecutive ids of one thought share a row (`#93-#103`). A long turn that holds several requests gets one row per request.
- Skip the `opening` line, which is the pasted package. A `handed` line is a copy of speech: it gets a row only when its words are not in any `voice` line.
- A question the person asked that the interviewer did not answer is a row of its own, and it goes into the next round.
- **A draft from a decision API, when set.** With `check.match` set, run it first (contract in `<plugin-root>/references/checks/README.md`): it pre-fills the item of each turn. Treat every pre-filled row as a draft. Check it against the turn, and match by hand every row under `check.threshold` and every `off`. Without it, match every row yourself. The result is the same, only the work differs.
- **Count, then write.** Every `Me` id in the turns file appears in the ledger. State it in the analysis: "Turns of the person: N; accounted for: N." Fix a gap before the analysis is written.

## The request travels with its words

A request is filed with the person's **whole turns** for it, copied from the turns file by their ids, not a shortened quote and not a pointer ("full words in the notes" is not enough: whoever does the task may never open the notes). Copy them mechanically, for example `grep -E '^#(335|365) ' <turns file>`. In real rounds every detail that went missing (a post's hooks, a README's diagram, a "Maybe" button) was inside a long turn that was shortened on its way to the task. Speech-recognition errors stay as they are; add a short note where a word is clearly misheard. One task per request, or one task that lists each request with its turns.

## Requests and their state

The analysis ends with the **requests list**: every request of the round (answers that ask for something to be done, requests outside the list, anything to do now), each with the ids of the turns it comes from, where it was filed and its state:

- **started**, naming what shows it: the session, claim or run that took it, observed after the hand-off. Writing "launched" is not evidence.
- **queued**: filed, not started.
- **not filed**, with the reason.

A request the person wanted done now that has not started is said to them at the end of the collect, not left in the file. In one real round three requests to do now were filed and marked as launched, and none had started the next day.

## An optional second reader

When `check.coverage` names a helper under `<plugin-root>/references/checks/` (or the person's own command that follows the contract there), run it after the ledger, over the turns file and the written record: the analysis without its ledger (the ledger quotes every turn, so it would pass everything) plus the texts of the tasks filed. It scores each turn: how likely everything in it is carried. Re-read every turn under `check.threshold` (default 0.7) against the record, and either add what is missing or note why it is carried. The check only points. It never marks anything carried by itself, and nothing is sent anywhere unless the person set it up. Off by default.

## Closures that cascade

One answer often settles other questions that were never asked. Check the whole open set against each new answer, not only the question it was aimed at. Say which question closed which, and on whose words.

The reverse also happens: an answer can break a question's premise, so a question still on the list is now invalid. Mark it rather than asking it again.

## Contradictions

Check each new answer against everything already recorded, including earlier answers in the same resource.

**A contradiction is its own item, never folded into the classification of the answer that caused it.** It carries both statements, the words used, and **when each was said**.

Then one fork, and only one:

- **The person marked one of them final in the session** — "that is my final word", "ignore what I said before", "the later one stands". Record that one as the decision, say plainly that they settled it themselves and quote the words that did it. Do not put a settled thing back to them.
- **Nothing marks either as final.** Do not choose. Put it back to them as a question, showing both statements and when each was said, so they can see what they are choosing between. Recency alone is not a marker of finality: a person can repeat an old position without meaning to overturn a newer one.

When a contradiction turns out to touch something on the rejected list, say so out loud in the analysis. A rejected entry that is now live policy has to be corrected in the context document, or the next interviewer will refuse to discuss the very thing that was just decided.

Where the source material carries speaker labels, treat an unattributable segment as a flag, not a guess. Attributing the interviewer's words to the person fabricates a decision at the highest level of authority the record has.

## Resource trust

Ask once per resource: can everything here be taken as source of truth, or does it need further confirmation? Record the answer with the analysis, permanently.

A resource marked as needing confirmation can narrow a question but cannot settle one. Its answers cap at `partial`.

## Writing it out

- One analysis file per round. **Never rewritten.** The context document points at it.
- Verbatim quotes in the language they were said, always.
- Say plainly what each new answer cancels, and what that cancelled thing used to say.
- Where something is unknown, write that it was not said. Do not fill it in.

A long session produces a large analysis. Work it in parts rather than trying to hold all of it at once, and keep the parts in the resource's own order.

## Why there is no answers file by default

An interviewer told to write its answers into a file wrote nothing, twice, across two full sessions, with explicit instructions both times. The session record was the only thing that survived on both occasions.

So the answers file is off unless the user turns it on. When they do turn it on, it is read together with the session record, never instead of it: the notes are the interviewer's summary, and the record holds the person's own words.
