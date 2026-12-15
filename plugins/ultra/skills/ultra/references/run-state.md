# Run state

Everything about a run lives in files, so any session in any supported CLI can resume it.

## The run folder

- Each run gets a new folder `.planning/ultra/<date>-<time>-<slug>/` under the project root (the git root, else the folder the session started in). The date is `YYYY-MM-DD`, the time `HHMMSS`, the slug the `--task` name or a few words of the request in kebab case.
- Create it with a command that fails when it already exists (`mkdir` without `-p` for the last part). If it exists, add `-2`, `-3` and so on: two runs never share a folder.
- Before the first write, test that you can write there: create and delete one small file. If you cannot, use `.planning/ultra/` under the folder the session started in and say so in the plan line. If neither can be written (for example a read-only session), stop and say why.
- The folder holds:

```
brief.md          the question, success criteria, base facts with sources
state.json        written only by the parent
position.md       agreed, disputed, changed and why; updated after each step
<NN>-<module>/    one folder per step, such as 01-council/
  <worker>.md         that worker's findings
  <worker>.prompt.md  its start prompt as sent (the role brief in one-context mode)
  <worker>.retry.prompt.md  the prompt of its one restart, if any
  <worker>.out, <worker>.stderr  raw output and errors of a separate process
report.md         the report
```

Worker names: council `c1`, `c2`...; blind validators `b1`...; devil's advocates `d1`...; a debate `for-1.md`, `against-1.md` (round 1) and `for-2.md`, `against-2.md` (round 2); the outside view `o1.md`. A debate or the outside view is a step of its own: when it starts, add it to `plan` and `steps` with the next free number, such as `04-debate/` or `05-outside/`.

## The state file

Only the parent writes `state.json`. Each worker writes only its own file; in separate-process mode the parent writes that file from the process output. Shape:

```json
{
  "ultra": "2.1.0",
  "request": "the request as given",
  "level": "medium",
  "debate": "auto",
  "earlier": null,
  "flags": {"verdict": false, "fresh": false, "outside_view": false},
  "closed": false,
  "plan": ["brief", "01-council", "02-blind", "03-devil", "closing-check", "report"],
  "steps": [
    {"id": "01-council", "module": "council", "count": 3, "model_level": "fast",
     "model_passed": "session model", "cli": "<cli>", "mode": "sub-agents",
     "status": "pending", "workers": ["01-council/c1.md", "01-council/c2.md", "01-council/c3.md"],
     "missing": []}
  ]
}
```
`flags.outside_view` is the resolved decision: true only when the call asked for it and the settings allow the module.

- `status` is `pending`, `running` or `done`. `mode` is `sub-agents`, `processes` or `one-context`. `cli` is the CLI that ran the step.
- Every path is relative to the run folder. Update the file whenever a status changes.
- `flags` stores the call's `--verdict`, `--fresh` and `--outside-view`; a resume uses the stored flags.
- `closed` becomes true after the closing check, once `report.md` is written. The run is finished only then. Before setting it, check that every step's `status` is `done`; a step still marked `running` or `pending` means the run is not finished.

## Done is proven by files

A step is done only when its status is `done` and each of its workers has a non-empty file or is listed in `missing` (still empty after its one restart). A step marked done with an empty file that is not in `missing` is not done. A resume never restarts a worker listed in `missing`.

## Writes stay inside the run folder

Before writing into a run or resuming it, refuse the run and write nothing when any folder on the path from the project root to the run folder (`.planning`, `.planning/ultra`, the run folder itself) is a symbolic link (`[ -L <folder> ]`), when `find <run-folder> -type l` prints anything, or when a stored path is absolute, contains `..`, or resolves outside the run folder.

## Resume

- `--resume <name>` opens the run whose folder name is `<name>` or ends with `-<name>` (its slug). When no run matches, stop: say so and list the runs (folder name, request, finished or not). With no name, open the newest unfinished run of the project; when several are unfinished and a user is present, list them (date, request, first step not done) and ask which one. With no user present, take the newest and say so.
- A state file without a 2.x `ultra` version is not resumed: 1.x runs cannot be resumed.
- Check the folder as above and the stored plan against the 12-worker cap before anything else.
- A finished run (`closed` true): show its report.
- A run with every step done but `closed` false: run the outside view if `flags.outside_view` is true and it has not run, then the closing check and the report.
- Otherwise keep every non-empty worker file and run only the missing workers of the first step that is not done, then go on with the stored plan. Resolve the model levels again in the current CLI and record it in the step. When a run crossed CLIs, the report names each CLI and the models it used.
- A step marked `running` may still be worked on by another session. With a user present, ask before restarting its workers. With no user present, stop with "step <id> is marked running; another session may still be working; resume with --takeover to continue", unless the call has `--takeover`.

## Earlier runs

- Skip this check when the call has `--fresh`, the request asks for a new or repeated run, or no user is present.
- Otherwise read `request` in the state files of the 20 newest runs, in the `.planning/ultra/` where this run's folder is created, whose `ultra` version starts with `2.`. When one asks the same question about the same subject, show its date and path and ask once: use that result, or run again. Store nothing about the answer.
- On a rerun of a question an earlier run answered, set `earlier` to that run's folder name. The report names the earlier run and says what changed. Blind validators never get the earlier report.
