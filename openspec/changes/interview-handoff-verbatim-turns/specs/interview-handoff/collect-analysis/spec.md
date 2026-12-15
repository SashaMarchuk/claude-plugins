## ADDED Requirements

### Requirement: IH-078 The record is read, not only the notes
When a session record of the interview exists, `collect` SHALL read it and match from it; an answers file the interviewer wrote SHALL be read together with the record and never instead of it.

#### Scenario: Answers file and record both exist
- **WHEN** the interviewer wrote an answers file and the session record is available
- **THEN** `collect` reads both and matches the person's statements from the record

### Requirement: IH-079 The person's turns are extracted verbatim
Before analysis, `collect` SHALL write a turns file next to the analysis: one line per piece of the record with its id, time, speaker, kind and full text, produced by the record format's filter under `references/records/` when one exists, or written by the agent (and said so) when none does. Nothing in it SHALL be cut or summarised, and it SHALL be kept out of version control unless the person says otherwise.

#### Scenario: Known record format
- **WHEN** the record is a format with a filter under `references/records/`
- **THEN** that filter writes the turns file and every later step reads it

### Requirement: IH-080 Every turn of the person is accounted for
The analysis SHALL carry a turns ledger with a row for every turn of the person in the turns file (the opening paste excepted, a handed copy only when its words are missing from the spoken lines), and SHALL state the number of the person's turns and the number accounted for; the two SHALL be equal before the analysis is written.

#### Scenario: A turn has no row
- **WHEN** a turn of the person has no row in the ledger
- **THEN** the analysis is not written until the turn is placed

### Requirement: IH-081 Requests keep their words and show their state
A request SHALL be filed with the person's own words for it, not a pointer to the notes; the analysis SHALL end with a requests list giving each request's destination and state: started (with the observed evidence), queued, or not filed (with the reason). A request to be done now that has not started SHALL be said to the person at the end of the collect.

#### Scenario: Do-now request not started
- **WHEN** the person asked for a request to be done now and nothing shows it started
- **THEN** the requests list marks it queued and the collect says so to the person

### Requirement: IH-082 Optional outside coverage check
`check.coverage` SHALL be off by default and SHALL never be asked about; when set to a file under `references/checks/`, `collect` SHALL run it over the turns file and the written record and re-read every turn scored under `check.threshold` (default 0.7). The check SHALL only point at turns; it SHALL never mark a turn as carried, and without its key it SHALL send nothing.

#### Scenario: No key
- **WHEN** the configured check finds no key
- **THEN** it exits without sending anything and the collect goes on without it
