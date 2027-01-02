## RENAMED Requirements
- FROM: `### Requirement: H-084 Other tickets pause when no slot is free`
- TO: `### Requirement: H-084 Other tickets pause when no slot is free, soft or hard by urgency`
- FROM: `### Requirement: H-082 Workers stop and the orchestrator waits when only tickets on review remain`
- TO: `### Requirement: H-082 When only tickets on review or blocked by a person remain, the run ends by itself or waits, by a setting`

## MODIFIED Requirements

### Requirement: H-080 Opt-in standby mode: finished terminals close and only the orchestrator watches the tracker
The harness SHALL offer a standby mode. In standby, the harness SHALL close every finished terminal, and the orchestrator SHALL stay running as the only component that watches the tracker for new tickets. The watch script SHALL keep running in standby and keep watching the orchestrator, as in H-098. The harness MUST NOT start a separate terminal or session to watch the tracker.
Source: interview 2026-11-24 R3.1, R3.3, R3.4

#### Scenario: Queue empties in standby
- **WHEN** standby is on and all tickets of the run are done
- **THEN** the finished worker terminals close, the orchestrator keeps running and checks the tracker for new tickets, and the watch script keeps running and watches the orchestrator

#### Scenario: New ticket appears in standby
- **WHEN** the orchestrator is in standby and a new ready ticket appears in the tracker
- **THEN** the orchestrator picks it up and starts work on it

#### Scenario: No extra tracker watcher
- **WHEN** the harness enters standby
- **THEN** no third terminal or session is started to watch the tracker

### Requirement: H-082 When only tickets on review or blocked by a person remain, the run ends by itself or waits, by a setting
This requirement covers the state where standby is off, every remaining ticket of the run waits on review (needs-review) or is blocked until a person answers, and no other ticket can move. In that state, the harness SHALL act by the setting `run.on_only_review`. Its values are `end` and `wait`. The default is `end`.

With `end`, the harness SHALL report and end the run by itself. It SHALL print one summary that lists each remaining ticket and what it waits for. It SHALL write one run-end line to the run ledger. It SHALL close every session of the run, the orchestrator and the context watcher included. It SHALL end the watch loop. No person has to act to end the run.

With `wait`, the harness SHALL stop the worker sessions. The orchestrator and the context watcher SHALL stay and wait for a ticket to change.

When at least one remaining ticket waits on review, `run.on_only_review` decides, also when the other tickets are blocked by a person. When only tickets blocked by a person remain, the setting `on_only_human_blocked` decides, default `wait` (delegated agent decision, design.md S8-20a). With standby on, the run does not end by itself here; it waits as with `wait`. After the run has ended, nothing starts by itself when a ticket changes; a later run treats that ticket by the usual intake rules.
Decided: design.md D80 (agent decision of 2026-12-01 under the owner's instruction of 2026-11-30, open to his veto)
Source: interview 2026-11-24 R20.3; S8-20a; owner instruction 2026-11-30 («провалідувати що новий плагін не працює гірше на попередній»); A/B check of 0.6.0 against 1.0.0-beta.1, 2026-11-30

#### Scenario: Only review tickets remain
- **WHEN** standby is off, every remaining ticket of the run is waiting on review, and `run.on_only_review` is `wait`
- **THEN** the worker sessions stop, and the orchestrator and the context watcher keep running and wait

#### Scenario: A waiting ticket changes
- **WHEN** `run.on_only_review` is `wait`, the orchestrator is waiting, and a ticket on review changes so that work can continue
- **THEN** the orchestrator starts work on that ticket again

#### Scenario: Only review tickets remain, default setting
- **WHEN** standby is off, every remaining ticket of the run is waiting on review, and `run.on_only_review` has its default value `end`
- **THEN** the harness prints one summary that lists each remaining ticket and what it waits for
- **AND** it writes one run-end line to the run ledger
- **AND** it closes every session of the run, the orchestrator and the context watcher included, and ends the watch loop

#### Scenario: Review tickets and tickets blocked by a person remain
- **WHEN** standby is off, some remaining tickets wait on review, the others are blocked until a person answers, and `run.on_only_review` is `end`
- **THEN** the run reports and ends by itself as with only review tickets, whatever `on_only_human_blocked` says

#### Scenario: Only tickets blocked by a person remain
- **WHEN** standby is off and every remaining ticket is blocked until a person answers
- **THEN** `on_only_human_blocked` decides, and with its default `wait` the orchestrator and the context watcher stay and wait

#### Scenario: A ticket changes after the run ended
- **WHEN** the run ended with tickets on review, and a person later changes one of them so that work can continue
- **THEN** nothing starts by itself, and a later run treats that ticket by the usual intake rules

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

## ADDED Requirements

### Requirement: H-171 Every ledger line names who wrote it
Every run ledger line SHALL carry the field `actor`, written last: `engine` for the watch script and the commands it runs, `<role>:<name>` inside a harness session, and `person` for a command run from a shell outside any session. It SHALL be a label for reading only and SHALL change no access.
Decided: design.md D84-4 (agent decision, home D90)
Source: home#216, item 7

#### Scenario: A session the engine launches
- **WHEN** the watch script launches a session
- **THEN** the session does not inherit the label `engine`, and the engine's label wins over a session identity the engine inherited

#### Scenario: The watch script writes a line
- **WHEN** the watch script, or a command it runs, appends a ledger line
- **THEN** the line has `actor` `engine`

#### Scenario: A session writes a line
- **WHEN** a command run inside the worker session `w-12` appends a ledger line
- **THEN** the line has `actor` `worker:w-12`

#### Scenario: A person runs a command
- **WHEN** a person runs an engine command from a shell with no harness session
- **THEN** the line has `actor` `person`

#### Scenario: An older ledger
- **WHEN** a report reads a ledger written before this field existed
- **THEN** it reads the lines without error
