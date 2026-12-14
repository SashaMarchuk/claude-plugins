## RENAMED Requirements

- FROM: `### Requirement: H-152 The first setup runs in the configuration skill and never picks a flow for the person`
- TO: `### Requirement: H-152 The first setup is short: the harness studies the machine and recommends`

## MODIFIED Requirements

### Requirement: H-142 Every release is checked on the real terminals with the real runtime
Before every release, each supported terminal backend, tmux and iTerm2, MUST be checked on the real terminal app with the real agent runtime, not a fake. For each backend, the check SHALL launch a session, deliver an instruction to it, read that it is alive, and close it gracefully. A backend that ran only against fakes MUST NOT count as checked.

Source: owner decision 2026-11-26; owner message 2026-11-25 (iTerm2 incident); owner decision 2026-11-29
Decided: design.md D37-SESSIONS-6

#### Scenario: tmux is checked
- **WHEN** the release checklist reaches the terminal checks
- **THEN** a session of the real runtime is launched in real tmux, receives an instruction, reads as alive and is closed gracefully

#### Scenario: iTerm2 is checked
- **WHEN** the release checklist reaches the terminal checks
- **THEN** a session of the real runtime is launched in the real iTerm2 app, receives an instruction by the message route, reads as alive and is closed gracefully
- **AND** the typed fallback is checked on the real app too: the session is proven idle from its hook log and an empty input line, the instruction is typed, and the transcript proves delivery

#### Scenario: A backend ran only against fakes
- **WHEN** a backend passed its automated tests against a fake terminal and was not run on the real app
- **THEN** its checklist item is not passed

### Requirement: H-151 Every start checks that the selected settings are current for this machine
Before a run, the harness SHALL find the selected config; with no confirmation, H-072 applies. Otherwise every start SHALL run `harness doctor` (H-154) on the selected plan. A missing item SHALL stop the start before any worker starts. A version change that passes SHALL be one log line. The harness SHALL keep no record of the machine's state between starts.

Source: owner decision 2026-11-26 (review page, item 4): RP4.1; re-validated 2026-11-30 (item B6)
Decided: design.md D73

#### Scenario: Nothing is configured
- **WHEN** an attended run starts and no config applies at the project level or the user level
- **THEN** it stops as H-072 says, offers the default and names the configuration skill
- **AND** the configuration skill runs the first setup (H-152), whose flow question is that one confirmation

#### Scenario: Nothing is configured, unattended
- **WHEN** an unattended run starts and no config applies at the project level or the user level
- **THEN** it stops and raises an attention notice, as H-072 says

#### Scenario: A saved user default
- **WHEN** a run starts in a project with no project config and the person saved a confirmed default in the user settings
- **THEN** the run uses that default with no setup, as H-072 says

#### Scenario: Nothing changed
- **WHEN** a run starts and the readiness check finds nothing missing
- **THEN** the run starts and asks nothing

#### Scenario: A runtime the plan uses is logged out
- **WHEN** a run starts and a runtime that a step uses is no longer logged in
- **THEN** the run stops before any worker starts and names the runtime with its login step

#### Scenario: A flow system version changed
- **WHEN** a run starts and the flow system's minor version changed for one runtime since the last start, and the readiness check passes
- **THEN** the harness writes one line that names the change, and the run starts without a question

#### Scenario: A patch update only
- **WHEN** a run starts and only a patch version of a runtime changed
- **THEN** the harness writes one log line and the run starts

#### Scenario: A new runtime or account appears
- **WHEN** a runtime or an account that the selected config does not use appears on the machine
- **THEN** the start asks nothing about it, because the run uses only what the selected config names

#### Scenario: A 0.6.0 config is found (design.md D37-DISTRIBUTION-2)
- **WHEN** the harness reads a config file with `schemaVersion` 1, from 0.6.0
- **THEN** it refuses the file and never rewrites it
- **AND** the message names the exact one-step fix: move the file aside to `<file>.0.6.0.json`, then run `/harness:config` again
- **AND** it names the autonomy migrate command, which prints the autonomy profile that the old file maps to

### Requirement: H-152 The first setup is short: the harness studies the machine and recommends
The first setup SHALL study the machine before it asks. It SHALL ask only what it cannot find out and what the person must choose, each with a recommended answer and its reason. It SHALL ask the fewest questions: one to take a committed config (H-176), two in the quick setup and at most six in the detailed setup (H-175); every prompt that waits for an answer counts, except prompts the person opens by asking to change a default. It SHALL write nothing before the last yes and never pick a flow for the person.

