# Client–server message format (JSON v0)

Issue: #71 · owner: Boni

## Scope

This is the small JSON contract for the 12/2 (Day 3) walking skeleton: two browsers join one room, start a match and move on a server-owned grid. The Godot client, Node.js server and scripted client use the same field names. Combat, ghosts, bot filling and results add messages and fields in their own issues; they are not part of this v0 contract. Binary framing belongs to #113 (8.1).

Each WebSocket text frame contains one UTF-8 JSON object with `v: 0` and a `type` string. The server is authoritative: clients send keys, never coordinates, HP or outcomes. `roomId` and `matchId` are opaque, non-empty strings. `playerId` and `squadId` are positive integers. All integer fields must be within JavaScript’s safe integer range (at most `9007199254740991`); field-specific bounds are listed below. Coordinates are integer tiles, `(0, 0)` at top left, with `x` right and `y` down. Durations end in `Ms`. The server ticks and sends full snapshots at 20 Hz. Both sides ignore unknown object fields. The server rejects unknown client message types with non-fatal `INVALID_MESSAGE`; the client ignores unknown server message types for forward compatibility. Unsupported versions are fatal: the server sends `UNSUPPORTED_VERSION` and closes, while a client receiving an unsupported version stops processing and closes without automatic reconnection.

The deployed connection uses secure WebSocket (`wss`) on port 443, as required by #91 (1.3). Harry's deployment work decides the exact WebSocket URL and reverse-proxy path; the client must use that agreed URL. `/dev` and `/play` from #92 (1.4) are web-build locations, not protocol endpoints. Client networking code belongs in `client/network/` according to the merged #90 (1.2) layout.

The server sends a WebSocket control-frame ping every 30 seconds in both lobby and match phases. If the previous ping has no pong by the next interval, close the connection. In the lobby, release its seat and broadcast the updated `lobby_state` to remaining squad members; in a match, clear its held movement as specified below. WebSocket implementations handle pong replies; these are not JSON messages.

## Order of messages

```text
WebSocket connect
  client: create_room OR join_room
  server: joined, lobby_state
  client: client_ready (automatically once joined and assets are loaded)
  server: match_start, snapshot (tick 0, spawn positions)
  client: input (current held state, then on key change / heartbeat)
  server: snapshot (20 Hz; includes all players and last processed input sequence)
```

For the walking skeleton, the server can start when two connected clients are ready. Production countdown and bot-fill rules belong to #99 (3.1). For this skeleton, send `client_ready` with `ready: true` automatically after joining and loading the required assets; no temporary Ready button is required. The production lobby UI belongs to #100. In v0, one room contains one squad; #99 will define multi-squad matchmaking or single-squad plus bot filling. Send `match_start` with `tick: 0`, immediately followed by an initial `snapshot` with `tick: 0`, `elapsedMs: 0`, `ackSeq: 0` and every player’s spawn position, before processing gameplay input. Clients keep its static map for the match. Later gameplay features must keep snapshots sufficient to rebuild the *dynamic* state without replaying past events.

## Client → server

| `type` | Required fields | Meaning |
|---|---|---|
| `create_room` | `requestId: integer >= 1`, `displayName: string` | Create a room and its first squad. |
| `join_room` | `requestId: integer >= 1`, `inviteCode: string`, `displayName: string` | Join the room and squad identified by the invite code. Reconnection is added by #96 (2.3). |
| `client_ready` | `ready: boolean` | Assets are ready, or the player has withdrawn readiness. |
| `input` | `seq: integer >= 1`, `move: "none" \| "up" \| "down" \| "left" \| "right"`, `placeBomb: boolean` | Current held movement direction and one bomb key press; `placeBomb` is `false` for the walking skeleton. |

