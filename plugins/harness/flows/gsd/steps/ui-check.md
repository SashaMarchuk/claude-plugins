Check the user interface if ticket @TICKET_ID@ changes it.

1. Decide from the diff of @BRANCH@ against @BASE@ whether the change touches anything a
   user sees. If it does not, the step passes: write `pass` as the result line, and
   `no UI change` with the reason on the next line.
2. If it does, run `/gsd-ui-review` with the phase number that the classification step named
   (on the quick path, which has no phase, skip it), then open each changed screen in a browser and use it as a user would.
3. Save what you saw and name each file in the result.

Result: The result line is exactly `pass` or `fail: <reason>`, nothing else. `pass` when every
changed screen works, or when nothing a user sees changed. `fail: <reason>` when a screen does
not work, or when the check cannot run.
