## MODIFIED Requirements

### Requirement: IH-014 Answers file off by default
The answers file SHALL be off by default and enabled only through configuration confirmed with the user; when it is on, it SHALL be the file the interviewer writes into, and `collect` SHALL read it together with the session record, never instead of it (IH-078).

#### Scenario: Answers file on
- **WHEN** the answers file is enabled
- **THEN** the interviewer writes into it and `collect` reads it together with the session record
