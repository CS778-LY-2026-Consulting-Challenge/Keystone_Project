# Keystone Project

A browser bomb-battle game for up to 99 players. Up to 99 friends can join one match from the same link, in squads of three, play it to the end, and keep helping their team as ghosts after they are knocked out.

Play the latest version at https://cs778.gaoharry.com/dev/. It updates a few minutes after each merge to `main`. The demo build at https://cs778.gaoharry.com/play/ is published by hand and becomes available after the first manual publish.

## How to play

Open **How to Play** from the game's start screen, or read the [player guide](shared/game-rules.md) for match results, power-ups, ghosts and bot difficulty.

## Repository layout

| Folder | What goes there |
|---|---|
| [`client/`](client/) | Godot game client, exported to the web |
| [`server/`](server/) | Node.js game server |
| [`shared/`](shared/) | What the client and the server must agree on, such as the message format |
| [`loadtest/`](loadtest/) | Fake players and load-test scripts |
| [`admin-dashboard/`](admin-dashboard/) | Workspace reserved for the new admin dashboard |
| [`docs/`](docs/) | Design notes, such as the [five classes](docs/design/five-classes.md), and playtest material, such as the [questionnaire](docs/playtest/questionnaire.md) |

The four JavaScript workspaces share one `package-lock.json`. With Node.js 22 or newer, run these commands from the repository root.

| Command | Purpose |
|---|---|
| `npm ci` | Install the locked dependencies for all workspaces. |
| `npm start` | Start the local game server. |
| `npm test` | Run the server test suite. |
| `npm run smoke` | Check an invite and a bot match over local WebSockets. |

To add a dependency, use `npm install <package> --workspace=server`, replacing `server` with the workspace that uses it. Commit the updated workspace manifest and root lockfile together.

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) before you create your first branch. It covers branch names, pull requests and reviews. When you review a PR, follow [REVIEW.md](REVIEW.md).

## Running it locally

To run the game on your machine, against a local server or the live one, read [TESTING.md](TESTING.md).

## Deployment

Merges to `main` deploy themselves. To deploy by hand, publish the demo, check what is live or roll back, read [DEPLOYMENT.md](DEPLOYMENT.md).
