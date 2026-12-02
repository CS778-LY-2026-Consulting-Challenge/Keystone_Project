# Server

Node.js implementation of the [JSON v0 protocol](../shared/protocol-v0.md) for #72: room admission, server-owned grid movement and full player snapshots at 20 Hz.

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

## Two-browser smoke check

1. Start the local server, then open `server/test/smoke.html` from disk in two browser windows. This standalone diagnostic page is not part of the Godot client or deployed website.
2. Create a room in the first window. Copy its six-character code into the second and join. Both clients become ready automatically, and the server starts the match.
3. Use arrows/WASD. Confirm both windows show the same positions, walls block movement, and ticks increase about 20 times per second. Green is your player; yellow is the other player.
4. Hold a direction and switch focus: the player stops. If input ceases without a release, the server clears the held direction after two seconds.
5. A third client joining the running match receives `MATCH_ALREADY_STARTED`. Closing a lobby connection removes its seat; closing a match connection stops its player. A room is deleted when its last connected client leaves.

The page never automatically reconnects. Reload it for another attempt after a non-fatal error. Reconnect/knockout rules belong to #96/#111, and production squads/countdown/bot filling to #99. The skeleton has one squad per room, up to 99 seats, returns `ROOM_FULL` at capacity, and starts once at least two members are all ready, including when an unready member leaves. It does not implement the later three-player squad cap.

## Validation and resource settings

- Safe integers, version-before-type validation, normalized names/codes and request correlation follow v0. Positions supplied by clients are ignored.
- Pending input uses one object per connection; movement takes the latest value, bomb presses fold with OR (combat is inactive), and `ackSeq` advances only when the tick consumes input.
- Maximum inbound message: 4 KiB. Token bucket: 60 messages/second with a 240-message burst allowance, including invalid requests. Oversize closes with 1009, sustained rate violations with 1008; UTF-8 failures are handled by `ws` with 1007.
- Admission deadline: 30 seconds; ping interval/pong deadline: 30 seconds. Admission expiry closes with 1008. Fatal version errors are sent before closing with 1008. Clients must not automatically reconnect on 1007/1008/1009.
- Slow receivers exceeding 256 KiB of queued outgoing data close with 1008. These local-test limits need measurement before 99-player deployment; they are not load-test results.
- Disconnected match participants remain stationary in the roster until the room is discarded. No gameplay knockout or reconnect token is invented here.

The automated tests use Node's test runner, deterministic simulation steps and actual loopback WebSockets. They cover two-player readiness, spawn ordering, authoritative movement, 20 Hz delivery, burst folding, stale sequences, timeout, walls, lobby cleanup, version/type errors, retrying on the same connection, admission/rate/size limits, invalid UTF-8, missing pongs in both lobby and match phases, readiness withdrawal, empty/control-character names, version-error precedence, idempotent disconnect cleanup and mixed-case keyboard releases. They do not establish Godot Web compatibility, live deployment or 99-player performance; those require integration and load tests.

Backpressure regression tests inject the server socket's reported `bufferedAmount` while retaining real WebSocket sends/closes. They cover the threshold, close code 1008, deferred lobby cleanup ordering and stopping a match player; they do not reproduce a genuinely slow TCP receiver.

The diagnostic page was rechecked in two isolated Chrome instances after the case-handling fix. Eleven browser checks passed, including lowercase keydown followed by uppercase keyup and uppercase WASD; no page/console/WebSocket errors were observed. This is not a Godot Web or VPS test.

The 50 ms scheduler targets 20 Hz with `setInterval`; timer delivery is approximate. `elapsedMs` is tick-derived simulation time as specified by v0, not wall-clock time. Long-run drift and behavior under load still need measurement before any scheduler/catch-up policy change.

Lobby changes are coalesced to at most one `lobby_state` broadcast per room per tick; unchanged readiness is ignored. Departing lobby members release their seats immediately, and the next tick rechecks readiness. Each member receives the updated membership before match start. When only readiness changes, an immediate start may skip the final ready-state update. HTTP/WebSocket server errors are logged without an unhandled error event; a failed bind still rejects `listen()`.
