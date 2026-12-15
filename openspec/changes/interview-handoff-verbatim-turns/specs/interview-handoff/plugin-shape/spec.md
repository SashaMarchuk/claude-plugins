## MODIFIED Requirements

### Requirement: IH-058 No connector or method named in code
No file under `commands/`, `skills/` or `scripts/` SHALL name a connector, a method or a requirements format; the skill SHALL name the sources it needs and read what answers them from the resolved config; concrete tool and method names SHALL appear only in `config/recommended.json`, a requirements format SHALL be named only inside its own file under `references/formats/`, a session record format only inside its own file under `references/records/`, and an outside check only inside its own file under `references/checks/`.

#### Scenario: Source searched for names
- **WHEN** the files under `commands/`, `skills/` and `scripts/` are searched for a connector, method or format name
- **THEN** none is found; concrete tool and method names appear only in `config/recommended.json`, a format name only in its own file under `references/formats/`, a record format only under `references/records/` and a check only under `references/checks/`
