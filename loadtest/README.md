# Load testing

Fake players and load-test scripts.

Fake players are scripted clients without graphics. They connect to the server over the network like real players (issues #123 and #124). Bots are different: they run inside the server, so their code lives in `server/`.

## Fake players (#123)

`fake-players.js` starts N fake players (10 by default). Players are grouped in squads of three: the first creates a room, the others join with its invite code, everyone sends `client_ready`, and the host sends `start_match`. Each room becomes its own match, which the server fills to 99 with bots. During the match each fake player holds a random direction for 0.5–3 seconds, sometimes stops, turns when a wall blocks it, resends the held direction every second like the Godot client, and sometimes sends one `placeBomb: true` press.

Requires Node.js 22 or newer. There is nothing to install. From the repository root:

```sh
npm start --prefix server                       # in another terminal
node loadtest/fake-players.js                   # 10 players against ws://localhost:3000/ws for 60 s
node loadtest/fake-players.js --url wss://cs778.gaoharry.com/ws --duration 30
```

| Option | Default | Meaning |
|---|---|---|
| `--url` | `ws://localhost:3000/ws` (or `KEYSTONE_URL`) | Server WebSocket URL |
| `--players` | `10` | Number of fake players |
| `--duration` | `60` | Seconds to play once every player is in a match |
| `--squad-size` | `3` | Players per room (1–3) |
| `--ramp-ms` | `100` | Delay between connections |
| `--setup-timeout` | `60` | Seconds allowed for connecting, joining and reaching a match |
| `--silence-timeout` | `10` | Seconds without a new snapshot before a player in a match counts as failed |
| `--report-every` | `5` | Seconds between progress lines (`0` prints only the final line) |

Each progress line shows how many players are in each state, snapshots per second per player (20 is expected), inputs and bomb presses sent, tiles moved, and the time from sending an input until a snapshot acknowledges it (`ackSeq`). The script exits with code 1 if setup times out, a fake player does not reach a match, a connection closes before the run ends, a player in a match gets no new snapshot for `--silence-timeout` seconds, or the server sends any error. It lists each player's errors.

The script requests binary snapshots by default. Use a URL ending in `?snapshot=json` to test legacy clients.

The server accepts `placeBomb` but does not place bombs yet, because combat is a later issue. Bomb presses are sent so the load matches a real client once bombs exist.
