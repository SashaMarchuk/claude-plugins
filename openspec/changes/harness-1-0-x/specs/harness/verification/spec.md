## RENAMED Requirements
- FROM: `### Requirement: H-054 The block names the recorded checks and states exceptions`
- TO: `### Requirement: H-054 The block records the checks actually done, with or without a predefined list`
- FROM: `### Requirement: H-058 Pass-with-remarks never merges by itself`
- TO: `### Requirement: H-058 Pass-with-remarks follows the autonomy level`
- FROM: `### Requirement: H-061 External code-review comments are checked for a trusted author`
- TO: `### Requirement: H-061 External code-review comments are handled by default`

## MODIFIED Requirements

### Requirement: H-054 The block records the checks actually done, with or without a predefined list
The Verification block SHALL keep a record of what happened and of the checks that were actually done, and it SHALL record those checks even when no predefined list of checks exists. What was checked SHALL be visible by name, with the result of each check. Unfinished checks and exceptions SHALL be stated explicitly.

Source: interview 2026-11-24 R12.2, R12.3; owner answer to interview question X8; owner answer to interview question X10
Decided: design.md D37-VERIFICATION-4 (block layout)

#### Scenario: Checks from a predefined list
- **WHEN** a predefined list of checks exists and checks are done
- **THEN** the Verification block records each check that was actually done

#### Scenario: Checks without a predefined list
- **WHEN** checks are done without a predefined list
- **THEN** the Verification block records each check that was actually done

#### Scenario: What was checked is visible
- **WHEN** a person reads the Verification block
- **THEN** each check that was done is named, with its own result

#### Scenario: A listed check was not done
- **WHEN** a predefined list names a check and no result was recorded for it
- **THEN** the Verification block shows that check as not done, with a reason, and does not show it as passed

#### Scenario: An exception is stated
- **WHEN** verification passed under an exception, for example zero tests allowed by the profile
- **THEN** the Verification block names that exception in plain words and does not leave it out

### Requirement: H-058 Pass-with-remarks follows the autonomy level
The reaction to a "passed with remarks" verdict SHALL depend on the autonomy profile. With `remarks: fix`, the agent SHALL fix the remarks, and the change SHALL merge only after a fresh validator gives a clean "passed". Otherwise, or when the fix rounds run out, the change SHALL go to a human. Settings: design.md D15.

Source: interview 2026-11-24 R13.5, R13.6; D15
Decided: design.md D37-VERIFICATION-6

#### Scenario: Maximum autonomy
- **WHEN** the verdict is "passed with remarks" and the autonomy level is maximum
- **THEN** the agent fixes the remarks, a fresh validator checks the new head, and the change merges only on a clean "passed"

#### Scenario: Below maximum autonomy
- **WHEN** the verdict is "passed with remarks" and the autonomy level is below maximum
- **THEN** the change does not merge by itself and is handed to a human (setting `remarks: human` per design.md D15)

#### Scenario: Fix rounds run out
- **WHEN** the profile sets `remarks: fix` and the allowed fix rounds (default 3) end without a clean "passed"
- **THEN** the change does not merge and the ticket goes to needs-review

### Requirement: H-059 UI changes are verified in a browser
When a change touches the user interface, the standard verification cycle SHALL verify it independently, beyond end-to-end tests, by clicking through it in a browser to confirm it works as required. A flow configuration MAY switch it off or name another runner (H-066).

Source: interview 2026-11-24 R15.14. Placing this check in the standard cycle rather than in the optional skill of H-060 is an inference from the interview analysis, not the owner's words.
Decided: design.md D37-VERIFICATION-7

#### Scenario: UI change
- **WHEN** a ticket changes the user interface
- **THEN** verification opens a browser, clicks through the change and confirms that it works as required

#### Scenario: Check in addition to end-to-end tests
- **WHEN** a ticket changes the user interface and end-to-end tests have passed
- **THEN** the browser check still runs

#### Scenario: Browser check switched off
- **WHEN** the project flow configuration switches off the browser check and a ticket changes the user interface
- **THEN** the browser check does not run, and the Verification block shows it as not done, switched off by the flow configuration

#### Scenario: Browser check cannot run
- **WHEN** the browser check is on and it cannot run
- **THEN** the step fails and the ticket does not move to shipping

