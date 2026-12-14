# ultra/report Specification

## Purpose
How Ultra marks evidence, checks its key claims at their sources before reporting, and what its report and verdict line contain.

## Requirements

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
Every problem Ultra reports SHALL be either confirmed (someone ran or opened the source and the problem is there) or a judgment call (an opinion with its reason), each with its place and reason; a judgment call SHALL NOT be reported as a defect or decide a pass or fail verdict.

#### Scenario: Style remark
- **WHEN** a worker prefers a different name for a function
- **THEN** the report lists it as a judgment call with its reason

### Requirement: ULTRA-074 Nothing flagged for wording alone
A flag SHALL need a missing source, a failed check or an empty claim, and SHALL NOT rest on wording alone.

#### Scenario: Common phrase
- **WHEN** a sourced, specific claim uses a common phrase
- **THEN** it is not flagged

### Requirement: ULTRA-075 Closing check on the draft report
Before the report is shown, the parent SHALL check every claim the answer depends on at its source, by opening the source or running the command again, and mark it holds or does not hold; it SHALL also confirm that each worker file the report names exists and is not empty.

#### Scenario: Claim does not hold
- **WHEN** a claim the answer depends on no longer matches its source
- **THEN** the claim is marked does not hold and is removed or weakened before the report is shown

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

### Requirement: ULTRA-081 Result contract for callers
When the call has `--verdict`, the report SHALL begin with one line `Verdict: FAIL` when a confirmed problem breaks a success criterion of the request, a voice is missing or the run fell back to one context, and `Verdict: PASS` otherwise, followed by the confirmed problems and any missing voice or one-context mode; every run SHALL keep its report in its own run folder and end its answer with that report's path, which a caller may copy.

#### Scenario: Gate call from another skill
- **WHEN** a skill calls Ultra with `--verdict` on a gate
- **THEN** the report starts with `Verdict: PASS` or `Verdict: FAIL` and the answer ends with the report path

#### Scenario: Gate with a missing voice
- **WHEN** a `--verdict` run finds no confirmed problem but one blind validator stayed empty after its restart
- **THEN** the report starts with `Verdict: FAIL` and names the missing voice
