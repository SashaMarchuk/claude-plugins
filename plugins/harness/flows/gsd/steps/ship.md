Prepare ticket @TICKET_ID@ for shipping. Every earlier step has passed.

1. Make sure the tree is clean and every commit is on @BRANCH@.
2. Write a pull request title and body: what changed, why, how it was tested, and which
   ticket it closes. Put them in the step result, after the result line: a line
   `Title: <title>`, then a line `Body:`, then the body in Markdown. The engine puts that body
   in the pull request, above its own Verification block; link any screenshot or other
   evidence there.
3. Review the pull request as a reader would: the full diff against @BASE@, the title and the
   body. Fix anything that is wrong or unclear, then commit.
4. Do not push and do not open the pull request yourself, and do not use `/gsd-ship`, which
   pushes. The engine opens the pull request when the autonomy profile allows it.
5. A conflict between @BRANCH@ and @BASE@ (for example two tickets that each update the same
   shared state or planning file) is not a reason to fail this step, and do not merge @BASE@
   into the branch yourself. The engine merges the branch after this step; a conflict there
   gets the engine's own reconcile step, which merges the base and resolves it. Name the
   conflict in the pull request body.

Result: `pass` when the pull request text is written and the review found nothing open.
