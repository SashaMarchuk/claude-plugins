## RENAMED Requirements
- FROM: `### Requirement: H-044 The draft PR opens after the validator's pass`
- TO: `### Requirement: H-044 The draft PR opening point is configurable`
- FROM: `### Requirement: H-049 Production deploy only in a user's own profile`
- TO: `### Requirement: H-049 Production deploy only in a user's own profile, with optional custom post-deploy checks`

## MODIFIED Requirements

### Requirement: H-041 Safe defaults can be overridden up to full autonomy, which must work
Safe defaults SHALL be defaults only, not locks. The user MUST be able to override them, including up to full autonomy. Nothing in the harness may block or disable that override, and full autonomy MUST work.
Source: interview 2026-11-24 R8.9, R26.2

#### Scenario: The user turns on full autonomy
- **WHEN** the user switches a project to full autonomy in the settings
- **THEN** the harness accepts the setting
- **AND** runs tickets with full autonomy

#### Scenario: No hidden lock
- **WHEN** a project runs under full autonomy
- **THEN** no built-in safe default stops a step that the profile allows

### Requirement: H-044 The draft PR opening point is configurable
The point at which the harness opens the draft PR SHALL be configurable. The default is set in design.md D10; it starts from the owner's lean to open the PR after independent verification.
Source: interview 2026-11-24 R7.4; delegated decision D10

#### Scenario: Default opening point
- **WHEN** the settings allow a PR and no opening point is set
- **THEN** the harness opens the draft PR at the default point in design.md D10

#### Scenario: A custom opening point
- **WHEN** a profile sets another opening point
- **THEN** the harness opens the draft PR at that point

### Requirement: H-047 Configurable merge gate: always, never, or a classifier that waits on any doubt
The merge gate SHALL be configurable per project: always merge, never merge, or an AI classifier step. After the shipping checks pass, the classifier MUST decide whether the PR may merge into the main branch without a human or must ask one; on any doubt it MUST wait for a human.
Source: interview 2026-11-24 R13.7, R13.8, R13.9; agent decision S8-08b (unanswered point, under D37); delegated decision D12

#### Scenario: Conditions are an agent proposal
- **WHEN** the classifier decides whether a PR may merge
- **THEN** it uses the conditions proposed in design.md S8-08b, because the owner did not yet know them

#### Scenario: Classifier only in a custom profile
- **WHEN** a project uses a ready-made profile
- **THEN** the merge gate is not the classifier; the classifier is available only in a custom profile (design.md D12)

#### Scenario: Gate set to never
- **WHEN** the merge gate is set to never merge
- **THEN** the harness does not merge the PR

#### Scenario: Gate set to always
- **WHEN** the merge gate is set to always merge and the shipping checks pass
- **THEN** the harness merges the PR

#### Scenario: Classifier is sure
- **WHEN** the merge gate is the classifier and the classifier finds the PR safe to merge without review
- **THEN** the harness merges the PR

#### Scenario: Classifier has doubt
- **WHEN** the merge gate is the classifier and the classifier has any doubt
- **THEN** the harness waits for a human before merging

### Requirement: H-049 Production deploy only in a user's own profile, with optional custom post-deploy checks
A user SHALL be able to allow production deploy in their own profile or project workflow, at their own risk, when the project's deployment is configured. Such a workflow MAY add custom checks after the deploy, such as smoke tests and a service-up check.
Source: interview 2026-11-24 R9.2, R9.3

#### Scenario: The user allows production deploy
- **WHEN** a user's own profile allows production deploy and the project's deployment is configured
- **THEN** the agent may deploy to production

#### Scenario: Custom post-deploy checks
- **WHEN** a production-deploy workflow defines smoke tests or a service-up check
- **THEN** the harness runs those checks after the deploy

#### Scenario: Deployment is not configured
- **WHEN** a profile allows production deploy but the project has no deployment configured
- **THEN** the harness does not deploy to production

### Requirement: H-051 Configurable reaction to a failed smoke test: revert or fix
The reaction to a failed smoke test after a release SHALL be a setting. The options MUST include reverting all changes and making a fix. The automatic revert SHALL revert only a merge commit or a squash commit that the harness's own merge made for the ticket. When the base branch was fast-forwarded instead, the harness SHALL leave the revert to a person: it writes one owner-action line and blocks the ticket.
Source: interview 2026-11-24 R2.7, R9.5
Decided: design.md D37-AUTONOMY-3

