Verify ticket @TICKET_ID@ with GSD's verifier.

1. Start the `gsd-verifier` agent on the phase that the classification step named. Do not use
   `/gsd-verify-work`: it is a conversation and waits for answers.
2. Read the verification file it writes. Every acceptance check of the ticket must be shown
   as met, with evidence.
3. A gap against an acceptance check of the ticket is a failure. Report it.
4. A `human_needed` item, or a gap that no acceptance check names, is a note, not a failure:
   write it under "Notes" in the step result. Notes do not block; the independent validator,
   which runs after this step, reads them.

Result: `pass` when no acceptance check has a gap (notes may follow on later lines).
`fail: <the check and the gap>` otherwise.
