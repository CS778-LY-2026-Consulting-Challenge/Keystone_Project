# Server

Node.js game service with [JSON v0 control messages](../shared/protocol-v0.md), [binary match snapshots and recovery](../shared/binary-snapshots.md), invite links, three-player squads and server-owned grid movement at 20 Hz.

## Run locally

Requires Node.js 22 or newer. From the repository root:

```sh
npm ci --prefix server
npm start --prefix server
npm test --prefix server
```

The server listens on `127.0.0.1:3000`: WebSocket at `/ws`, HTTP health check at `/health`. `HOST` and `PORT` configure the listener; an empty `HOST` uses `127.0.0.1`. Caddy handles TLS for the deployed URL `wss://cs778.gaoharry.com/ws`.

`MOVEMENT_SPEED=5` is the **agreed local integration default; the production value still needs team agreement**, in tiles/second (allowed values: 1, 2, 4, 5, 10, 20; each gives a whole-tick movement interval). Snapshot rate remains 20 Hz. Movement uses a cooldown shared by all directions, so changing directions, tapping/releasing keys or sending bursts cannot increase speed. The 16×12 test arena has boundary walls and one breakable wall that blocks movement; production map design and combat belong to #101. Players can overlap in this skeleton; player collision rules are not defined by v0.

## Deployment

Every merge to `main` that changes `server/` runs the [Deploy server](../.github/workflows/deploy-server.yml) workflow. It runs the tests, copies this folder to `/srv/keystone` on the VPS and rebuilds the container from `Dockerfile` and `compose.yaml`. The deployed server uses the default `MOVEMENT_SPEED`.

- To deploy by hand, open Actions → Deploy server → Run workflow.
- To roll back, re-run the last good run of that workflow, or revert the PR.
- Each deploy restarts the server, which ends any match in progress.
- Do not edit files in `/srv/keystone` by hand. The next deploy replaces them.

What to do when a deploy fails is in the [deployment guide](../DEPLOYMENT.md).

## Invites and countdown (#99)

`INVITE_BASE_URL` sets the absolute HTTP(S) fallback page for `joined.inviteUrl`. It defaults to `https://cs778.gaoharry.com/dev/`. The server appends the room code as `?invite=CODE`. The Godot Web client builds its invite from the current page so a link shared from `/play/` opens `/play/`.

A room accepts up to three people via its invite link. A 10-second countdown starts when all three seats are occupied and everyone is ready. The host can start immediately once the current players are ready, even with one or two players. If the host leaves, the earliest remaining member becomes host. A departure or readiness withdrawal cancels the automatic countdown. At match start, the server fills the invite squad and the rest of the 99 seats with bots, in squads of three. The server tracks bot identity internally. The roster and snapshots use the same fields for all players. Movement, avoidance and bomb placement for bots are tracked in #110. A running room is released after its last connection leaves and any seats with binary resume tokens expire.

## Browser smoke check

For a local Godot Web check, export the Web preset and serve `build/web` at `http://127.0.0.1:8000/`. In the generated `build/web/index.html`, set the `GODOT_CONFIG` field `args` to `["--server-url=ws://127.0.0.1:3000/ws"]`.

1. Start the server and open the Godot Web build. Create a room, then open the URL shown below the lobby status in two other browser windows. Enter a name and click **Join room** using the prefilled code. Check that the first window lists the three names and shows a countdown.
2. Try the same URL in a fourth window before the countdown expires. The join should return `SQUAD_FULL`. After the countdown, all three players should enter the same match with 99 players. A new join then returns `MATCH_ALREADY_STARTED`.
3. To test movement against the local server without a Godot export, open `server/test/smoke.html` from disk in two browser windows. Create a room and join with its six-character code. Both become ready automatically. Click **Start game** as the host, then use arrows or WASD. Confirm both windows show the same positions, walls block movement and ticks increase about 20 times per second.
4. Hold a direction and switch focus. The player stops. If input ceases without a release, the server clears the held direction after two seconds.

## Validation and resource settings

- Safe integers, version-before-type validation, normalized names/codes and request correlation follow v0. Positions supplied by clients are ignored.
- Pending input uses one object per connection; movement takes the latest value, bomb presses fold with OR (combat is inactive), and `ackSeq` advances only when the tick consumes input.
- Maximum inbound message: 4 KiB. Token bucket: 60 messages/second with a 240-message burst allowance, including invalid requests. Oversize closes with 1009, sustained rate violations with 1008; UTF-8 failures are handled by `ws` with 1007.
- Admission deadline: 30 seconds; ping interval/pong deadline: 30 seconds. Admission expiry closes with 1008. Fatal version errors are sent before closing with 1008. Clients must not automatically reconnect on 1007/1008/1009.
- Slow receivers exceeding 256 KiB of queued outgoing data close with 1008. These local-test limits need measurement before 99-player deployment; they are not load-test results.
- Disconnected match participants remain stationary in the roster until the room is discarded. No gameplay knockout or reconnect token is invented here.

The automated tests use Node's test runner, deterministic simulation steps and actual loopback WebSockets. They cover invite capacity, countdown cancellation and restart, 99-seat filling, distinct floor spawns, authoritative movement, 20 Hz delivery, burst folding, stale sequences, timeout, walls, lobby cleanup, version/type errors, retrying on the same connection, admission/rate/size limits, invalid UTF-8, missing pongs in both lobby and match phases, readiness withdrawal, empty/control-character names, version-error precedence, idempotent disconnect cleanup and mixed-case keyboard releases. They do not establish Godot Web compatibility, live deployment or 99-player performance; those require integration and load tests.

Backpressure regression tests inject the server socket's reported `bufferedAmount` while retaining real WebSocket sends/closes. They cover the threshold, close code 1008, deferred lobby cleanup ordering and stopping a match player; they do not reproduce a genuinely slow TCP receiver.

The diagnostic page was rechecked in two isolated Chrome instances after the case-handling fix. Eleven browser checks passed, including lowercase keydown followed by uppercase keyup and uppercase WASD; no page/console/WebSocket errors were observed. This is not a Godot Web or VPS test.

The 50 ms scheduler targets 20 Hz with `setInterval`; timer delivery is approximate. `elapsedMs` is tick-derived simulation time as specified by v0, not wall-clock time. Long-run drift and behavior under load still need measurement before any scheduler/catch-up policy change.

Lobby changes are coalesced to at most one `lobby_state` broadcast per room per tick; unchanged readiness is ignored. Departing lobby members release their seats immediately, and the next tick rechecks readiness. Each member receives the updated membership before match start. HTTP/WebSocket server errors are logged without an unhandled error event; a failed bind still rejects `listen()`.
