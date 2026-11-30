## RENAMED Requirements

- FROM: `### Requirement: H-123 A connections check names what is missing and what only the owner can do`
- TO: `### Requirement: H-123 Connections are checked before the build, and the owner is asked for what only he can do`

## MODIFIED Requirements

### Requirement: H-115 Gmail, Telegram and Slack as optional channels connected through a bot or connector
The harness SHALL support Gmail, Telegram and Slack as optional notification channels set up at the start; the user MAY enable none, one, several or all three. The configured tracker stays the source of truth. Each channel SHALL connect through a bot or a connection, such as an MCP connector or a dedicated Telegram bot. The owner fixed no mechanism; default: agent decision, design.md D36.

Source: interview 2026-11-24 R28.1, R28.2, R28.3; delegated decision D36; owner decision 2026-11-29

#### Scenario: User enables two channels at setup
- **WHEN** the user enables Telegram and Slack during setup and leaves Gmail off
- **THEN** the harness records Telegram and Slack as active channels, each with its bot or connection
- **AND** the harness does not try to use Gmail

#### Scenario: No channel is configured
- **WHEN** the user enables no channel
- **THEN** the harness works through the configured tracker only
- **AND** all questions and answers stay in the tracker

#### Scenario: All three presets at once
- **WHEN** a user config enables Telegram, Slack and Gmail, as the owner's own setup does
- **THEN** all three presets work
- **AND** which channels a person uses stays their user config, not a rule of the harness

#### Scenario: The project config holds a channel command (design.md D37-FLOW-8)
- **WHEN** the selected project config wires a channel through a non-empty command
- **THEN** the harness refuses to start and runs no command from that config
- **AND** the message tells the person to move the command to the user config and to keep only the channel's label in the project config

### Requirement: H-123 Connections are checked before the build, and the owner is asked for what only he can do
Before the build starts, the session SHALL check that every connection the notification channels need exists. For anything that depends on the owner, the session SHALL ask the owner for it before the build. How the check works is an agent decision; see design.md D36. The owner's example of a session given computer use for Telegram was uncertain and is not a requirement.

Source: interview 2026-11-24 R28.11; delegated decision D36

#### Scenario: A channel connection is missing
- **WHEN** Telegram is a selected channel and its bot connection is not set up
- **THEN** the session reports the missing connection to the owner before the build starts
- **AND** asks the owner for the step that only the owner can do

## ADDED Requirements

### Requirement: H-124 Every notification flow is checked and confirmed to work
Every notification flow MUST be checked in detail and confirmed to work. This covers mirroring a question, reading a reply, writing the answer back to the tracker, announcing an event, and falling back to the next channel.

Source: interview 2026-11-24 R28.10; owner decision 2026-11-29
Decided: design.md D64 (checked after the beta release)

#### Scenario: Flow verified in the evaluation
- **WHEN** the evaluation after the beta release checks the notification channels
- **THEN** each notification flow has been run and its result confirmed
- **AND** a flow that was not confirmed is reported as not working