`requestId` starts at 1 and is unique within a connection. A failed create or join echoes it in `error`. `seq` starts at 1 on each connection and increases for every input; no wraparound. The server ignores repeated or older sequences. At each 50 ms tick, it processes queued accepted inputs in ascending `seq` order: use the last `move` value, combine `placeBomb` with logical OR (true if any input in that tick has true), and put the highest processed `seq` in that client’s `snapshot.ackSeq`. Apply movement once using the resulting held direction, not once per queued message. A bomb request is consumed once in that tick and is never held across ticks; v0 clients still send `placeBomb: false`. If no new input is processed, retain the previous `ackSeq`. A blocked move is still processed and acknowledged. Missing sequences need no wait. `ackSeq: 0` means no input has been processed yet. This lets the scripted client time input confirmation using its own monotonic clock.

Before `match_start`, the server ignores `input` without queuing it, updating its sequence tracking or refreshing the hold timeout. On receiving `match_start`, the client sends its current held direction with a fresh `seq` and `placeBomb: false` (use `move: "none"` if unfocused).

Send movement changes and key releases (`move: "none"`). On browser focus loss or a hidden tab, clear the locally held keys and send `move: "none"`, `placeBomb: false` with a fresh `seq`. Do not resume stale held keys on focus return. While a direction is held, resend it at least once per second; the server clears it if no newly accepted input arrives for two seconds (duplicates and stale sequences do not refresh this timeout) or the connection closes. Send `placeBomb: true` once per Space press, not once per held frame. Cardinal movement only; the client chooses one direction when several keys are held. The server holds the last direction until a newer input or the timeout. The server determines how fast a held direction moves a player. Movement speed requires agreement before implementation; 20 Hz is the snapshot frequency, not one tile per tick.

## Server → client

| `type` | Required fields | Meaning |
|---|---|---|
| `joined` | `requestId: integer >= 1`, `roomId: string`, `inviteCode: string`, `playerId: integer >= 1`, `squadId: integer >= 1`, `tickRateHz: integer >= 1` | Confirms identity and the room/squad link. Reconnect tokens are added by #96. |
| `lobby_state` | `roomId: string`, `phase: "lobby"`, `seatCount: integer >= 0`, `maxSeats: integer >= 1`, `squadId: integer >= 1`, `squadMembers: {playerId: integer >= 1, displayName: string, ready: boolean}[]` | Replaces the visible lobby state whenever it changes. Countdown fields are added by #99. |
| `match_start` | `matchId: string`, `tick: integer >= 0`, `map: {width: integer >= 1, height: integer >= 1, tiles: TileKind[]}`, `roster: {playerId: integer >= 1, squadId: integer >= 1, displayName: string}[]` | Static map and names/squads. Match configuration fields are added by the gameplay issues. |
| `snapshot` | `matchId: string`, `tick: integer >= 0`, `ackSeq: integer >= 0`, `elapsedMs: integer >= 0`, `players: Player[]` | Full current player state, sent to each client. The static grid comes from `match_start`. |
| `error` | `code: string`, `message: string`, `fatal: boolean`, optional `requestId: integer >= 1` | Validation or action error. `requestId` links a failed create/join. Clients branch on `code`, not text. |

`tickRateHz` is `20` and `maxSeats` is `99` in v0; clients read these values from the messages instead of hardcoding them. `seatCount` is room-wide and cannot exceed `maxSeats`. `lobby_state.squadId` and `squadMembers` describe only the recipient’s squad; send updates to that squad when its members or the room-wide seat count change.

`TileKind` is `"floor" | "solid_wall" | "breakable_wall"`. `map.tiles` is a flat row-major array of exactly `width * height` entries; tile `(x, y)` is at index `y * width + x`. Both wall kinds block movement in v0. `Player` is `{playerId: integer >= 1, squadId: integer >= 1, x: integer >= 0, y: integer >= 0, facing: "up" | "down" | "left" | "right"}` with `x < map.width` and `y < map.height`. `roster` maps IDs to names and squads. Neither IDs, roster ordering nor `lobby_state` may identify bots to players.

