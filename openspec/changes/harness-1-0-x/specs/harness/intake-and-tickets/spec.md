## MODIFIED Requirements

### Requirement: H-005 One intake flow for the terminal and the tracker
Adding a ticket from the terminal (`/harness:add`) and adding it in the project's configured tracker (for example GitHub Issues, ClickUp or Jira) SHALL be one single flow for the project. A ticket added from the terminal MUST land in the configured tracker and follow the same pickup path as a ticket added there by hand.

Source: interview 2026-11-24 R1.5

#### Scenario: A ticket is added from the terminal
- **WHEN** a person adds a ticket with `/harness:add` in a project that uses ClickUp
- **THEN** the ticket is created in ClickUp
- **AND** it is picked up by the same path as a ticket created in ClickUp directly

### Requirement: H-008 Write access or higher required for the ready trigger
Before taking a ticket, the harness SHALL check the access level of whoever set the ready label or status, and take it only if that person has write access or higher to the repository and the ticket is ready. A bot or automation SHALL be able to queue a ticket only through write access: its own, with no allow-list, or that of the person it acts for.

Source: interview 2026-11-24 R4.1, R4.2, R4.6; every target repository: D37-INTAKE-9; owner decision 2026-11-26

#### Scenario: A writer sets the label
- **WHEN** a person with write access sets the ready label
- **THEN** the harness may take the ticket into work

#### Scenario: A person with triage access sets the label
- **WHEN** a person with only triage or read access sets the ready label
- **THEN** the harness does not take the ticket into work

#### Scenario: A bot sets the label for a writer
- **WHEN** an automation sets the ready label on behalf of a person with write access
- **THEN** the harness judges the trigger by that person's access
- **AND** it may take the ticket into work

#### Scenario: A bot account with its own write access sets the label
- **WHEN** a bot account that itself has write access to the repository sets the ready label
- **THEN** the harness judges the trigger by the bot account's own access
- **AND** it may take the ticket into work, and no allow-list is checked


#### Scenario: The ticket targets a repository where the person has no write access
- **WHEN** a writer of the ticket repository sets the ready label on a ticket whose scope names a configured repository where that person has no write access, or access cannot be read
- **THEN** the harness does not take the ticket into work
- **AND** it moves the ticket to the needs-review state with one comment that names the repository

### Requirement: H-019 Ticket changes accepted only through comments and watched while work runs
While work on a ticket is in progress, the harness SHALL watch the ticket for changes. Changes SHALL be accepted only through comments, so the harness always knows who added what. The watch mechanism is an agent decision on the owner's delegation; see design.md D9.

Source: interview 2026-11-24 R6.1, R6.2; D9
Decided: design.md D37-INTAKE-7

#### Scenario: A change arrives as a comment
- **WHEN** a person adds a comment with a change to a ticket that is in progress
- **THEN** the harness detects the comment while the work runs
- **AND** it knows who wrote it

### Requirement: H-021 A non-writer's change becomes a linked new ticket
A change from a person without write access SHALL become a new ticket that links to the source comment on the earlier ticket. The new ticket SHALL go through normal intake: a writer validates it, and at pickup it passes the readiness check. If its description is sufficient, it MAY start at once; if not, clarifying questions are asked. Its starting state is an agent decision; see design.md D37-INTAKE-2.

Source: interview 2026-11-24 R6.5, R6.6; D9; D37-INTAKE-2

#### Scenario: A non-writer comments a change
- **WHEN** a person without write access comments a change on a ticket in progress
- **THEN** the harness creates a new ticket that links to that comment
- **AND** the running work does not change

#### Scenario: The new ticket is unclear
- **WHEN** a writer has validated the new ticket and it fails the readiness check
- **THEN** the harness asks clarifying questions before work starts
