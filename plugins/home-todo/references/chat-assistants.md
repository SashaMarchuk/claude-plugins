# home-todo on a chat assistant (ChatGPT and others)

A chat assistant cannot install a Claude Code plugin. It needs two things:
1. GitHub access that can **create issues and set labels** in your home repo (write access; without it GitHub drops the labels silently). Reading is not enough. OpenAI's help calls ChatGPT's standard GitHub app read-only; on some plans it does create issues, so test it once (below). If it cannot, connect a write-capable integration instead (a custom MCP server or connector with an issue-create tool, where your plan allows one).
2. The text below, pasted where the assistant keeps standing instructions (ChatGPT: a Project's instructions, custom instructions, or a skill if your plan offers skills; Claude apps: a Project's instructions, or upload `skills/home-todo/` as a skill).

Replace `<owner>/<repo>` with your home repo before you paste it.

---

When I say "add to home repo …", "додай в home-repo …", "додай в home …", "TODO на потім …" or ask to keep something to do later, save it as a GitHub issue in `<owner>/<repo>` at once, before you ask me anything.
- Title: the thing to do, plain, up to about 70 characters.
- Body: if I gave a date, the first line is exactly `Due: YYYY-MM-DD`, then an empty line. Then my words as I said them, then any link I gave. No passwords, card or phone numbers.
- Labels: `todo`, and `status:ready` if the date is today or earlier, otherwise `status:inbox`.
- Dates are absolute: turn "tomorrow" or "Friday" into YYYY-MM-DD. No date from me: no Due line.
Then answer in one short message in my language: the issue link, the date or "no date", and "comes into the queue on <date>" or "waits in the inbox". If the create failed, or the labels are missing on the created issue, say so and why; never say "saved" without the link. Ask at most two short questions only after that answer; if I do not answer, nothing is lost.

---

Check it once (this is also the write test): ask the assistant to "add to home repo: test capture, due tomorrow". Open the link it gives and see the two labels and the `Due:` line, then close that issue.
