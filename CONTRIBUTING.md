# Contributing

How we work in this repo. If a rule here stops working for us, change it through a pull request like any other file.

## Workflow

1. Pick an issue on the board and assign it to yourself.
2. Create a branch from the latest `main`. Name it using the rules below.
3. Commit, push the branch, and open a pull request (PR) into `main`.
4. A teammate reviews the PR. Once it is approved, the author merges it and deletes the branch.

Nobody pushes to `main` directly. GitHub blocks it for everyone, admins included.

```sh
git switch main
git pull
git switch -c feat/72-grid-movement
# ...work and commit...
git push -u origin feat/72-grid-movement
```

## Branch names

```
<type>/<issue-number>-<short-description>
```

- Use lowercase letters, digits and hyphens only.
- Keep the description to a few words.
- Use one branch per issue. If the work has no issue yet, create the issue first.

| Type | Use it for | Example |
|---|---|---|
| `feat` | New features in the client or the server | `feat/72-grid-movement` |
| `fix` | Bug fixes | `fix/142-chain-explosion-crash` |
| `test` | Unit tests, fake players and load tests | `test/123-fake-players` |
| `docs` | Documentation only | `docs/94-deployment-guide` |
| `infra` | Repo setup, CI, deployment and the VPS | `infra/89-repo-setup` |
| `art` | Sprites, tiles and other assets | `art/118-tiles` |

## Commit messages

```
<type>: <what the commit does>
```

- Use the same types as branch names.
- Write the summary in English and in the imperative ("add", not "added"). Start it in lowercase, leave off the full stop, and keep it under 72 characters.
- If the reason for the change is not obvious, add a blank line and a short body that explains why.
- Do not add `Co-Authored-By` lines or "Generated with" notes for AI tools.

Examples: `feat: move players on the server grid`, `fix: stop chain explosions skipping tiles`

## Pull requests and reviews

- Fill in the PR template. The `Closes #<issue>` line links the PR to its issue, and GitHub closes the issue when the PR is merged.
- Keep each PR to one issue. Small PRs are reviewed faster and conflict less.
- Before you ask for a review, merge the latest `main` into your branch and fix any conflicts.
- Pick a reviewer in the PR's **Reviewers** box, for example someone who knows that part of the code and doesn't have many reviews waiting. You can still post the link in the group chat as a reminder.
- `main` needs one approving review before a PR can be merged.
- Before merging, check that **Smoke test** passed for the latest PR commit. The [testing guide](TESTING.md#automated-smoke-test) shows how to run it locally. A repository administrator can make **Smoke test** a required status check for `main` once the job has run on GitHub.

### Reviewing

Follow [REVIEW.md](REVIEW.md). It sets the levels P0 to P3, how to write each finding and the summary, and when to approve. In short, the reviewer chooses **Request changes** while any P0 or P1 is unresolved, and **Approve** once only P2, P3 and questions are left.

### Answering a review

- Reply to every finding. Fix it and give the commit, or say why you won't.
- **P2 and P3:** you can decide not to change it. Reply with your reason, then resolve the conversation.
- **P0 and P1:** fix it, or show the reviewer that it isn't a problem. The reviewer resolves these conversations.
- After you fix P0 or P1 findings, request a review again.
- An approval stays when you push new commits. After an approval, push only changes that answer the review and merges of the latest `main`. For any other change, request a review again.
- If you and the reviewer still disagree after two rounds, ask a third teammate to decide.

## Godot scenes

Godot scene files (`.tscn`) are hard to merge. Only edit scenes you own. The owner list, and how to take over a scene, are in [client/README.md](client/README.md#scene-owners).