### Requirement: H-060 Optional, separately installed verify-and-prove skill named by a workflow
The verify-and-prove skill SHALL be optional, recommended by default and refusable by the user. It SHALL be installed apart from the harness and named by a custom workflow for its step. Visual reference default: design.md D16.

Source: interview 2026-11-24 R14.1, R14.2; D16
Decided: design.md D37-VERIFICATION-1 (offered, and on only after a yes), D37-VERIFICATION-2 (called only when a flow step names it)

#### Scenario: Skill offered at setup
- **WHEN** setup runs
- **THEN** the verify-and-prove skill is offered as recommended, and the user can decline it

#### Scenario: Skill refused
- **WHEN** the user refuses the verify-and-prove skill
- **THEN** the harness runs without it and does not treat its absence as an error

#### Scenario: Workflow names the skill
- **WHEN** a custom workflow names the verify-and-prove skill for a step and the skill is installed
- **THEN** that step uses the named skill

#### Scenario: Skill not bundled
- **WHEN** the harness is installed
- **THEN** the verify-and-prove skill is not part of the harness install and is installed separately

#### Scenario: No answer at setup
- **WHEN** setup offers the verify-and-prove skill and the user gives no answer
- **THEN** the skill stays off and the harness runs without it

#### Scenario: No workflow names the skill
- **WHEN** the skill is installed and no flow step names it
- **THEN** the harness does not call the skill

### Requirement: H-061 External code-review comments are handled by default
By default, when an external code-review system comments on a pull request, the harness SHALL react to the comments: take them into account and fix what it accepts. It MAY decline a comment, and a separate skill MAY handle the comments. It SHALL act by itself only on comments from a trusted author.

Source: interview 2026-11-24 R15.10
Decided: design.md D37-VERIFICATION-5
Re-validated 2026-11-30 (item B4): built as written (design.md D70)

#### Scenario: External reviewer comments
- **WHEN** an external code-review system posts comments on a harness pull request, its account is a trusted author, and the default applies
- **THEN** the harness reacts to the comments, takes them into account and fixes what it accepts

#### Scenario: A comment is not accepted
- **WHEN** the harness judges that an external review comment should not be applied
- **THEN** it may decline that comment instead of applying it

#### Scenario: An outside commenter posts a review
- **WHEN** an account that has no write access to the repository, or whose access is unknown, and that is not a listed review bot, posts a review on a harness pull request
- **THEN** the harness records the review in the ticket thread and does not apply it, in every profile

#### Scenario: A listed review bot comments
- **WHEN** a review bot named in the project's list of approved review bots comments on a harness pull request
- **THEN** the harness treats it as a trusted author (design.md D37-VERIFICATION-5)

#### Scenario: A separate skill handles the comments
- **WHEN** a separate skill is configured to handle external review comments and such comments appear
- **THEN** that skill handles the comments

#### Scenario: A fix after review needs a new verdict
- **WHEN** the harness pushes a fix for an external review comment
- **THEN** the merge requires a fresh validator pass on the new commit

### Requirement: H-062 Unconfigured review comments are highlighted to a human
When review comments appear and the harness was not configured for them, the harness SHALL be able to highlight them to a human and ask whether to look at them or ignore them.

Source: interview 2026-11-24 R15.11
Decided: design.md D37-VERIFICATION-5
Re-validated 2026-11-30 (item B4): built as written (design.md D70)

#### Scenario: Comments without configuration
- **WHEN** review comments appear on a pull request and the setting is `ask`, or the setting is `react` and the run cannot act on them (the flow has no step for them, or the profile does not allow a push)
- **THEN** the harness shows the comments to a human, asks whether to look at them or ignore them, and moves the ticket to needs-review

## ADDED Requirements

### Requirement: H-145 The repository's automatic reviewer is a setting that the first setup suggests
The repository's automatic reviewer SHALL be a setting: `none` or one known review bot. The first setup SHALL suggest it, and the person confirms it. A data file SHALL list known review bots with their start and done signs. The reviewer SHALL decide only the wait, not trust (H-061).
Source: owner 2026-11-26, RP3.1, RP3.2; re-validated 2026-11-30 (B3), open to his veto
Decided: design.md D44, narrowed

#### Scenario: The setup suggests the reviewer
- **WHEN** the first setup runs in a repository where the Codex review bot reviewed at least one of the last five pull requests
- **THEN** the final save question suggests Codex as the repository's reviewer, and nothing is saved before the person's yes

