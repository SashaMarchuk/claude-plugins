# orchestrator-workflow Specification

## Purpose
The workflow of the rebuilt harness orchestrator: which process it runs, and how far each element of it can be replaced.

## Requirements

### Requirement: H-001 Agnostic workflow of replaceable elements
The orchestrator's workflow MUST be agnostic and built from replaceable elements. With nothing configured, the default MUST be GSD for execution and OpenSpec for requirements, used only after the person confirms it once; the confirmation MAY be saved in the user settings. A project setting MUST beat a user setting, and OpenSpec MUST be swappable for another format or none.

Source: owner decision 2026-11-26

#### Scenario: Default workflow
- **WHEN** the configuration skill, or the start check in a project that has a `.harness` folder, runs and nothing is configured
- **THEN** the harness offers GSD for execution and OpenSpec for requirements
- **AND** it uses them only after the person confirms

#### Scenario: The confirmation is saved in the user settings
- **WHEN** the person saved a confirmed default in the user settings, and a project that has a `.harness` folder sets nothing
- **THEN** runs in that project use the saved default without a new question

#### Scenario: The project beats the user
- **WHEN** the selected project config and the user settings name different flows or requirements formats
- **THEN** the project's choice is used

#### Scenario: An unattended run with no confirmation
- **WHEN** an unattended run starts and no confirmation exists at the user level or the project level
- **THEN** it stops with a message
- **AND** it never picks a flow or a requirements format silently

#### Scenario: Another requirements format
- **WHEN** a run starts and the user prefers another requirements format, or none
- **THEN** that choice is used in place of OpenSpec
