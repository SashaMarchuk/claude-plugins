## ADDED Requirements

### Requirement: ULTRA-040 Two internal model levels
Ultra SHALL use two internal model levels, fast and strong, and SHALL NOT show them to users as level names.

#### Scenario: Plan line wording
- **WHEN** Ultra prints its plan
- **THEN** the level is shown as low, medium, high or xhigh, and fast or strong appear only per step

### Requirement: ULTRA-041 Strong is the session model
The strong level SHALL use the session's own model, and Ultra SHALL NOT pick a model on its own that may be billed separately from the user's plan.

#### Scenario: Strong worker in any CLI
- **WHEN** a step runs on the strong level
- **THEN** its workers run on the session model

### Requirement: ULTRA-042 Fast level picked from what the CLI offers
For the fast level Ultra SHALL try, in order: the CLI's own lighter model tier; a lighter model chosen from the model list the session can see; the session model. It SHALL need no web access and no table that someone must keep current.

#### Scenario: CLI with a native light tier
- **WHEN** a fast step runs in a CLI whose sub-agent tool accepts a lighter tier
- **THEN** the workers run on that tier

#### Scenario: No list and no web
- **WHEN** the CLI offers no tier and no model list, and there is no web access
- **THEN** the fast workers run on the session model and the plan line says so

### Requirement: ULTRA-043 Model names only as hints
Model names SHALL appear only as examples in per-CLI reference files, never as the only way to resolve a level.

#### Scenario: A named model is retired
- **WHEN** a model named in a hint no longer exists
- **THEN** Ultra still resolves the fast level by the order of ULTRA-042

### Requirement: ULTRA-044 Ask only where the choice is unclear
Ultra SHALL ask the user to choose the fast model only when a user is present and the CLI's models give no clear lighter choice, SHALL ask once, and SHALL save the answer in the user's settings.

#### Scenario: Router CLI with many models
- **WHEN** a user runs Ultra for the first time in a CLI connected to a router with no clear lighter model
- **THEN** Ultra asks once which model is the fast one and saves it in the user settings

### Requirement: ULTRA-045 The level is named at every start
Every worker start SHALL state the model level asked for, and the plan line SHALL show the model or tier each level resolved to.

#### Scenario: Plan line models
- **WHEN** a medium run starts
- **THEN** the plan line shows which model the fast level and the strong level resolved to