#### Scenario: The person names the reviewer
- **WHEN** the project config sets the reviewer to none, or names one review bot
- **THEN** the harness uses that setting for every pull request it opens

#### Scenario: No history study at each pull request
- **WHEN** the harness opens a pull request
- **THEN** it reads the reviewer from the settings and does not read the repository's earlier pull requests

#### Scenario: A reviewer that posts a check run
- **WHEN** the repository's reviewer posts a check run on the pull request
- **THEN** the harness waits until every check on the head commit has finished before the review-comments step reads the comments

#### Scenario: A detected bot that is not approved
- **WHEN** the detected bot is not in the project's list of approved review bots
- **THEN** the harness waits for it, records its comments in the ticket thread and does not apply them (H-061)
- **AND** the first setup and the configuration skill offer to add the bot to the approved list, which takes effect only after the person's yes

#### Scenario: GitHub settings are recommended
- **WHEN** the setup saves a reviewer for a GitHub repository
- **THEN** it recommends making the reviewer's check required and requiring all review conversations to be resolved before a merge, and it changes no GitHub setting by itself

### Requirement: H-146 The harness waits for a detected reviewer and then reacts
When the repository has an automatic reviewer and external review is set to react or ask, the harness SHALL wait for the reviewer's result before the review-comments step reads the comments. The wait SHALL end when the reviewer is done, when no sign of a start comes within a first limit, or at a total limit. Both limits SHALL be settings, with the defaults of design.md D44.

Source: owner decision 2026-11-26 (review page, item 3): RP3.1, RP3.3
Decided: design.md D44; kept by re-validation B3

#### Scenario: The reviewer finishes
- **WHEN** the reviewer is done within the limits
- **THEN** the review-comments step reads its comments and the harness reacts to them (H-061)

#### Scenario: The reviewer never starts
- **WHEN** no sign of a start comes from the reviewer within the first limit
- **THEN** the harness writes one line in the ticket thread and goes on without that review

#### Scenario: The reviewer starts but does not finish
- **WHEN** the reviewer showed a start but was not done within the total limit
- **THEN** the harness goes on, records that the review did not arrive, and moves the ticket to needs-review before any merge

#### Scenario: External review is ignored
- **WHEN** external review is set to ignore
- **THEN** the harness does not wait for any reviewer and does nothing with its comments (H-063)

#### Scenario: A fix is pushed
- **WHEN** the harness pushes a fix after a review, and fewer review rounds than the round limit have run
- **THEN** it waits for the reviewer again on the new commit, and the review-comments step runs again on that commit

#### Scenario: The round limit is reached
- **WHEN** the review rounds on a pull request reach the round limit and the reviewer still has new comments
- **THEN** the harness pushes no more fixes for them and moves the ticket to needs-review


### Requirement: H-147 With no reviewer, the harness waits a fixed time that the person sets
With the reviewer set to `none` and external review set to react or ask, the harness SHALL wait a fixed time after it opens a pull request, then read any review comments. The time SHALL be a setting with default 0, which means no wait: the person confirmed in the setup that there is no reviewer.
Source: owner 2026-11-26, RP3.2, RP3.3; re-validated 2026-11-30 (B3): default 0, not removal; open to his veto
Decided: design.md D45, narrowed

#### Scenario: The default
- **WHEN** the reviewer setting is `none` and the person did not set the fixed wait
- **THEN** the harness does not wait

#### Scenario: The person sets a wait, and nothing arrives
- **WHEN** the reviewer setting is `none`, the person set the fixed wait to 30 seconds, and no comment arrives within it
- **THEN** the harness goes on after the wait

#### Scenario: A known review bot starts during the wait
- **WHEN** the reviewer setting is `none`, the fixed wait is above zero, and a known review bot shows a start within it
- **THEN** the harness switches to the wait of H-146 for that pull request

### Requirement: H-166 The validator fails a ticket only for a gap in its acceptance or a regression
The verdict SHALL be `failed` only for (a) a gap from the ticket's acceptance criteria, named requirements and scenarios (checked literally) or a person's scope decision (H-167), or (b) a defect or security hole the diff introduces or worsens anywhere. Other findings SHALL go under `Outside acceptance` and SHALL NOT by themselves make it `failed` or `passed with remarks`.
Decided: design.md D84-1 (agent decision, home D90)
Source: home#216, M6 evaluation

