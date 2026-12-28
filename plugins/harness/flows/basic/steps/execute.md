Build ticket @TICKET_ID@ by following the plan from the planning step.

1. Work one task at a time, in plan order.
2. For new behaviour, write the test first and see it fail, then make it pass.
   Where the ticket states a number (a limit, a size, a time), test it with a real value:
   measure that same quantity at the number and one unit past it. A test that shows only the
   refusal or its message does not show that the number was kept.
   Where the change adds a refusal, a limit or a filter, also run one realistic, large, valid
   input of each format it reads, and show that it still works.
3. Run the repository's own gates (tests, type checks, lint) after each task. Use the exact
   commands the repository documents.
4. Commit each task on @BRANCH@ with a message that says what changed and why.
5. If the plan turns out wrong, stop and report it. Do not change the scope by yourself.
6. A criterion that contradicts an existing requirement, or another criterion, is a question for a
   person. Do not write a special case that satisfies both texts: report it as blocked, with both.

Result: `pass` when every task is done and every gate is green. `fail: <reason>` with the
failing command and its output otherwise.
