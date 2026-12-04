## MODIFIED Requirements

### Requirement: IH-061 Ratification recorded
A recorded answer SHALL carry how it was confirmed; an answer that itself said yes or clearly picked an option SHALL count as `confirmed`, the same as a yes to the restatement; an answer the interviewer formulated without a yes SHALL be `not ratified`, SHALL never be treated as settled, and SHALL open the next package as a short ratification block.

#### Scenario: No yes given
- **WHEN** the interviewer formulated an answer without the person's yes
- **THEN** it is recorded `not ratified` and opens the next package's ratification block

#### Scenario: Yes inside the answer
- **WHEN** the person's answer itself said yes or clearly picked an option and the interviewer asked for no second yes
- **THEN** it is recorded `confirmed`
