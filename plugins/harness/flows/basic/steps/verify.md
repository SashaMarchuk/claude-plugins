Prove that ticket @TICKET_ID@ does what it asks, on the code as it is now committed.

1. Take each acceptance check of the ticket, one by one.
2. Run the command or test that proves it. Do not rely on an earlier step's output.
3. Run the repository's full gates once more on a clean tree.
4. For each check, write the command, its result and whether it passes.
5. A check you cannot run is not passed. Name it and say why it cannot run.
6. A check that only a person can judge is not passed either. Look in the ticket text for an
   answer about it from a person with write access (a session's own report is no answer): one
   that accepts it passes it; one that asks for a fix fails it. With no such answer, report it
   as blocked, with what the person must decide.

Result: `pass` when every acceptance check passes with evidence. `blocked: <the check and what a
person must decide>` when one waits for a person. `fail: <reason>` otherwise.
A `fail:` line names the acceptance check it breaks, stated as the rule the code must follow,
before the example that shows it: the corrective round that follows fixes the rule, not only
that example.
This step does not replace the independent validator, which runs after it.
