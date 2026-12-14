# Keystone Project

A browser bomb-battle game for up to 99 players. Up to 27 friends can join one match from the same link, in squads of three, play it to the end, and keep helping their team as ghosts after they are knocked out.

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
| [`docs/`](docs/) | Playtest material, such as the [questionnaire](docs/playtest/questionnaire.md) |

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) before you create your first branch. It covers branch names, pull requests and reviews. When you review a PR, follow [REVIEW.md](REVIEW.md).

## Running it locally

To run the game on your machine, against a local server or the live one, read [TESTING.md](TESTING.md).

## Deployment

Merges to `main` deploy themselves. To deploy by hand, publish the demo, check what is live or roll back, read [DEPLOYMENT.md](DEPLOYMENT.md).
