# Load testing

Fake players and load-test scripts.

Fake players are scripted clients without graphics. They connect to the server over the network like real players (issues #123 and #124). Bots are different: they run inside the server, so their code lives in `server/`.

## Fake players (#123)

`fake-players.js` starts N fake players (10 by default). By default players are grouped in squads of three: the first creates a room, the others join with its invite code, everyone sends `client_ready`, and the host sends `start_match`. Each room becomes its own match, which the server fills to 99 with bots. During the match each fake player holds a random direction for 0.5–3 seconds, sometimes stops, turns when a wall blocks it, resends the held direction every second like the Godot client, and sometimes sends one `placeBomb: true` press.

Requires Node.js 22 or newer. The fake players use Node's built-in WebSocket client. To try them with a local game server, run `npm ci` at the repository root once to install the server dependencies. From the repository root:

```sh
npm start --workspace=server                    # in another terminal
node loadtest/fake-players.js                   # 10 players against ws://localhost:3000/ws for 60 s
node loadtest/fake-players.js --url wss://cs778.gaoharry.com/ws --duration 30
```

| Option | Default | Meaning |
|---|---|---|
| `--url` | `ws://localhost:3000/ws` (or `KEYSTONE_URL`) | Server WebSocket URL |
| `--players` | `10` | Number of fake players (one step) |
| `--steps` | | Total fake players at each step, for example `10,30,60,99` (use instead of `--players`) |
| `--step-hold` | `60` | Seconds each step lasts before the next one starts, joining included |
| `--duration` | `60` | Seconds the last step is measured |
| `--machine` | `1/1` | This computer's share when the run is split, for example `2/3`. Needs `--start-at` |
| `--start-at` | | Local time to start, such as `14:30`, so several computers start together |
| `--out` | | File to save each step's results to (JSON) |
| `--single-room` | off | Put all 1–99 players in one room on one computer. Use with `--players`. |
| `--squad-size` | `3` | Players per room (1–3) |
| `--ramp-ms` | `100` | Delay between connections |
| `--setup-timeout` | `60`, or `20` with several computers | Seconds allowed for connecting, joining and reaching a match. With several computers, measuring starts when this time is over |
| `--silence-timeout` | `10` | Seconds without a new snapshot before a player in a match counts as failed |
| `--report-every` | `5` | Seconds between progress lines (`0` prints only the final line) |

Each progress line shows how many players are in each state, snapshots per second per player (20 is expected), inputs and bomb presses sent, tiles moved, and the time from sending an input until a snapshot acknowledges it (`ackSeq`). The script exits with code 1 if setup times out, a fake player does not reach a match, a connection closes before the run ends, a player in a match gets no new snapshot for `--silence-timeout` seconds, the server sends any error, or you stop it with Ctrl+C. It lists each player's errors.

## One room with up to 99 players (#416)

Run a separate match for each player count. The host shares one invite code with everyone and waits for the whole room to be ready before starting. The server assigns squads of three and fills spare seats with bots according to its settings. Use a single computer and omit `--steps` and `--squad-size` in this mode.

```sh
node loadtest/fake-players.js --url ws://127.0.0.1:3000/ws --single-room --players 99 --duration 60
```

Single-room runs also print the peak combined size of `lobby_state` payloads received in a rolling one-second window, in Mbps. The JSON report stores the same peak in bytes per second as `lobbyPeakBytesPerSecond`. This includes the room filling and countdown before the match measurement window. For total upload, including the transition to `match_start`, check the server’s outgoing traffic history from before the first connection.

## Steps and several computers (#124)

`--steps` adds fake players in steps. Each step is the total across every computer. A step's new players form their own squads, because a match that has started takes no one new. Steps start on a fixed timetable, every `--step-hold` seconds, so computers that start at the same time stay in step. After each step the script prints that step's numbers. On one computer they are measured from the moment its players are all in a match until the step ends. The numbers are: players playing and failed, snapshots per second, and the time from sending an input until a snapshot acknowledges it (p50, p95, p99, max). Failures count every player so far, not only the step's new ones.

To split a run, start the same command on each computer with its own `--machine` and the same `--start-at`. Every computer then waits `--setup-timeout` seconds (20 by default) after each step starts, measures until the step ends, and stays connected until the last step ends, so the players they report are online at the same time. This relies on their clocks, so turn on automatic time in the system settings. `--setup-timeout` must be shorter than `--step-hold`. Squads are shared out in turn, so every computer gets about the same number and names don't repeat (`fake-001` to `fake-099`). For example, 99 fake players from three computers on campus, starting at 14:30:

```sh
node loadtest/fake-players.js --url wss://cs778.gaoharry.com/ws --steps 10,30,60,99 --step-hold 120 --duration 300 --machine 1/3 --start-at 14:30 --out results-1.json
# the same on the other two computers with --machine 2/3 --out results-2.json and --machine 3/3 --out results-3.json
```

Then put the result files on one computer and combine them. `merge-results.js` prints one row per step with the totals and recomputes the percentiles from every computer's samples. `--csv` prints the same table as CSV for the report (#126). A step is `ok` only if every computer finished it and every fake player was playing at its end; otherwise it is `incomplete`. The script lists what went wrong and exits with code 1. It refuses files from different runs (exit code 2).

```sh
node loadtest/merge-results.js results-1.json results-2.json results-3.json
node loadtest/merge-results.js results-*.json --csv > results.csv
```

In the default mode each fake squad creates its own room, and the server fills each room's match to 99 with bots. So 99 fake players make 33 matches of 99, not one match of 99 players. With `--steps 10,30,60,99` it is 34 matches, because each step's new players form their own squads.

By default the script negotiates the same query flags as the Godot client (binary v9 snapshots with `squadRank`, `standings`, `collapseShape`, `symmetricFinal`, `powerUps`, `heal`, `bombPass`, `fastFuse`, `curses`, `freeMove` and `aoi`, plus `ghosts`, `ghostDelta`, `ghostCooldown5s`, `ghostDeadline`, `hits`, `spectatorStats`, `combatStats` and `startCountdown`), waits out the [start countdown](../shared/protocol-v0.md#start-countdown) before it sends input or counts snapshots, requests a sync if snapshots go quiet, and closes with code `4001` when leaving or restarting after a match so rooms clean up immediately on the server. Only snapshots contribute to the snapshot rate. Use `?freeMove=0` for whole-tile v9 records. Use a URL ending in `?snapshot=json` (or pass explicit query parameters) to override the defaults and test legacy clients.

Fake players can be knocked out by their own bombs or bombs placed by opposing bots. A knocked-out fake player stays connected and still counts as playing, but it no longer moves or places bombs. The `bombs` numbers count key presses, not bombs placed.

## Reports

- [2026-12-16 Live server 99-player single-room verification (#370)](reports/2026-12-16-live-single-room-370.md)
- [2026-12-14 Single-room playtest check (#416)](reports/2026-12-14-single-room-416.md)
- [2026-12-10 Day 9 rerun (`10 → 30 → 60 → 99`, #154)](reports/2026-12-10-rerun-154.md)

