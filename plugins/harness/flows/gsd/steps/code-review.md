Review the change for ticket @TICKET_ID@ with GSD.

1. Run `/gsd-code-review --fix --auto` with the phase number that the classification step named.
   On the quick path there is no phase: review the diff of @BRANCH@ against @BASE@ instead
   (`git diff @BASE@...@BRANCH@`, from their common ancestor).
2. Read the review file it writes. Each finding must be fixed or declined with a reason.
3. Run the repository's gates again after the fixes, and commit on @BRANCH@.

Result: `pass` when no finding is left open. `fail: <reason>` when one stays open.