Source: owner 2026-11-26: RP4.2, RP4.3; owner 2026-12-14 (home#261)
Decided: design.md D74 (item B6), D85

#### Scenario: The configuration skill runs the first setup
- **WHEN** a person starts the first setup
- **THEN** it runs in the configuration skill (H-127, H-128)

#### Scenario: The most questions
- **WHEN** both runtimes are ready, the repository holds a committed config and the person declines it
- **THEN** the detailed setup still asks at most six questions: the kind of setup, runtimes, flow and requirements format, autonomy level, limit thresholds, and the final save

#### Scenario: Offers go into the final save
- **WHEN** the setup also offers the verify-and-prove skill, adding a detected review bot, the OpenSpec setup and saving the flow as the user default
- **THEN** these appear as choices in the final save question, each with its recommended value, and none of them writes or installs anything before that yes

#### Scenario: A committed config shows its autonomy values
- **WHEN** the flow question offers a committed config
- **THEN** it shows that config's autonomy level and its push, PR and merge values, and taking it selects that autonomy profile (H-036)

#### Scenario: Each question shows its recommendation
- **WHEN** the setup asks the autonomy question on a machine whose account cannot push to the repository
- **THEN** it marks the safe level as recommended, says why, and shows the levels that need a push as unavailable

#### Scenario: A machine with one runtime
- **WHEN** a person runs the first setup on a machine with only Claude Code logged in and no harness config in the repository
- **THEN** the quick setup asks two questions: the kind of setup and the final save, which shows the recommended flow and requirements format, autonomy level and limit thresholds
- **AND** the detailed setup asks at most five: the kind of setup, the flow and requirements format, the autonomy level, the limit thresholds, and the final save

#### Scenario: The repository already has a config
- **WHEN** a person runs the first setup in a repository that holds a committed harness config
- **THEN** the first question offers that config first (H-176), and if the person takes it, the setup asks nothing else

#### Scenario: Something the machine shows is not asked
- **WHEN** the machine has one account and one supported terminal app
- **THEN** the setup asks neither about the account nor about the terminal

#### Scenario: The default flow is not installed
- **WHEN** the shipped default flow system is not installed for the main runtime
- **THEN** the setup still offers it, marks it "not installed" with its install step, and names a flow that runs now

#### Scenario: The person stops halfway
- **WHEN** the person leaves the setup before the last yes
- **THEN** no file is written

## ADDED Requirements

### Requirement: H-175 Quick and detailed setup, each with a detection the person approves first
The first setup SHALL offer a quick and a detailed setup, both with detection, and a detailed setup without it. Detection SHALL run only after the person's choice, because reading its results uses their tokens. It SHALL be one read-only engine command with no model, `harness config detect`, with the readiness check (H-154). Runtime, tracker and flow names SHALL be plugin data, not engine code.

Source: owner 2026-12-14 (home#260 item 2, home#261), quoted in design.md D85
Decided: design.md D85

#### Scenario: What the detection looks at
- **WHEN** `harness config detect` runs
- **THEN** it names the committed configs, this machine's selection, the user default, the runtimes, the flow systems in use and installed, the requirements format, the tracker, and trackers the runtimes reach through MCP servers

#### Scenario: A model must read something
- **WHEN** the setup needs a model to read something the detection does not give
- **THEN** it uses the low-cost model role, named by role and never by a model name

#### Scenario: The quick setup
- **WHEN** a person in a project with no harness config chooses the quick setup
- **THEN** the setup runs the detection, shows one summary and asks one more question, the final save, with the recommended plan in it

#### Scenario: Nothing is detected before the yes
- **WHEN** the setup asks its first question
- **THEN** it has read only this machine's selection and the committed configs (with a selection, also the readiness check), and no detection has run

#### Scenario: The person declines the detection
- **WHEN** the person chooses the detailed setup without detection
- **THEN** no detection runs, and each question offers the shipped default as its recommendation
- **AND** the readiness check of the chosen plan still runs before the final save

#### Scenario: The detection is read-only and runs no model
- **WHEN** `harness config detect` runs
- **THEN** it writes no file, starts no runtime, reaches no network and runs no model

#### Scenario: A tracker reached through MCP
- **WHEN** a runtime is set up with an MCP server whose name matches a tracker in the plugin's tracker data
- **THEN** the detection names that tracker and the runtime, never a value from the server's settings
- **AND** it says whether the harness reads that tracker directly or needs an adapter program
- **AND** the setup never sets the tracker from that sign

#### Scenario: A flow system the project uses
- **WHEN** the project holds a path that a flow's `system.project_signs` names, such as `.planning` for GSD
- **THEN** the detection names that flow as in use, and the setup recommends it when it is installed for the runtime

### Requirement: H-176 A config the project already has is taken with one confirmation
When the repository holds a committed harness config and this machine has selected none, the setup's first question SHALL offer that config first, with its values. One yes SHALL select it with its autonomy profile (H-036); then nothing more is asked, and the setup ends with the readiness check. A committed config SHALL never be taken without that yes.

Source: owner 2026-12-14 (home#261), quoted in design.md D85
Decided: design.md D85

#### Scenario: A clone of a project that uses the harness
- **WHEN** a person runs the setup in a fresh clone that holds `.harness/config.json`
- **THEN** the first question offers that config with its flow, requirements format, autonomy profile and push, PR and merge values, and the ticket tracker it sets, and the person's yes selects it
- **AND** no other question is asked, and the setup ends with the readiness verdict

#### Scenario: The person wants to set it up differently
- **WHEN** the person chooses the quick or the detailed setup instead
- **THEN** the setup goes on as H-175 says, and the committed config is still offered in the flow question of the detailed setup
- **AND** a new config never overwrites a committed config file: it is written as a config named for its owner

### Requirement: H-153 A separate evaluation proves the setup flow before every release
The plugin SHALL have an evaluation of the setup flow over a fixed set of machine states. It SHALL be built right after the beta release `1.0.0-beta.1`, and from then on it SHALL run before every release. For each state it SHALL check the number of questions, that nothing the machine shows is asked, that no default is wrong, and that nothing is installed or written without a yes.

Source: owner decisions 2026-11-26 (RP4.3) and 2026-11-29
Decided: design.md D76

#### Scenario: The evaluation runs before a release
- **WHEN** the release checklist (H-141) runs
- **THEN** the setup evaluation runs over every machine state, three times each, and its result goes into the release PR
- **AND** a machine state passes only when all three runs pass

#### Scenario: A release before the evaluation exists
- **WHEN** a 1.0.x release is prepared before the setup evaluation is built
- **THEN** the release PR says that the setup evaluation is not built yet

#### Scenario: A setup asks what it could detect
- **WHEN** a change makes the setup ask which terminal app to use on a machine with one supported terminal app
- **THEN** the evaluation fails

#### Scenario: A setup installs without a yes
- **WHEN** a change makes the setup run an install command before the person's yes
- **THEN** the evaluation fails

#### Scenario: The machine states
- **WHEN** the setup evaluation is built
- **THEN** it covers at least a fresh machine, Claude Code only, Codex only, both runtimes, a flow system for one runtime only, a stale profile after an upgrade, several accounts and no tracker access

#### Scenario: An unattended start waits for an answer
- **WHEN** a change makes an unattended start wait for an answer
- **THEN** the evaluation fails

### Requirement: H-154 A readiness check, `harness doctor`, tells whether the settings can work
The read-only engine command `harness doctor` SHALL check whether the chosen settings can work here, for every runtime and account the plan uses. It SHALL show one verdict and every missing item with its install step. The start check SHALL run the same command. A runtime's own check SHALL appear as notes, not be repeated. A thin plugin command MAY run it.

Source: owner 2026-11-26 (RP4.4); re-validated 2026-11-30 (item B2), open to his veto
Decided: design.md D68

#### Scenario: GSD is set up for both runtimes
- **WHEN** the plan runs GSD steps on Claude Code and on Codex, and GSD is installed for both at the same version
- **THEN** the verdict is ready

#### Scenario: GSD versions differ
- **WHEN** GSD is installed for both runtimes at different versions
- **THEN** the verdict is ready with notes, and the note names the older runtime and its update step

#### Scenario: The setup ends with the check
- **WHEN** the first setup reaches its last step
- **THEN** it runs the readiness check on the chosen plan before it asks the final save question

#### Scenario: The start check uses the same command
- **WHEN** a run starts
- **THEN** the start check runs `harness doctor` and stops on a missing item

#### Scenario: Limits cannot be read
- **WHEN** the readiness check cannot read an account's limits
- **THEN** it reports a note and does not stop the start (H-111)

#### Scenario: The readiness check changes nothing
- **WHEN** a person runs `harness doctor`
- **THEN** it changes no settings and writes no file; changing settings stays with the configuration skill

#### Scenario: What the check covers
- **WHEN** `harness doctor` runs
- **THEN** for each runtime and account the plan uses it checks: the runtime is present and logged in, its version is at least what a named flow system needs, the flow skills and agents are found, the account whose limits are read is the account the role launches under, the terminal backend is present, the remote access is enough for the autonomy profile, and the config files are valid