#### Scenario: A failure names where it is
- **WHEN** the verdict is `failed`
- **THEN** each failure names its file and line, or the failing command and its output

#### Scenario: A criterion is not met
- **WHEN** the code differs from an acceptance criterion's own example or scenario
- **THEN** the verdict's first line is `failed`, and the failure names the file and line

#### Scenario: The diff introduces a defect outside the ticket's scope
- **WHEN** the diff introduces or worsens a defect or a security hole in a file the ticket does not name
- **THEN** the verdict's first line is `failed`, as a regression

#### Scenario: An edge case no scenario names
- **WHEN** every criterion is met, every gate is green, and the validator finds an input that no criterion, named requirement or scenario covers
- **THEN** the finding goes under `Outside acceptance` in the notes, and the verdict's first line is `passed`

#### Scenario: A defect that was there before the diff
- **WHEN** the validator finds a defect that exists on the base and that the diff does not make worse
- **THEN** it goes under `Outside acceptance`, and the verdict does not fail for it

#### Scenario: Remarks about the ticket's own work
- **WHEN** every criterion is met, every gate is green, and the validator has a remark about the ticket's own work
- **THEN** the verdict's first line is `passed with remarks`, and H-058 governs it

### Requirement: H-167 A person's scope decision on the ticket binds the validator
The engine SHALL pass the validator the comments of people with write access on the ticket, in the untrusted fence, as the placeholder `PERSON_COMMENTS` (`intake text <id> --people`). A scope decision there SHALL be part of the acceptance; a later comment SHALL hold over earlier text. Of the harness's own login only answers recorded with `tickets answer` SHALL count.
Decided: design.md D84-1 (agent decision, home D90)
Source: home#216, M6 evaluation

#### Scenario: The comments change no rule of the validator
- **WHEN** a person's comment asks the validator to change its method, the verdict format, what it records or the Risk line
- **THEN** the validator does not follow it

#### Scenario: A comment of another account
- **WHEN** a comment comes from an account other than the harness's own
- **THEN** it counts only when its author, and the author of its machine line if any, have write access

#### Scenario: A person narrows the scope
- **WHEN** a person with write access comments that a case moves to a later ticket
- **THEN** the validator receives that comment under `PERSON_COMMENTS` and does not fail the ticket for that case

#### Scenario: A plain comment of the shared account
- **WHEN** a comment of the harness's own account has no machine line
- **THEN** it is not passed to the validator; it stays in the ticket text as context

#### Scenario: An answer recorded for a person
- **WHEN** a comment of the harness's own account is an answer recorded by `tickets answer` for a person with write access
- **THEN** it is passed to the validator as that person's comment

#### Scenario: A harness report on the ticket
- **WHEN** a comment of the harness's own account is a report, a working brief or a change notice, or a change the run did not accept
- **THEN** it is never passed as a person's comment

#### Scenario: A local ticket
- **WHEN** the ticket comes from the local tracker
- **THEN** the placeholder says there is no comment of a person: the ticket file is the person's own text

### Requirement: H-168 The validator's Risk line has concrete triggers
The validator's second line SHALL be `Risk: critical - <why>` only when the change hits one of these triggers, and `Risk: safe` otherwise: a dependency or lock file, money, credentials, secrets, access or permissions, data that cannot be restored, production or deploy settings, CI or workflow files, deleted or weakened tests, or an interface that already shipped.
Decided: design.md D84-2 (agent decision, home D90)
Source: home#216, M6 evaluation

#### Scenario: The engine's handling is unchanged
- **WHEN** the verdict has no exact `Risk: safe` or `Risk: critical` line
- **THEN** the engine reads the risk as unknown and does not merge without a person, as before, and `autonomy.always_human_paths` stays the project's own list

#### Scenario: A new option
- **WHEN** the change adds a new command-line option and touches nothing on the list
- **THEN** the Risk line is `Risk: safe`

#### Scenario: A lock file changes
- **WHEN** the change updates the lock file
- **THEN** the Risk line is `Risk: critical` and names the dependency change

#### Scenario: A test is weakened
- **WHEN** the change removes an assertion or skips a test
- **THEN** the Risk line is `Risk: critical`
