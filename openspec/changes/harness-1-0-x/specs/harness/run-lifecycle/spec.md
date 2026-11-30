## RENAMED Requirements
- FROM: `### Requirement: H-084 Other tickets pause when no slot is free`
- TO: `### Requirement: H-084 Other tickets pause when no slot is free, soft or hard by urgency`

## MODIFIED Requirements

### Requirement: H-083 One ticket can start out of turn at top priority
The harness SHALL let the owner start development of one specific ticket. While other work is active, the owner SHALL be able to launch a ticket out of turn, and the harness SHALL carry it to the end at the highest priority. How a ticket is marked as urgent: see design.md D3.
Source: interview 2026-11-24 R2.1, R2.2; D3

#### Scenario: Single ticket, no run active
- **WHEN** no run is active and the owner starts development of one ticket
- **THEN** the harness runs that one ticket

#### Scenario: Urgent ticket during an active run with a free slot
- **WHEN** a run is active, the owner marks a ticket as urgent, and a worker slot is free
- **THEN** the urgent ticket starts before any other queued ticket and runs to the end

### Requirement: H-084 Other tickets pause when no slot is free, soft or hard by urgency
When an urgent ticket arrives and the concurrency limit leaves no free slot, the harness SHALL pause other tickets to make room, soft or hard by the incoming ticket's urgency. A soft pause SHALL finish only the current step or the whole ticket; a hard pause SHALL stop execution at once. Which ticket pauses, the default type and how it continues: design.md D3.
Source: interview 2026-11-24 R2.3, R2.4; D3

#### Scenario: No free slot, soft pause
- **WHEN** an urgent ticket arrives, no slot is free, and a soft pause applies
- **THEN** a running ticket finishes its current step (or the whole ticket, by the chosen variant) and pauses, and the urgent ticket takes its slot

#### Scenario: No free slot, hard pause
- **WHEN** an urgent ticket arrives, no slot is free, and a hard pause applies
- **THEN** a running ticket stops at once and the urgent ticket takes its slot

### Requirement: H-087 Hard stop variants that may force-close sessions
A hard stop SHALL stop work at once. It MAY force-close sessions; the rule "never force-close a session" SHALL NOT apply to a hard stop. A force-close MUST target each process as in H-103 (agent decision, design.md S8-27). Final variants and forced send: design.md D25. Run state kept for recovery at an immediate hard stop: design.md S8-20b.
Decided: design.md D37-LIFECYCLE-4, D37-LIFECYCLE-6
Source: interview 2026-11-24 R20.7, R20.8; D25; S8-20b; S8-27; CTX-exact-pid

#### Scenario: Owner's recommended hard-stop variants
- **WHEN** the owner chooses a hard stop
- **THEN** the recommended variants are: an immediate total shutdown with no message; a stop message force-sent ahead of the session's queue, (feasible, see design.md D37-LIFECYCLE-4); and a stop or park prompt put in the session's queue

#### Scenario: Immediate total shutdown
- **WHEN** the owner chooses the immediate hard stop
- **THEN** the harness closes the run's sessions at once without sending them a message

#### Scenario: Hard stop by message
- **WHEN** the owner chooses a hard stop by message
- **THEN** the harness sends the stop message and, when the session has queued it, force-sends it ahead of the session's queue with the send-now key chord (design.md D37-LIFECYCLE-4); with the forced send switched off or not possible, the message waits in the queue; a session that does not park within the configured wait is handled as design.md D37-LIFECYCLE-6 states

#### Scenario: A session does not park after a hard stop message
- **WHEN** a session has not parked within the configured wait (default 120 seconds) after a hard stop by message was issued
- **THEN** the engine writes one record for that session and force-closes it by its exact process ID, and sessions that parked are closed the normal way (design.md D37-LIFECYCLE-6)

#### Scenario: Hard stop by message while the service is down
- **WHEN** the owner chooses a hard stop by message and the harness knows that the service is down
- **THEN** the harness sends no message and closes the run's sessions as in the immediate hard stop (design.md D37-LIFECYCLE-6)

### Requirement: H-088 Automatic recovery after sleep, failure or reboot; asking first is a setting
After the laptop sleeps, a failure occurs, or the machine reboots, the harness SHALL resume the last run's sessions and continue where it stopped. By default it SHALL do this without asking. A setting SHALL let the owner require permission first. After a reboot, recovery begins at the next harness start (agent decision, design.md D32).
Decided: design.md D37-LIFECYCLE-1, D37-LIFECYCLE-2, D42h, D42i
Source: interview 2026-11-24 R20.10 (confirmed restatement), R20.11; D32

#### Scenario: Wake after sleep, default setting
- **WHEN** the laptop wakes from sleep during a run and the default setting applies
- **THEN** the harness resumes the run's sessions and continues from where they stopped, without asking

#### Scenario: Recovery requires permission
- **WHEN** the setting to ask first is on and the harness restarts after a failure or a reboot
- **THEN** the harness asks the owner and resumes only after the owner allows it

#### Scenario: After a reboot (design.md D32)
- **WHEN** the machine reboots during a run and the default setting applies
- **THEN** nothing starts by itself, and the next `/harness:run` or `/harness:resume` resumes the last run without asking

#### Scenario: A session of the last run is dead (design.md D37-LIFECYCLE-1)
- **WHEN** recovery finds a session of the last run that is no longer alive
- **THEN** the harness resumes that session by its ID once if the design.md D14 conditions hold, and otherwise starts a new session with the context pack

#### Scenario: The terminal app was quit or restarted during a run (design.md D42h)
- **WHEN** the terminal app was quit or restarted during a run and some of the run's sessions are no longer alive
- **THEN** the harness reads the session registry, leaves every session whose process is alive, and resumes each other session by its recorded ID under its recorded account label (H-139)
- **AND** each resumed session has a live process within 60 seconds

#### Scenario: The orchestrator stopped on an error after sleep (design.md D42i)
- **WHEN** the machine wakes, the orchestrator is alive, and its last turn ended with an API error
- **THEN** the watch script sends the orchestrator a continue instruction with an id, at most 3 times, 2 minutes apart
- **AND** with the service reachable and the machine awake, the first goes out within 3 minutes of the wake
- **AND** if the orchestrator still does not run again, it is restarted as H-098 states

#### Scenario: A worker stopped on an error after sleep (design.md D42i)
- **WHEN** the orchestrator runs after a wake, a worker is alive, and the worker's last turn ended with an API error
- **THEN** the orchestrator sends that worker a continue instruction with an id, at most 3 times, 2 minutes apart
- **AND** if the worker still does not run, it is handled as a hung session (H-091)
- **AND** before a resume by ID, a worker process that is still alive is closed the normal way, never by force

#### Scenario: The orchestrator and a worker both stopped after sleep (design.md D42i)
- **WHEN** the machine wakes, and the orchestrator and a worker both ended their last turn with an API error
- **THEN** the watch script continues the orchestrator first, and the worker gets nothing until the orchestrator runs again
- **AND** the orchestrator then checks the worker and sends it the continue instruction

#### Scenario: The service is down or the machine sleeps again (design.md D42i)
- **WHEN** a continue instruction is due and the service is down
- **THEN** nothing is sent (H-095), and the count does not advance until the service is back
- **AND** when the machine sleeps again before the instruction is sent, the count does not advance, and the instruction is due again after the next wake
