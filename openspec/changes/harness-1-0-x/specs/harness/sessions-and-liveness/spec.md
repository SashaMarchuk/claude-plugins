## RENAMED Requirements
- FROM: `### Requirement: H-148 Terminal actions are checked by exact proof`
- TO: `### Requirement: H-148 Every terminal action is checked after it is done, by exact proof`
- FROM: `### Requirement: H-098 The orchestrator and the context watcher supervise each other, and the orchestrator starts the context watcher`
- TO: `### Requirement: H-098 The watch script supervises the orchestrator, with no model session`

## MODIFIED Requirements

### Requirement: H-098 The watch script supervises the orchestrator, with no model session
The deterministic watch script SHALL check that the orchestrator lives and works, also in standby, and SHALL restart it if it stopped or hangs. The harness MUST NOT run a model session that watches the orchestrator. The orchestrator SHALL start the watch script again if it is gone, and the watch script SHALL also come back after a signal ended it while no orchestrator lives. Restart path: design.md D23. Decided: design.md D86

Source: interview 2026-11-24 R3.4, R3.5, R3.8; owner rule 2027-01-03 (nothing is watched on a clock by a model); D23

#### Scenario: Run start
- **WHEN** a run starts
- **THEN** the watch script starts with it, and no session that watches the orchestrator is started

#### Scenario: Orchestrator fails
- **WHEN** the orchestrator's process is gone while the run goes on
- **THEN** the watch script runs the restart command from design.md D23, and the orchestrator is restarted

#### Scenario: Orchestrator hangs
- **WHEN** the orchestrator's process lives, and for the set time no tick began, no hook event came and no tick runs
- **THEN** the watch script sends it at most 3 messages, and with no hook event after them it closes it the normal way and restarts it
- **AND** a close that is held writes one owner action in an hour, and nothing is closed by force

#### Scenario: False alarm
- **WHEN** the orchestrator writes a hook event after the alarm and before the first message, for example after the machine slept
- **THEN** it gets no message and is not restarted

#### Scenario: Context watcher stops
- **WHEN** the context watcher of a run that began before `1.0.15` stops
- **THEN** no new one is started

#### Scenario: Watch script ended by a signal
- **WHEN** a signal ends the watch script while the run goes on and no hard stop is in force
- **THEN** it is started again, also when the orchestrator is dead

#### Scenario: Standby
- **WHEN** the run is in standby
- **THEN** the watch script keeps running and watching the orchestrator

### Requirement: H-090 The orchestrator inspects a session's transcript or terminal by its recorded identifier
The orchestrator SHALL record the identifier of each terminal it launches. Besides the hook log, the orchestrator SHALL be able to read a specific session's terminal or transcript with a low-cost model to judge its status, including whether that session started other sessions. The orchestrator SHALL act on what it finds. Recording the session ID as well is an agent decision; see design.md S8-SESSIONS.

Source: interview 2026-11-24 R19.2; S8-SESSIONS; owner message 2026-11-25 (iTerm2 incident)

#### Scenario: Orchestrator checks one session
- **WHEN** the orchestrator needs to know the status of one worker session
- **THEN** it uses the recorded identifier to find that session's terminal or transcript
- **AND** a low-cost model reads it and reports the session's status

#### Scenario: A session started other sessions
- **WHEN** the transcript shows that the session started further sessions
- **THEN** the status report says that further sessions were started

#### Scenario: The registry record is kept current (design.md D42h)
- **WHEN** a session starts or its status changes
- **THEN** its registry record holds the session ID, the process ID, the terminal identifier, the account label, the folder and the status

### Requirement: H-092 Resume the same session by ID first, then a new session with full context
To recover or resume a ticket's work, the orchestrator SHALL first try to reopen the same session by ID in the existing terminal, keeping the cache. If that fails, it SHALL start a new session; a fresh terminal is last (the owner's order, R18.2). A new session MUST get all the context it needs to continue the ticket. The orchestrator picks the step at run time (conditions, context pack: design.md D14).

Source: interview 2026-11-24 R18.2, R18.3, R11.4; D14

#### Scenario: Same session can be reopened
- **WHEN** a session stopped abruptly and its session ID and transcript are available on this machine
- **THEN** the orchestrator reopens that session by ID in its existing terminal and continues

