## RENAMED Requirements

- FROM: `### Requirement: H-150 Checks and model chains name a model role, not a model`
- TO: `### Requirement: H-150 Steps and checks name a model role, not a model`

## MODIFIED Requirements

### Requirement: H-072 A missing confirmation stops the harness and asks once
With no confirmed config for the project on this machine, the harness SHALL stop development and ask once. A committed config SHALL need the person's yes on this machine. With no config anywhere, the harness SHALL offer the default of H-001. A saved user default SHALL count only when the repo holds no config. An unattended run SHALL stop and raise an attention notice, and MUST NOT pick silently.

Source: interview 2026-11-24 R17.9; owner decision 2026-11-26
Decided: design.md D37-FLOW-4

#### Scenario: A committed config is found and accepted
- **WHEN** the harness starts with no local selection and the repo holds a config
- **THEN** the harness stops and asks whether to use that config
- **AND** on yes, it creates a local file that points to the config
- **AND** the same yes writes the record of the approved profile, so the first start does not stop a second time (design.md D37-FLOW-8)

#### Scenario: The committed config is declined
- **WHEN** the person declines the committed config
- **THEN** the harness guides the person through creating a new workflow

#### Scenario: Nothing is configured anywhere
- **WHEN** the harness starts with no local selection, the repo holds no config, and the user settings hold no confirmed default
- **THEN** the harness stops, offers the default (the GSD flow with OpenSpec) and names the configuration skill, which recommends a flow the person already uses (H-069)
- **AND** on yes, it writes the local file that records the confirmation, and asks whether to save the confirmation in the user settings
- **AND** the person may pick another flow or requirements format through the configuration skill instead

#### Scenario: A confirmed default is saved in the user settings
- **WHEN** the harness starts with no local selection, the repo holds no config, and the user settings hold a confirmed default
- **THEN** the run starts without a question
- **AND** the local file records that the confirmation came from the user settings

#### Scenario: A committed config next to a saved user default
- **WHEN** the harness starts with no local selection, the repo holds a config, and the user settings hold a confirmed default
- **THEN** the harness still stops and asks whether to use the committed config
- **AND** the saved user default does not accept it

#### Scenario: A config is committed after a start on the default
- **WHEN** a project runs on the confirmed default and a config later appears in the repo
- **THEN** the harness keeps the confirmed selection and prints one notice that names the new config
- **AND** it uses that config only after the person selects it

#### Scenario: An unattended start with no confirmation
- **WHEN** an automatic restart, a resume or another unattended start finds no confirmation at the project level or the user level
- **THEN** it stops and raises an attention notice
- **AND** it picks no flow, no requirements format and no config

#### Scenario: A developer without the harness is not blocked
- **WHEN** a developer who does not use the harness works in the same repo
- **THEN** nothing in the harness blocks that developer's work

#### Scenario: The selection names a missing config
- **WHEN** the local file names a config that is missing or unreadable
- **THEN** the harness stops as with no confirmation
- **AND** it does not fall back to another config, to the saved user default or to the shipped default config

### Requirement: H-077 Selectable agent language, English by default
The user SHALL be able to select the language in which the agent communicates. The default language MUST be English.

Source: interview 2026-11-24 R28.9

#### Scenario: Default language
- **WHEN** the user has not selected a language
- **THEN** the agent communicates in English

#### Scenario: Another language is selected
- **WHEN** the user selects another language
- **THEN** the agent communicates in that language

### Requirement: H-150 Steps and checks name a model role, not a model
A flow step, a check or a helper call SHALL name a model role, not a model. The roles SHALL be at least: cheap checker, standard, strong and strongest. One data file SHALL map each role to a model for each runtime. The user MAY change the mapping.

Source: owner decision 2026-11-26 (review page, item 3): RP3.9, RP3.18
Decided: design.md D48, D37-FLOW-9

#### Scenario: The user changes a role
- **WHEN** the user maps the strong role on Codex to another model in the user config
- **THEN** every step that names the strong role and runs on Codex uses that model

#### Scenario: A role has no model for a runtime
- **WHEN** a step names a role that the mapping does not give for the step's runtime
- **THEN** the run stops at start and names the role and the runtime
- **AND** it never picks a model by itself

#### Scenario: The readiness judge runs on the checker role (design.md D37-FLOW-9)
- **WHEN** the readiness check of H-012 runs
- **THEN** its model is the first entry of `models.checker` in config
- **AND** when that is not set, its model is the runtime's checker role from `models.json`
