# home-todo *(beta)*

Keep a TODO for later with one sentence. Say "add to home repo: renew the domain by 20 December" and the item is saved at once as a GitHub issue in your home repo. You get the link back. A question, if any, comes after the save, so nothing is lost when you do not answer.

## Install

```
/plugin install home-todo@sashamarchuk-plugins
```

Then name your home repo once (or the skill asks the first time):

```
mkdir -p ~/.config/home-todo && echo "<owner>/<repo>" > ~/.config/home-todo/repo
```

`HOME_TODO_REPO=<owner>/<repo>` in the environment wins over the file. It needs `gh` logged in to an account with write (push) access to that repo, or a GitHub connector with the same access: without it GitHub opens the issue but silently drops the labels, and the capture never reaches the queue.

## What it writes

One issue per capture:
- the label `todo` and one status label: `status:inbox`, or `status:ready` when the date has already come;
- when you gave a date, the first body line `Due: YYYY-MM-DD`;
- your words verbatim in the body.

A home repo built on home-base reads exactly this: `scripts/home-due` moves a TODO to `status:ready` on its date, and the home's orchestrator picks it up from there. Any other repo still gets a plain, readable issue.

## Chat assistants

ChatGPT and the Claude apps cannot install this plugin, but they can write the same record through GitHub access that can create issues (read-only access is not enough; OpenAI's help calls ChatGPT's standard GitHub app read-only, so test it once). Paste the block in [`references/chat-assistants.md`](references/chat-assistants.md) into the assistant's standing instructions (or upload `skills/home-todo/` where skills are supported).

## Tests

`bash plugins/home-todo/tests/run.sh`