#### Scenario: Same session cannot be reopened
- **WHEN** the old session is on another computer, holds no usable information, or the resume fails
- **THEN** the orchestrator starts a new session and gives it all the context the ticket needs

#### Scenario: The existing terminal is gone
- **WHEN** neither the same session nor a new session can run in the existing terminal
- **THEN** the orchestrator starts the session in a fresh terminal

### Requirement: H-132 Every call to the terminal app has a time limit, and an app that does not answer is recorded
The harness SHALL put a hard time limit on every call it makes to the terminal app. Before a terminal action it SHALL check that the app answers. An app that does not answer in time SHALL be recorded as not answering, and the harness MUST NOT wait for it without end. The limits are an agent decision; see design.md D42a.

Source: owner message 2026-11-25 (iTerm2 incident); D42a

#### Scenario: The terminal app does not answer
- **WHEN** the terminal app takes 60 seconds to answer the check
- **THEN** the harness records "terminal app not answering" within 6 seconds
- **AND** no harness call to the app waits more than 10 seconds

#### Scenario: The terminal app answers
- **WHEN** the terminal app answers the check in time
- **THEN** the terminal action runs

#### Scenario: The machine has no ready-made timeout command
- **WHEN** the operating system ships no timeout command
- **THEN** the time limit still holds, because the harness brings its own timer (design.md D42a)

### Requirement: H-135 The terminal app is never quit or restarted, and nothing is closed under a busy session
The harness MUST NOT quit or restart the terminal app. It MUST NOT close a window or a tab when that would end a busy session. It SHALL read the status of every affected session first, refuse, and list the busy sessions. A hard stop (H-087) is the only exception, and it closes only the run's own sessions. See design.md D42d.

