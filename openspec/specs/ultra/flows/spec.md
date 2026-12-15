# ultra/flows Specification

## Purpose
What Ultra does and how a run is shaped: the four levels, the modules and their order, flows, debate and the optional outside view.

## Requirements

### Requirement: ULTRA-001 Ultra only analyses and checks
Ultra SHALL produce an analysis or a review and SHALL NOT change the project on purpose; it SHALL write only to its run folder, temporary folders and, when the user answers a setup question, its own settings, apart from build and test output of checks allowed by ULTRA-037. When the answer implies work, the report SHALL end with the next steps and stop.

#### Scenario: Request that implies a code change
- **WHEN** a user asks Ultra whether a refactor is safe
- **THEN** Ultra reports its verdict and the next steps, and no project file changes

### Requirement: ULTRA-002 Works with no setup
Ultra SHALL run with no flags and no settings, using the `medium` level, and SHALL NOT ask first-run questions in a CLI where the model choice is clear.

#### Scenario: First run after install
- **WHEN** a user runs Ultra with only a request, in a CLI with clear model choices and no Ultra settings
- **THEN** Ultra runs the `medium` level without asking any setup question

### Requirement: ULTRA-003 Four levels named by effort
Ultra SHALL offer the levels `--low`, `--medium`, `--high` and `--xhigh`, SHALL accept `--extra-high` as `--xhigh`, and SHALL print `xhigh` as "extra high". A level sets only modules, counts and model levels; it SHALL NOT change the session's own effort, and Ultra SHALL NOT raise the level during a run.

#### Scenario: Extra high alias
- **WHEN** a user passes `--extra-high`
- **THEN** Ultra runs the `xhigh` level and the plan line says "extra high"

### Requirement: ULTRA-004 Two level flags refused
Ultra SHALL stop before starting any worker when a call carries more than one level flag, counting the old tier flags of ULTRA-096 as level flags, and SHALL name the flags it found.

#### Scenario: Old and new level together
- **WHEN** a call carries `--large --low`
- **THEN** Ultra starts no worker and says that `--large` and `--low` cannot be combined

### Requirement: ULTRA-005 Low level
The `low` level SHALL run a council of 2 on fast, 1 blind validator on fast and 1 devil's advocate on fast, with debate off; disagreements SHALL be listed as open points.

#### Scenario: Low run
- **WHEN** a user runs `--low`
- **THEN** the plan line shows 4 agents on the fast level and debate off

### Requirement: ULTRA-019 Medium level
The `medium` level SHALL run a council of 3 on fast, 2 blind validators on strong and 1 devil's advocate on strong, with debate on auto.

#### Scenario: Default level composition
- **WHEN** Ultra runs with no level flag
- **THEN** the plan line shows a council of 3 on fast, 2 blind validators and 1 devil's advocate on strong, and debate on auto

### Requirement: ULTRA-031 High level
The `high` level SHALL run a council of 5, 2 blind validators and 2 devil's advocates (a skeptic and a simpler-way advocate), all on strong, with debate on auto.

#### Scenario: High run
- **WHEN** a user runs `--high`
- **THEN** the plan line shows 9 agents on strong, plus up to 3 debates

### Requirement: ULTRA-032 Extra high level
The `xhigh` level SHALL run a council of 7, 3 blind validators and 2 devil's advocates, all on strong, with debate on auto.

#### Scenario: Extra high run
- **WHEN** a user runs `--xhigh`
- **THEN** the plan line shows 12 agents on strong, plus up to 3 debates

### Requirement: ULTRA-007 A flow is an ordered list of modules
A flow SHALL be a name, an ordered list of steps (module, count, fast or strong) and a debate switch (auto, off); a module MAY appear more than once. The four levels SHALL be built-in flows in this form.

#### Scenario: Level read as a flow
- **WHEN** Ultra resolves the `high` level
- **THEN** it resolves to a named ordered list of steps with counts and model levels plus the debate switch

### Requirement: ULTRA-008 Modules can run in any order
The council, blind validation and devil's advocate modules SHALL run in the order the flow gives. The council and the devil's advocate SHALL read the brief and the current position file; blind validation follows ULTRA-009.

#### Scenario: Devil's advocate first
- **WHEN** a flow lists the devil's advocate before the council
- **THEN** the devil's advocate attacks the request's assumptions, and the council then gets its objections as claims to test

### Requirement: ULTRA-009 Blind validators get the question only
Blind validators SHALL get only the request and its success criteria, in every flow order, and SHALL NOT get the brief's base facts, the position or any worker file.

#### Scenario: Blind validation after the council
- **WHEN** blind validation runs after the council in a flow
- **THEN** the validators' inputs contain no council finding and no base fact

### Requirement: ULTRA-033 What the council does
Council members SHALL each investigate the whole request independently from the same brief, and the parent SHALL merge their findings into the position, keeping where they agree and where they differ.

#### Scenario: Council of three
- **WHEN** a council of 3 finishes
- **THEN** the position shows the points all three agree on and the points where they differ

### Requirement: ULTRA-034 Blind results compared with the position
After blind validation the parent SHALL compare the validators' answers with the position: a point both reached SHALL be marked independently confirmed, and a point where they differ SHALL be marked disputed.

#### Scenario: Validator contradicts the council
- **WHEN** a blind validator reaches a different conclusion than the council on one point
- **THEN** the position marks that point disputed

### Requirement: ULTRA-010 Position updated after each step
After each step the parent SHALL update the position file with what is agreed, what is disputed and what changed and why.

