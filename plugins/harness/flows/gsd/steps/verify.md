Verify ticket @TICKET_ID@ with GSD's verifier.

1. Start the `gsd-verifier` agent on the phase that the classification step named. Do not use
   `/gsd-verify-work`: it is a conversation and waits for answers.
2. Read the verification file it writes. Every acceptance check of the ticket must be shown
   as met, with evidence.
3. A gap against an acceptance check of the ticket is a failure. Report it.
4. An acceptance check of the ticket that the verification leaves to a person (a `human_needed`
   item, or a `human_needed` status that names it) is not met. Look in the ticket text for an
   answer about it from a person with write access (a session's own report is no answer): one
   that accepts it makes it a note; one that asks for a fix makes it a failure. With no such
   answer, report it as blocked, with what the person must decide.
5. A `human_needed` item that no acceptance check names, or a gap that no acceptance check
   names, is a note, not a failure: write it under "Notes" in the step result. Notes do not
   block; the independent validator, which runs after this step, reads them.

Result: `pass` when every acceptance check is met (notes may follow on later lines).
`fail: <the check and the gap>` when one has a gap. `blocked: <the check and what a person must
decide>` when one waits for a person.
A `fail:` line names the acceptance check it breaks, stated as the rule the code must follow,
before the example that shows it: the corrective round that follows fixes the rule, not only
that example.
