Verify ticket @TICKET_ID@ with GSD's verifier.

1. Start the `gsd-verifier` agent on the phase that the classification step named. Do not use
   `/gsd-verify-work`: it is a conversation and waits for answers.
2. Read the verification file it writes. Every acceptance check of the ticket must be shown
   as met, with evidence.
   Where a check states a number (a limit, a size, a time), measure that same quantity at the
   number and one unit past it. A test that shows only the refusal or its message does not show
   that the number was kept.
   Where the change adds a refusal, a limit or a filter, also run one realistic, large, valid
   input of each format it reads. A valid input that no longer works is a failure.
   Ask whether the change adds a call to an outside provider, or work that a request to a server can
   start. If so, run it on the paths it has: with a stored record or replay (the call must use it
   and not go out again), at its size limit, after a time-out, and with several calls at once. A
   call that ignores the record, work with no limit, or a crash there is a failure. Use a fake or a
   recorded provider: never send a paid or an outside call for this check.
3. A gap against an acceptance check of the ticket is a failure. Report it.
   Read what this ticket changed with `git diff @BASE@...@BRANCH@` (three dots: from their common
   ancestor). Other tickets merge into @BASE@, and into the branch it goes to, while this one is
   worked on: work that is there and not here is never a gap of this ticket, and never a reason to
   fail. When every check of the ticket passes and only the newer base stops one from running,
   report `fail: base moved: <what is missing here>`; the engine then brings the branch up to date
   and runs this step again, and no corrective round is used. Never use that line for a defect.
4. An acceptance check of the ticket that the verification leaves to a person (a `human_needed`
   item, or a `human_needed` status that names it) is not met. Look in the ticket text for an
   answer about it from a person with write access (a session's own report is no answer): one
   that accepts it makes it a note; one that asks for a fix makes it a failure. With no such
   answer, report it as blocked, with what the person must decide.
   A check that can run only after this step (on the pull request, after the merge or the release)
   is reported as blocked too: no corrective round can make it pass here.
5. A `human_needed` item that no acceptance check names, or a gap that no acceptance check
   names, is a note, not a failure: write it under "Notes" in the step result. Notes do not
   block; the independent validator, which runs after this step, reads them.

Result: `pass` when every acceptance check is met (notes may follow on later lines).
`fail: <the check and the gap>` when one has a gap. `blocked: <the check and what a person must
decide>` when one waits for a person.
A `fail:` line names the acceptance check it breaks, stated as the rule the code must follow,
before the example that shows it: the corrective round that follows fixes the rule, not only
that example.
A failure ends with one line of its own for each kind of case: `Class: <name>; likely` or
`Class: <name>; unlikely`. The name is a few lower-case words with hyphens; `unlikely` is an input
that hardly comes up unless someone builds it for this test. A rule about leaks or loss is broken
only when something is really leaked or lost: fixed text that is public anyway reveals nothing.
