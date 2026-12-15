# collect-analysis Specification

## Purpose
How `collect` reads whatever the interview produced, matches every answer to its question, classifies it, flags contradictions and offers the next round.

## Requirements

### Requirement: IH-004 Resource location configurable
When a resource location is configured, `collect` SHALL read it without asking; otherwise it SHALL ask, SHALL confirm a place already named in the conversation rather than asking again, and SHALL accept content the user simply hands over.

#### Scenario: Location configured
- **WHEN** a resource location is configured
- **THEN** `collect` reads it without asking

### Requirement: IH-005 Contradictions shown, never resolved
When the analysis finds contradictions or too much that is unclear, the plugin SHALL show the list and ask what to do with it, offering at least a further round and asking right now in the current session, and SHALL NOT resolve them itself.

#### Scenario: Contradictions found
- **WHEN** the analysis finds contradictions
- **THEN** the plugin shows the list and asks what to do

### Requirement: IH-013 Classification labels
The analysis SHALL classify each question with the recommended labels settled, partial, untouched, premise rejected and deferred; the set SHALL be overridable, the model MAY add a label of its own when there is a reason, and an answer that contradicts an earlier one SHALL carry a separate flag.

#### Scenario: Answer classified
- **WHEN** a question is classified
- **THEN** it carries a label from the set, and a contradicting answer also carries the contradiction flag

### Requirement: IH-016 Verbatim quotes
The person's words SHALL be kept exactly as said, in the language they were said in, because they are the evidence if the person later disagrees.

#### Scenario: Quote recorded
- **WHEN** the analysis records the person's words
- **THEN** they are verbatim, in their original language

### Requirement: IH-019 Two trust levels
Each processed resource SHALL carry one of two trust levels, source of truth or needs further confirmation, set by asking once per resource, and the label SHALL stay in the analysis permanently.

#### Scenario: New resource
- **WHEN** a resource is processed for the first time
- **THEN** the plugin asks once for its trust level and records it in the analysis

### Requirement: IH-020 Compression offered
Before processing a noisy resource the plugin SHALL ask in one line whether to compress it for accuracy or to send it through a cheaper sub-agent, SHALL NOT ask when the resource is already clean, and configuration MAY set always-compress.

#### Scenario: Noisy resource
- **WHEN** a noisy resource is about to be processed and always-compress is not set
- **THEN** the plugin asks in one line whether to compress it

### Requirement: IH-021 Compression is lossless
Compression SHALL be lossless, by tokens only and only where possible, for example compacting JSON that arrives as a JSON resource; it SHALL NOT drop the interviewer's restatements, and the original SHALL always be processed and kept whole.

#### Scenario: Resource compressed
- **WHEN** a resource is compressed
- **THEN** nothing original is lost, the interviewer's restatements remain, and the original is kept

### Requirement: IH-022 Voice repetition removed
Compression of a voice resource SHALL remove repetitions of the same phrase without removing anything else.

#### Scenario: Voice resource compressed
- **WHEN** a voice resource that repeats a phrase is compressed
- **THEN** the repetitions are removed and nothing else is

### Requirement: IH-049 Contradiction is its own item
A contradiction SHALL be its own item carrying both statements and when each was said; if the person marked one final in the session, that SHALL be the decision, recorded with the words that settled it; otherwise it SHALL go back to the person as a question showing both sides and their timing.

#### Scenario: Nothing marked final
- **WHEN** two statements contradict and neither was marked final
- **THEN** the person gets a question showing both sides and their timing

### Requirement: IH-050 Recency is not finality
Recency alone SHALL NOT count as finality, and a contradiction touching the rejected list SHALL be called out, because a rejected entry that is now live policy must be corrected or the next interviewer will refuse to discuss it.

#### Scenario: Rejected entry contradicted
- **WHEN** a contradiction touches the rejected list
- **THEN** it is called out

### Requirement: IH-054 Any resource accepted
`collect` SHALL take a resource of any kind, a file, a path, pasted content or anything else the user hands over; a session transcript SHALL be one kind of resource with no special status, and a resource unrelated to the questions MAY still be important context.

#### Scenario: Pasted content
- **WHEN** the user pastes content into `collect`
- **THEN** it is processed as a resource

### Requirement: IH-055 Processing never breaks the flow
Processing a resource SHALL NOT break the flow: whatever it answers SHALL be removed from the open set and the next round offered from what remains; when it answers nothing, the round already planned SHALL be offered unchanged.

#### Scenario: Resource answers nothing
- **WHEN** a processed resource answers no open question
- **THEN** the planned round is offered unchanged