#### Scenario: Council finishes
- **WHEN** a council step is done
- **THEN** the position file lists the agreed points, the disputed points and the changes from the step

### Requirement: ULTRA-011 Inline flow flag
Ultra SHALL accept an ordered flow in the call as `module[:count][:fast|strong]` items with the modules `council`, `blind` and `devil`, such as `--flow=devil,council:3:fast,blind`; a missing count or level SHALL take the chosen level's value (`medium` when none is given), and an unknown module SHALL stop the run with the valid names.

#### Scenario: Inline flow without counts
- **WHEN** a user runs `--high --flow=blind,council`
- **THEN** Ultra runs 2 blind validators and then a council of 5, all on strong

### Requirement: ULTRA-012 Modules switched off by the user stay off
A module (council, blind validation, devil's advocate, debate, outside view) switched off in Ultra's settings SHALL be removed from every flow at plan time, and the plan line SHALL name it; when a flow, built-in or inline, has neither blind validation nor the devil's advocate left, Ultra SHALL stop and say so.

#### Scenario: Devil's advocate switched off
- **WHEN** the user's settings switch the devil's advocate off and the user runs `--high`
- **THEN** no devil's advocate runs and the plan line says it is off by settings

### Requirement: ULTRA-035 Module switches live in Ultra's settings
Ultra SHALL read its module switches and saved answers from its settings in the marketplace settings layers; every module ships allowed, off forbids it in every flow, and the outside view still runs only on request. When the settings resolver cannot run, Ultra SHALL use the shipped defaults and say so instead of stopping; a policy that forbids a run still stops it.

#### Scenario: User switches debate off
- **WHEN** a user asks the agent to switch Ultra's debate off for all projects
- **THEN** the switch is saved in the user settings layer and later runs have no debate

### Requirement: ULTRA-013 Debate only on real disagreement
When debate is on auto, the parent SHALL start a debate per disputed point after a step that leaves one, at most three debates per run with the rest listed as open points; a disputed point is conflicting conclusions between workers, or an objection the position has not answered with evidence. It SHALL NOT start a debate when nothing is disputed.

#### Scenario: Agents agree
- **WHEN** every worker reaches the same conclusion and every objection is answered with evidence
- **THEN** no debate runs and the report says none was needed

### Requirement: ULTRA-014 Debate shape and outcome
A debate SHALL have one side for and one against, on strong, exchanging evidence and a reply that states what each side gives up, and the parent SHALL judge. The outcome SHALL be clear for, clear against or close, and a close outcome SHALL be reported without a winner.

#### Scenario: Evenly matched debate
- **WHEN** neither side's evidence outweighs the other's
- **THEN** the report marks the point close and names no winner

### Requirement: ULTRA-015 Outside view can only raise concerns
The outside view SHALL be one strong agent that gets only the request and the draft answer, asks whether it answers the request, whether a simpler way exists and whether anything was not asked for, and returns at most three concerns; it SHALL NOT change, remove or re-rank any finding.

#### Scenario: Outside view raises a concern
- **WHEN** the outside view says a simpler way exists
- **THEN** the report shows the concern in its own section with the parent's one-line answer, and a finding changes only if the parent confirmed the concern with evidence

### Requirement: ULTRA-016 Outside view only on request
The outside view SHALL run only when the call has `--outside-view` and the settings allow it, after all other modules and before the closing check.

#### Scenario: Default run
- **WHEN** a user runs Ultra with no outside-view flag
- **THEN** no outside view runs

### Requirement: ULTRA-017 Fixed frame around the flow
Every run SHALL start with the brief and end with the outside view (when on), the closing check and the report; no flow, flag or setting SHALL move or remove the brief, the closing check or the report.

#### Scenario: Custom order
- **WHEN** a flow puts the council last
- **THEN** the brief still comes first and the closing check still runs before the report

### Requirement: ULTRA-065 A flow never exceeds the extra high size
Ultra SHALL refuse any flow, inline, saved or stored in a run it resumes, whose steps add up to more workers than the `xhigh` level (12, not counting debates), and SHALL name the count it found.

#### Scenario: Oversized project flow
- **WHEN** a committed project flow asks for a council of 40
- **THEN** Ultra starts no worker and says the flow asks for 40 workers where 12 is the limit

### Requirement: ULTRA-100 Saved flows under a code name
A user or a project SHALL be able to save a flow in the same form as the built-in levels under a code name, and run it with `--flow=<name>`.

#### Scenario: Project flow
- **WHEN** a project saves a flow named `security-review` and a user runs `--flow=security-review`
- **THEN** Ultra runs that saved flow

### Requirement: ULTRA-101 Built-in names are reserved
A saved flow SHALL NOT use the name of a built-in level or a module.

#### Scenario: Flow named high
- **WHEN** a user tries to save a flow named `high`
- **THEN** the save is refused with the reason

### Requirement: ULTRA-102 Saved flow names never clash
Saving a flow under a name that already exists in any settings layer SHALL be refused with the layer named.

#### Scenario: Same name at user and project level
- **WHEN** a user saves `quick-check` and the project already has `quick-check`
- **THEN** the save is refused and Ultra asks for another name

### Requirement: ULTRA-104 Configure-flow skill
Ultra SHALL ship an optional configure-flow skill named `ultra-flow`, separate from plain configuration, that lists, shows, creates and removes saved flows.

#### Scenario: Create a flow
- **WHEN** a user asks the configure-flow skill for a flow with a devil's advocate first and a council of 4
- **THEN** it saves that flow under the name the user gives and shows how to run it
