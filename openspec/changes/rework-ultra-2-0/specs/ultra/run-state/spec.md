## ADDED Requirements

### Requirement: ULTRA-050 One folder per run
Each run SHALL get its own folder, named with date, time and a short slug, and two runs SHALL NOT share a folder.

#### Scenario: Two runs at once
- **WHEN** two runs start in one project within the same minute
- **THEN** each writes to its own folder

### Requirement: ULTRA-051 What the run folder holds
The run folder SHALL hold the brief, the state file, one folder per step with one file per worker, the position file and the report.

#### Scenario: Finished run
- **WHEN** a run ends
- **THEN** its folder holds the brief, the state file, the step folders, the position file and the report

### Requirement: ULTRA-052 State file content
The state file SHALL hold the request, the resolved plan, the run mode, the time of its last change, and per step a status (pending, running, done) with its file paths and the model level asked for.

#### Scenario: After the first step
- **WHEN** the first step is done
- **THEN** the state file shows it as done with its worker file paths and model level

### Requirement: ULTRA-053 Done is proven by files
A step SHALL count as done only when its status is done and its worker files exist and are not empty.

#### Scenario: Status done but files missing
- **WHEN** the state file marks a step done but one of its files is empty
- **THEN** the step is treated as not done

### Requirement: ULTRA-054 One writer for the state file
Only the parent SHALL write the state file, and each worker SHALL write only its own file.

#### Scenario: Worker finishes
- **WHEN** a worker finishes
- **THEN** it writes its own file and leaves the state file to the parent

### Requirement: ULTRA-055 Resume from any supported CLI
A resume SHALL read the state file, check the files of every done step, and continue from the first step that is not done, using the stored plan rather than the current flags or settings; it SHALL work from any supported CLI.

#### Scenario: Run started in one CLI, resumed in another
- **WHEN** a run stopped after step 2 in one CLI and the user resumes it in another
- **THEN** step 3 starts with the stored plan and steps 1 and 2 are not repeated

### Requirement: ULTRA-056 Finding the run to resume
Resume with a run name SHALL open that run; with no name it SHALL open the newest unfinished run of the project, and when there are several and a user is present it SHALL list them and ask.

#### Scenario: Two unfinished runs
- **WHEN** a user resumes with no name and two runs are unfinished
- **THEN** Ultra lists both and asks which one

### Requirement: ULTRA-057 A recently changed run is not taken over silently
Before restarting a step marked running whose state changed less than 30 minutes ago, Ultra SHALL ask when a user is present and SHALL stop with a message when no user is present.

#### Scenario: Another session may still work
- **WHEN** a headless resume finds a running step changed 5 minutes ago
- **THEN** it stops and says another session may still be working

### Requirement: ULTRA-058 When a user is present
A user SHALL count as present only when a person typed the request in an interactive session that can ask and wait; a run started by another skill, agent or script, or in a non-interactive mode, SHALL count as no user present.

#### Scenario: Called by another skill
- **WHEN** another skill calls Ultra
- **THEN** Ultra asks no question and takes the safe default, which the report names

### Requirement: ULTRA-059 Asking before the start only on request
With `--ask` Ultra SHALL show the plan and wait for a yes before it starts; without it Ultra SHALL start at once and ask during a run only when it cannot continue without the user.

#### Scenario: Ask flag
- **WHEN** a user runs `--ask`
- **THEN** Ultra shows the plan and starts no worker before the user says yes

### Requirement: ULTRA-060 Plan line before the first worker
Before the first worker starts, Ultra SHALL print one line with the level or flow, the modules in order, the number of agents, the model levels and the modules that are off by settings.

#### Scenario: Default run
- **WHEN** a medium run starts
- **THEN** one plan line appears before any worker starts

### Requirement: ULTRA-061 Earlier runs checked once
Before a run, Ultra SHALL read the request line of earlier runs in the project, and when one clearly answers the same question and a user is present it SHALL ask once whether to use that result or run again.

#### Scenario: Same question last week
- **WHEN** an earlier run in the project answered the same question and a user is present
- **THEN** Ultra shows that run's date and path and asks whether to reuse it or run again

### Requirement: ULTRA-062 No question when a fresh run is asked for
Ultra SHALL run without asking about earlier runs when the call has `--fresh`, the request asks for a new or repeated run, or no user is present, and it SHALL store nothing about earlier answers to that question.

#### Scenario: Gate call
- **WHEN** another skill calls Ultra with `--fresh`
- **THEN** Ultra runs fresh without asking about earlier runs

### Requirement: ULTRA-063 An earlier report is a claim, not a fact
On a repeated run the earlier report SHALL go to the council as claims to check, SHALL NOT go to blind validators, and the new report SHALL name the earlier run and what changed.

#### Scenario: Rerun after a fix
- **WHEN** a user reruns a question after a fix
- **THEN** the council gets the earlier findings as claims to check and the report states what changed
