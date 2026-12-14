# ultra/run-state Specification

## Purpose
How a run keeps its state in its own folder so it can be resumed from any supported CLI, and how earlier runs are found.

## Requirements

### Requirement: ULTRA-050 One folder per run
Each run SHALL get its own new folder under `.planning/ultra/` in the project, named from the date, the time and a short slug (the caller's run name when given); when the folder already exists Ultra SHALL pick another name, so two runs never share a folder. Ultra SHALL test that it can write there before the first write, and when it cannot it SHALL use the folder the session started in and say so; when neither is writable it SHALL stop and say so.

#### Scenario: Two runs at once
- **WHEN** two runs with the same request start in one project within the same minute
- **THEN** each writes to its own folder

### Requirement: ULTRA-051 What the run folder holds
The run folder SHALL hold the brief, the state file, one folder per step with one findings file and one start-prompt file per worker (the role brief in one-context mode), the position file and the report.

#### Scenario: Finished run
- **WHEN** a run ends
- **THEN** its folder holds the brief, the state file, the step folders with each worker's findings and start prompt, the position file and the report

### Requirement: ULTRA-052 State file content
The state file SHALL hold the Ultra version, the request, the resolved plan including the fixed closing steps, and per step a status (pending, running, done), its worker file paths, the model level asked for and the run mode used.

#### Scenario: After the first step
- **WHEN** the first step is done
- **THEN** the state file shows it as done with its worker file paths and model level

### Requirement: ULTRA-053 Done is proven by files
A step SHALL count as done only when its status is done and each of its workers either has a non-empty file or is recorded in the state file as missing after its one restart; a resume SHALL NOT restart a worker recorded as missing.

#### Scenario: Status done but files missing
- **WHEN** the state file marks a step done but one of its files is empty and that worker is not recorded as missing
- **THEN** the step is treated as not done

#### Scenario: Missing voice survives a resume
- **WHEN** a worker stayed empty after its restart, was recorded as missing, and the run is resumed later
- **THEN** the step counts as done and the worker is not started again

### Requirement: ULTRA-054 One writer for the state file
Only the parent SHALL write the state file, and each worker SHALL write only its own file, which in separate-process mode the parent writes from the process output.

#### Scenario: Worker finishes
- **WHEN** a worker finishes
- **THEN** it writes its own file and leaves the state file to the parent

### Requirement: ULTRA-055 Resume from any supported CLI
Ultra SHALL resume a run when called with `--resume`, optionally followed by a run name, in any supported CLI: it reads the state file, keeps every non-empty worker file, runs only the missing workers of the first step that is not done, resolves the model levels again in the current CLI, and continues with the stored plan; resuming a finished run SHALL show its report.

#### Scenario: Run stopped in one CLI, resumed in another
- **WHEN** a run stopped during step 3 in one CLI, with 2 of its 3 worker files written, and the user resumes it in another CLI
- **THEN** only the third worker of step 3 runs, and steps 1 and 2 are not repeated

### Requirement: ULTRA-056 Finding the run to resume
Resume with a run name SHALL open that run; with no name it SHALL open the newest unfinished run of the project, and when there are several and a user is present it SHALL list them and ask.

#### Scenario: Two unfinished runs
- **WHEN** a user resumes with no name and two runs are unfinished
- **THEN** Ultra lists both and asks which one

### Requirement: ULTRA-057 A running step is not taken over silently
Before restarting workers of a step marked running, Ultra SHALL ask when a user is present, and when no user is present SHALL stop with a message unless the call has `--takeover`.

#### Scenario: Headless resume of a running step
- **WHEN** a resume with no user present finds a step marked running and the call has no `--takeover`
- **THEN** it stops and says another session may still be working

### Requirement: ULTRA-058 When a user is present
A user SHALL count as present only when the request came in a person's own message and the agent has a tool to ask that person and wait for the answer; a run started by another skill, agent or script, or in a non-interactive mode, SHALL count as no user present, and in doubt no user is present.

#### Scenario: Called by another skill
- **WHEN** another skill calls Ultra
- **THEN** Ultra asks no question and takes the safe default, which the report names

### Requirement: ULTRA-059 Asking before the start only on request
With `--ask` and a user present Ultra SHALL show the plan and wait for a yes before it starts; with no user present it SHALL ignore `--ask` with a one-line notice. Without `--ask` Ultra SHALL start at once and ask during a run only when it cannot continue without the user.

#### Scenario: Ask flag
- **WHEN** a user runs `--ask`
- **THEN** Ultra shows the plan and starts no worker before the user says yes

### Requirement: ULTRA-060 Plan line before the first worker
Before the first worker starts, Ultra SHALL print one line with the level or flow, the CLI and independence mode, the modules in order, the number of agents, the model each level resolved to, and the modules that are off by settings.

#### Scenario: Default run
- **WHEN** a medium run starts
- **THEN** one plan line appears before any worker starts

### Requirement: ULTRA-061 Earlier runs checked once
Before a run, Ultra SHALL read, in the place where this run's folder is created, the request of the 20 newest earlier runs whose state file carries a 2.x version, and when one asks the same question about the same subject and a user is present it SHALL ask once whether to use that result or run again.

#### Scenario: Same question last week
- **WHEN** an earlier run in the project answered the same question and a user is present
- **THEN** Ultra shows that run's date and path and asks whether to reuse it or run again

### Requirement: ULTRA-062 No question when a fresh run is asked for
Ultra SHALL run without asking about earlier runs when the call has `--fresh`, the request asks for a new or repeated run, or no user is present, and it SHALL store nothing about earlier answers to that question.

#### Scenario: Gate call
- **WHEN** another skill calls Ultra with `--fresh`
- **THEN** Ultra runs fresh without asking about earlier runs

### Requirement: ULTRA-063 A rerun names the earlier run
On a rerun of a question an earlier run answered, the report SHALL name the earlier run and say what changed, and blind validators SHALL NOT get the earlier report.

#### Scenario: Rerun after a fix
- **WHEN** a user reruns a question after a fix
- **THEN** the report names the earlier run and states what changed

### Requirement: ULTRA-064 Run writes stay inside the run folder
The state file SHALL store worker paths relative to the run folder, and before writing or resuming Ultra SHALL refuse a run whose folder contains a symbolic link or whose stored paths resolve outside the run folder.

#### Scenario: Planted link in a run folder
- **WHEN** a user resumes a run whose step folder contains a symbolic link to a file outside the run folder
- **THEN** Ultra refuses the run and writes nothing
