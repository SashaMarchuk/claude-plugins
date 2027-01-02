## ADDED Requirements

### Requirement: IH-083 Optional turn-to-item draft by any decision API
`check.match` SHALL be off by default and SHALL never be asked about. When it is set to a helper under `references/checks/` or to the person's own command that follows the contract in `references/checks/README.md`, `collect` SHALL run it before the turns ledger and SHALL treat its output only as a draft. Without it, `collect` SHALL do the same matching by reading. Shared helper code SHALL name no provider.

#### Scenario: No decision API configured
- **WHEN** `check.match` is not set
- **THEN** collect matches every turn itself and nothing is sent anywhere

#### Scenario: Drafted row
- **WHEN** the helper drafts a row
- **THEN** collect SHALL check that row against its turn

#### Scenario: Low-confidence draft
- **WHEN** the helper drafts a turn with a confidence under `check.threshold`, or marks it `off`
- **THEN** collect SHALL match that turn by hand

## MODIFIED Requirements

### Requirement: IH-082 Optional outside coverage check
`check.coverage` SHALL be off by default and SHALL never be asked about; when set to a helper under `references/checks/` or to the person's own command that follows the contract in `references/checks/README.md`, `collect` SHALL run it over the turns file and the written record and re-read every turn scored under `check.threshold` (default 0.7). The check SHALL only point at turns; it SHALL never mark a turn as carried, and without its key it SHALL send nothing.

#### Scenario: No key
- **WHEN** the configured check finds no key
- **THEN** it exits without sending anything and the collect goes on without it
