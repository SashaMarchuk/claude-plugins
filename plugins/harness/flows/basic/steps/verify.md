Prove that ticket @TICKET_ID@ does what it asks, on the code as it is now committed.

1. Take each acceptance check of the ticket, one by one.
2. Run the command or test that proves it. Do not rely on an earlier step's output.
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
   Read what this ticket changed with `git diff @BASE@...@BRANCH@` (three dots: from their common
   ancestor). Other tickets merge into @BASE@, and into the branch it goes to, while this one is
   worked on: work that is there and not here is never a gap of this ticket, and never a reason to
   fail. When every check of the ticket passes and only the newer base stops one from running,
   report `fail: base moved: <what is missing here>`; the engine then brings the branch up to date
   and runs this step again, and no corrective round is used. Never use that line for a defect.
3. Run the repository's full gates once more on a clean tree.
4. For each check, write the command, its result and whether it passes.
5. A check you cannot run here is not passed. Name it and say why it cannot run.
6. A check that only a person can judge is not passed either. Look in the ticket text for an
   answer about it from a person with write access (a session's own report is no answer): one
   that accepts it passes it; one that asks for a fix fails it. With no such answer, report it
   as blocked, with what the person must decide.
   A check that can run only after this step (on the pull request, after the merge or the release)
   is reported as blocked too: no corrective round can make it pass here.

Result: `pass` when every acceptance check passes with evidence. `blocked: <the check and what a
person must decide>` when one waits for a person. `fail: <reason>` otherwise.
A `fail:` line names the acceptance check it breaks, stated as the rule the code must follow,
before the example that shows it: the corrective round that follows fixes the rule, not only
that example.
A failure ends with one line of its own for each kind of case: `Class: <name>; likely` or
`Class: <name>; unlikely`. The name is a few lower-case words with hyphens; `unlikely` is an input
that hardly comes up unless someone builds it for this test. A rule about leaks or loss is broken
only when something is really leaked or lost: fixed text that is public anyway reveals nothing.
This step does not replace the independent validator, which runs after it.
