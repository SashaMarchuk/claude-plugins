## ADDED Requirements

### Requirement: ULTRA-001 Ultra only analyses and checks
Ultra SHALL produce an analysis or a review and SHALL NOT change anything outside its own run folder. When the answer implies work, the report SHALL end with the next steps and stop.

#### Scenario: Request that implies a code change
- **WHEN** a user asks Ultra whether a refactor is safe
- **THEN** Ultra reports its verdict and the next steps, and no file outside its run folder changes

### Requirement: ULTRA-002 Works with no setup
Ultra SHALL run with no flags and no settings, using the `medium` level, and SHALL NOT ask first-run questions in a CLI where the model choice is clear.

#### Scenario: First run after install
- **WHEN** a user runs Ultra with only a request, in a CLI with clear model choices and no Ultra settings
- **THEN** Ultra runs the `medium` level without asking any setup question

### Requirement: ULTRA-003 Four levels named by effort
Ultra SHALL offer the levels `--low`, `--medium`, `--high` and `--xhigh`, and SHALL accept `--extra-high` as the same as `--xhigh`.

#### Scenario: Extra high alias
- **WHEN** a user passes `--extra-high`
- **THEN** Ultra runs the `xhigh` level

### Requirement: ULTRA-004 Two level flags refused
Ultra SHALL stop before starting any worker when a call carries more than one level flag, and SHALL name the flags it found.

#### Scenario: Low and high together
- **WHEN** a call carries `--low --high`
- **THEN** Ultra starts no worker and says that `--low` and `--high` cannot be combined

### Requirement: ULTRA-005 What each level runs
The built-in levels SHALL be: low = council 2, blind validation 1, devil's advocate 1, no debate, all fast; medium = council 3 (fast), blind validation 2, devil's advocate 1, auto debate; high = council 5, blind validation 2, devil's advocate 2, auto debate, outside view, all strong; xhigh = council 7, blind validation 3, devil's advocate 2, auto debate with a separate judge, outside view, all strong.

#### Scenario: Default level composition
- **WHEN** Ultra runs the `medium` level
- **THEN** the plan line shows a council of 3 on the fast level, 2 blind validators, 1 devil's advocate and debate on auto

### Requirement: ULTRA-006 Level does not change the session effort
An Ultra level SHALL set only the modules, the agent counts and the model levels, and SHALL NOT change the session's own reasoning or effort setting.

#### Scenario: High level in a low-effort session
- **WHEN** a user runs `--high` in a session set to low effort
- **THEN** the session's effort setting is the same after the run

### Requirement: ULTRA-007 A flow is an ordered list of modules
A flow SHALL be a name, an ordered list of steps (module, count, fast or strong) and three switches: debate (auto, off), outside view (on, off) and closing check (parent, agent). The four levels SHALL be built-in flows in this form.

#### Scenario: Level read as a flow
- **WHEN** Ultra resolves the `high` level
- **THEN** it resolves to a named ordered list of steps with counts and model levels plus the three switches

### Requirement: ULTRA-008 Modules can run in any order
The council, blind validation and devil's advocate modules SHALL run in the order the flow gives, and each SHALL read only the brief and the current position file.

#### Scenario: Devil's advocate first
- **WHEN** a flow lists the devil's advocate before the council
- **THEN** the devil's advocate attacks the request's assumptions, and the council then gets its objections as claims to test

### Requirement: ULTRA-009 Blind validation reads the brief only
Blind validators SHALL get only the request and its success criteria, in every flow order, and SHALL NOT get the brief's base facts, the position or any worker file.

#### Scenario: Blind validation after the council
- **WHEN** blind validation runs after the council in a flow
- **THEN** the validators' inputs contain no council finding and no base fact

### Requirement: ULTRA-010 Position updated after each step
After each step the parent SHALL update the position file with what is agreed, what is disputed and what changed and why.

#### Scenario: Council finishes
- **WHEN** a council step is done
- **THEN** the position file lists the agreed points, the disputed points and the changes from the step

### Requirement: ULTRA-011 Inline flow flag
Ultra SHALL accept an ordered flow in the call, such as `--flow=devil,council:3,blind`; a module given without a count SHALL take the count of the chosen level.

#### Scenario: Inline flow without counts
- **WHEN** a user runs `--high --flow=blind,council`
- **THEN** Ultra runs 2 blind validators and then a council of 5

### Requirement: ULTRA-012 Modules switched off by the user stay off
A module the user or project has switched off in settings SHALL be removed from every flow at plan time, and the plan line SHALL name it; when no checking module is left, Ultra SHALL stop and say so.

#### Scenario: Devil's advocate switched off
- **WHEN** the user's settings switch the devil's advocate off and the user runs `--high`
- **THEN** no devil's advocate runs and the plan line says it is off by settings

### Requirement: ULTRA-013 Debate only on real disagreement
When debate is `auto`, the parent SHALL start a debate after any step that leaves a point where agents reached different conclusions, per disputed point; it SHALL NOT start one when agents agree. The debate is not a step in the ordered list.

#### Scenario: Agents agree
- **WHEN** every council member and validator reaches the same conclusion
- **THEN** no debate runs and the report says none was needed

### Requirement: ULTRA-014 Debate rounds and outcome
A debate SHALL have two rounds, an opening with evidence and a reply that states what each side gives up, and its outcome SHALL be one of clear for, clear against or close; a close outcome SHALL be reported as close, without a picked winner.

#### Scenario: Evenly matched debate
- **WHEN** neither side's evidence outweighs the other's
- **THEN** the report marks the point close and names no winner

### Requirement: ULTRA-015 Outside view can only raise concerns
The optional outside view SHALL be one agent that gets only the request and the draft answer, asks whether it answers the request, whether a simpler way exists and whether anything was not asked for, and returns at most three concerns; it SHALL NOT change, remove or re-rank any finding.

#### Scenario: Outside view raises a concern
- **WHEN** the outside view says a simpler way exists
- **THEN** the report shows the concern in its own section with the parent's one-line answer, and the findings are unchanged unless the concern was confirmed with evidence

### Requirement: ULTRA-016 Outside view flag
Ultra SHALL accept `--outside-view` to add the outside view at any level, and the outside view SHALL run after all other modules and before the closing check.

#### Scenario: Outside view on the default level
- **WHEN** a user runs `--outside-view` with no level flag
- **THEN** the medium flow runs, then the outside view, then the closing check

### Requirement: ULTRA-017 Fixed frame around the flow
Every run SHALL start with the brief and end with the outside view (when on), the closing check and the report; no flow or setting SHALL move these steps.

#### Scenario: Custom order
- **WHEN** a flow puts the council last
- **THEN** the brief still comes first and the closing check still runs before the report

### Requirement: ULTRA-018 Ultra does not raise the level by itself
Ultra SHALL NOT raise the level during a run; it MAY say in the report that a higher level would help, with the reason.

#### Scenario: Hard question at low
- **WHEN** a `--low` run ends with many open points
- **THEN** the run stays at low and the report may suggest a higher level with the reason
