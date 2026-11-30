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
- `main` needs one approving review before a PR can be merged.
- If you push new commits after an approval, the approval is dismissed, so the reviewer always approves the final version.

## Godot scenes

Godot scene files (`.tscn`) are hard to merge. Only edit scenes you own. The owner list, and how to take over a scene, are in [client/README.md](client/README.md#scene-owners).
