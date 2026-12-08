---
name: home-todo
description: Save a TODO for later as a GitHub issue in your home repo, in one step, and reply with the link. Use when the user says "add to home repo ...", "додай в home-repo ...", "додай в home ...", "add a TODO for later", "TODO на потім", "remind me on <date> to ...", or otherwise asks to keep something to do later in their home repo. Saves first and asks after, so an unanswered question never loses the item.
---

# home-todo

The user wants something kept for later. Save it **now**, then reply. Their next message may never come, so everything must already be in the issue when you answer.

## The repo
The target is one GitHub repository, `<owner>/<repo>`. Find it in this order and stop at the first hit:
1. The environment variable `HOME_TODO_REPO`.
2. The first line of the file `~/.config/home-todo/repo`.
3. Instructions the user gave this assistant (a project, custom instructions, memory) that name the home repo.

None found: ask once for `<owner>/<repo>` and, when you can write files, save the answer to `~/.config/home-todo/repo`. This is the only question allowed before the save.

## The record
Every capture is one new issue in that repo:
- **Title:** the thing to do, plain, at most about 70 characters.
- **Body:** when the user gave a date, the first line is exactly `Due: YYYY-MM-DD`, then an empty line. Then the user's words verbatim, then any link or context they gave. No passwords, card numbers, phone numbers or other personal values: write where they live instead.
- **Labels:** `todo`, plus exactly one status label: `status:ready` when the date is today or earlier, otherwise `status:inbox`.

Dates: always absolute. Turn "tomorrow", "on Friday", "in two weeks" into `YYYY-MM-DD` from today's date in the user's time zone. No date given: no `Due:` line. Do not invent one.

The home repo's own tooling reads exactly this: the label `todo` and the `Due:` line. On the date, the issue moves to the work queue by itself.

## Steps
1. Write title, body and labels as above. Do not ask anything yet.
2. Create the issue with whatever GitHub access this surface has:
   - A shell with `gh`: write the body to a temporary file, then
     `gh api repos/<owner>/<repo>/issues -f title="<title>" -F body=@<file> -f 'labels[]=todo' -f 'labels[]=status:inbox' --jq .html_url`
     (`status:ready` instead of `status:inbox` when the date has come). `gh api` creates a missing label; `gh issue create --label` fails on one.
   - A GitHub connector or app (Claude, ChatGPT): its "create issue" action with the same title, body and labels. A connector that can only read cannot save: say so and name what is missing (a write-capable integration); do not pretend.
3. Read it back (the issue URL, its labels, the first body line). Never say "saved" without the URL.
   - The issue exists but `todo` or the status label is missing (GitHub drops labels when the account has no push access): add them once with the same status as in step 2 (`gh api repos/<owner>/<repo>/issues/<n>/labels -f 'labels[]=todo' -f 'labels[]=<status:inbox or status:ready>'`). Still missing: do not create another issue; reply that it is saved **without labels**, give the link, and say the account needs write access to the repo for it to reach the queue.
   - A clear refusal (an error before anything was created: no access, bad repo): say so plainly with the reason, fix what you can, create once more.
   - An unknown outcome (a timeout, a lost response, a failed read-back): do **not** create again yet. First look for it: the open issues of the repo with label `todo` and exactly this title, newest first (`gh api 'repos/<owner>/<repo>/issues?labels=todo&state=open&sort=created&direction=desc&per_page=20'`). It is the record only when its title **and** body equal what you sent and it was created in the last 15 minutes: report that one. Otherwise (none, or only an older or different one) create once more. Two issues for one capture is a bug.
4. Reply in one short message, in the user's language:
   - where: the issue link;
   - when: the date, or "no date";
   - what happens next: "comes into the queue on <date>" or "waits in the inbox".
5. Only if something real is unclear, ask at most two short questions after that reply (the date, which part matters). An answer edits the issue; no answer changes nothing.

## Example
User: "додай в home-repo: продовжити домен до 20 грудня"
Issue: title `Renew the domain`, body `Due: 2026-12-20` / empty line / `продовжити домен до 20 грудня`, labels `todo`, `status:inbox`.
Reply: "Збережено: <link>. Строк 20.12, тоді завдання саме стане в чергу."
