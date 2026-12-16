# Testing guide

How to run the game on your own machine to try a change or check a pull request. There are three ways to run it:

| Setup | Client | Server | Use it for |
|---|---|---|---|
| [Local client, local server](#local-client-local-server) (default) | Godot on your machine | `server/` on your machine | Trying your branch, reviewing a PR |
| [Local client, live server](#local-client-live-server) | Godot on your machine | `wss://cs778.gaoharry.com/ws`, the server that `/dev` uses | Checking a client-only change against what is deployed, or playing with someone on `/dev` |
| [Match preview](#match-preview) | `match_preview.tscn` | None: it plays made-up snapshots | Looking at the match view: tiles, players, camera, and frame time on a 100×100 map |

**Use a local client with a local server unless you have a reason not to.** The client and the server then come from the same branch, so a PR that changes both is tested as one change, and anything the two sides disagree on shows up at once. The live server runs the latest `main`, so it can't check a client change that needs a server change from the same PR. AI agents follow the same default (see [AGENTS.md](AGENTS.md)).

To show how much a change helps with lag, in numbers that others can compare, follow [Measuring lag](#measuring-lag).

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

## Measuring lag

**Run this test only when an issue, PR, or the person you are working with explicitly asks for a lag measurement.** Do not run it routinely on commits or pull requests.

When a lag benchmark is requested (#365, #441), everyone runs the same procedure so the numbers can be compared: the web build and the local server from the same commit, a 99-player island match (you plus 98 bots) and 3 minutes of play, once as is and once with Chrome's CPU slowed down 4 times. During the match the client reports its frame rate and snapshot gaps to the server's event log, and `server/lag-report.js` turns that log into a table.

For a before-and-after comparison, run the whole test on the same computer, at the same window size, twice: on `main` for the numbers before and on your branch for the numbers after.

### Set up

1. **Check out the commit you are measuring**, `main` or your branch, and run `npm ci` from the repo root if `package-lock.json` changed. Do steps 2 to 5 again after every checkout, so the web build and the server both come from that commit.
2. **Export the web build** to `build/web/`. It is the release build that Deploy web publishes, and needs the Godot 4.7 export templates, which **Editor > Manage Export Templates** installs.

   ```sh
   mkdir -p build/web
   godot --headless --path client --import
   godot --headless --path client --export-release Web ../build/web/index.html
   ```

   Then run `git status` and undo any change the import made to files in git.
3. **Point the build at your local server.** In `build/web/index.html`, set the `args` field of `GODOT_CONFIG` to `["--server-url=ws://127.0.0.1:3000/ws"]`, as in the [browser smoke check](server/README.md#browser-smoke-check). This command does it on macOS and Linux:

   ```sh
   perl -pi -e 's|"args":\[\]|"args":["--server-url=ws://127.0.0.1:3000/ws"]|' build/web/index.html
   ```

4. **Serve the build** and leave it running: `python3 -m http.server 8000 --bind 127.0.0.1 -d build/web`. The Web preset has thread support turned off (`variant/thread_support=false` in `client/export_presets.cfg`), so the build needs no cross-origin isolation headers and any static file server works.
5. **Start the server** with `npm start --workspace=server`, without setting `MAP_NAME` or any match setting. It then plays the island map, fills the match with bots up to 99 players, warns of the first collapse 55 seconds into the match and starts it 5 seconds later (`COLLAPSE_START_MS` and `COLLAPSE_WARNING_MS` in `server/src/game.js`). It adds every match to `server/data/playtest.jsonl`, the log that the report reads.
6. **Get the computer ready.** Plug in a laptop, turn off Low Power Mode or battery saver, and quit other apps and tabs that keep the CPU busy. Size the Chrome window the way you can repeat every time, for example maximised.

### Simulating lag with the local relay

For a separate lag experiment, keep the local server on port 3000. In step 3 use `--server-url=ws://127.0.0.1:3001/ws` in the web build's `GODOT_CONFIG.args`. In another terminal start the relay, then reload the page:

```sh
node tools/lag-relay.js --burst-count 6 --burst-every-ms 5000
```

This releases six snapshots together every five seconds. For a 300 ms pause instead, use `--hold-ms 300 --hold-every-ms 5000`. Try `--delay-ms 100 --jitter-ms 25` for 75–125 ms of delay or `--kbps 256` to limit bandwidth. Only traffic to the client is affected, and messages stay in order. The defaults are `--listen 127.0.0.1:3001 --upstream ws://127.0.0.1:3000/ws` with all effects off. Record the flags with your results and restore port 3000 for the standard test.

### Record the setup

The numbers depend on the computer as much as on the code, so record the setup with every set of tables. Open http://127.0.0.1:8000/ in Chrome. Open DevTools (Cmd+Option+I on macOS, F12 elsewhere) and undock it into its own window (**⋮ > Dock side**), so the game keeps the whole window. Keep DevTools undocked and open for both runs. With the game tab in front, paste this into the **Console**:

```js
const versions = (await navigator.userAgentData?.getHighEntropyValues(['fullVersionList']))?.fullVersionList
  .filter(({ brand }) => !brand.includes('Brand')).map(({ brand, version }) => `${brand} ${version}`).join(', ');
const hz = await new Promise(resolve => {
  let first;
  let frames = 0;
  requestAnimationFrame(function frame(now) {
    first ??= now;
    if (++frames < 121) requestAnimationFrame(frame);
    else resolve(Math.round(120_000 / (now - first)));
  });
});
console.log([
  `Browser: ${versions}`,
  `User agent: ${navigator.userAgent}`,
  `Screen refresh rate: about ${hz} Hz`,
  `Device pixel ratio: ${window.keystoneScreenPixelRatio ?? devicePixelRatio}`,
  `Window: ${innerWidth}×${innerHeight} CSS pixels`,
].join('\n'));
```

Copy what it prints into this list, and fill in the rest from **About This Mac** or Windows **Settings > System > About**:

```markdown
- Commit: `<git rev-parse --short HEAD>` (`main` or your branch)
- Computer: <model, CPU and memory>, plugged in
- OS: <name and version>
- Browser: <Chrome and its full version>
- Screen: <refresh rate> Hz, device pixel ratio <ratio>
- Window: <width>×<height> CSS pixels
```

### Run the test

Do two runs in the same tab, one after the other. They differ only in Chrome's CPU throttling: **No throttling** for run 1 and **4× slowdown** for run 2.

1. **Set the CPU speed.** In DevTools, open the **Performance** panel and set the CPU throttling. It is under the gear icon (**Capture settings**) at the top right of the panel, and newer versions of Chrome also show it under **Environment settings**. Throttling works only while DevTools is open, so keep it open until the run ends. Don't record a profile: that slows the game down too.
2. **Start the match.** If the tutorial opens, click **Skip Tutorial**. Click **Create Room**, then **Start Match** without waiting for anyone. Bots fill the other 98 seats.
3. **Play for 3 minutes**, until the match timer at the top goes from 5:00 down to 2:00. Play as you usually would: walk around and place bombs, and don't wait in a corner. The first collapse warning comes at 4:05 and the first collapse at 4:00, so every run includes them. If you are knocked out, keep watching as a ghost or spectator until 2:00, and note the time it happened. Keep the game tab in front and its window uncovered the whole time: the client sends no samples while the tab is hidden, and Chrome slows down hidden windows.
4. **Leave at 2:00**: press **Esc**, click **Leave match** and confirm. Then [make the table](#make-the-results-table) for this run before you start the next, because the report reads the latest match in the log.

### Make the results table

```sh
node server/lag-report.js
```

It reads the latest match in `server/data/playtest.jsonl` and prints a Markdown table: FPS (median and 5th percentile), seconds under 30 FPS, the longest frame (match max and median across 5-second windows), the most snapshots read in one frame, longest snapshot gap per 5-second window (p50, p90, p99 and max), ping p50, bytes per snapshot (the match's own snapshot bytes divided by the snapshots it sent, or an estimate marked `(est.)` for older logs) and the slowest server tick. Because the client sends one sample about every 5 seconds, the percentiles are over those 5-second windows (so snapshot gap p99 equals max in a 3-minute run of ~36 windows). `--json` prints the same numbers as JSON. To read an earlier match, give the log's path and the match with `node server/lag-report.js server/data/playtest.jsonl --match <matchId>`. This lists the matches in the log with the time each started:

```sh
grep '"type":"match_start"' server/data/playtest.jsonl | grep -o '"at":"[^"]*"\|"matchId":"[^"]*"'
```

Paste the setup list and both tables, each titled with the commit and CPU speed (for example "`main`, 4× CPU slowdown"), into the **Before and after** section of the issue or PR. The `main` tables posted on #441 are the shared baseline. Compare with them only when your computer and setup are the same; otherwise run the test on `main` yourself.