### Requirement: IH-056 Analysis steps
The analysis SHALL find the resource, compress it if that was offered and accepted while keeping the original, match each answer to its question, classify each question, compare against everything answered before and flag every contradiction, write the result to the configured location, and then show the contradictions and what is still open and ask what to do.

#### Scenario: Collect runs
- **WHEN** `collect` analyses a resource
- **THEN** it performs these steps in this order

### Requirement: IH-057 Impossible values flagged
A word, name or number that looks impossible SHALL be flagged, never guessed.

#### Scenario: Impossible name
- **WHEN** a recognised name looks impossible
- **THEN** it is flagged, not guessed

### Requirement: IH-061 Ratification recorded
A recorded answer SHALL carry how it was confirmed; an answer that itself said yes or clearly picked an option SHALL count as `confirmed`, the same as a yes to the restatement; an answer the interviewer formulated without a yes SHALL be `not ratified`, SHALL never be treated as settled, and SHALL open the next package as a short ratification block.

#### Scenario: No yes given
- **WHEN** the interviewer formulated an answer without the person's yes
- **THEN** it is recorded `not ratified` and opens the next package's ratification block

#### Scenario: Yes inside the answer
- **WHEN** the person's answer itself said yes or clearly picked an option and the interviewer asked for no second yes
- **THEN** it is recorded `confirmed`

### Requirement: IH-063 Later beats earlier
Inside one resource a later statement SHALL beat an earlier one, explicit self-cancellation marks SHALL be recognised, and both versions SHALL be kept.

#### Scenario: Self-correction
- **WHEN** the person corrects themselves later in the same resource
- **THEN** the later version wins and both are kept

### Requirement: IH-064 Dictated decisions swept
Decisions dictated outside any question SHALL be swept for separately from question matching.

#### Scenario: Decision outside the list
- **WHEN** the person dictates a decision outside any question
- **THEN** the separate sweep records it

### Requirement: IH-065 Cascading closures checked
A closure that cascades to questions that were never asked SHALL be checked against the whole open set.

#### Scenario: Answer closes unasked questions
- **WHEN** an answer closes questions that were never asked
- **THEN** the closure is checked against the whole open set

### Requirement: IH-066 Idempotent collect
`collect` SHALL recognise a resource already processed and SHALL NOT count it twice.

#### Scenario: Same resource again
- **WHEN** `collect` is given a resource it already processed
- **THEN** nothing is counted twice

### Requirement: IH-067 Unattributable segments flagged
A segment that cannot be attributed to a speaker SHALL be flagged, never guessed, because attributing the interviewer's words to the person fabricates a decision at the highest authority the record has.

#### Scenario: Speaker unclear
- **WHEN** a segment's speaker cannot be determined
- **THEN** it is flagged

### Requirement: IH-073 Confirmed decisions carried into a requirements format
When `requirements.format` is set to a format, collect SHALL, after the analysis is written, carry into that format only items that are settled, confirmed, from a source-of-truth resource and free of unresolved contradictions, previewing every write and making it only on the person's yes, never replacing the analysis and never editing the project's main specs.

#### Scenario: Confirmed decision written after a yes
- **WHEN** an item is settled and confirmed from a source-of-truth resource and the person says yes to its previewed block
- **THEN** the block is written into the change linked to the topic, and the analysis is left as written

#### Scenario: Unconfirmed item stays open
- **WHEN** an item is partial, not ratified, contradicted or from a resource that needs confirmation
- **THEN** nothing is written for it and it stays open for the next round

#### Scenario: Autopilot still previews
- **WHEN** the person is on autopilot
- **THEN** every requirements-format write is still previewed and waits for their yes

#### Scenario: Nothing to carry
- **WHEN** a round produced no confirmed item that the format accepts
- **THEN** nothing is written and formats are not mentioned

### Requirement: IH-074 Requirements formats are off unless chosen
`requirements.format` SHALL default to `none`, under which the plugin neither detects, asks about nor mentions any format. It SHALL otherwise name a template under `references/formats/` or be `custom`, where `requirements.custom` holds the person's own instruction. When the chosen template is absent from the project, the plugin SHALL ask explicitly before using it there, and autopilot SHALL NOT answer that question.

#### Scenario: Default
- **WHEN** `requirements.format` is unset or `none`
- **THEN** run and collect behave as if no requirements format existed, with no detection and no question

#### Scenario: Template missing from the project
- **WHEN** `requirements.format` is `openspec` and the project has no OpenSpec root
- **THEN** the plugin asks whether to use OpenSpec in this project, writes nothing on a no, and records the answer for the project

#### Scenario: Custom instruction
- **WHEN** `requirements.format` is `custom`
- **THEN** collect follows `requirements.custom` with the same guards as a template: confirmed items only, each write previewed and made on a yes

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
