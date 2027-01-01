## RENAMED Requirements

- FROM: `### Requirement: H-106 Only a confirmed out-of-memory stop may lower the worker cap`
- TO: `### Requirement: H-106 A confirmed out-of-memory stop lowers the cap by one`

## MODIFIED Requirements

### Requirement: H-106 A confirmed out-of-memory stop lowers the cap by one
When a container stops because the machine ran out of memory, and that cause is confirmed, the harness SHALL lower the worker cap by one automatically. When the cap is already 1, the harness SHALL keep the cap at 1 and restart the task. The harness MUST NOT lower the cap for a stop whose cause is not confirmed as lack of memory.
Decided: design.md D37-LIMITS-1, D37-LIMITS-2, D37-LIMITS-4, D37-LIMITS-6, D37-FLOW-8
Source: interview 2026-11-24 R21.3

#### Scenario: Confirmed out-of-memory stop with a cap above one
- **WHEN** the worker cap is 3 and a container stops, and the cause is confirmed as lack of memory
- **THEN** the cap becomes 2

#### Scenario: Confirmed out-of-memory stop at a cap of one
- **WHEN** the worker cap is 1 and a container stops, and the cause is confirmed as lack of memory
- **THEN** the cap stays at 1 and the task restarts

#### Scenario: Stop with an unconfirmed cause
- **WHEN** a container stops and the engine's check of the container runtime's own record does not say out of memory, or the record cannot be read
- **THEN** the worker cap does not change

#### Scenario: The same stop is reported twice (design.md D37-LIMITS-1)
- **WHEN** the worker cap is 3 and one confirmed out-of-memory stop is reported two times
- **THEN** the cap becomes 2, not 1

#### Scenario: The lowered cap lasts for the run only (design.md D37-LIMITS-2)
- **WHEN** a run lowered the cap from 3 to 2, the run is resumed, and later a new run starts
- **THEN** the resumed run keeps a cap of 2, the configured value is still 3, and the new run starts with a cap of 3

#### Scenario: The stopped task after the cap is lowered (design.md D37-LIMITS-4)
- **WHEN** the worker cap is 3, three workers run, and one ticket's container stops with a confirmed lack of memory
- **THEN** the cap becomes 2, the other two workers continue, and the stopped task restarts when a slot is free under the cap of 2

#### Scenario: The project config holds a check command (design.md D37-FLOW-8)
- **WHEN** the selected project config holds a non-empty command for the out-of-memory check
- **THEN** the harness refuses to start and runs no command from that config
- **AND** the message tells the person to move the command to the user config and to keep only its label in the project config

### Requirement: H-107 Per-stage and heavy-operation limits
The harness SHALL support limits per stage, such as a browser or UI check, next to the overall worker cap, and one shared limit for heavy operations. The owner left the choice of heavy operations to the orchestrator or a recommended list; as an agent decision, a default list is fixed and stage and heavy limits default to 1 (design.md D26). The orchestrator MAY extend the list but MUST NOT raise a limit.
Decided: design.md D37-LIMITS-7
Source: interview 2026-11-24 R21.4, R21.5; D26

#### Scenario: A running session needs a heavy or stage slot under a soft stop (design.md D37-LIFECYCLE-7)
- **WHEN** a soft stop is in force and a session that already runs asks for a heavy or stage slot to finish its step
- **THEN** the harness grants the slot under the normal limits, so the step can finish

#### Scenario: The stop state cannot be read (design.md D37-LIFECYCLE-7)
- **WHEN** a session asks for a slot of any kind and the run's stop state cannot be read
- **THEN** the harness refuses the slot

#### Scenario: A stage limit holds while tickets run in parallel
- **WHEN** the worker cap is 3, the browser stage limit is 1, and one ticket is already in a browser check
- **THEN** a second ticket that reaches the browser check waits, while other tickets continue in other stages

#### Scenario: The shared heavy-operation limit holds
- **WHEN** the heavy-operation limit is 1 and one worker is running an operation that counts as heavy
- **THEN** another worker that starts a heavy operation waits until the first one ends

