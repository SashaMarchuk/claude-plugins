## ADDED Requirements

### Requirement: ULTRA-100 Saved flows under a code name
A user or a project SHALL be able to save a flow in the same form as the built-in levels under a code name, and run it with `--flow=<name>`.

#### Scenario: Project flow
- **WHEN** a project saves a flow named `security-review` and a user runs `--flow=security-review`
- **THEN** Ultra runs that saved flow

### Requirement: ULTRA-101 Built-in names are reserved
A saved flow SHALL NOT use the name of a built-in level or a module.

#### Scenario: Flow named high
- **WHEN** a user tries to save a flow named `high`
- **THEN** the save is refused with the reason

### Requirement: ULTRA-102 No clashing names on save
Saving a flow under a name that already exists in another settings layer SHALL be refused unless the user confirms the replacement.

#### Scenario: Same name at user and project level
- **WHEN** a user saves `quick-check` and the project already has `quick-check`
- **THEN** Ultra says so and saves only after the user confirms

### Requirement: ULTRA-103 The plan line names the flow's layer
When a run uses a saved flow, the plan line SHALL name the settings layer the flow came from.

#### Scenario: User flow used
- **WHEN** a run uses a saved user flow
- **THEN** the plan line says the flow came from the user settings

### Requirement: ULTRA-104 Configure-flow skill
Ultra SHALL ship an optional configure-flow skill, separate from plain configuration, that lists, shows, creates and removes saved flows and switches modules off or on.

#### Scenario: Create a flow
- **WHEN** a user asks the configure-flow skill for a flow with a devil's advocate first and a council of 4
- **THEN** it saves that flow under the name the user gives and shows how to run it
