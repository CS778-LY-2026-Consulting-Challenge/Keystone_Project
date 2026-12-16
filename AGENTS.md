# AGENTS.md

Instructions for AI coding agents working in this repo. CONTRIBUTING.md applies to agents too.

## Where to look

| Folder | What it holds | Read first |
|---|---|---|
| `client/` | Godot 4.7 game client (GDScript), exported to the web | [client/README.md](client/README.md): folder layout, scene owners, working with Godot |
| `server/` | Node.js game server (Node.js 22 or newer) | [server/README.md](server/README.md) |
| `shared/` | Specs both sides follow: the message format, binary snapshots and bomb rules | [shared/README.md](shared/README.md) |
| `loadtest/` | Fake players for load testing | [loadtest/README.md](loadtest/README.md) |

| Guide | Read it when you |
|---|---|
| [CONTRIBUTING.md](CONTRIBUTING.md) | create a branch, commit or open a PR |
| [REVIEW.md](REVIEW.md) | review a PR |
| [TESTING.md](TESTING.md) | run the game to try a change |
| [DEPLOYMENT.md](DEPLOYMENT.md) | need to know what is live, or what happens after a merge |

## Rules

### Git and GitHub

- Do not commit, push, open a PR or create an issue until the person you are working with has reviewed the changes and said to go ahead.
- Never push to `main`. Follow the branch and PR rules in CONTRIBUTING.md.
- Do not add AI attribution to commits, PRs or issues: no `Co-Authored-By` lines and no "Generated with" notes.
- Write files, commits, PRs and issues in English, even when you talk with the person in another language.

### Client

- Do not edit a Godot scene (`.tscn`) or resource (`.tres`) that someone else owns. Owners are listed in [client/README.md](client/README.md#scene-owners). If your change needs one, tell the person you are working with.
- Godot can rewrite scenes and `project.godot` when it opens or imports the project. Before you hand the work back, run `git status` and undo changes you did not mean to make.
- People move, rename and delete files in Godot's FileSystem panel, which fixes the links for them. When you do it from the shell, move or delete the file's `.uid` and `.import` files with it, and update every `res://` path that points to it.
- Name new files and folders in `client/` in snake_case, and commit the `.uid` and `.import` files that Godot makes next to them.
- Every file in `client/assets/` needs a row in the [asset register](client/assets/README.md). Change sprites through `client/tools/sprites/make_sprites.gd`, not by editing the PNGs.
- Lay out screens and other UI in their scene, as [Working with Godot](client/README.md#working-with-godot) explains: opening the `.tscn` in the editor must show the screen, and its look goes in a theme. Do not build the nodes a player sees from a script, except things there are many of or that come from the server. A control that draws itself gets `@tool`.

### Specs and docs

- When a change alters a message, a snapshot field or a game rule, update its spec in `shared/` in the same PR. If it changes something that already exists, update everything that uses it in that PR too: the client, the server, `loadtest/fake-players.js` and `server/test/smoke.html`. A new field that only one side uses so far must be optional, so the other side keeps working without it.
- When you change something that a README or guide describes, update it in the same PR. A new client folder also gets a row in the folder table in client/README.md, and a new scene outside `sandbox/` a row in the scene owner table.

### The live site

- Do not run the deploy workflows, log in to the VPS or change anything there unless the person you are working with asks you to. Every server deploy restarts the server and ends the matches in progress.

Add rules here as the team agrees on them.

## Testing

- Run every part the change touches on your own machine, from the same branch. If it touches both `client/` and `server/`, run both, so anything the two sides disagree on shows up at once. Use the live server or a preview scene only when the person you are working with asks for it. [TESTING.md](TESTING.md) has the steps.
- Do not run the 3-minute Chrome lag test in [TESTING.md](TESTING.md#measuring-lag) unless the person you are working with or the issue explicitly asks for it.
- Do not send test traffic to the live server, `cs778.gaoharry.com`, unless you are asked to. This includes scripted clients and the fake players in `loadtest/`.
- Run the checks for what you changed: `npm test --prefix server` for the server, the scripts in `client/tools/checks/` for the parts of the client they cover, and `client/tools/sprites/check_sprites.gd` for art. The first lines of each script say how to run it.
- When you hand the work back, say what you tested, how, and what you could not test.

## Review guidelines

When you review a pull request, follow [REVIEW.md](REVIEW.md): give each finding a level from P0 to P3 and a category, and start the review with the verdict.