Each snapshot's `players` array contains every player and replaces the previous array. On `match_start` for a new `matchId`, reset the last accepted snapshot tick to `-1`. Compare incoming ticks only against the previous accepted `snapshot.tick`, never against `match_start.tick`, so the initial tick-0 snapshot is accepted. Ignore snapshots for other match IDs and snapshots whose tick is not newer. Tick gaps are allowed for slow clients; a full snapshot replaces dynamic state without replaying skipped ticks. `elapsedMs` is simulation time derived from `tick * 1000 / tickRateHz` (50 ms per tick in v0), not wall-clock time. Combat and collapse issues will extend `Player` and the snapshot with their dynamic state. If tiles can change, that work must specify a complete tile-override list for each snapshot: the client applies it over the initial map, replacing the previous override list rather than accumulating changes.

The later gameplay issues (#99, #101, #107 and #111) define any match-frozen `config` fields before using them. The walking skeleton does not send `config`.

For `error.code`, the initial shared values are `INVALID_MESSAGE`, `UNSUPPORTED_VERSION`, `INVALID_NAME`, `ROOM_NOT_FOUND`, `ROOM_FULL`, `SQUAD_FULL`, `MATCH_ALREADY_STARTED`, `INVALID_ACTION` and `INTERNAL_ERROR`. The server may add codes later; an unknown code displays a generic failure message and still obeys `fatal`.

`INVALID_MESSAGE`, `INVALID_NAME`, `ROOM_NOT_FOUND`, `ROOM_FULL`, `SQUAD_FULL`, `MATCH_ALREADY_STARTED` and `INVALID_ACTION` are non-fatal (`fatal: false`); keep the connection open so the user can retry. Wrong-phase actions return `INVALID_ACTION`, except pre-match `input`, which is ignored as specified above. `UNSUPPORTED_VERSION` and `INTERNAL_ERROR` are fatal (`fatal: true`): send the error, then close the WebSocket. A client receiving a fatal error stops automatic reconnection for that connection, including reconnect logic introduced by #96; restarting requires explicit user action (and a compatible build for `UNSUPPORTED_VERSION`).

## Validation

Validate client message types, required fields and numeric types without coercion. The server requires safe integer values for integer fields and rejects fractions, out-of-range values and numeric strings with `INVALID_MESSAGE`.

Trim surrounding whitespace from `displayName`, then require 1–24 Unicode code points and no control characters (U+0000–U+001F or U+007F–U+009F). Invalid names return `INVALID_NAME`; broadcast the normalized name. Trim surrounding whitespace from `inviteCode`, uppercase ASCII letters, then require exactly six ASCII letters or digits (`[A-Z0-9]{6}`); malformed or unknown codes return `ROOM_NOT_FOUND`. The server generates and returns codes in that canonical form.

For #103, Godot’s `JSON.parse_string()` represents JSON numbers as floats. After checking numeric fields are integral and within bounds, cast IDs, coordinates and counters with `int()`, especially before using `playerId` as a `Dictionary` key. Do not reject valid JSON numbers merely because Godot decoded them as floats.

Limit inbound message size; the exact byte limit is a server decision. A bad protocol version is fatal. An invalid gameplay action is non-fatal. Do not put internal errors, IP addresses or reconnect tokens into messages or logs shown to users.

Reconnection behaviour belongs to #96 (2.3). A fresh join after the match begins returns `MATCH_ALREADY_STARTED`.

## Walking-skeleton example

Messages below show one room, two players and a three-tile test map. The server sends `joined` to each client, and `lobby_state`/`match_start`/`snapshot` to both; one recipient is shown for those repeated messages. For illustration, the example server allows one tile step in the first 50 ms tick; actual movement speed is a separate game setting.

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

Each client sends `{"v":0,"type":"client_ready","ready":true}`. The server then sends:

```json
{"v":0,"type":"match_start","matchId":"match-1","tick":0,"map":{"width":3,"height":1,"tiles":["floor","floor","floor"]},"roster":[{"playerId":12,"squadId":4,"displayName":"Boni"},{"playerId":13,"squadId":4,"displayName":"Harry"}]}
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