#### Scenario: Reaction set to revert
- **WHEN** a smoke test fails after a release and the reaction is set to revert
- **THEN** the harness reverts all changes of the ticket's merge, by reverting the merge commit or squash commit it made

#### Scenario: Reaction set to revert, the base was fast-forwarded
- **WHEN** a smoke test fails after a release, the reaction is set to revert, and the ticket's change reached the base branch by a fast-forward, not by a merge commit or squash commit the harness made
- **THEN** the harness reverts nothing
- **AND** it writes one owner-action line to the run ledger and sets the ticket to blocked

#### Scenario: Reaction set to fix
- **WHEN** a smoke test fails after a release and the reaction is set to fix
- **THEN** the harness makes a fix for the failure

## ADDED Requirements

### Requirement: H-170 Under a profile that allows it, a failed verdict or step gets corrective rounds without a person
A corrective round SHALL send a ticket back to its execution step with the failure as findings. The profile field `autonomy.corrective_rounds` (0 to 10; `full` 3, `safe`, `draft-pr` and `gated` 0, unset 0) SHALL set how many rounds per ticket the run starts by itself after a failed verdict or step, counted in `.auto_rounds`. Past that, the ticket SHALL block as before.
Decided: design.md D84-3 (agent decision, home D90)
Source: home#216, item 3

#### Scenario: What a round runs
- **WHEN** a corrective round starts after a failed verdict
- **THEN** the execution step runs with the verdict's text as findings, the steps from there on run again with the same gates as every step, and a new finalize commit and a fresh validator follow

#### Scenario: What a round runs after a failed step
- **WHEN** a corrective round starts after a step at or after the execution step did not pass
- **THEN** the execution step runs with that step's result as findings, then the failed step runs again, and the steps between keep their results

#### Scenario: The ranking kind higher with absent
- **WHEN** a field of the ranking file has the kind `higher` and the rule `absent: 0`
- **THEN** a bigger value than the recorded one is a raise, a smaller one is a lowering, and an unset value on either side reads as 0

#### Scenario: A failed verdict under full
- **WHEN** a ticket under `full` gets a failed verdict and its `.auto_rounds` is below 3
- **THEN** the run starts the corrective round by itself, adds one to `.auto_rounds`, and the `orch-corrective` ledger line says `auto true`

#### Scenario: A failed verdict under safe
- **WHEN** a ticket under `safe`, `draft-pr` or `gated` gets a failed verdict
- **THEN** the ticket blocks, and a corrective round starts only on a person's ready label

#### Scenario: The limit is reached
- **WHEN** a ticket's `.auto_rounds` equals the profile's `autonomy.corrective_rounds` and its work fails again
- **THEN** the ticket blocks, and the reason names the limit of automatic corrective rounds

#### Scenario: Only a recorded failure starts an automatic round
- **WHEN** a step's fail line is one the engine wrote itself (no result line, a non-zero exit or a signal end; the engine marks it in the ticket's record), a verdict's first line is not exactly `failed`, the run is stopped or a limit wait holds, or the flow has no execute step
- **THEN** no automatic round starts, and the ticket goes the way it went before this field (recovery, limit wait or block for a person)

#### Scenario: The last round changed no file
- **WHEN** the commit that failed has the same file tree as the commit the last round started from
- **THEN** no automatic round starts, and the ticket blocks with the reason that the last corrective round changed no file

#### Scenario: A person sets the ticket ready again
- **WHEN** a person sets the ready label on a blocked ticket
- **THEN** its `.auto_rounds` is 0 again, and the profile's full count of automatic rounds is available

#### Scenario: A committed config raises the rounds
- **WHEN** a committed config sets `autonomy.corrective_rounds` higher than the approved record
- **THEN** the run start treats it as a raise (ranking kind `higher`) and asks for the person's yes

#### Scenario: An approved record from an earlier release
- **WHEN** an approved record has no `autonomy.corrective_rounds` and the committed config uses a profile with 0
- **THEN** the compare reads the record as 0 (the rule's `absent: 0`) and the run starts without a new question; under `full` (3) it asks once