#### Scenario: No stage or heavy limit is configured
- **WHEN** a project sets only the worker cap
- **THEN** the harness applies the default limits of design.md D26 (agent decision)

#### Scenario: The orchestrator extends the heavy list
- **WHEN** the orchestrator finds an operation that is not on the default list and judges it heavy
- **THEN** that operation counts as heavy, and no limit is raised

#### Scenario: The holder releases its heavy or stage slot (design.md D37-LIMITS-7)
- **WHEN** a session releases a heavy or stage slot, and its session name and session ID match the slot record
- **THEN** the harness frees the slot

#### Scenario: Another caller tries to release a heavy or stage slot (design.md D37-LIMITS-7)
- **WHEN** any caller other than the holder session releases a heavy or stage slot
- **THEN** the harness refuses, the slot stays held, and the message names the owner's way out

#### Scenario: The owner forces a heavy or stage slot free (design.md D37-LIMITS-7)
- **WHEN** the owner forces the release of a heavy or stage slot
- **THEN** the harness frees it only from a terminal, after the owner types the session name, and only when the holder is not working or starting
- **AND** it writes one line to the run ledger, the same as for a worker slot

### Requirement: H-110 Optional per-window thresholds, set by the user, and the stop action at each
Thresholds on limit usage SHALL be optional and set by the user, one per window: 5-hour, weekly and any other window present. When switched on, the harness SHALL read them and apply the user's values. A project MAY set its own, and the project setting SHALL beat the user setting. Setup SHALL offer 90% for every window. The action at each threshold SHALL be configurable: a soft stop or a hard stop, and which kind.

Source: interview R23.3, R20.13; D28, D28a, D77; owner 2026-11-26, 2026-11-29

#### Scenario: Thresholds are switched off
- **WHEN** neither the project settings nor the user settings switch a threshold on
- **THEN** no threshold action runs below a limit
- **AND** the wait at a limit that was hit still applies (H-114)

#### Scenario: Setup offers the default
- **WHEN** the person reaches the limits part of setup
- **THEN** setup offers a threshold of 90% for every window
- **AND** thresholds are switched on only after a yes

#### Scenario: Each window has its own threshold
- **WHEN** the user sets 80% for the 5-hour window and 90% for the weekly window, and an account reaches 80% of its 5-hour window and 85% of its weekly window
- **THEN** the action of the 5-hour threshold runs
- **AND** the weekly threshold triggers nothing

#### Scenario: A threshold triggers its configured action
- **WHEN** a project sets "weekly window at 90%, soft stop after the current step" and an account reaches 90% of its weekly window
- **THEN** the harness runs that soft stop

#### Scenario: A threshold set to a hard stop
- **WHEN** the settings set "5-hour window at 95%, hard stop by message" and an account reaches 95% of its 5-hour window
- **THEN** the harness runs the hard stop by message as H-087 says: the stop message goes to each session, and a session that does not park within the configured wait is force-closed by its exact process ID
- **AND** the run ledger records which threshold started the hard stop

#### Scenario: A hard stop with no variant named
- **WHEN** a threshold sets a hard stop and names no variant
- **THEN** the harness uses the hard stop by message, because it lets each session park before any force-close

#### Scenario: An immediate hard stop at a threshold
- **WHEN** a threshold sets the immediate hard stop and an account reaches it
- **THEN** the harness closes the run's sessions at once without a message, as H-087 says, and keeps the run state for recovery

#### Scenario: Project and user settings both exist
- **WHEN** the user settings and the project settings both set a threshold for the same window
- **THEN** the project setting wins for runs in that project
- **AND** other projects keep the user setting

#### Scenario: A window has no threshold
- **WHEN** thresholds are set for the weekly window only and an account also reports a 5-hour window
- **THEN** no threshold action runs for the 5-hour window

#### Scenario: Another account is over its threshold
- **WHEN** a threshold pauses new workers, account A is over it, and account B is under it
- **THEN** a worker that starts on account B starts
- **AND** a worker that starts on account A waits
