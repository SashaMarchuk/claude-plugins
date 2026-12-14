# ultra/models Specification

## Purpose
How Ultra picks the fast and strong model levels in each CLI from what the CLI offers, with no model table to maintain.

## Requirements

### Requirement: ULTRA-040 Two internal model levels
Ultra SHALL use two internal model levels, fast and strong, and SHALL NOT show them to users as level names.

#### Scenario: Plan line wording
- **WHEN** Ultra prints its plan
- **THEN** the level is shown as low, medium, high or extra high, and fast or strong appear only per step

### Requirement: ULTRA-041 Strong is the session model
The strong level SHALL use the session's own model; Ultra SHALL NOT pick a stronger or more costly model than the session's on its own, and when the session model is the CLI's light tier the plan line SHALL say so.

#### Scenario: Strong worker in any CLI
- **WHEN** a step runs on the strong level
- **THEN** its workers run on the session model

### Requirement: ULTRA-042 Fast level picked from what the CLI offers
Within the chosen independence mode, for the fast level Ultra SHALL try, in order: the user's saved fast model for this CLI; the CLI's own lighter tier; a lighter model of the session's provider from the list the session can see; the session model. It SHALL need no web access and no maintained table, and SHALL NOT change mode to get a cheaper model; a worker whose fast model fails to start SHALL be started once more on the session model, and the plan line or report SHALL say so.

#### Scenario: CLI with a native light tier
- **WHEN** a fast step runs in a CLI whose sub-agent tool accepts a lighter tier
- **THEN** the workers run on that tier

#### Scenario: No list and no web
- **WHEN** the CLI offers no tier and no model list, and there is no web access
- **THEN** the fast workers run on the session model and the plan line says so

### Requirement: ULTRA-043 Model names only as hints
Model names MAY appear in the skill and its tips files as examples of what fast and strong mean, and SHALL NOT be the only way to resolve a level.

#### Scenario: A named model is retired
- **WHEN** a model named in a hint no longer exists
- **THEN** Ultra still resolves the fast level by the order of ULTRA-042

### Requirement: ULTRA-044 Ask only where the choice is unclear
Ultra SHALL ask the user to choose the fast model only when a user is present and the CLI offers no lighter tier and no model list with a model described as smaller, faster or cheaper; it SHALL ask once per CLI and save the answer in the user settings under `models.fast.<cli>`; when no user is present, or the save fails, it SHALL use the session model and say how to set the value.

#### Scenario: Router CLI with many models
- **WHEN** a user runs Ultra for the first time in a CLI connected to a router with no clear lighter model
- **THEN** Ultra asks once which model is the fast one and saves it in the user settings for that CLI

### Requirement: ULTRA-045 The level is named at every start
Every worker start SHALL state the model level asked for, and the plan line SHALL show the model argument actually passed or "session model", never a guessed name.

#### Scenario: Fast worker start
- **WHEN** the parent starts a fast council member
- **THEN** the start names the fast level and the model it resolved to
