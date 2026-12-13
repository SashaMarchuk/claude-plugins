## ADDED Requirements

### Requirement: ULTRA-070 Every claim carries its evidence
Every claim SHALL carry one evidence mark: a command run and its result, a file and line, an address, or hypothesis when there is none; another agent's statement SHALL NOT count as evidence.

#### Scenario: Claim with no source
- **WHEN** a worker states a fact it could not check
- **THEN** the claim is marked hypothesis

### Requirement: ULTRA-071 Checked by running weighs more
A claim checked by running a command, a test or a query SHALL weigh more than a claim that was only read, and workers SHALL run a check where they can.

#### Scenario: Read versus ran
- **WHEN** one worker read that a test passes and another ran it and saw it fail
- **THEN** the run result wins

### Requirement: ULTRA-072 Specific, not hollow
A sourced claim that names no mechanism, number or example SHALL be made specific or removed.

#### Scenario: Vague praise
- **WHEN** a draft says a change greatly improves things with no mechanism or number
- **THEN** the sentence is made specific or removed

### Requirement: ULTRA-073 Two classes of problems
Every problem Ultra reports SHALL be either confirmed (someone ran or opened the source and the problem is there) or a judgment call (an opinion with its reason), each with its place and reason; a judgment call SHALL NOT block a confirmed result.

#### Scenario: Style remark
- **WHEN** a worker prefers a different name for a function
- **THEN** the report lists it as a judgment call with its reason

### Requirement: ULTRA-074 Nothing flagged for wording alone
A flag SHALL need a missing source, a failed check or an empty claim, and SHALL NOT rest on wording alone.

#### Scenario: Common phrase
- **WHEN** a sourced, specific claim uses a common phrase
- **THEN** it is not flagged

### Requirement: ULTRA-075 Closing check on the draft report
Before the report is shown, its key claims SHALL be checked at their sources, by opening the source or running the command again, and marked holds or does not hold; the check SHALL confirm that each worker file the report names exists and is not empty.

#### Scenario: Claim does not hold
- **WHEN** a key claim's source no longer says what the draft says
- **THEN** the claim is marked does not hold and is removed or weakened before the report is shown

### Requirement: ULTRA-076 Who runs the closing check
The parent SHALL run the closing check at low and medium; one fresh agent that gets only the draft report and the run folder SHALL run it at high and xhigh.

#### Scenario: High level
- **WHEN** a high run reaches the closing check
- **THEN** a fresh agent runs it with the draft report and the run folder only

### Requirement: ULTRA-077 The closing check cannot be turned off
The closing check SHALL NOT be part of the module list, and no flow, flag or setting SHALL move or remove it.

#### Scenario: Settings switch everything off
- **WHEN** a user's settings try to switch the closing check off
- **THEN** it still runs

### Requirement: ULTRA-078 Fixes add no new facts
After the closing check the parent SHALL only remove, weaken or mark claims as hypothesis; a new fact SHALL need its own evidence and one more closing check, and there SHALL be one re-check, not a loop.

#### Scenario: Fix after the check
- **WHEN** the parent rewrites a paragraph after the closing check
- **THEN** the new text adds no fact without evidence, and any new fact is checked once more

### Requirement: ULTRA-079 Counts, not scores
The report SHALL show counts (claims checked by running, sourced, hypothesis; objections answered and open; who disagreed and on what) and SHALL NOT show numeric confidence scores.

#### Scenario: Report header
- **WHEN** the report is shown
- **THEN** it lists evidence counts and open objections and no score out of ten

### Requirement: ULTRA-080 Report sections
The report SHALL contain the answer, the evidence counts, the open points, the objections and replies, the outside view when it ran, the run mode, the next steps and two or three run notes about how the run went.

#### Scenario: Default run report
- **WHEN** a medium run ends
- **THEN** the report has each section, and the outside view section is absent because it did not run
