Build ticket @TICKET_ID@ on GSD's quick path. The orchestrator's vote found it small and clear.

1. Run `/gsd-quick` with the ticket's goal and acceptance checks. It plans briefly, builds and
   commits without a full phase.
2. Work stays on @BRANCH@. If GSD names another branch, keep @BRANCH@ and record the difference.
3. Where the ticket states a number (a limit, a size, a time), test it with a real value:
   measure that same quantity at the number and one unit past it.
   Where the change adds a refusal, a limit or a filter, also run one realistic, large, valid
   input of each format it reads, and show that it still works.
4. Run the repository's own gates (tests, type checks, lint) when GSD is done. Use the exact
   commands the repository documents.
5. If the work turns out bigger than a quick task (a new design decision, several parts of the
   system), stop and report it as blocked with the reason; a person moves it to the full path.
6. A criterion that contradicts an existing requirement, or another criterion, is a question for a
   person. Do not write a special case that satisfies both texts: report it as blocked, with both.

Result: `pass` when every acceptance check is built and every gate is green. `fail: <reason>`
with the failing command and its output otherwise.
