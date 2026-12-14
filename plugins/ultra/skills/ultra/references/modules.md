# Modules

Each module runs as one step of the flow, in the flow's order, with the workers of [workers](workers.md). After every step, update `position.md`: what is agreed, what is disputed, what changed and why.

## Council

- Each member investigates the whole request on its own, from `brief.md` and the current `position.md` (when one exists).
- When an earlier step left objections, the council gets them as claims to test.
- Merge the members' findings into the position: the points all members agree on, and the points where they differ, with who said what.

## Blind validation

- A validator gets only the request and its success criteria. Never the brief's base facts, the position, any worker file or an earlier report, wherever the step stands in the flow.
- Each validator answers the request on its own and never opens the run folder, apart from writing its own file. Its brief says so.
- Then compare their answers with the position. A point both the validators and the position reached is "independently confirmed". A point where they differ is "disputed".

## Devil's advocate

- Read `brief.md` and the current `position.md` (when one exists). Attack the current position, or the request's own assumptions when no position exists yet. Every objection carries evidence. Reporting no objection is allowed; never invent one.
- When the step before ended in full agreement, add one task to the brief: find why the shared conclusion could be wrong, and check its newest key fact at the source. When no devil's advocate runs after full agreement, the report says the agreement was not challenged.
- With two devil's advocates, one is a skeptic and one argues that a simpler way exists.

## Debate

- Only with debate on `auto`. After a step that leaves a disputed point, start one debate per point, at most three per run (count the debate steps in `state.json`, so a resume keeps the count); the rest become open points. A disputed point is two workers with conflicting conclusions, or an objection the position has not answered with evidence.
- Nothing disputed: no debate; the report says none was needed.
- A debate has two strong workers, one for and one against. Each gets the point and the evidence on its side from the position. Round 1: each gives its evidence. Round 2: each replies to the other and states what it gives up.
- You judge: clear for, clear against, or close. A close point is reported without a winner. Before the outcome changes a verdict, check the disputed fact yourself.
- With debate off, every disputed point becomes an open point.

## Outside view

- Runs only with `--outside-view` and when the settings allow it, after all other modules and before the closing check.
- One strong worker. It gets only the request and the draft answer (write it first to `draft.md` in the run folder), and asks: does the answer answer the request, is there a simpler way, and is anything there that was not asked for. It returns at most three concerns.
- It cannot change, remove or re-rank a finding. The report shows each concern in its own section with your one-line answer. A finding changes only when you confirmed the concern with evidence.
