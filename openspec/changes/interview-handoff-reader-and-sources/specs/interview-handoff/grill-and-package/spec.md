## ADDED Requirements

### Requirement: IH-084 A fresh reader checks the package
Before every hand-over, autopilot included, a reader that has seen nothing of the conversation SHALL play the person over the package and list every point where the person would have to ask back. The plugin SHALL find and write in what can be found without the person, and SHALL repeat with a new reader until no point is open or three rounds have passed.

#### Scenario: Item does not name its servers
- **WHEN** an item asks about "the two stopped servers" and a project file names them
- **THEN** the item names both servers before the package is handed over

#### Scenario: Points still open after three rounds
- **WHEN** the third reader still lists an open point
- **THEN** the plugin names it to the person at the hand-over

#### Scenario: No helper available
- **WHEN** no fresh helper can be started
- **THEN** the plugin makes the same pass itself and says so at the hand-over

### Requirement: IH-085 Sources for every item
Every item SHALL have a section with its id in the context document, ending with a list of the exact files, reading commands or links that hold its details, or the reason why there is none; before the hand-over a script SHALL confirm that each item has such a section and list and that each named file exists, and a package that this script refuses SHALL NOT be handed over. Commands and links SHALL NOT be run or opened by that script.

#### Scenario: Named file is gone
- **WHEN** an item's source names a file that does not exist
- **THEN** the check names the item and the path, and the package is not handed over

### Requirement: IH-086 Standing rules in every prompt
The generated prompt SHALL carry a block of standing rules taken from `prompt.standingRules`, or the defaults in `references/interviewer-prompt.md` when it is not set. By default an order in an answer SHALL be left for the collector, and only an order the person plainly wants right now SHALL be carried out by the interviewer itself, at once.

#### Scenario: Nothing configured
- **WHEN** a prompt is generated and `prompt.standingRules` is not set
- **THEN** it carries the default standing rules

#### Scenario: Own rules configured
- **WHEN** `prompt.standingRules` holds a list
- **THEN** the prompt carries that list instead of the defaults

### Requirement: IH-087 Opening the sources is a setting
`session.openSources` SHALL be false by default. When it is true, the generated prompt SHALL let the interviewer open the files and run the reading commands named for the item, and nothing else, and SHALL tell it to say so when they do not hold the answer.

#### Scenario: Interviewer with a terminal
- **WHEN** `session.openSources` is true and the person asks for a detail
- **THEN** the interviewer opens a source named for that item and answers from it

### Requirement: IH-088 Closing read-back is a setting
`session.closingReadback` SHALL be true by default. When it is false, the generated prompt SHALL forbid a summary in the middle and at the end, and the interviewer SHALL say only that the list is finished.

#### Scenario: Read-back off
- **WHEN** `session.closingReadback` is false and the last item is recorded
- **THEN** the interviewer says that the list is finished and reads nothing back

## MODIFIED Requirements

### Requirement: IH-040 Item id named aloud
The interviewer SHALL name the item id aloud in every confirmation and, unless `session.closingReadback` is false, read the list back item by item at the end; the analysis SHALL match answers by id and report meaning-matching, the fallback, as such.

#### Scenario: Answer confirmed
- **WHEN** the interviewer confirms an answer
- **THEN** it names the item id aloud

### Requirement: IH-077 Technical context researched before the round
Every item that touches a technical system (CI, GitHub, a server, a pipeline, a bot) SHALL carry a plain-language explanation in the context document, researched from the real system before the round, and the generated prompt SHALL tell the interviewer to explain from the context document and never research live, except for the sources that `session.openSources` allows (IH-087).

#### Scenario: Item about CI
- **WHEN** an item asks about GitHub runs waiting for approval
- **THEN** the context document explains in plain words what those runs are, what they do today and what each option changes
