# Client–server message format (JSON v0)

Status: proposed for team review · 2026-11-30  
Issue: #71 · owner: Boni · suggested reviewer: Harry

## Scope

This is the small JSON contract for the 12/2 (Day 3) walking skeleton: two browsers join one room, start a match and move on a server-owned grid. The Godot client, Node.js server and scripted client use the same field names. Combat, ghosts, bot filling and results add messages and fields in their own issues; they are not part of this v0 contract. Binary framing belongs to #113 (8.1).

Each WebSocket text frame contains one UTF-8 JSON object with `v: 0` and a `type` string. The server is authoritative: clients send keys, never coordinates, HP or outcomes. IDs and ticks are non-negative integers; `playerId` and `bombId` are positive. Coordinates are integer tiles, `(0, 0)` at top left, with `x` right and `y` down. Durations end in `Ms`. The server ticks and sends full snapshots at 20 Hz. Ignore unknown object fields for forward compatibility; reject unknown message types or versions.

The deployed connection uses secure WebSocket (`wss`) on port 443, as required by #91 (1.3). Harry's deployment work decides the exact WebSocket URL and reverse-proxy path; the client must use that agreed URL. `/dev` and `/play` from #92 (1.4) are web-build locations, not protocol endpoints. Client networking code belongs in `client/network/` according to the merged #90 (1.2) layout.

## Order of messages

```text
WebSocket connect
  client: create_room OR join_room
  server: joined, lobby_state
  client: client_ready
  server: match_start
  client: input (on key change / bomb press)
  server: snapshot (20 Hz; includes all players and last processed input sequence)
```

For the walking skeleton, the server can start when two connected clients are ready. Production countdown and bot-fill rules belong to #99 (3.1). Send `match_start` before the first snapshot. Clients keep its static map for the match. Later gameplay features must keep snapshots sufficient to rebuild the *dynamic* state without replaying past events.

## Client → server

| `type` | Required fields | Meaning |
|---|---|---|
| `create_room` | `requestId: number`, `displayName: string` | Create a room and its first squad. |
| `join_room` | `requestId: number`, `inviteCode: string`, `displayName: string` | Join the room and squad identified by the invite code. Reconnection is added by #96 (2.3). |
| `client_ready` | `ready: boolean` | Assets are ready, or the player has withdrawn readiness. |
| `input` | `seq: number`, `move: "none" \| "up" \| "down" \| "left" \| "right"`, `placeBomb: boolean` | Current held movement direction and one bomb key press; `placeBomb` is `false` for the walking skeleton. |

`requestId` starts at 1 and is unique within a connection. A failed create or join echoes it in `error`. `seq` starts at 1 on each connection and increases for every input; no wraparound. The server ignores repeated or older sequences. It processes accepted input at the next tick and puts the latest processed sequence in that client's `snapshot.ackSeq`. A blocked move is still processed and acknowledged. Missing sequences need no wait. `ackSeq: 0` means no input has been processed yet. This lets the scripted client time input confirmation using its own monotonic clock.

Send movement changes and key releases (`move: "none"`). Also send `move: "none"` when the browser loses focus. While a direction is held, resend it at least once per second; the server clears it if no valid input arrives for two seconds or the connection closes. Send `placeBomb: true` once per Space press, not once per held frame. Cardinal movement only; the client chooses one direction when several keys are held. The server holds the last direction until a newer input or the timeout. The server determines how fast a held direction moves a player. Movement speed requires agreement before implementation; 20 Hz is the snapshot frequency, not one tile per tick.

## Server → client

| `type` | Required fields | Meaning |
|---|---|---|
| `joined` | `requestId: number`, `roomId: string`, `inviteCode: string`, `playerId: number`, `squadId: number`, `tickRateHz: 20` | Confirms identity and the room/squad link. Reconnect tokens are added by #96. |
| `lobby_state` | `roomId: string`, `phase: "lobby"`, `seatCount: number`, `maxSeats: 99`, `squadId: number`, `squadMembers: {playerId: number, displayName: string, ready: boolean}[]` | Replaces the visible lobby state whenever it changes. Countdown fields are added by #99. |
| `match_start` | `matchId: string`, `tick: number`, `map: {width: number, height: number, tiles: Tile[]}`, `roster: {playerId: number, squadId: number, displayName: string}[]` | Static map and names/squads. Match configuration fields are added by the gameplay issues. |
| `snapshot` | `matchId: string`, `tick: number`, `ackSeq: number`, `elapsedMs: number`, `players: Player[]` | Full current player state, sent to each client. The static grid comes from `match_start`. |
| `error` | `code: string`, `message: string`, `fatal: boolean`, optional `requestId: number` | Validation or action error. `requestId` links a failed create/join. Clients branch on `code`, not text. |

`Tile` is `{x: number, y: number, kind: "floor" | "solid_wall" | "breakable_wall"}`. Both wall kinds block movement in v0. `Player` is `{playerId: number, squadId: number, x: number, y: number, facing: "up" | "down" | "left" | "right"}`. `map.tiles` covers every coordinate once. `roster` maps IDs to names and squads. Neither `roster` nor `lobby_state` identifies bots to players.

Each snapshot's `players` array contains every player and replaces the previous array. A new `matchId` resets the snapshot tick comparison; within one match, ignore snapshots whose tick is not newer. Combat and collapse issues will extend `Player` and the snapshot with their dynamic state. If tiles can change, that work must specify a complete tile-override list for each snapshot: the client applies it over the initial map, replacing the previous override list rather than accumulating changes.

The later gameplay issues (#99, #101, #107 and #111) define any match-frozen `config` fields before using them. The walking skeleton does not send `config`.

For `error.code`, the initial shared values are `INVALID_MESSAGE`, `UNSUPPORTED_VERSION`, `INVALID_NAME`, `ROOM_NOT_FOUND`, `ROOM_FULL`, `SQUAD_FULL`, `MATCH_ALREADY_STARTED`, `INVALID_ACTION` and `INTERNAL_ERROR`. The server may add codes later; an unknown code displays a generic failure message.

## Validation

Validate client message types, required fields and numeric types without coercion. Limit inbound message size; the exact byte limit is a server decision. A bad protocol version is fatal. An invalid gameplay action is non-fatal. Do not put internal errors, IP addresses or reconnect tokens into messages or logs shown to users.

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
{"v":0,"type":"match_start","matchId":"match-1","tick":0,"map":{"width":3,"height":1,"tiles":[{"x":0,"y":0,"kind":"floor"},{"x":1,"y":0,"kind":"floor"},{"x":2,"y":0,"kind":"floor"}]},"roster":[{"playerId":12,"squadId":4,"displayName":"Boni"},{"playerId":13,"squadId":4,"displayName":"Harry"}]}
```

Client A presses Right:

```json
{"v":0,"type":"input","seq":1,"move":"right","placeBomb":false}
```

The next snapshot to A shows the server-processed move and acknowledges its input:

```json
{"v":0,"type":"snapshot","matchId":"match-1","tick":1,"ackSeq":1,"elapsedMs":50,"players":[{"playerId":12,"squadId":4,"x":1,"y":0,"facing":"right"},{"playerId":13,"squadId":4,"x":2,"y":0,"facing":"left"}]}
```
