Build ticket @TICKET_ID@ on GSD's quick path. The orchestrator's vote found it small and clear.

1. Run `/gsd-quick` with the ticket's goal and acceptance checks. It plans briefly, builds and
   commits without a full phase.
2. Work stays on @BRANCH@. If GSD names another branch, keep @BRANCH@ and record the difference.
3. Run the repository's own gates (tests, type checks, lint) when GSD is done. Use the exact
   commands the repository documents.
4. If the work turns out bigger than a quick task (a new design decision, several parts of the
   system), stop and report it as blocked with the reason; a person moves it to the full path.

Result: `pass` when every acceptance check is built and every gate is green. `fail: <reason>`
with the failing command and its output otherwise.
