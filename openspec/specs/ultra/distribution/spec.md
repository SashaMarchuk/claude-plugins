# ultra/distribution Specification

## Purpose
How Ultra ships as one portable skill, which CLIs it supports and verifies live, its version and migration notes, and how callers in this repository use it.

## Requirements

### Requirement: ULTRA-090 One portable skill
Ultra SHALL ship as one skill named `ultra` that names no host-only variable or absolute home path, and that refers to its own files relative to the skill folder.

#### Scenario: Install in a CLI that reads Agent Skills
- **WHEN** Ultra is installed in a CLI that reads Agent Skills
- **THEN** the skill loads and finds its reference files without any host variable

### Requirement: ULTRA-091 Old command names keep working
In CLIs that have commands, `ultra:run` SHALL stay as a thin alias that calls the `ultra` skill with the given arguments, and `ultra:resume` SHALL call it with `--resume` followed by the given arguments.

#### Scenario: Old slash command
- **WHEN** a Claude Code user types `/ultra:run` with a request
- **THEN** the `ultra` skill runs that request

### Requirement: ULTRA-092 Per-CLI tips load on demand
Tips for one CLI SHALL live in `references/hosts/<cli>.md`, carry the CLI version they were tested with, and SHALL be read only when the skill runs in that CLI.

#### Scenario: Codex run
- **WHEN** Ultra runs in Codex
- **THEN** it reads the Codex tips file and no other CLI's tips file

### Requirement: ULTRA-093 Every supported CLI verified live before release
Ultra SHALL support Claude Code, Codex, Antigravity, Pi and OpenCode, and 2.0.0 SHALL NOT be released until a real local run in each of the five has passed, with its independence mode and resolved models recorded in the changelog; other CLIs the marketplace installs into SHALL be listed as not verified.

#### Scenario: Release notes
- **WHEN** 2.0.0 is released
- **THEN** the changelog lists each of the five CLIs with the independence mode and models of its verified local run

### Requirement: ULTRA-094 No team mode dependency
Ultra SHALL NOT depend on any CLI's team or swarm mode, and SHALL keep validators unable to message each other.

#### Scenario: Team mode available
- **WHEN** a CLI offers an experimental team mode
- **THEN** Ultra still starts its workers as independent agents

### Requirement: ULTRA-095 Version 2.0.0 with a migration note
The release SHALL be 2.0.0, and its changelog SHALL list every removed flag with its replacement, state that execution is gone and what to do instead, state that the default is now medium and that `--medium` means a lighter set than before, and state that 1.x runs cannot be resumed.

#### Scenario: Reader upgrading from 1.5
- **WHEN** a 1.5 user reads the 2.0.0 changelog
- **THEN** it maps each removed flag to its replacement

### Requirement: ULTRA-096 Old tier flags mapped in 2.x
Throughout the 2.x line, Ultra SHALL accept `--small`, `--large`, `--xl` and `--extralarge`, map them to low, high, xhigh and xhigh, and print a one-line notice.

#### Scenario: Old large flag
- **WHEN** a caller passes `--large`
- **THEN** Ultra runs the high level and prints that `--large` is now `--high`

### Requirement: ULTRA-097 Removed options are ignored with a notice
Ultra SHALL ignore `--agents`, `--focus`, `--mode`, `--terminal`, `--ask=critical`, `--ask=all` and `--i-know-the-cost`, print one line naming each ignored option, and continue; a leading `/name` token SHALL be read as part of the request; `--task=<name>` SHALL remain and name the run.

#### Scenario: Terminal flag
- **WHEN** a call carries `--terminal=2`
- **THEN** Ultra prints that `--terminal` is ignored and runs the request

### Requirement: ULTRA-098 Callers in this repo updated in the same release
`ultra-analyzer` and `antropic-chat-migrate` SHALL, in the same release, call Ultra with a new level flag and `--fresh`, pass `--verdict` and read the verdict line of ULTRA-081, and check for the `ultra` skill by name; a test SHALL check that the skill name they call exists in the Ultra plugin.

#### Scenario: Analyzer gate
- **WHEN** `ultra-analyzer` runs a gate after the release
- **THEN** it calls the `ultra` skill with a new level flag and `--fresh` and reads `Verdict: PASS` or `Verdict: FAIL`

### Requirement: ULTRA-099 No vendor names in skill text
Skill text and comments SHALL NOT name a vendor or a single CLI as a requirement, except model names given as hints and the per-CLI tips files.

#### Scenario: Skill review
- **WHEN** the skill files outside `references/hosts/` are searched for CLI or vendor names
- **THEN** only model-name hints are found

### Requirement: ULTRA-089 Ultra starts only when asked for
Ultra's description SHALL say that it runs only when a user or a caller names it, such as "run ultra on this plan", and Ultra SHALL NOT start by itself on a loosely matching request.

#### Scenario: Ordinary question
- **WHEN** a user asks an ordinary question without naming Ultra
- **THEN** Ultra does not start
