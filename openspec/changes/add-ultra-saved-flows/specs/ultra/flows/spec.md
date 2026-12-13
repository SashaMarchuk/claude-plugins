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

### Requirement: ULTRA-102 Saved flow names never clash
Saving a flow under a name that already exists in any settings layer SHALL be refused with the layer named, and a run that finds one flow name in more than one layer SHALL stop and name both layers.

#### Scenario: Same name at user and project level
- **WHEN** a user saves `quick-check` and the project already has `quick-check`
- **THEN** the save is refused and Ultra asks for another name

#### Scenario: Clash added by hand
- **WHEN** a run uses `--flow=quick-check` and both the user and the project settings define `quick-check`
- **THEN** Ultra starts no worker and names both layers

### Requirement: ULTRA-104 Configure-flow skill
Ultra SHALL ship an optional configure-flow skill named `ultra-flow`, separate from plain configuration, that lists, shows, creates and removes saved flows.

#### Scenario: Create a flow
- **WHEN** a user asks the configure-flow skill for a flow with a devil's advocate first and a council of 4
- **THEN** it saves that flow under the name the user gives and shows how to run it
