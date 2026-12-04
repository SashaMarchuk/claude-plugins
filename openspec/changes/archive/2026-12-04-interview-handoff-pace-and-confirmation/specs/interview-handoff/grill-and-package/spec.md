## ADDED Requirements

### Requirement: IH-075 No pause after a number of questions
The generated prompt SHALL tell the interviewer to ask one question per turn and to go straight to the next item after each recorded answer, until the list ends or the person stops the session; it SHALL NOT tell the interviewer to stop and wait after any number of questions.

#### Scenario: Fifth answer recorded
- **WHEN** the interviewer has recorded the answer to the fifth item and more items remain
- **THEN** it asks the next item without pausing

### Requirement: IH-076 A yes inside the answer is the confirmation
When the person's answer already says yes or clearly picks one option, the interviewer SHALL take that as the confirmation, say its restatement as a statement and move on, and SHALL NOT ask for that item's yes again; it SHALL ask for a yes only when the answer is ambiguous, was corrected mid-answer, or contradicts the context document.

#### Scenario: Answer already confirms
- **WHEN** the person answers "yes, merge it" to a yes-or-no item
- **THEN** the interviewer states the recorded answer and goes to the next item without asking "do you confirm?"

#### Scenario: Ambiguous answer
- **WHEN** the answer is ambiguous or self-corrected
- **THEN** the interviewer asks for a yes before recording it

### Requirement: IH-077 Technical context researched before the round
Every item that touches a technical system (CI, GitHub, a server, a pipeline, a bot) SHALL carry a plain-language explanation in the context document, researched from the real system before the round, and the generated prompt SHALL tell the interviewer to explain from the context document and never research live.

#### Scenario: Item about CI
- **WHEN** an item asks about GitHub runs waiting for approval
- **THEN** the context document explains in plain words what those runs are, what they do today and what each option changes

## MODIFIED Requirements

### Requirement: IH-039 Context holds state and rejections
The context file SHALL hold the current state plus what has already been rejected, so the interviewer can explain a question that did not land and does not propose dead ideas; for every item that touches a technical system it SHALL also hold the researched plain-language explanation required by IH-077.

#### Scenario: Context written
- **WHEN** the context file is written
- **THEN** it holds the current state, the rejected list, and an explanation for each technical item
