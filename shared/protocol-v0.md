# Client–server message format (JSON v0)

Issue: #71 · owner: Boni

## Scope

This JSON contract covers room admission, invite squads, bot filling and movement on a server-owned grid. The Godot client, Node.js server and scripted client use the same field names. Combat, bot behavior, ghosts and results add to the contract in their own issues. Binary framing belongs to #113 (8.1).

Each WebSocket text message contains one UTF-8 JSON object with `v: 0` and a `type` string. The server is authoritative: clients send keys, never coordinates, HP or outcomes. `roomId` and `matchId` are opaque, non-empty strings. `playerId` and `squadId` are positive integers. All integer fields must be within JavaScript’s safe integer range (at most `9007199254740991`); field-specific bounds are listed below. Coordinates are integer tiles, `(0, 0)` at top left, with `x` right and `y` down. Durations end in `Ms`. The server ticks and sends full snapshots at 20 Hz. Both sides ignore unknown object fields. The server rejects unknown client message types with non-fatal `INVALID_MESSAGE`; the client ignores unknown server message types for forward compatibility. Well-formed but unsupported versions are fatal (see validation order below): the server sends `UNSUPPORTED_VERSION` and closes, while a client receiving an unsupported version stops processing and closes without automatic reconnection.

The deployed WebSocket URL is `wss://cs778.gaoharry.com/ws` (#91). The client reads this URL from configuration; local development can use `ws://localhost:3000/ws`. `/dev` and `/play` from #92 are web-build locations, not protocol endpoints. Client networking code belongs in `client/network/` (#90).

The server sends a WebSocket control-frame ping every 30 seconds on every established connection, including before room admission, in the lobby and during a match. If the previous ping has no pong by the next interval, close the connection. On any connection closure (normal close, transport failure or timeout), discard pending input state and clear held movement. In the lobby, release its seat and broadcast the updated `lobby_state` to remaining squad members. WebSocket implementations handle pong replies; these are not JSON messages. A connection has at most one room seat. Before joining it has no seat to release; the server must also enforce a finite admission deadline for connections that never successfully create or join a room (the deployment chooses the timeout), closing with code `1008` when it expires. The client does not reconnect automatically after close codes `1007`, `1008` or `1009`; restarting requires explicit user action, even if no JSON error was received.

## Order of messages

```text
WebSocket connect
  client: create_room OR join_room
  server: joined, lobby_state
  client: client_ready (automatically once joined and assets are loaded)
  server: lobby_state (membership, readiness and countdown updates)
  server: match_start, snapshot (tick 0, spawn positions)
  client: input (current held state, then on key change / heartbeat)
  server: snapshot (20 Hz; includes all players and last processed input sequence)
```

### Invite squads and match start (#99)

- Each `create_room` creates a room and one squad for up to three connected people. Each `joined` reply includes the same absolute `inviteUrl` for that room. The URL contains the six-character `inviteCode` in its `invite` query parameter. The browser pre-fills this code and sends it with the player's chosen name in `join_room`.
- When all connected members are ready, even if alone, the server starts a 10-second countdown. New members can join available seats throughout the countdown. A new arrival or a readiness withdrawal cancels it. Once everyone is ready again, a full countdown starts. A departure frees a seat immediately. The remaining ready members keep a running countdown, or start one if the departure removed the last readiness blocker.
- The creator is the host. If the host leaves the lobby, the earliest remaining member becomes host. The current host can send `start_match` once everyone is ready (including a solo host) to skip the remaining wait. The server checks the sending connection and readiness. A new arrival or readiness withdrawal before the start tick cancels the request. The host receives a non-fatal `INVALID_ACTION` before the updated lobby state and can retry once everyone is ready. If the host leaves after the server accepts the request, the remaining ready players start on schedule.
- The server reports `countdownSeconds: null` when waiting for readiness, and otherwise the number of seconds remaining rounded up. Lobby updates include each displayed second and the final zero before the match starts. At expiry, the server completes the invite squad with bots and adds squads of three until the match has 99 players. Bot behavior belongs to #110.
- Send `match_start` with `tick: 0`, immediately followed by an initial `snapshot` with `tick: 0`, `elapsedMs: 0`, `ackSeq: 0` and every player's spawn position. Humans and bots draw distinct spawn positions from the same shuffled floor tiles. Clients keep the initial map for the match.

## Client → server

Every message in both tables also requires the common fields `v: 0` and `type: string`; the tables list the additional fields.

| `type` | Required fields | Meaning |
|---|---|---|
| `create_room` | `requestId: integer >= 1`, `displayName: string` | Create a room and its first squad. |
| `join_room` | `requestId: integer >= 1`, `inviteCode: string`, `displayName: string` | Join the room and squad identified by the invite code. Reconnection is added by #96 (2.3). |
| `start_match` | None beyond the common fields | Ask to start immediately. Returns non-fatal `INVALID_ACTION` outside the lobby, for a non-host, or while a member is unready. |
| `client_ready` | `ready: boolean` | Assets are ready, or the player has withdrawn readiness. |
| `input` | `seq: integer >= 1`, `move: "none" \| "up" \| "down" \| "left" \| "right"`, `placeBomb: boolean` | Current held movement direction and one bomb key press; `placeBomb` is `false` for the walking skeleton. |

`requestId` starts at 1; clients use a fresh value for each create/join attempt, including retries. The server validates only that it is a positive safe integer, not uniqueness or monotonicity; it is a correlation value, not an idempotency key. For a recognized create/join request with a valid `requestId`, echo it in `joined` or `error`, including errors in other fields. Omit `error.requestId` if it is missing/invalid or the message is not a recognized create/join request. `seq` starts at 1 on each connection and increases for every input; no wraparound. Track the highest accepted sequence and ignore repeated or older inputs. WebSocket delivers messages in order, so fold each newly accepted input immediately into one pending `{move, placeBomb, lastSeq}` per connection: replace `move`, OR `placeBomb` with its pending value (initially `false`), and set `lastSeq` to the accepted `seq`. This uses constant memory without a per-tick input queue. At each 50 ms tick, consume the pending state, apply movement once using its final direction, and set that client's `snapshot.ackSeq` to `lastSeq`. Clear the pending state after consumption; retain `ackSeq` until newer input is processed, and hold the movement direction until newer input or the movement timeout. A bomb request is consumed once and never held across ticks; v0 clients still send `placeBomb: false`. With no pending input, continue the held direction and retain `ackSeq`. A blocked move is still processed and acknowledged. At a tick, a non-`"none"` resulting movement direction sets `facing` even when a wall or map boundary blocks displacement; `move: "none"` retains the previous facing. Snapshots carry the authoritative facing. Missing sequences need no wait. `ackSeq: 0` means no input has been processed yet. This lets the scripted client time input confirmation using its own monotonic clock.

Before `match_start`, the server ignores structurally valid `input` without folding it into pending state, updating its sequence tracking or refreshing the hold timeout. On receiving `match_start`, the client sends its current held direction with a fresh `seq` and `placeBomb: false` (use `move: "none"` if unfocused).

Send movement changes and key releases (`move: "none"`). On browser focus loss or a hidden tab, clear the locally held keys and send `move: "none"`, `placeBomb: false` with a fresh `seq`. Do not resume stale held keys on focus return. While a direction is held, resend it at least once per second with a fresh increasing `seq` and `placeBomb: false`; the server clears it if no newly accepted input arrives for two seconds (duplicates and stale sequences do not refresh this timeout). Send `placeBomb: true` once per Space press, not once per held frame. Cardinal movement only; the client chooses one direction when several keys are held. The server holds the last direction until a newer input or the timeout. The server determines how fast a held direction moves a player. Movement speed requires agreement before implementation; 20 Hz is the snapshot frequency, not one tile per tick.

## Server → client

| `type` | Required fields | Meaning |
|---|---|---|
| `joined` | `requestId: integer >= 1`, `roomId: string`, `inviteCode: string`, `inviteUrl: string`, `playerId: integer >= 1`, `squadId: integer >= 1`, `tickRateHz: integer >= 1` | Confirms identity and gives the shareable room/squad URL. |
| `lobby_state` | `roomId: string`, `phase: "lobby"`, `seatCount: integer >= 0`, `maxSeats: integer >= 1`, `countdownSeconds: integer >= 0 or null`, `hostPlayerId: integer >= 1`, `squadId: integer >= 1`, `squadMembers: {playerId: integer >= 1, displayName: string, ready: boolean}[]` | Replaces the visible lobby state whenever it changes. |
| `match_start` | `matchId: string`, `tick: integer >= 0`, `map: {width: integer >= 1, height: integer >= 1, tiles: string}`, `roster: {playerId: integer >= 1, squadId: integer >= 1, displayName: string}[]` | Static map and names/squads. Match configuration fields are added by the gameplay issues. |
| `snapshot` | `matchId: string`, `tick: integer >= 0`, `ackSeq: integer >= 0`, `elapsedMs: integer >= 0`, `players: Player[]` | Full current player state, sent to each client. The static grid comes from `match_start`. |
| `error` | `code: string`, `message: string`, `fatal: boolean`, optional `requestId: integer >= 1` | Validation or action error. `requestId` links a failed create/join. Clients branch on `code`, not text. |

`tickRateHz` is `20` and `maxSeats` is `99` in v0; clients read these values from the messages instead of hardcoding them. `seatCount` is the room-wide occupied seat count during the lobby. The full roster first appears in `match_start`. `lobby_state.squadId` and `squadMembers` describe only the recipient’s squad; send updates to that squad when its members or the room-wide seat count change.

`map.tiles` is a row-major ASCII string of exactly `width * height` characters: `.` means floor, `#` means solid wall and `+` means breakable wall. No other characters are valid. Tile `(x, y)` is the character at index `y * width + x`. Both wall kinds block movement in v0. `Player` is `{playerId: integer >= 1, squadId: integer >= 1, x: integer >= 0, y: integer >= 0, facing: "up" | "down" | "left" | "right"}` with `x < map.width` and `y < map.height`. `roster` maps IDs to names and squads. Neither IDs, roster ordering nor `lobby_state` may identify bots to players.

Each snapshot's `players` array contains every player and replaces the previous array. On `match_start` for a new `matchId`, reset the last accepted snapshot tick to `-1`. Compare incoming ticks only against the previous accepted `snapshot.tick`, never against `match_start.tick`, so the initial tick-0 snapshot is accepted. Ignore snapshots for other match IDs and snapshots whose tick is not newer. Tick gaps are allowed for slow clients; each v0 snapshot replaces the full player state. `elapsedMs` is simulation time derived from `floor(tick * 1000 / tickRateHz)` (50 ms per tick in v0), not wall-clock time. Combat and collapse issues will extend `Player` and the snapshot with their dynamic state. Dynamic tile updates, client acknowledgements and full-map recovery are defined by #113; v0 does not add those messages or require full tile state in every snapshot.

The later gameplay issues (#99, #101, #107 and #111) define any match-frozen `config` fields before using them. The walking skeleton does not send `config`.

For `error.code`, the initial shared values are `INVALID_MESSAGE`, `UNSUPPORTED_VERSION`, `INVALID_NAME`, `ROOM_NOT_FOUND`, `ROOM_FULL`, `SQUAD_FULL`, `MATCH_ALREADY_STARTED`, `INVALID_ACTION` and `INTERNAL_ERROR`. Clients treat `SQUAD_FULL` and `ROOM_FULL` identically as a retryable capacity error. A valid code for a running match returns `MATCH_ALREADY_STARTED` regardless of squad occupancy. A valid code for a lobby with all three squad seats occupied returns `SQUAD_FULL`. The server may add codes later; an unknown code displays a generic failure message and still obeys `fatal`.

`INVALID_MESSAGE`, `INVALID_NAME`, `ROOM_NOT_FOUND`, `ROOM_FULL`, `SQUAD_FULL`, `MATCH_ALREADY_STARTED` and `INVALID_ACTION` are non-fatal (`fatal: false`); keep the connection open so the user can retry. After field validation, wrong-phase actions return `INVALID_ACTION`: this includes `client_ready` before joining or after match start, and `create_room`/`join_room` on a connection that already has a seat. The exception is valid pre-match `input`, which is ignored as specified above. `UNSUPPORTED_VERSION` and `INTERNAL_ERROR` are fatal (`fatal: true`): send the error, then close the WebSocket. A client receiving a fatal error stops automatic reconnection for that connection, including reconnect logic introduced by #96; restarting requires explicit user action (and a compatible build for `UNSUPPORTED_VERSION`).

## Validation

Validate incoming client messages in this order, without coercion (transport/resource limits below apply first):

1. Require a text message containing valid JSON with a top-level object. Binary application messages, invalid JSON and non-object values (`[]`, `null`, numbers) return non-fatal `INVALID_MESSAGE`. WebSocket control frames are handled by the transport, not this validator. Invalid UTF-8 is a transport failure: close with code `1007`, without requiring a JSON error, as specified by [RFC 6455](https://www.rfc-editor.org/rfc/rfc6455#section-8.1).
2. Require `v` to be a non-negative safe integer. Missing `v`, `"0"`, fractions, booleans, negative or out-of-range values return non-fatal `INVALID_MESSAGE`. A valid integer `v` other than `0` returns fatal `UNSUPPORTED_VERSION` before checking `type` or message-specific fields; the error itself uses `v: 0`.
3. Require a known string `type`, all its required fields and their declared types/bounds. Missing or wrongly typed fields (including non-string `displayName`/`inviteCode`) return non-fatal `INVALID_MESSAGE`. All integer fields require safe integer values; fractions, out-of-range values and numeric strings are invalid.
4. Validate string contents as below, then phase and room/squad availability. Valid pre-match `input` is ignored only after the structural checks; malformed input still receives `INVALID_MESSAGE`.

Trim surrounding whitespace from `displayName`, then require 1–24 Unicode code points and no control characters (U+0000–U+001F or U+007F–U+009F). For Node.js, count code points with `Array.from(displayName).length`, not UTF-16 string `.length`. Invalid string contents return `INVALID_NAME`; broadcast the normalized name. Trim surrounding whitespace from `inviteCode`, uppercase ASCII letters, then require exactly six ASCII letters or digits (`[A-Z0-9]{6}`); malformed or unknown codes return `ROOM_NOT_FOUND`. The server generates and returns codes in that canonical form.

For #103, Godot’s `JSON.parse_string()` represents JSON numbers as floats. After checking numeric fields are integral and within bounds, cast IDs, coordinates and counters with `int()`, especially before using `playerId` as a `Dictionary` key. Do not reject valid JSON numbers merely because Godot decoded them as floats.

The server must bound inbound message bytes and sustained per-connection message rate, including invalid messages and failed joins. Rate limiting must allow bursts caused by buffered TCP delivery after a short network stall (for example, use a token bucket with a burst allowance); receiving multiple inputs in one tick is not itself a violation. Close oversized messages with WebSocket code `1009` and sustained rate-limit violations with `1008`; no JSON error is required. Concrete limits belong to the server implementation and must accommodate ordinary key changes, held-input heartbeats and short network stalls.

Godot's [default WebSocket receive buffer](https://docs.godotengine.org/en/stable/classes/class_websocketpeer.html#class-websocketpeer-property-inbound-buffer-size) is 65,535 bytes. The 99-seat test arena sends roughly 8 KiB per snapshot at 20 Hz. The Godot client sets a 512 KiB inbound buffer before connecting to accommodate queued messages. Remeasure `match_start` and snapshots when the map or player state grows, and verify delivery in the Web export.

Do not put internal errors, IP addresses or reconnect tokens into messages or logs shown to users.

The v0 walking skeleton uses one match per connection; connection reuse across matches and its sequence reset rules belong to #147. Reconnection behaviour belongs to #96 (2.3). A fresh join after the match begins returns `MATCH_ALREADY_STARTED`.

## Original walking-skeleton example (before #99)

This historical example predates `inviteUrl`, `countdownSeconds` and 99-seat filling. The messages show one room, two players and a three-tile test map. The server sends `joined` to each client, and `lobby_state`/`match_start`/`snapshot` to both; one recipient is shown for those repeated messages. For illustration, the example server allows one tile step in the first 50 ms tick; actual movement speed is a separate game setting.

Client A creates a room; client B joins the returned invite code:

```json
{"v":0,"type":"create_room","requestId":1,"displayName":"Boni"}
```

```json
{"v":0,"type":"joined","requestId":1,"roomId":"room-7","inviteCode":"AB12CD","playerId":12,"squadId":4,"tickRateHz":20}
```

```json
{"v":0,"type":"join_room","requestId":1,"inviteCode":"AB12CD","displayName":"Harry"}
```

```json
{"v":0,"type":"joined","requestId":1,"roomId":"room-7","inviteCode":"AB12CD","playerId":13,"squadId":4,"tickRateHz":20}
```

```json
{"v":0,"type":"lobby_state","roomId":"room-7","phase":"lobby","seatCount":2,"maxSeats":99,"squadId":4,"squadMembers":[{"playerId":12,"displayName":"Boni","ready":false},{"playerId":13,"displayName":"Harry","ready":false}]}
```

Each client sends `{"v":0,"type":"client_ready","ready":true}`. Intermediate readiness updates use `lobby_state` (omitted here). On the final ready input, this example server starts immediately and skips the final ready-state `lobby_state`:

```json
{"v":0,"type":"match_start","matchId":"match-1","tick":0,"map":{"width":3,"height":1,"tiles":"..."},"roster":[{"playerId":12,"squadId":4,"displayName":"Boni"},{"playerId":13,"squadId":4,"displayName":"Harry"}]}
```

Immediately after `match_start`, the server sends the initial snapshot:

```json
{"v":0,"type":"snapshot","matchId":"match-1","tick":0,"ackSeq":0,"elapsedMs":0,"players":[{"playerId":12,"squadId":4,"x":0,"y":0,"facing":"right"},{"playerId":13,"squadId":4,"x":2,"y":0,"facing":"left"}]}
```

Client A is holding Right when `match_start` arrives and sends its current held state:

```json
{"v":0,"type":"input","seq":1,"move":"right","placeBomb":false}
```

The next snapshot to A shows the server-processed move and acknowledges its input:

```json
{"v":0,"type":"snapshot","matchId":"match-1","tick":1,"ackSeq":1,"elapsedMs":50,"players":[{"playerId":12,"squadId":4,"x":1,"y":0,"facing":"right"},{"playerId":13,"squadId":4,"x":2,"y":0,"facing":"left"}]}
```

## Error examples

On a separate, not-yet-joined connection after an earlier failed attempt, a structurally valid join with `requestId: 2` and an unknown invite code receives this error; the connection stays open for a retry with a fresh request ID:

```json
{"v":0,"type":"error","code":"ROOM_NOT_FOUND","message":"Room not found.","fatal":false,"requestId":2}
```

A message with `v: 1` and an unknown `type` receives this v0 error before type validation, then the server closes the connection. The client stops automatic reconnection:

```json
{"v":0,"type":"error","code":"UNSUPPORTED_VERSION","message":"Supported protocol version is 0.","fatal":true}
```
