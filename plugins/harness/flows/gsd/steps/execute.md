Build ticket @TICKET_ID@ with GSD.

1. Run `/gsd-execute-phase` with the phase number that the classification step named.
2. Work stays on @BRANCH@. If GSD names another branch, keep @BRANCH@ and record the difference.
3. Where the ticket states a number (a limit, a size, a time), test it with a real value:
   measure that same quantity at the number and one unit past it. A test that shows only the
   refusal or its message does not show that the number was kept.
   Where the change adds a refusal, a limit or a filter, also run one realistic, large, valid
   input of each format it reads, and show that it still works.
4. Run the repository's own gates (tests, type checks, lint) when GSD is done. Use the exact
   commands the repository documents.
5. A criterion that contradicts an existing requirement, or another criterion, is a question for a
   person. Do not write a special case that satisfies both texts: report it as blocked, with both.

Result: `pass` when every plan is executed and every gate is green. `fail: <reason>` with the
failing command and its output otherwise.
