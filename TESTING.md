# Testing guide

How to run the game on your own machine to try a change or check a pull request. There are three ways to run it:

| Setup | Client | Server | Use it for |
|---|---|---|---|
| [Local client, local server](#local-client-local-server) (default) | Godot on your machine | `server/` on your machine | Trying your branch, reviewing a PR |
| [Local client, live server](#local-client-live-server) | Godot on your machine | `wss://cs778.gaoharry.com/ws`, the server that `/dev` uses | Checking a client-only change against what is deployed, or playing with someone on `/dev` |
| [Match preview](#match-preview) | `match_preview.tscn` | None: it plays made-up snapshots | Looking at the match view: tiles, players, camera, and frame time on a 100×100 map |

**Use a local client with a local server unless you have a reason not to.** The client and the server then come from the same branch, so a PR that changes both is tested as one change, and anything the two sides disagree on shows up at once. The live server runs the latest `main`, so it can't check a client change that needs a server change from the same PR. AI agents follow the same default (see [AGENTS.md](AGENTS.md)).

## Before you start

- Install Godot 4.7 and import the project as in [client/README.md](client/README.md#getting-started).
- Install Node.js 22 or newer for the server.
- The terminal commands below call Godot as `godot`. On macOS the program is inside the app, at `/Applications/Godot.app/Contents/MacOS/Godot`. Homebrew's `godot` works too.
- Run all commands from the repo root.

## Automated smoke test

From the repo root, install the workspace dependencies with `npm ci`, then run `npm run smoke --workspace=server`. The test starts its own loopback server on a free port. A scripted client joins by invite, the server fills the match with bots, and both connected clients must receive the same final result. The test advances the game clock in batches while using real WebSocket connections.

The [Smoke test workflow](.github/workflows/smoke-test.yml) runs the same test on every PR targeting `main`. It also builds the image from the files selected by `server/prepare-build.sh` and checks `/health` inside an isolated container.

## Local client, local server

1. **Check out the branch you want to try.** For a PR, `gh pr checkout <number>` does it.
2. **Start the server** and leave it running:

   ```sh
   npm ci
   npm start --workspace=server
   ```

   It prints `Keystone listening on 127.0.0.1:3000 (/ws, /health)`, and http://127.0.0.1:3000/health returns `{"status":"ok"}`.
3. **Start the client** with the argument `--server-url=ws://127.0.0.1:3000/ws`:
   - **In the editor:** open **Debug > Customize Run Instances...**, turn on **Enable Multiple Instances**, choose how many windows you want, and put the argument under **Launch Arguments** for each instance. Then press **F5** (Run Project, or Cmd+B on macOS). Two windows let you play both sides of a room. Do not use **Main Run Args**, because it is saved in `project.godot`.
   - **From a terminal:** `godot --path client -- --server-url=ws://127.0.0.1:3000/ws`. Run it again in another terminal for each extra player.
4. Click **Create Room** in one window. Other windows click **Join Room** and type the six-character **code**. Don't open the invite link: it points to `/dev`, which uses the live server, where your room doesn't exist.

When you switch to another branch, stop the server with Ctrl+C and start it again, because it doesn't reload changed files. Run `npm ci` from the repo root again if `package-lock.json` changed.

- **The web build.** To check a change in the browser against your local server, follow the [browser smoke check](server/README.md#browser-smoke-check) in the server README.
- **Without Godot.** `npm test --workspace=server` runs the server tests. `server/test/smoke.html` lets you move players on your local server from a browser, as the server README explains.
- **The admin API.** Start the server with `ADMIN_TOKEN=local-admin npm start --workspace=server` and follow [server/ADMIN.md](server/ADMIN.md) to call it, or open http://127.0.0.1:3000/admin and paste `local-admin`.
- **The playtest link (#417).** Add `--room=playtest` after `--server-url=...` to open the client as if from `?room=playtest`: the start screen shows **Join Playtest**. Start the lobby from the admin page, as [ADMIN.md](server/ADMIN.md#running-a-playtest-417) explains. In the browser, add `?room=playtest` to the address of your local web build.

## Local client, live server

The live server, `wss://cs778.gaoharry.com/ws`, is the one that https://cs778.gaoharry.com/dev/ and `/play/` use. It runs the latest `main`. The client connects to it when you give no `--server-url`:

- **In the editor:** press **F5** (Cmd+B on macOS). If you added `--server-url` under **Customize Run Instances**, clear it first.
- **From a terminal:** `godot --path client`

Good to know:

- Use it only when your branch doesn't change `server/` or `shared/`. Otherwise use a [local server](#local-client-local-server).
- To play with someone in a browser, create a room in your client and send them the invite link. It opens `/dev`, which uses the same server. You can also join a room made on `/dev` with its code.
- Each merge that changes `server/` restarts the live server, which ends your match.
- Other people play on this server. Don't run the fake players in `loadtest/` against it unless the team agreed to it.

## Match preview

The match preview, [`client/sandbox/chenjunxi424/match_preview.tscn`](client/sandbox/chenjunxi424/match_preview.tscn), shows the match view without a server. It plays timed snapshots on a 25×15 map: two players walk a loop, and 18 more stand in groups on three tiles to show how overlapping players look.

- **In the editor:** open the scene and press **F6** (Run Current Scene, or Cmd+R on macOS).
- **From a terminal:** `godot --path client res://sandbox/chenjunxi424/match_preview.tscn`

Press **L** while it runs to switch to a 100×100 map, the size of a real match, with 40 players and an FPS counter. To start on the large map from a terminal, add `-- --large-map` to the command. The preview reads no other keys, so to try the controls, use a server. What to look for is in [client/README.md](client/README.md#match-view-97).

The other scenes in `client/sandbox/` are previews too, for the HUD, bombs and sounds, and they run the same way. Their keys are in the client README.