Decided: design.md D37-SESSIONS-9 (held close resolved), D82 (the engine's own sessions close at run end on hook proof)

Source: owner message 2026-11-25 (iTerm2 incident); D42d

#### Scenario: A held close is resolved (design.md D37-SESSIONS-9)
- **WHEN** a close was held because the session was busy, showed a dialog or held a draft, and the harness recorded the owner action "close session <name>"
- **AND** that session later closes normally, or a close finds its process gone
- **THEN** the engine writes one owner-action-resolved line to the run ledger, and run status no longer lists that action
- **AND** a repeated close adds no second line, and a held close of another session stays listed

#### Scenario: A close would end a busy session
- **WHEN** a harness command would close a window or a tab, and a session that would end with it is busy, which means its turn is running or one of its tool calls is open
- **THEN** the command exits with a non-zero code, lists the busy sessions and closes nothing

#### Scenario: The engine's own sessions close at run end on hook proof (design.md D82)
- **WHEN** the run ends, the harness closes the orchestrator or the context watcher, and its screen read is unknown, which means the screen shows no idle input line and also no draft, no dialog and no running turn
- **AND** the session's hook log shows `Stop` as the newest event, with no tool call that started and has not ended
- **THEN** the harness counts the session as idle by this hook-log proof alone, which is the hook-log part of the iTerm2 idle proof, and closes it
- **AND** a screen read that shows a draft, a dialog or a running turn still holds the close
- **AND** this applies only to these two sessions and only at run end; the rules for typing an instruction into a session (H-099) do not change

#### Scenario: Only the view closes
- **WHEN** a harness command closes a view of a session that runs in the session host
- **THEN** the session keeps running, so the close is allowed

#### Scenario: The terminal app is hung
- **WHEN** the terminal app is hung during a run
- **THEN** the harness does not quit or restart it, and it leaves that choice to the owner

### Requirement: H-136 A session starts with a clean environment
The harness SHALL start every session with an environment built from a short allow-list plus the variables the harness sets on purpose. Nothing else SHALL pass from the launching process. The same SHALL hold for a terminal app that the harness starts. The harness SHALL check this after launch and SHALL abort a launch that fails. See design.md D42e.

Decided: design.md D37-SESSIONS-7, D37-SESSIONS-9, D61

Source: owner message 2026-11-25 (iTerm2 incident); D42e

#### Scenario: The runtime binary comes from the repository (design.md D61)
- **WHEN** the person's PATH and shell variables are their own, but the runtime binary on that PATH resolves inside the project or one of its worktrees
- **THEN** the harness uses the person's environment as given, refuses the launch and names the path of the runtime binary

#### Scenario: The person has trusted the project folder (design.md D37-SESSIONS-7)
- **WHEN** a session is launched in a worktree of the project, and the person has already trusted the project folder in the runtime
- **THEN** the harness writes the same trust for that worktree before the session starts

#### Scenario: The person has not trusted the project folder (design.md D37-SESSIONS-7)
- **WHEN** a session is launched and the project folder is not trusted in the runtime
- **THEN** the harness writes no trust, stops the launch and records one owner action

#### Scenario: The trust action is resolved (design.md D37-SESSIONS-9)
- **WHEN** a launch stopped with the owner action "project not trusted in the runtime", and a later launch passes the trust check
- **THEN** the engine writes one owner-action-resolved line to the run ledger
- **AND** run status no longer lists that action
- **AND** a later failure of the trust check lists the action again

#### Scenario: The launcher runs inside another session
- **WHEN** the launcher runs from a shell inside another Claude Code session
- **THEN** the new session's process holds no variable that identifies the parent session
- **AND** the new session records its own transcript, as a session started by hand does

#### Scenario: What the environment holds
- **WHEN** a session is launched
- **THEN** its environment holds only the allow-list, the harness's session mark, the runtime profile's variables and the values of the account command (design.md D37-SESSIONS-2, D37-SESSIONS-3, D37-SESSIONS-5)

#### Scenario: The check after launch fails
- **WHEN** the new process holds a variable with the runtime's prefix that the harness did not set
- **THEN** the harness closes that new session by its exact process ID and reports the launch as failed
- **AND** the run ledger records the name of the variable and never its value

### Requirement: H-139 A session keeps the account it was first launched with
The harness SHALL record a session's account label once, at first launch, in the session registry. Every resume or reopen SHALL use that record. A resume under another account MUST be refused. A session with no record SHALL be shown as "unknown", and the harness MUST NOT guess its account. See design.md D37-SESSIONS-5 and D42k.

Source: owner message 2026-11-25 (iTerm2 incident); D37-SESSIONS-5; D42k

#### Scenario: A resume uses the record
- **WHEN** the harness resumes or reopens a session
- **THEN** it launches the session under the account label in the registry record

#### Scenario: The caller names another account
- **WHEN** the registry record holds one account label and the caller passes a different one
- **THEN** the command exits with a non-zero code, names both labels and does not resume the session

#### Scenario: A session has no record
- **WHEN** a session has no account in the registry
- **THEN** the harness lists its account as "unknown" and does not resume it by itself

#### Scenario: The configuration changes during a run
- **WHEN** the account label of a role changes in the configuration while a run is active
- **THEN** sessions that already exist keep their recorded label, and only new sessions use the new one

### Requirement: H-148 Every terminal action is checked after it is done, by exact proof
After each terminal action, the harness SHALL check the result by exact proof only: the instruction ID in the transcript, a hook event, the process and session ID, or a known screen pattern. A screen result SHALL count only when a second reading agrees. No model SHALL read the screen for this check, and no exact proof SHALL count as a failed check.

Source: owner decision 2026-11-26: RP3.9; re-validated 2026-11-30 (item B5)
Decided: design.md D71

#### Scenario: Delivery is proven exactly
- **WHEN** the harness delivers an instruction and the session's transcript records it, or the hook log shows `UserPromptSubmit` for it
- **THEN** the check passes without a model call

#### Scenario: A launch is proven by its process
- **WHEN** the harness launches a session
- **THEN** the session counts as started only when its process, with its session ID, is alive in two samples in a row
- **AND** the first delivery waits for the exact idle proof of H-099 and refuses otherwise

#### Scenario: A dialog is proven by a hook event
- **WHEN** a session waits on a permission dialog
- **THEN** the hook log shows `PermissionRequest` or a `Notification` of the permission kind, and the harness reads the session as waiting on a dialog

#### Scenario: An idle prompt is proven by a hook event
- **WHEN** a session finished its turn and waits for input
- **THEN** the hook log shows a `Notification` of the idle kind after the newest `Stop`, and the harness may count it as exact proof of idle under H-099

#### Scenario: A screen read is sampled twice
- **WHEN** the harness reads a session's state from the screen
- **THEN** it reads the screen again after a short pause, and the reading counts only when both agree

#### Scenario: No exact proof
- **WHEN** no exact check can prove the result of an action
- **THEN** the check counts as failed, and the harness handles it as a failed action (H-091)

#### Scenario: Nothing is typed without exact proof
- **WHEN** the screen looks idle but the exact checks of H-099 say busy or unknown
- **THEN** the harness types nothing

## ADDED Requirements

### Requirement: H-177 An orchestrator with a large context is replaced by a fresh one
When the orchestrator's context reaches a set size, the harness SHALL replace it, between two ticks, with a fresh orchestrator that goes on from the run's records. The size SHALL be a setting with a default, and SHALL have a value that switches it off. Decided: design.md D86

Source: owner request 2027-01-03 (home#477)

#### Scenario: The size is reached
- **WHEN** a tick ends and its orchestrator's context is at or over the set size
- **THEN** the orchestrator ends its turn, its session is closed, and a fresh one starts from the handoff file
- **AND** this does not count as a restart under the hourly cap

#### Scenario: The close is held
- **WHEN** the orchestrator's session cannot be closed the normal way, for example because its input line holds a person's text
- **THEN** it goes on with its context, and the harness does not ask again for an hour

#### Scenario: A fresh session over the size
- **WHEN** the set size is below the context of a fresh session
- **THEN** the session is not replaced in its first hour

### Requirement: H-133 A session survives a terminal app that hangs, quits or restarts
On a machine that has a session host, a session that the harness starts SHALL keep running when the terminal app hangs, quits or restarts. The terminal app SHALL only show the session, so the owner keeps an interactive view (H-100). With no session host, the harness SHALL say so at start. How sessions are hosted is an agent decision; see design.md D42b.

Source: owner message 2026-11-25 (iTerm2 incident); D42b; re-validated 2026-11-30 (item B7)

#### Scenario: The terminal app is force-quit while a worker is busy
- **WHEN** the terminal app is force-quit while a worker session is in the middle of a turn
- **THEN** the worker keeps the same process ID and its work continues
- **AND** when the app runs again, the harness can show that session in it again

#### Scenario: The terminal app quits the normal way
- **WHEN** the terminal app quits the normal way during a run
- **THEN** the run's sessions keep running, as in the force-quit case

#### Scenario: The machine has no session host (design.md D42b)
- **WHEN** the start check finds no session host on the machine
- **THEN** the harness says once that sessions will not survive a restart of the terminal app, and the run starts with sessions directly in the terminal app
- **AND** recovery from the registry (H-088) is the only cover for those sessions

Re-validated 2026-11-30 (item B7): agent decision under the owner's instruction of 2026-11-30, open to his veto.

### Requirement: H-134 A run starts and continues without the terminal app
When repeated checks of H-132 fail, the terminal app counts as hung. The harness SHALL then start or continue the run in the session host with no view. It SHALL record the switch in the run ledger and raise an attention notice that names the attach command. It SHALL NOT re-check the app on a timer or open the view by itself. See design.md D42c.

Source: owner message 2026-11-25 (iTerm2 incident); D42c; re-validated 2026-11-30 (item B7)

#### Scenario: The app is hung at run start
- **WHEN** two checks of the terminal app fail within 60 seconds at run start
- **THEN** the run starts in the session host within 15 seconds of the second failure
- **AND** the run ledger records the switch, and the attention notice names the command that shows the sessions

#### Scenario: The app hangs during a run
- **WHEN** the terminal app stops answering during a run
- **THEN** the sessions continue, and the harness reaches them through the session host

#### Scenario: The app answers again
- **WHEN** the terminal app answers again after it was hung
- **THEN** the harness restarts no session and opens no view by itself
- **AND** the person may show the sessions with the command named in the attention notice

#### Scenario: The app is hung and there is no session host
- **WHEN** the terminal app is hung at run start and the machine has no session host
- **THEN** the run does not start, and the message names the hung app and the missing session host

Re-validated 2026-11-30 (item B7): agent decision under the owner's instruction of 2026-11-30, open to his veto.

### Requirement: H-165 Consecutive steps of one ticket on the same runtime and model run in one worker session
Consecutive flow steps of one ticket on the same runtime and model SHALL run in one worker session, each step sent as a new instruction. Each step SHALL keep its own result line, proof and ledger lines. A step on another runtime, model or read-only setting, and a validator step, SHALL start their own session.
Decided: design.md D81 (agent decision, open to the owner's veto)
Source: owner instruction 2026-11-30; A/B check of 2026-11-30

#### Scenario: Steps on the same runtime and model share one session
- **WHEN** a ticket's next step runs on the same runtime and the same model as the step that just passed
- **THEN** the harness sends that step to the same worker session as a new instruction, and opens no new session

#### Scenario: A step on another runtime or model starts its own session
- **WHEN** a ticket's next step names another runtime, another model or another read-only setting than the step before it
- **THEN** that step starts in a new worker session, and the earlier session closes when its own last step ends

#### Scenario: A validator step starts its own session
- **WHEN** a ticket reaches its validator step
- **THEN** the validator runs in its own new session, even when its runtime and model match the worker's

#### Scenario: Results stay per step
- **WHEN** several steps run in one worker session
- **THEN** each step writes its own result line and its own proof, and the run ledger has the same lines for each step as when each step had its own session

#### Scenario: A step in a shared session blocks or fails
- **WHEN** a step in a shared worker session blocks or fails
- **THEN** no later step of that ticket is sent to that session, and the session closes as H-081 states

#### Scenario: The last step of a shared session ends
- **WHEN** the last step of a group of steps that share one worker session ends
- **THEN** that is the end of the session's task, and the session closes as H-081 states

### Requirement: H-172 A session ended by a stop signal is not a model failure
A session that ends within the boot grace by a stop signal (HUP, INT, KILL or TERM: exit 129, 130, 137 or 143) SHALL end as a normal end, with one log line `session ended by signal <name> (rc <n>); no model fallback`, and SHALL NOT start the next model. Any other failing exit within the boot grace SHALL still hand over.
Decided: design.md D84-6 (agent decision, home D90)
Source: home#216, item 9

#### Scenario: A TERM within the boot grace
- **WHEN** a session ends with exit 143 within the boot grace
- **THEN** no other model starts, no `FATAL: every model in the chain failed to start` line is written, and the log says the session ended by signal TERM

#### Scenario: A crash within the boot grace
- **WHEN** a session ends with exit 139 within the boot grace
- **THEN** the next model of the chain starts, as before

### Requirement: H-173 A session's PATH holds no other harness build
The PATH the engine gives its sessions SHALL drop every folder with an executable `harness` whose plugin manifest is named `harness`, unless it is the running engine's own bin folder, and SHALL put nothing in front. The role prompts SHALL call the engine by the absolute path of its own `bin/harness`.
Decided: design.md D84-6 (agent decision, home D90)
Source: home#216, item 10

#### Scenario: A bare call in a role prompt
- **WHEN** a role prompt holds a bare `harness <verb>` call
- **THEN** a test of the harness fails

#### Scenario: A stale harness build on PATH
- **WHEN** the caller's PATH holds the bin folder of another harness build, the engine's own bin folder and a person's own tool named `harness` with no harness manifest
- **THEN** the session's PATH keeps the engine's own folder and the person's tool, and drops only the other build

#### Scenario: A role prompt calls the engine
- **WHEN** the orchestrator or the context watcher prompt names an engine command
- **THEN** the call names the running engine's `bin/harness` by its absolute path

### Requirement: H-174 The path voters run outside the project
Each path voter SHALL run in an empty folder of its own outside the project, as the readiness judge does, so the runtime cannot load a project config that entered the checkout after the launch guard.
Decided: design.md D84-6 (agent decision, home D90)
Source: home#216; review of claude-plugins PR #192

#### Scenario: A vote runs
- **WHEN** the harness runs the path vote for a ticket
- **THEN** each voter's working folder is a new empty folder outside the project, and it is removed after the vote
