# Review guide

How to review a pull request in this repo. It applies to everyone who reviews, and to AI review tools. Picking a reviewer, answering a review and merging are in [CONTRIBUTING.md](CONTRIBUTING.md#pull-requests-and-reviews).

## Levels

Start every finding with a level.

| Level | Use it for | Example | Before merging |
|---|---|---|---|
| `P0` | A problem that affects everyone: a crash, the server going down, a broken `main` or deploy, a leaked secret, a security hole | The server crashes on one kind of message. A VPS key is committed to the repo. | Must be fixed |
| `P1` | Something that goes wrong: a wrong result in normal use, a failure on errors, disconnects or players acting at the same time, or a part of the issue that isn't done | The deploy goes on after compression fails. | Must be fixed |
| `P2` | Nothing goes wrong yet, but it is worth changing: wasted work, code that is hard to read or repeated, missing tests, code that makes later bugs likely | New logic has no tests. | The author decides |
| `P3` | Small things: names, wording, formatting, comments | A typo in a README. | The author decides |
| `Q` | A question to understand the change. It doesn't point out a problem. | Why 60 frames here? | Needs an answer |

## Categories

After the level, name the category. It helps you pick the level.

| Category | Meaning | Usual level |
|---|---|---|
| `Security` | Someone can do or see something they shouldn't. This includes a leaked secret. | P0 or P1 |
| `Correctness` | The code gives a wrong result in normal use. | P0 or P1 |
| `Reliability` | The code breaks on errors, disconnects, players acting at the same time, load or retries. | P1, or P2 if it can only happen rarely |
| `Performance` | The code is too slow or uses too much memory or bandwidth. | P1 if players can notice it, otherwise P2 |
| `Maintainability` | Nothing breaks, but the code is harder to change, test or read. | P2 at most |

If more than one category fits, use the first one in the table. P3 findings and questions don't need a category.

## Writing a finding

Write the level, the category and a one-line title in bold. Then explain the problem, and suggest a fix if you have one.

```markdown
**[P1] Reliability: a failed compression doesn't stop the deploy**

I replaced the compressor with `false` and `find -exec` still exited 0,
so rsync uploaded the build anyway. Looping over `find -print0` would
make any failure stop the step.
```

For a question, write `**[Q]**` and then the question.

## When to raise a finding

- **P0 and P1:** raise it when you have a concrete reason to suspect it. If you aren't sure, write it as a question and say what you suspect and how it would happen. If the author shows that it can't happen, the finding is resolved.
- **P2 and P3:** raise it only when you are sure. Leave out the ones you aren't sure about, so the important findings don't get lost.
- **Evidence for P0 and P1:** give the steps to reproduce it, when it happens, or the exact line.

## Client screens

Open each new or changed screen in the Godot editor. If the scene is empty or half built because a script makes the nodes, raise a P2 Maintainability finding. Screens are laid out in their scene, as [Working with Godot](client/README.md#working-with-godot) explains.

## Findings from AI tools

You can use AI tools in your review. Check each of their findings yourself, give it a level from this guide, and post it as your own. Leave out findings you can't confirm. You set the level, not the tool.

## The verdict

- If any P0 or P1 is unresolved, choose **Request changes**.
- If only P2, P3 and questions are left, choose **Approve**.
- Use **Comment** only when you haven't finished or want to ask something first. It is not a verdict.

## The review summary

Start the summary with the verdict and the number of findings at each level. Leave out the sections that have nothing in them.

```markdown
Request changes: 1 × P1, 2 × P3

**Other findings**
Findings that don't belong on a line of code, each with its level.

**Needs clarification**
Your questions.

**Checked**
What you checked, and what you didn't. For example: ran it in Godot 4.7.2
on desktop, didn't test the web build.
```
