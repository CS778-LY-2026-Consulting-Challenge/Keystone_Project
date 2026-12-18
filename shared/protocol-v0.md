# Client–server message format (JSON v0)

Issue: #71 · owner: Boni

## Scope

This JSON contract covers room admission, invite squads, bot filling, movement and bomb combat on a server-owned grid. The Godot client, Node.js server and scripted client use the same field names. Bot behavior, ghosts and results add to the contract in their own issues. Binary framing belongs to #113 (8.1).

Each WebSocket text message contains one UTF-8 JSON object with `v: 0` and a `type` string. The server is authoritative: clients send keys, never coordinates, HP or outcomes. `roomId` and `matchId` are opaque, non-empty strings. `playerId` and `squadId` are positive integers. All integer fields must be within JavaScript’s safe integer range (at most `9007199254740991`); field-specific bounds are listed below. Coordinates are integer tiles, `(0, 0)` at top left, with `x` right and `y` down. [Free movement](#free-movement-360) adds fixed-point positions. Durations end in `Ms`. The server ticks and sends full snapshots at 20 Hz. Both sides ignore unknown object fields. The server rejects unknown client message types with non-fatal `INVALID_MESSAGE`; the client ignores unknown server message types for forward compatibility. Well-formed but unsupported versions are fatal (see validation order below): the server sends `UNSUPPORTED_VERSION` and closes, while a client receiving an unsupported version stops processing and closes without automatic reconnection.

The deployed WebSocket URL is `wss://cs778.gaoharry.com/ws` (#91). The client reads this URL from configuration; local development can use `ws://localhost:3000/ws`. `/dev` and `/play` from #92 are web-build locations, not protocol endpoints. Client networking code belongs in `client/network/` (#90).

The server sends a WebSocket control-frame ping every 30 seconds on every established connection, including before room admission, in the lobby and during a match. If the previous ping has no pong by the next interval, close the connection. On any connection closure (normal close, transport failure or timeout), discard pending input state and clear held movement. In the lobby, release its seat and broadcast the updated `lobby_state` to the remaining room members. WebSocket implementations handle pong replies; these are not JSON messages. A connection has at most one room seat. Before joining it has no seat to release; the server must also enforce a finite admission deadline for connections that never successfully create or join a room (the deployment chooses the timeout), closing with code `1008` when it expires. The client does not reconnect automatically after close codes `1007`, `1008` or `1009`; restarting requires explicit user action, even if no JSON error was received. When an outgoing send buffer overflows (overloaded connection / slow receiver, #445), the server closes with code `4002` instead of `1008`, and the client automatically reconnects (rejoining a lobby or resuming a binary match with `resume_match`).

## Order of messages

```text
WebSocket connect
  client: create_room OR join_room OR join_playtest OR find_match
  (if find_match) server: queue_status (updates while waiting; client may send cancel_matchmaking)
  server: joined, lobby_state
  client: client_ready (automatically once joined and assets are loaded)
  server: lobby_state (membership, readiness and countdown updates)
  server: match_start, snapshot (tick 0, spawn positions)
  (start countdown, if every human client asked for it: tick 0 holds, no snapshots)
  client: input (current held state, then on key change / heartbeat)
  server: snapshot (20 Hz; includes all players and last processed input sequence)
```

### Invite squads and match start (#99)

- Each `create_room` creates a room for up to 99 connected people, the room capacity (`maxSeats`). The room has a fixed list of squads of three, enough for its capacity (33 for 99 people). People who join are placed in the order they arrive: each joiner takes the first squad in the list with a free seat, so a seat freed in the lobby goes to the next joiner. In the lobby, a player can send `switch_squad` to move to any squad with a free seat, including an empty one. When the connection drops in the lobby, the client rejoins with `join_room` and the `squadId` from its latest `joined` or `lobby_state`, so the player gets their squad back while it still has a free seat. Older servers ignore `squadId` and seat the player in the first squad with a free seat. Every squad with players plays in the same match; empty squads are dropped. Each `joined` reply includes the same absolute `inviteUrl` for that room. The URL contains the six-character `inviteCode` in its `invite` query parameter. The web client builds the shareable link from its current page, replaces the `invite` query parameter with this code and removes the fragment. Native clients use the server URL. The browser pre-fills the code and sends it with the player's chosen name in `join_room`.
- When the room is full and everyone in it is ready, the server starts a 10-second countdown. A departure or a readiness withdrawal cancels it. When the room is full of ready players again, a full countdown starts.
- The creator is the host. If the host leaves the lobby, the earliest remaining member becomes host. The host can send `start_match` to start immediately once everyone in the room is ready, however many players there are. A new arrival, departure or readiness withdrawal before the start tick cancels the request. If the host is still in the lobby, they receive a non-fatal `INVALID_ACTION` before the updated lobby state and can retry when everyone is ready; if the host left, the new host can start once ready.
- The server reports `countdownMs: null` when the lobby is waiting and otherwise the remaining whole milliseconds rounded up. Clients round up to seconds for display. The server sends an update when the displayed second changes and sends `countdownMs: 0` before each match, including a manual start. At start, it completes every squad in the room with bots and adds squads of three until the match has 99 players (or fewer when bot filling is switched off or capped through the [admin API](../server/ADMIN.md#post-adminapiconfig)). The server randomly assigns 5 to 10 bots (capped to the bot count) to the advanced tier and randomly splits the remaining bots between the beginner and regular tiers. Either of those two tiers can be empty. For playtests, the [admin API](../server/ADMIN.md#bot-controls-285) can set the share of each tier for the next match instead, or change tiers during a match. Difficulty stays internal to the server. See [bot behavior](../server/README.md#bot-difficulty).
- Send `match_start` with `tick: 0`, then an initial `snapshot` with `tick: 0`, `elapsedMs: 0`, `ackSeq: 0` and every player's spawn position. For clients with ghost controls, a `ghost_state` message precedes that snapshot. Humans and bots draw distinct floor tiles, grouped by squad on [zoned maps](#locked-zones-388). Clients keep the initial map for the match. In a room where every human client asked for it, the match then holds tick 0 for a [start countdown](#start-countdown) before tick 1.

### Optional playtest samples (#415)

`match_start.clientSamples: true` enables reporting for this match. Absent or false disables it. Clients may ignore this flag. All three JSON messages use `v: 0` and the current `matchId`. The WebSocket heartbeat remains independent.

1. A visible Godot client sends `sample_ping` about every five seconds while playing. Its `sentMs` is a positive safe integer from the client's monotonic clock. After a hidden tab becomes visible, the client waits 2.1 seconds before resuming FPS sampling and playtest pings so the hidden interval cannot skew the reported FPS.
2. The server replies with `sample_pong`, echoing `sentMs`. The client ignores stale replies. A pong does not reset the snapshot stall timer.
3. The client sends `client_sample` with integer round-trip `pingMs` (0–60000), integer `fps` (0–1000), screen `width` and `height` (each 1–32768 pixels, CSS pixels on web), and `browser` (`chrome`, `edge`, `firefox`, `safari`, `opera`, `other` or `native`). Browser classification happens locally.

The report may also include integer counters for the visible interval since the previous report or match start. `minFps` (0–1000) is the minimum engine FPS. `lowFpsMs` measures time below 30 FPS and `maxFrameMs` the longest single frame in milliseconds. These three frame counters skip the same warm-up as FPS sampling. `snapshots` counts snapshots with advancing ticks, `skippedTicks` counts gaps in those ticks, `maxSnapshotGapMs` measures the longest gap between arrivals and `maxSnapshotsPerFrame` is the most advancing snapshots the client read in one frame. All counters other than `minFps` are bounded to 0–60000. The client excludes the countdown pause and resets the arrival baseline after resuming or hiding the tab. Older clients may omit these fields. `maxFrameMs` and `maxSnapshotsPerFrame` were added in #441.

Four more measurements are independently optional (#444). `maxSocketGapMs` is the longest interval between snapshot reads from the socket, measured before handling each snapshot (safe integer, 0–60000 ms). `dpr` is the device pixel ratio (finite number, 0.25–16). `canvasWidth` and `canvasHeight` give the canvas backing size in physical pixels (safe integers, 1–32768 each). Clients may omit any unavailable measurement.

The server accepts at most one ping per seat every four seconds during the matching active game. Each pong allows one report on the same connection for that match. A newer pong replaces an unanswered one. The client echoes the pong's `sentMs` in the report so the server can reject stale replies. Older clients may omit it. Reports have no separate cooldown because round-trip times can vary. The server supplies identity from the seat and logs only measurements, acknowledgement lag and standard event fields. Samples have no effect on gameplay.

## Client → server

Every message in both tables also requires the common fields `v: 0` and `type: string`; the tables list the additional fields.

| `type` | Required fields | Meaning |
|---|---|---|
| `sample_ping` | `matchId: string`, `sentMs: integer >= 1` | Start an [optional playtest sample](#optional-playtest-samples-415) when `clientSamples` is true. |
| `client_sample` | `matchId: string`, `pingMs: integer`, `fps: integer`, `browser: string`, `width: integer`, `height: integer`, optional `sentMs`, counters and display measurements | Report once per pong. See [sample fields and limits](#optional-playtest-samples-415). |
| `create_room` | `requestId: integer >= 1`, `displayName: string`, optional `character: string` | Create a room and its first squad. `character` is the look the player picked (see [Player characters](#player-characters-236)). |
| `join_room` | `requestId: integer >= 1`, `inviteCode: string`, `displayName: string`, optional `squadId: integer >= 1`, optional `character: string` | Join the room identified by the invite code. With `squadId`, take a seat in that squad of the room if it has one free; otherwise, and without `squadId`, take the first squad with a free seat. Reconnection is added by #96 (2.3). `character` is as in `create_room`. |
| `join_playtest` | `requestId: integer >= 1`, `displayName: string`, optional `squadId: integer >= 1`, optional `character: string` | Join the shared playtest lobby, creating it if none exists (#417). Refused with `MATCH_ALREADY_STARTED` while a playtest match is running, or `ROOM_FULL` when the playtest lobby is at capacity. `squadId` and `character` work as in `join_room`. |
| `find_match` | `requestId: integer >= 1`, `displayName: string`, optional `character: string` | Join the solo matchmaking queue (#369, #372). `displayName` and `character` follow `create_room`. Returns non-fatal `INVALID_ACTION` (echoing `requestId`) if already queued or already in a room. |
| `cancel_matchmaking` | None beyond the common fields | Leave the matchmaking queue before a match is formed (#369, #372). Returns non-fatal `INVALID_ACTION` if not currently queued. |
| `start_match` | None beyond the common fields | Ask to start immediately. Returns non-fatal `INVALID_ACTION` outside the lobby, for a non-host, or while a member is unready. |
| `client_ready` | `ready: boolean` | Assets are ready, or the player has withdrawn readiness. |
| `switch_squad` | `squadId: integer >= 1` | In the lobby, move to that squad of the room. Readiness is kept. The server ignores a switch to the player's own squad, answers a full squad with non-fatal `SQUAD_FULL` and an unknown squad or a switch outside the lobby with `INVALID_ACTION`. |
| `input` | `seq: integer >= 1`, `move: "none" \| "up" \| "down" \| "left" \| "right"`, `placeBomb: boolean`, optional `detonate: boolean`, optional `throwBomb: boolean`, optional `tick: integer >= 0`, optional `move2: "none" \| "up" \| "down" \| "left" \| "right"`, optional `skill: boolean` | Current held movement direction, one bomb key press, one detonate key press with the remote [power-up](power-ups.md) (#145), one throw key press with the throw glove (#319), and one press of the [class skill](#class-skills-430) key (#430). Presses in a burst fold together like `placeBomb`. With [free movement](#free-movement-360) (#360), `move2` is the held key on the other axis and `tick` is the server tick the input is meant for ([Input timing](#input-timing)). |
| `knockout_choice` | `choice: "ghost" \| "spectate"`, optional `targetPlayerId: integer >= 1` | Choose after knockout or switch between ghost and spectator modes while eligible. A spectator returning to ghost mode may supply the player they are following. |
| `spectate_target` | `targetPlayerId: integer >= 1` | The player the spectator view follows after a knockout. [Binary version 9](binary-snapshots.md#version-9-only-what-is-near-each-player-366) clients send it whenever the view switches, and again after a resume, so their snapshots carry what is near that player (#366). The server ignores it outside a match, and while that player is not alive it uses the default view described there. |
| `play_again` | `requestId: integer >= 1` | Leave a finished match, or an active match after knockout (`hp == 0`), and enter an auto-starting play-again lobby on the same connection (#147), or return to the shared playtest lobby when leaving a playtest match (#417). Returns non-fatal `INVALID_ACTION` (echoing `requestId`) outside a match or while still alive in a playing match, or `ROOM_FULL` if the playtest lobby is already full. |

`requestId` starts at 1; clients use a fresh value for each create/join/playtest/find-match/play-again attempt, including retries. The server validates only that it is a positive safe integer, not uniqueness or monotonicity; it is a correlation value, not an idempotency key. For a recognized `create_room`, `join_room`, `join_playtest`, `find_match` or `play_again` request with a valid `requestId`, echo it in `joined`, `queue_status`, `matchmaking_cancelled` or `error`, including errors in other fields. Omit `error.requestId` if it is missing/invalid or the message is not one of those requests. `seq` starts at 1 on each connection (and restarts at 1 after `play_again` enters a new lobby) and increases for every input; no wraparound. Track the highest accepted sequence and ignore repeated or older inputs. WebSocket delivers messages in order, so fold each newly accepted input immediately into one pending `{move, placeBomb, lastSeq}` per connection: replace `move`, OR `placeBomb` with its pending value (initially `false`), and set `lastSeq` to the accepted `seq`. This uses constant memory without a per-tick input queue. A server with free movement queues inputs instead ([Input timing](#input-timing)). At each 50 ms tick, consume the pending state, apply movement once using its final direction, and set that client's `snapshot.ackSeq` to `lastSeq`. Clear the pending state after consumption; retain `ackSeq` until newer input is processed, and hold the movement direction until newer input or the movement timeout. If the pending state requests a bomb, the server attempts one placement after movement. The request is consumed even if placement fails. With no pending input, continue the held direction and retain `ackSeq`. A blocked move is still processed and acknowledged. At a tick, a non-`"none"` resulting movement direction sets `facing` even when a wall or map boundary blocks displacement; `move: "none"` retains the previous facing. Snapshots carry the authoritative facing. Missing sequences need no wait. `ackSeq: 0` means no input has been processed yet. This lets the scripted client time input confirmation using its own monotonic clock.

Before `match_start`, the server ignores structurally valid `input` without folding it into pending state, updating its sequence tracking or refreshing the hold timeout. On receiving `match_start`, the client sends its current held direction with a fresh `seq` and `placeBomb: false` (use `move: "none"` if unfocused). After a `match_start` with `startCountdownMs`, it sends that input when the countdown ends instead (see [Start countdown](#start-countdown)).

During a match, the server continues to consume and acknowledge valid newer inputs from a player who is already knocked out. `ackSeq` advances as usual. Only players in ghost mode can move or attempt to place bombs after knockout.

Send movement changes and key releases (`move: "none"`). On browser focus loss or a hidden tab, clear the locally held keys and send `move: "none"`, `placeBomb: false` with a fresh `seq`. Do not resume stale held keys on focus return. While a direction is held, resend it at least once per second with a fresh increasing `seq` and `placeBomb: false`; the server clears it if no newly accepted input arrives for two seconds (duplicates and stale sequences do not refresh this timeout). Send `placeBomb: true` once per Space press, not once per held frame. Cardinal movement only; the client chooses one direction when several keys are held. In a [free movement](#free-movement-360) match it can also send the most recently pressed held key on the other axis as `move2`, and leaves `move2` out or sends `"none"` when no such key is held. The server holds the last direction until a newer input or the timeout. The server determines how fast a held direction moves a player: one tile per step interval on the grid ([Ice tiles](#ice-tiles-274)), or the [free movement](#free-movement-360) speeds. 20 Hz is the snapshot frequency, not one tile per tick.

## Server → client

| `type` | Required fields | Meaning |
|---|---|---|
| `sample_pong` | `matchId: string`, `sentMs: integer >= 1` | Echo the accepted [sample ping](#optional-playtest-samples-415) to the sender. |
| `queue_status` | `requestId: integer >= 1`, `queuedCount: integer >= 1`, `targetCount: integer >= 1`, `remainingMs: integer >= 0`, `maxWaitMs: integer >= 1` | Current matchmaking queue progress for a queued player (#369, #372). `remainingMs` is rounded up to whole milliseconds; clients round up to whole seconds for display. |
| `matchmaking_cancelled` | `requestId: integer >= 1` | Confirms the connection left the matchmaking queue after `cancel_matchmaking` (#369, #372). |
| `joined` | `requestId: integer >= 1`, `roomId: string`, `inviteCode: string`, `inviteUrl: string`, `playerId: integer >= 1`, `squadId: integer >= 1`, `tickRateHz: integer >= 1`, optional `playtest: boolean` | Confirms identity and gives the shareable room/squad URL. `playtest` is `true` for the shared playtest room (#417) and omitted for regular rooms. |
| `lobby_state` | `roomId: string`, `phase: "lobby"`, `seatCount: integer >= 0`, `maxSeats: integer >= 1`, `countdownMs: integer >= 0 or null`, `hostPlayerId: integer >= 1 or null`, `squadId: integer >= 1`, `squadMembers: {playerId: integer >= 1, displayName: string, ready: boolean, character?: string}[]`, optional `squads: {squadId: integer >= 1, members: {playerId: integer >= 1, displayName: string, ready: boolean, character?: string}[]}[]`, optional `playtest: boolean` | Replaces the visible lobby state whenever it changes. `hostPlayerId` is `null` when nobody in the lobby is host (as in the playtest lobby, #417). A member's `character` is the one they picked (see [Player characters](#player-characters-236)). |
| `match_start` | `matchId: string`, `tick: integer >= 0`, `map: {width: integer >= 1, height: integer >= 1, tiles: string, name?: string, terrain?: string}`, `roster: {playerId: integer >= 1, squadId: integer >= 1, displayName: string, character?: string}[]`, `movementSpeed?: number > 0`, `healCooldownMs?: integer >= 1`, `startCountdownMs?: integer >= 0`, `movement?: Movement`, `clientSamples?: boolean` | Initial map, speed and names/squads. `startCountdownMs` is the [start countdown](#start-countdown) left. `movement` switches on [free movement](#free-movement-360). `clientSamples` enables [optional playtest samples](#optional-playtest-samples-415). |
| `snapshot` | `matchId: string`, `tick: integer >= 0`, `ackSeq: integer >= 0`, `elapsedMs: integer >= 0`, `players: Player[]` | Full current player state, sent to each client. Servers with #101 also send the combat fields below. |
| `ghost_state` | `matchId: string`, `tick: integer >= 0`, `players: GhostState[]`, optional `delta: boolean` | Full post-knockout state for players, sent to clients that opt in. With `ghostDelta=1`, `delta: true` marks a message with only the changed entries ([Ghost state and recovery](#ghost-state-and-recovery)). |
| `bomb_hits` | `matchId: string`, `tick: integer >= 0`, `hits: {playerId: integer >= 1, hp: integer >= 0}[]` | The players the recipient's bombs took a heart from on that tick, sent to clients that opt in. See [Bomb hit feedback](#bomb-hit-feedback-238). |
| `combat_stats` | `matchId: string`, `tick: integer >= 0`, `kills: integer >= 0`, `damage: integer >= 0`, optional `kickedBombs: {kills, damage}`, `targets` and `sources` with rows `{playerId, damage, killed}[]` | The recipient's cumulative kills and hearts removed from other players this match, sent to clients that opt in. |
| `spectator_stats` | `matchId: string`, `tick: integer >= 0`, `players: {playerId: integer >= 1, kills: integer >= 0, damage: integer >= 1}[]` | Match totals for the spectator HUD, sent to spectators who opt in and to opted-in clients at match end. |
| `error` | `code: string`, `message: string`, `fatal: boolean`, optional `requestId: integer >= 1` | Validation or action error. `requestId` links a failed create/join. Clients branch on `code`, not text. |

`tickRateHz` is `20` and `maxSeats` defaults to `99` in v0; clients read these values from the messages instead of hardcoding them. `maxSeats` counts the people a room admits, and bots fill the match up to 99 players unless bot filling is switched off or capped through the [admin API](../server/ADMIN.md#post-adminapiconfig). `seatCount` is the room-wide occupied seat count during the lobby. The full roster first appears in `match_start`. `lobby_state.squadId` and `squadMembers` describe only the recipient’s squad. `squads` lists every squad of the room in a fixed order, the recipient's and empty ones included, each with its members in the order they joined that squad. Clients number squads by their place in this list. Older servers omit `squads`; a client then shows `squadMembers` only. Send every member of the room the latest roster after joins, departures, squad switches or readiness changes. With more than three members, the server batches these changes and sends the latest state on the first tick at least 250 ms after the previous broadcast. The first state and changes to the displayed countdown second (including cancellation and match start) go out on the next tick without waiting. The server applies actions immediately and sends `joined` immediately.

`map.tiles` is a row-major ASCII string of exactly `width * height` characters: `.` means floor, `#` means solid wall and `+` means breakable wall. No other characters are valid. Tile `(x, y)` is the character at index `y * width + x`. Both wall kinds block movement while present. `Player` is `{playerId: integer >= 1, squadId: integer >= 1, x: integer >= 0, y: integer >= 0, facing: "up" | "down" | "left" | "right"}` with `x < map.width` and `y < map.height`. With [free movement](#free-movement-360), `Player` also has `px`, `py`, `moving` and `pushing`. `roster` maps IDs to names and squads. Neither IDs, roster ordering nor `lobby_state` may identify bots to players.

`map.name` and `map.terrain` are optional (#121). `name` tells the client which art to draw; a client that doesn't know it draws plain tiles. `terrain` has one character per tile in the order of `tiles`: `.` plain, `i` ice, `m` mud, `q` quicksand, `v` vent, `g` cover, `h` healing. It never changes during a match. Healing (`h`), ice (`i`), mud (`m`), quicksand (`q`), cover (`g`) and volcanic vents (`v`) have rules (below). Both are sent in `match_start` with binary snapshots too.

#### Healing tiles (#144)

A healing tile (`h`) gives back one heart to a player who steps onto it, then rests for `match_start.healCooldownMs` (20 seconds). The rules:

- It heals only on the tick a player arrives. Standing on it, or walking on with full hearts, does nothing, and a full-health player leaves it ready for someone else.
- It never takes a player above 3 hearts or brings back a knocked-out player.
- If several players arrive on the same tick, the lowest `playerId` gets the heart.
- Healing happens after the collapse and before blasts on the same tick. A tile that has collapsed no longer heals.

Snapshots carry `healCooldowns: [{x, y, remainingMs}, ...]`: the healing tiles that are resting, in row order. A tile not in the list is ready. Older servers send neither field. Binary clients get them in [version 6](binary-snapshots.md) by adding `heal=1` to the version 5 options.

The healing tile is `h` in `map.terrain`, the ground under a tile. It is not the heal power-up, which is `h` in `map.tiles` ([power-ups](power-ups.md)). Healing tiles never sit under a wall, so a heal power-up never lies on one.

#### Ice tiles (#274)

Stepping away from an intact ice tile (`i` in `map.terrain`) reduces the step interval to `max(1, round(base * 2 / 3))` whole ticks, where `base = max(1, round(moveInterval * 3 / (3 + speed)))` is the plain-floor step interval for the player's speed power-up level (`0`–`2`). At the default movement speed of 5 tiles/second (`moveInterval = 4`), steps from ice take 3, 2, or 1 tick instead of 4, 3, or 2. The boost applies to living players, bots and ghosts (before `GHOST_MOVEMENT_FACTOR`). A collapsed ice tile (`~`) is impassable and no longer applies the ice boost. No extra snapshot fields are needed because `match_start.map.terrain` already carries `i` tiles.

#### Mud and quicksand tiles (#288)

Stepping away from an intact mud (`m`) or quicksand (`q`) tile in `map.terrain` increases the step interval to `max(base + 1, round(base * 4 / 3))` whole ticks on mud and `max(base + 2, round(base * 3 / 2))` whole ticks on quicksand, where `base = max(1, round(moveInterval * 3 / (3 + speed)))` is the plain-floor step interval. At the default movement speed of 5 tiles/second (`moveInterval = 4`), steps take 5, 4, or 3 ticks from mud and 6, 5, or 4 ticks from quicksand across speed power-up levels `0`–`2` (versus 4, 3, or 2 on plain floor). The slowdown applies to living players, bots and ghosts (before `GHOST_MOVEMENT_FACTOR`). Collapsed mud and quicksand tiles (`~`) are impassable and no longer apply the slowdown. No extra snapshot fields are needed because `match_start.map.terrain` already carries `m` and `q` tiles.

#### Cover tiles (#289)

A living player standing on an intact cover tile (`g` in `map.terrain`) is concealed from opposing squads unless a living member (or active ghost) of the observing squad is within Manhattan distance `2` (`|dx| + |dy| <= 2`). The player themselves and their squadmates always see teammates in cover (drawn with a subtle translucent tint on the client). Knocked-out players and active ghosts are not concealed by cover, bombs and explosions remain visible as normal, and collapsed cover tiles (`~`) no longer provide cover. Bots follow the same reveal rule when deciding whether to bomb an opponent. No extra snapshot fields are needed because `match_start.map.terrain` already carries `g` tiles.

#### Volcanic vents (#290)

Intact volcanic vent tiles (`v` in `map.terrain`) follow a deterministic 12-second cycle driven by `elapsedMs`: 8,000 ms calm (`0–7,999 ms`), 2,000 ms warning (`8,000–9,999 ms`) and 2,000 ms erupting (`10,000–11,999 ms`), repeating every `12,000 ms`. While erupting:

- Any bomb on an intact vent tile (placed, kicked onto, or already resting there) detonates immediately on that tick through the normal chain-reaction and wall-destruction rules.
- Any living, non-invulnerable player standing on an intact vent tile after bomb resolution (with [free movement](#free-movement-360), whose hurtbox reaches one, as for blasts) loses their shield (if held) or 1 heart, gaining 1 second of invulnerability on a surviving hit. A knockout on a vent is recorded as `cause: "vent"` in the event log and sent as the non-bomb `cause: "collapse"` form on the wire for full snapshot compatibility.
- Collapsed vent tiles (`~`) stop erupting and no longer trigger bomb detonation or player damage. No extra snapshot fields are needed because `elapsedMs` and `match_start.map.terrain` determine the phase on both sides.

Each snapshot's `players` array contains every player and replaces the previous array. On `match_start` for a new `matchId`, reset the last accepted snapshot tick to `-1`. Compare incoming ticks only against the previous accepted `snapshot.tick`, never against `match_start.tick`, so the initial tick-0 snapshot is accepted. Ignore snapshots for other match IDs and snapshots whose tick is not newer. Tick gaps are allowed for slow clients; each v0 snapshot replaces the full player state. `elapsedMs` is simulation time derived from `floor(tick * 1000 / tickRateHz)` (50 ms per tick in v0), not wall-clock time.

### Free movement (#360)

When `match_start` carries `movement` with `mode: "free"`, players move freely in 2D space instead of one tile per step or along locked tile lanes. Without `movement`, the grid rules above apply. [How to play](game-rules.md#free-movement) describes the rules for players and [Bomb rules](bomb-rules.md) covers bomb placement, collision and hits. [`movement-vectors.json`](movement-vectors.json) holds test vectors: the server and the client prediction must both reproduce every expected value exactly.

| `movement` field | Value | Meaning |
|---|---|---|
| `mode` | `"free"` | Free movement is on. |
| `unitsPerTile` | `240` | Position units per tile. Always `240` in this version, because [binary version 8](binary-snapshots.md#version-8-free-movement-360) sends positions in these units. |
| `maxUnitsPerTick` | integer `1`–`239`, default `144` | Speed cap per tick. `144` is 12 tiles per second at 20 Hz. `tryMove` checks every tile the collider reaches on the way, so movement needs no sub-steps at any speed. |
| `colliderRadius` | integer `1`–`120`, default `90` | Half-width of the player's square movement collider (`90` = `0.75 × 0.75` tile). |
| `nudgeReach` | integer `0`–`120`, default `90` | Maximum sideways distance, in units, that corner assist slides a player around a single clipped corner into an adjacent opening. `0` disables corner assist. |
| `move2Fallback` | boolean, default `true` | Whether a blocked `move` falls back to `move2`. |
| `hurtRadius` | integer `0`–`120`, default `12` | Half-width of the hurtbox for bomb blasts and erupting vents. `12` is 0.05 tile; `0` means the centre tile only. |

The server is the only source of these values. It can change them for a new match, for example from an environment variable or the admin API, to compare settings in a playtest without a new client build. The client predicts with the values from `match_start`, so its prediction stays exact. `movementSpeed` still sets the step interval that the speeds come from.

#### Positions

- A position is `(px, py)` in integer units. Tile `(x, y)` has its centre at `(x * 240, y * 240)` and covers `[x * 240 - 120, x * 240 + 120) × [y * 240 - 120, y * 240 + 120)`. `tileOf(p) = floor((p + 120) / 240)`, so a position exactly half way between two tiles belongs to the tile towards `+x` or `+y`: `1319` is in tile 5 and `1320` in tile 6. A player's centre tile is `(tileOf(px), tileOf(py))`, and snapshots report it as `x` and `y`.
- Positions are **not** locked to tile lanes: both `px` and `py` can take any integer value in `0 <= px <= (map.width - 1) * 240` and `0 <= py <= (map.height - 1) * 240`, including four-tile intersections such as `(x * 240 + 120, y * 240 + 120)`. Players move in four cardinal directions (`up`, `down`, `left`, `right`) with Last-Key-Wins and optional `move2` wall-sliding, never diagonally.
- Each player's movement collider is a square of half-width `colliderRadius` (default `90`, i.e. `0.75 × 0.75` tile), and players do not block each other. `overlaps(p, T)` is true when `|px - T.x * 240| < 120 + colliderRadius` and `|py - T.y * 240| < 120 + colliderRadius` (`< 210` by default). The 1, 2 or 4 tiles a living player overlaps are its `colliderTiles`; they stop sliding and thrown bombs, as the tile of a standing player does on the grid.
- Spawns, ghost landings and other placements put a player on a tile centre.

#### Speed

`unitsPerTick = clamp(floor(240 * num / (den * ticksPerStep)), 1, maxUnitsPerTick)`. `ticksPerStep` is the step interval from [Ice tiles](#ice-tiles-274) and [Mud and quicksand tiles](#mud-and-quicksand-tiles-288), including the Speed power-up and the 2 extra ticks of the slow curse, for the terrain under the centre tile at the start of the tick. `num / den` is `1 / 1` for living players and `4 / 5` for ghosts, which have no curses. At the default `movementSpeed` of 5:

| Units per tick | Plain | Ice | Mud | Quicksand | Slow curse on plain |
|---|---|---|---|---|---|
| Speed 0 | 60 | 80 | 48 | 40 | 40 |
| Speed 1 | 80 | 120 | 60 | 48 | 48 |
| Speed 2 | 120 | 144 (240 capped) | 80 | 60 | 60 |

A ghost moves 48 units per tick on plain floor.

#### One tick of movement

A tile is passable for player `p` when it is inside the map, is floor (`.` or a power-up) and holds no bomb, or holds a bomb that `p` overlapped at the start of the tick, or holds a bomb and `p` is alive with Bomb Pass. `#`, `+`, `~` and tiles outside the map are never passable. Each tick the server runs `step` once for every player who can move, before bombs slide or are placed ([Bomb rules](bomb-rules.md#server-tick-and-snapshots) gives the order):

```text
step(p, move, move2):
  if p has the reverse curse and is not a ghost: reverse move and move2
  moving = false, pushing = false
  if move is "none": stop, keeping facing
  budget = unitsPerTick
  if tryMove(move, budget, canKick) moves p or kicks a bomb: stop
  if move2Fallback, move2 is on the other axis and tryMove(move2, budget, false) moves p:
    facing = move2, moving = true, stop
  facing = move
  pushing = any tile blocking move at start is "#", "+" or the map edge

tryMove(dir, budget, canKick):   A = axis of dir, s = +1 (right/down) or -1 (left/up), Q = other axis, R = colliderRadius
  sweep along A from start toward clamp(start + s * budget, 0, (dimA - 1) * 240):
    1. If p already overlaps a hole "~" whose index along A is strictly ahead of tileOf(start) in direction s, stop at start (blocked by hole).
    2. Check every newly entered tile along A against all 1 or 2 tiles spanned on Q (|Q - lane * 240| < 120 + R).
       At the first blocked step along A, clamp target to along * 240 - s * (120 + R) (never moving backwards)
       and record the blocked lane(s) and obstacle kinds.
  moved = |target - start|, remBudget = budget - moved
  if moved > 0 and (not blocked or remBudget == 0):
    move p to (target, Q), facing = dir, moving = true, done
  if moved == 0 and canKick and blocked lane tileOf(Q) holds a resting (not sliding) bomb:
    facing = dir, kick that bomb, done
  if blocked and remBudget > 0 and nudgeReach > 0 and exactly one lane b is blocked:
    if Q != b * 240:
      slideSign = sign(Q - b * 240), openLane = b + slideSign
      clearQ = b * 240 + slideSign * (120 + R)
      if 0 <= clearQ <= (dimQ - 1) * 240 and |clearQ - Q| <= nudgeReach and (along, openLane) is passable:
        sweep sideways along Q from Q toward clearQ by up to min(remBudget, |clearQ - Q|) at A = target
        if sideways sweep moved by slid > 0:
          if reached clearQ and remBudget > slid:
            sweep forward again along A by remBudget - slid at the new Q
          move p to the final (A, Q), facing = dir, moving = true, done
  if moved > 0:
    move p to (target, Q), facing = dir, moving = true, done
  return the blocking obstacle kind ("wall" > "edge" > "hole" > "sliding"/"bomb")
```

- **True 2D freedom without lane snapping.** When nothing blocks the forward sweep, `Q` never changes—you can walk through open ground and stop at any `(px, py)`, including the exact intersection of four tiles.
- **Corner assist into narrow openings.** Only when the sweep clips a single corner tile does corner assist slide sideways by the minimum distance needed to clear that corner (`clearQ`), never snapping further to a tile centre. With default `colliderRadius = 90` and `nudgeReach = 90`, any player whose centre is inside a 1-tile opening slips smoothly into the corridor, while a player squarely facing a wall stops cleanly against it.
- **No overlap at any speed.** The sweep checks every tile the collider would reach along `A`, so whatever the budget, the collider never enters a wall, hole or unoverlapped bomb.
- **Holes never trap.** A player whose collider already overlaps a newly collapsed `~` tile cannot advance into its sunk row or column. A hole sharing the player's tile index on the movement axis never blocks retreat toward the safe tile centre.
- **Kick.** Kick triggers when pressing `move` into a resting bomb directly ahead of `tileOf(Q)` with zero forward displacement (`canKick = (kick || ghost) && !(alive && bombPass)`). Kick takes priority over corner assist and `move2` fallback. A sliding bomb cannot be kicked, so corner assist or `move2` still applies.

#### Bombs and hits

- A bomb request places the bomb on the player's centre tile after movement. If that tile already holds a bomb, placement fails; it never moves to a neighbouring tile.
- A bomb blocks a player unless the player overlaps its tile or is alive with Bomb Pass. Everyone who overlaps a new bomb can walk off it, can turn back while still overlapping it, and is blocked by it once `overlaps` is false. The server keeps no per-bomb list of players, so a client predicts this from the bomb list and its own position.
- Blasts and erupting vents use one hit test for a living player and a tile `(cx, cy)`:
  - With `hurtRadius` above 0 (default `12`), the player is hit when `|px - cx * 240| < 120 + hurtRadius` and `|py - cy * 240| < 120 + hurtRadius`, which is `132` by default. A player near a tile boundary can be hit from either side.
  - With `hurtRadius` 0, the player is hit only when their centre tile is `(cx, cy)`. A player exactly half way between columns 5 and 6 (`px = 1320`) is in column 6, so a blast on column 6 hits them and a blast on column 5 does not.
- A player still loses at most one heart per tick, credited to the lowest eligible bomb ID.
- Other rules that depend on where a player is, such as healing, pick-ups, cover, collapse and curse transfer, are in [How to play](game-rules.md#free-movement), [Bomb rules](bomb-rules.md) and [Power-ups](power-ups.md).

#### Input timing

A server with free movement puts every `input`, with or without `tick`, into one queue per connection, so inputs always take effect in `seq` order. `N` is the next tick the server will run.

1. When an input arrives, the server works out its target tick. Without `tick` the target is `N`. With `tick` it is `tick` clamped to `N`…`N + 10`: a tick that has already passed counts as `N`, and one more than 10 ticks ahead counts as `N + 10`.
2. Every queued input that would take effect after that target tick is pulled forward to it. The new input then joins the end of the queue with the target tick.
3. At the start of tick `T` the server folds every input at the front of the queue whose tick is `T` or earlier, in `seq` order, as described for `input` above: the last one's `move` and `move2` become the held directions (a missing `move2` counts as `"none"`), `placeBomb`, `detonate` and `throwBomb` are ORed together, and `ackSeq` becomes the last folded `seq`.
4. The queue holds up to 32 inputs. When another arrives, the oldest queued input is folded at once into what tick `N` will use, ahead of anything folded at `N`, before the new one is added.

This guarantees:

- Ticks never decrease along the queue, so the server always folds a run from the front, in `seq` order, and `ackSeq` never goes backwards. The server never rolls back.
- A newer input's `move` and `move2` replace those of every older input no later than its target tick. For example, with `N = 101`, `seq` 10 with `tick: 110` and `move: "right"`, then `seq` 11 with `move: "none"` and no `tick`: both are folded at tick 101, the player stops at 101 with `ackSeq` 11, and nothing is left for tick 110.
- A bomb, detonate or throw press in an input that is pulled forward is not lost: it is ORed in at the earlier tick.
- An input without `tick` takes effect at the next tick, as before, so older clients, the smoke test and the fake players keep working.
- The two-second hold timeout and the start countdown rules apply when an input arrives, not when it is folded.
- A `tick` that is not a non-negative safe integer, or a `move2` that is not one of the five directions, returns non-fatal `INVALID_MESSAGE`.

The client files each input under the tick it predicts the server will use it in, so a server that uses it on that tick ends up where the client predicted.

#### Snapshots

- In JSON snapshots each `Player` also has `px: integer >= 0` and `py: integer >= 0`, the position in units, and `moving: boolean` and `pushing: boolean` for that tick. `x` and `y` stay the centre tile, so older JSON clients keep working.
- `moving` is true when the player's position changed this tick. `pushing` is true when the player pressed into `#`, `+` or the map edge without moving; a bomb or a hole that blocks the player does not count.
- Binary clients add `freeMove=1` to the version 7 options for [binary version 8](binary-snapshots.md#version-8-free-movement-360), which carries the same values in the same 6 bytes per player. With `aoi=1` as well, the client gets [binary version 9](binary-snapshots.md#version-9-only-what-is-near-each-player-366) with the `freeMove` flag set and every player record in the version 8 layout. A binary client without `freeMove=1` gets version 7, or version 9 without the flag, with each player's centre tile. In a grid match `freeMove=1` changes nothing.

### Combat fields (#101)

Servers with combat enabled include all three snapshot arrays and both player fields from tick 0. For movement-only servers, clients default absent `hp` to `3` and absent `invulnerableUntilMs` to `0`. They use empty arrays for absent `bombs`, `explosions` and `tileChanges`.

| Location | Added fields | Meaning |
|---|---|---|
| `Player` | `hp: integer 0–3`, `invulnerableUntilMs: integer >= 0` | A player starts with 3 hearts. A living player is invulnerable while `elapsedMs < invulnerableUntilMs`. |
| `Player` | Optional `knockout: Knockout` | Present once `hp` reaches 0 and kept in subsequent snapshots. Ghost positions use the same player record. |
| `snapshot` | `bombs: Bomb[]`, `explosions: Explosion[]` | Full current sets of bombs and visible explosions. Each array is empty when there are no entries of that kind. |
| `snapshot` | `tileChanges: {x, y, tile: "." or "~"}[]` | A floor replaces each wall destroyed this tick. A hole replaces each cell that collapsed this tick. With power-ups, a tile can also become a power-up, and a power-up becomes floor when picked up or burned. |

| Type | Fields |
|---|---|
| `Bomb` | `bombId: integer >= 1`, `x`, `y`, `fuseRemainingMs: integer >= 1`, `fuseDurationMs: integer >= 1`, `blastCells: Cell[]` |
| `Explosion` | `explosionId: integer >= 1`, `x`, `y`, `remainingMs: integer >= 1`, `durationMs: integer >= 1`, `cells: Cell[]` |
| `Cell` | `{x: integer >= 0, y: integer >= 0}`, in bounds of the `match_start` map |
| `Knockout` | `cause: "bomb" or "collapse"`, `tick: integer >= 0`. Only bomb knockouts include `bombId`, `ownerPlayerId` and `ownerSquadId`. The last two identify the player credited for the blast and their squad. |

The `Cell` bounds apply to `x` and `y` on bombs, explosions and tile changes. An explosion uses the detonated bomb's `bombId` as its `explosionId`. For bombs and explosions, `x` and `y` identify the blast origin.

The server computes `bombs[].blastCells` from that bomb's projected cardinal blast alone. For bombs that are still active after a wall is destroyed, the preview uses the updated grid in the same snapshot that carries the wall change. `explosions[].cells` contains the actual detonation cells for that explosion. Both lists include the origin and the client draws them directly. Each remaining time is in simulation milliseconds and is at most the corresponding duration.

Apply `tileChanges` from every received snapshot to the initial map before discarding intermediate render states. Client acknowledgements, replay and full-map recovery are tracked in #113.

### Bomb hit feedback (#238)

Clients ask for `bomb_hits` with `hits=1` on `/ws`, with any snapshot format. Older servers ignore the parameter and send none, and older clients ignore the message.

On a tick when you are credited with taking a heart from another player, the server sends you one `bomb_hits` message immediately before that tick's snapshot. Each entry in `hits` gives the remaining hearts for one player hit. Zero hearts means a knockout. Shield blocks and self-hits give no feedback. The server sends feedback to human players, including ghosts. A client whose binary snapshots are paused (no `snapshot_ack` for a second, see [binary snapshots](binary-snapshots.md)) gets no `bomb_hits` either, like no `ghost_state`: it would come with a snapshot that isn't sent. A client that reconnects with `resume_match` asks again with `hits=1` on its new connection.

```json
{"v":0,"type":"bomb_hits","matchId":"m1","tick":412,"hits":[{"playerId":42,"hp":2}]}
```

The message is feedback only: health and knockouts still come from the snapshot.

### Personal combat stats

Add `combatStats=1` to the `/ws` query to receive the JSON control message
with either JSON or binary snapshots. The server sends it immediately before
the associated snapshot at match start, resume, snapshot sync and whenever
either total changes, including damage dealt on the final tick. Keep the latest
message for the current match and use it for snapshots at that tick or later.
Clients without the opt-in keep receiving their existing messages.

This example shows two kills and four hearts of damage at tick 80. One kill and two hearts came from kicking bombs placed by other players.

```json
{"v":0,"type":"combat_stats","matchId":"example-match","tick":80,"kills":2,"damage":4,"kickedBombs":{"kills":1,"damage":2}}
```

Each message carries cumulative totals, so applying the same message again
after a sync leaves the totals unchanged. Ignore stats for a different match or
with a tick older than the most recent accepted stats message. Each kill
requires a damaging hit, so `kills` is at most `damage`.

When present, `kickedBombs` is an object containing nonnegative integer `kills`
and `damage`. It counts the subset already included in the personal totals
earned by kicking bombs placed by other players. The kick must move the bomb
and be the last successful kick. Both the subset and the remaining totals must
have at least one heart of damage per kill. The server omits the field until
the first such hit. Clients without the breakdown still show the total kills
and damage. Only the personal results use the breakdown.

Damage counts hearts the credited attacker takes from any other player, including
bots and teammates who can take damage under the bomb's immunity rules. Whoever
takes the victim's last heart gets one kill and that heart of damage. Earlier hits
keep their own damage credit. Shields, invulnerability, self-hits, environmental
damage and disconnect knockouts add nothing.
Each damaging bomb credits the last player whose kick moved it, or the placer
if no one has moved it. A chain reaction resolves credit separately for each
bomb that deals damage. Bombs placed as a ghost count toward the same match totals.
The values persist through spectating and resume and start at zero in a new
match. If the server sends no stats, the UI omits the counters.

The final personal stats include `targets` for damage the recipient dealt and
`sources` for damage the recipient took from another player. The server sends
only the nonempty arrays and sends the report before the final snapshot even if
the recipient's offensive totals did not change on that tick. Resume and full
sync on a finished match include the same report.

Each array contains up to 98 entries with unique `playerId` values from the
match roster, a positive integer `damage`, and a boolean `killed`. In `targets`,
the damage is hearts the recipient took from the listed player and `killed`
marks a knockout credited to the recipient. The rows sum to the personal
damage and kill totals. In `sources`, the damage is hearts the listed player
took from the recipient, with at most one row marked `killed` for the player
credited with taking the last heart. Environmental damage, self-hits and
shield blocks are outside both arrays. The report fields are sent at match end.
The combat details button is available when at least one array has rows.

### Spectator combat stats

Clients ask for `spectator_stats` with `spectatorStats=1` on `/ws`, with any snapshot format. While a match is running, the server sends this message only to opted-in players in spectator mode. At match end, any opted-in recipient may spectate, so the server sends it to all of them. Active ghosts and living players do not receive a live table.

The server sends the table before the corresponding snapshot when a client first spectates, on changes, at match end, and on resume or full sync while eligible. It contains up to 99 unique player IDs, with identical fields for bots and humans. A player with no entry has zero kills and damage. An absent table means the server has not supplied spectator stats. Scoring follows the same rules as `combat_stats`.

The latest matching table applies to snapshots at its tick or later. Select the watched player's entry by `playerId` and read their hearts and held power-ups from that player's snapshot state. The player's own `combat_stats` remain separate for their results.

### Ghost play (#111)

`match_start` can carry `ghostsEnabled: boolean` and `ghostBombCooldownMs: integer >= 5000`. The server freezes the match settings at the start. Clients that accept values below 10,000 ms advertise `ghostCooldown5s=1` on `/ws`. A lobby with any client that has not advertised it starts with at least 10,000 ms. A client resuming a short-cooldown match without the capability receives 10,000 ms in `match_start`. The server keeps the original placement rule for that match. Older servers may omit the ghost settings, in which case clients should treat ghosts as disabled.

Clients that can use a separate ghost deadline advertise `ghostDeadline=1` on `/ws`. They receive `ghostPlayEndsAtMs` as the frozen elapsed match time when ghost controls end. It is a nonnegative integer. A room where every ghost-capable client supports the field uses `max(0, matchDurationMs - 60000)`. If any ghost-capable client in the starting lobby lacks the flag, the room uses `finalStageAtMs` for everyone. Clients that do not request ghost controls do not affect that choice. Ghost play is unavailable if the match time limit is one minute or less.

Clients use the final collapse warning when `ghostPlayEndsAtMs` is absent. If an older client resumes a room whose frozen ghost deadline differs from the final warning, `match_start` omits `ghostControls` for that connection. Its living player can continue, and a player who was choosing or playing as a ghost resumes as a spectator. The room deadline stays fixed.

Clients advertise ghost controls with `ghosts=1` on `/ws` alongside JSON or `snapshot=binary-v2` (including its rank and standings options). The server replies with `ghostControls: true` in `match_start` when it recognizes the capability. Clients without it get the usual knockout appearance and go straight to spectating.

#### Choices and possession

A client in `choosing` can use `knockout_choice` to become a ghost or spectate.
An active ghost can send `"spectate"`. A spectator can send `"ghost"` while
ghosts are enabled and `elapsedMs < ghostPlayEndsAtMs`. The server rejects
unavailable choices with non-fatal `INVALID_ACTION`. Clear locally held keys
on entering ghost mode and send fresh input using the existing sequence.

A `targetPlayerId` is valid only for a spectator sending `choice: "ghost"`.
The client sends the selected player ID, and the server resolves it after movement
and combat on the next tick if the match is still playing. A spectator
returning beside player 42 can send this request.

```json
{"v":0,"type":"knockout_choice","choice":"ghost","targetPlayerId":42}
```

The server uses the current map and target position. A missing or knocked-out
target, or a target without an open cardinal neighbor, falls back to the ghost's
previous position under the [landing rules](ghost-rules.md#spectating-and-possession).
A pending return receives `INVALID_ACTION` if the ghost deadline is reached or the match
ends on the tick that would resolve it.
The server reports the landing coordinates in the snapshot.

#### Ghost state and recovery

A `GhostState` entry has `playerId: integer >= 1` and
`mode: "choosing" | "ghost" | "spectating"`. The server sends `ghost_state`
immediately before the associated snapshot on start, resume, sync and after
any change to these entries. Treat `players` as a full replacement and keep
it when a later snapshot arrives without another `ghost_state`. This message
confirms the player's mode. Use the snapshot for positions, health and bombs.
The mode list omits living players and includes bots with a ghost mode.

Clients that add `ghostDelta=1` on `/ws` get the full list on start, resume and sync, as above, and after that only the entries that changed, with `delta: true` (#366). The client replaces those entries and keeps the others. Entries are never removed during a match, because a player keeps a mode once knocked out. A revision with no updated entries sends nothing. Clients without `ghostDelta=1` get the full list every time.

- `wasGhost?: true` marks players who entered ghost mode during this match. Fade their sprite when they choose to spectate before the ghost deadline. At the deadline, hide the sprite and remove its minimap marker on the same snapshot. Hide former ghosts immediately when a resumed client first sees them spectating.
- `lastBombAtMs?: integer >= 0` records the elapsed time of the last successful ghost placement and stays fixed when the player switches modes. For a ghost with this field, the remaining cooldown is `max(0, ghostBombCooldownMs - (elapsedMs - lastBombAtMs))`. Without it, the ghost has no cooldown from a previous placement.
- `disconnected?: true` identifies a knockout caused by a disconnect timeout or an intentional exit. Base snapshots use the existing non-bomb knockout encoding for compatibility. An opted-in client uses this flag to display the disconnect reason.

A disconnect can activate ghost mode without a choice after knockout. On resume,
use the snapshot health and returned ghost state to determine the player's mode. The
last successful placement timestamp is preserved. An intentional exit uses
WebSocket close code `4001`, releases the seat, and prevents ghost activation.

See [Ghost rules](ghost-rules.md) for the gameplay transitions.

### Power-ups (#145)

A client opts into [power-ups](power-ups.md) with `powerUps=1` in the `/ws` query: on its own for JSON snapshots, or with the version 4 binary options for [binary version 5](binary-snapshots.md). Bomb Pass (#318) and Fast Fuse (#320) are negotiated independently with `bombPass=1` and `fastFuse=1` alongside `powerUps=1`. A client that did not opt into `powerUps=1` sees all power-up tiles as `.` and gets no `powerUps` field. Any client without `bombPass=1` sees `w` tiles as `.` and gets no `bombPass` flag, and any client without `fastFuse=1` sees `f` tiles as `.` and gets no `fastFuse` flag, omitting `powerUps` whenever all visible fields match the starting values. Any human client without `bombPass=1` leaves `w` on the floor so client prediction and Kick behavior stay aligned, and any human client without `fastFuse=1` leaves `f` on the floor (bots and opted-in clients can still collect them).

| Location | Added fields | Meaning |
|---|---|---|
| `Player` | Optional `powerUps: {bombs: integer 1–4, range: integer 1–4, speed: integer 0–2, kick: boolean, shield: boolean, remote: boolean, pierce: boolean, bombPass?: boolean, throwGlove?: boolean, fastFuse?: boolean}` | Present only while the player's visible power-ups differ from the start: 1 bomb, range 1, speed 0, no kick, shield, remote, pierce, bomb pass, throw glove or fast fuse. `bombPass` is sent only when `bombPass=1` is negotiated (#318), `throwGlove` is optional for backward compatibility with older servers (#319), and `fastFuse` is sent only when `fastFuse=1` is negotiated (#320). |
| `snapshot` | `tileChanges[].tile` may also be `b`, `r`, `s`, `k`, `p`, `h`, `d`, `x`, `t`, `w` (with `bombPass=1`), or `f` (with `fastFuse=1`) | A wall broke and left that power-up. |

`map.tiles` in `match_start` never shows a power-up, because they are all hidden when a match starts.

### Mischief Skull curses (#322)

A client opts into [Mischief Skull](power-ups.md#mischief-skull-curses-322) tiles (`c`) and active player curses with `curses=1` in the `/ws` query: on its own or with JSON snapshot options (including `?snapshot=json&curses=1` or `powerUps=1&curses=1`), or with the version 6 binary options for [binary version 7](binary-snapshots.md). A client without `curses=1` sees `c` tiles as `.`, receives no `curse` field, and its human player leaves `c` on the floor without picking it up and cannot receive curses through contact transfer (and clears any active curse if resuming on a client without `curses=1`) so older clients are never silently cursed; bots and `curses=1` players still participate in curses.

| Location | Added fields | Meaning |
|---|---|---|
| `Player` | Optional `curse: {type: "reverse" \| "slow" \| "no_bomb" \| "auto_bomb", remainingMs: integer >= 1}` | Present only while the living player has an active Mischief Skull curse. Omitted once expired or knocked out. |
| `snapshot` | `tileChanges[].tile` may also be `c` | A breakable wall uncovered a Mischief Skull (or a skull became floor `.` when picked up or burned). |

### Player characters (#236)

Each `match_start.roster` entry can carry an optional `character: string`, the look of that player for the whole match. A player can pick one on the start screen: the client sends it as `character` in `create_room`, `join_room` or `find_match`, and the server keeps it on the player's seat, through `play_again`, for every match they play from there. At match start the server uses each player's pick and chooses one at random for everyone else, bots included, then sends the same roster to every client, so everyone sees the same character for the same player. A `character` that is not a string returns `INVALID_MESSAGE`; a name the server does not know is ignored, and that player gets a random one. A resumed client gets the same roster again. Since #378 the list starts with the five classes, `hothead`, `nugget`, `pot`, `mushy` and `magnet` (see [Five classes](../docs/design/five-classes.md)), the only characters with a skill ([Class skills](#class-skills-430)); every other character, such as `knight`, has none. The list is [`server/src/characters.json`](../server/src/characters.json), which `client/tools/sprites/make_sprites.gd` writes along with the sprites. Names are lowercase snake_case, and new ones may be added at any time. The character says nothing about side: several players, on any squads, can share one, and clients show who is you, your squad or an enemy with the ring, arrow and name colour as before. A client draws its default player sprites for a missing or unknown name, and older clients ignore the field. Snapshots carry nothing new: binary snapshots name players by roster index, and the roster comes from `match_start`.

In the lobby, each `lobby_state` member who picked a character carries it as `character`, in `squads` and in `squadMembers`, so clients can show every player's pick on their seat. A player who picked none has no `character` there, because the server draws theirs only when a match starts. Older clients ignore the field.

### Class skills (#430)

Each class has a skill on Q. [Skill rules](skill-rules.md) has what each one does and the default values. A client sends a press as `skill: true` in `input`, and asks for the skill state with `skills=1` on `/ws`, with JSON snapshots or with [binary version 9](binary-snapshots.md#version-9-only-what-is-near-each-player-366) (`aoi=1`). Older servers ignore both: they never send skill state, and a binary frame without its skills flag has no skills section. Older clients send neither and get neither, but other players' skills still affect them.

| Location | Added fields | Meaning |
|---|---|---|
| `Player` | Optional `skill: {readyInMs: integer >= 0, state?: "armed" \| "flying" \| "hidden" \| "riding" \| "holding", stateMs?: integer, hostPlayerId?: integer, held?: integer, x?: integer, y?: integer, shield?: true}` | Present while the skill cools down or is busy, or while the player has a shield from a squadmate's Mushy. Omitted when the skill is ready and idle, and for knocked-out players. `readyInMs` is the cooldown left (0 while busy for Lid down and Parasite, whose cooldown starts when they end). `state` says what the skill is doing and `stateMs` how long it has left: `armed` (Hothead about to go off), `flying` (Nugget's head, landing on tile `x`, `y`), `hidden` (Pot), `riding` (Mushy on `hostPlayerId`'s head; `stateMs` is 0 while the ride has no time limit, the default) or `holding` (Magnet, with `held` bombs). `shield` is the host's shield from a squadmate riding them. |

While Parasite view blocking is on (the default; an admin can turn it off), `match_start` for a `skills=1` client carries an optional `parasiteViewTiles: integer` from 1 to 5, 1 by default. While a rival's Mushy rides that client's player (a `riding` player whose `hostPlayerId` is theirs and who is on another squad), the client darkens everything farther than that many tiles from the player's own tile. Without the field, or for a client without `skills=1`, the view is not blocked. Older clients ignore it.

`skill_hit` tells a `skills=1` client that a rival's skill took hearts from it, immediately before the snapshot of that tick, like [`bomb_hits`](#bomb-hit-feedback-238). Each entry gives the skill (`"self_destruct"` or `"lid_down"`, the bounced blast), whose it was and the hearts left. Hits from a squadmate's skill can't happen, and Hothead's own cost is not sent. The message is feedback only: hearts and knockouts still come from the snapshot.

```json
{"v":0,"type":"skill_hit","matchId":"m1","tick":412,"hits":[{"skill":"self_destruct","attackerPlayerId":42,"hp":1}]}
```

### Start countdown

Clients that can show a 3, 2, 1 countdown before the match starts advertise `startCountdown=1` on `/ws`. When every human in the starting room advertised it, the server holds the match at tick 0 for 4 seconds after `match_start` (`START_COUNTDOWN_MS` in `server/src/game.js`), so everyone starts moving at the same moment. A room with any human who did not advertise it starts at once, as before, so an older client never stands still without knowing why. Bots don't count.

- `match_start` carries `startCountdownMs: integer >= 0`, the time left until the server runs tick 1. Only clients that advertised `startCountdown=1` get it, and only while the countdown runs, so a client resuming during it gets what is left and a client resuming after it gets no field.
- During the countdown nothing moves, bots included, and the server sends no snapshots. Clients count the silence for their stall notice and snapshot sync from the end of the countdown.
- `elapsedMs`, the match timer, the collapse schedule and every other simulation time start at tick 1 as usual: the countdown is not part of the match time.
- Input during the countdown updates the held direction, `seq` and the hold timeout as usual, so a direction that arrives just before the server's tick 1 moves the player in that tick. `placeBomb`, `detonate` and `throwBomb` are dropped. The client keeps the keys until its countdown ends, then sends the held direction with a fresh `seq`, as it would on `match_start` without a countdown.
- The client counts `startCountdownMs` down from when `match_start` arrives. It shows nothing while more than 3 seconds are left, because about the first second passes under the screen transition, then 3, 2, 1 and GO!. The first snapshot after tick 0 also ends the countdown, if it arrives first.

### Match timer and final stage (#106, #107)

`match_start` can carry two optional fields for the HUD. The collapse schedule in #107 sets their values. A server that sends neither still works: the client then counts the match time up from 0:00 and shows no final stage notice.

| Field | Meaning |
|---|---|
| `matchDurationMs: integer >= 1` | The match ends by this `elapsedMs` at the latest. The HUD counts down `matchDurationMs - elapsedMs`, rounded up to whole seconds, and stays at 0:00 once it runs out. |
| `finalStageAtMs: integer >= 0` | The final stage starts at this `elapsedMs`, before `matchDurationMs`. The HUD shows a notice when a snapshot's `elapsedMs` first reaches it, and the timer changes colour. |

Both are simulation times, like `elapsedMs`, so snapshots carry nothing new for the HUD timer. A binary connection (#113) gets them in its JSON `match_start` too.

#### Locked zones (#388)

The optional `match_start.zones` array applies to both JSON and binary connections, including resume. Each entry has a `group` (`outer_barrier` or `center_barrier`), `tiles` (zero-based row-major tile indices), `openMs` (absolute simulation time) and `warningMs` (duration). When present, show the group's distinct [unlock warning](zone-plan.md#two-stage-unlock-and-anti-hiding) for `openMs - warningMs <= elapsedMs < openMs`, independently of collapse warnings. Omission means no scheduled notices.

The initial map encodes barriers as solid `#`. On the first tick reaching each deadline, the server removes intact barriers before movement and reports floor `.` through normal map updates. Previously collapsed tiles stay holes. A simultaneous collapse sends only the final `~` for affected tiles. Always use the authoritative map for collision, including after resume.

#### Collapse and results (#107)

| Snapshot field | Meaning |
|---|---|
| `remainingMs` | Simulation time left until `matchDurationMs` (default 300 seconds). |
| `finalStage` | True once `elapsedMs` reaches `finalStageAtMs` (default 175 seconds). |
| `collapseWarning` | Null outside warning windows. During a warning, `{currentInset, nextInset}` defines the band of tiles about to collapse. By default (and whenever `match_start.collapseShape` is omitted or `"rectangle"`), it is the cells inside the `currentInset` rectangle and outside the `nextInset` rectangle. When `match_start.collapseShape` is `"coastline"` on the 100 × 100 `island` map, safe tiles at `inset` are the land cells with squared Euclidean distance `distSq` from exterior ocean (`#` connected to the border) satisfying `distSq * 10000 > (inset * 87)^2` that remain 4-connected through static non-`#` tiles to `(50, 50)` (plus provisionally safe `#` walls attached to them); the warning band is the cells safe at `currentInset` and not safe at `nextInset`. |
| `result` | Null while the match is running. The last snapshot carries `{winnerSquadId, reason}`. The reason is `last_squad`, `all_eliminated` or `time_limit`. A null winner means a draw. |
| `squadRank` | Final snapshots carry the recipient's squad rank as a positive integer. Older servers may omit it. |
| `standings` | Final snapshots carry all squads in rank order as `[{squadId, rank}, ...]`. Older servers may omit it. |

The last surviving squad wins in a multi-squad match. A match that starts with only one squad (for example when bot filling is disabled) does not end immediately with `last_squad`; it runs until that squad is eliminated (`all_eliminated` with `winnerSquadId: null`) or `time_limit`. If multiple squads are alive when time runs out, all surviving squads share first place and the result is a draw (`winnerSquadId: null`). Eliminated squads rank below survivors. Later elimination ticks rank higher. For squads eliminated on the same tick, compare their total hearts at the start of that tick, before collapse or bomb damage. Equal totals within the same group share a rank and subsequent ranks skip the occupied places (1, 1, 3). A tie for first is a draw.

**Symmetric island final.** Clients send `symmetricFinal=1` alongside `collapseShape=1`. When every human at match start supports both, the server includes optional boolean `symmetricFinal: true` in `match_start` for coastline matches, including on resume. Only wave 9 (inset 45) changes. Keep cells with `dx = abs(x - 49.5)`, `dy = abs(y - 49.5)`, `max(dx, dy) <= 7.5` and `dx + dy <= 10`. This clips fifteen cells off each corner of the central 16 × 16 square. All 196 cells belong to the 320-cell wave 8 mask. The other 124 cells form the warning band. The island map places pillars at the intersections of rows and columns 44, 48, 51 and 55 from match start. The four outer corners of this grid fall in wave 9. The remaining 12 pillars leave 184 walkable cells. If the field is absent or false, use the original rules above.

Collapse warnings last 5 seconds and leave tiles passable. By default, the arena shrinks by 5 inset steps starting at 60 seconds and repeating every 15 seconds through 180 seconds (9 waves). Each match takes and freezes its collapse schedule from the server's settings at match start (configurable live through the [admin API](../server/ADMIN.md#post-adminapiconfig)), so updates affect later matches without changing matches already in progress. Clients advertise coastline-collapse support with `?collapseShape=1` on `/ws`; the server enables `"coastline"` collapse for an `island` match (and includes optional `collapseShape: "coastline"` in `match_start`) only when every human client in the room advertises `collapseShape=1`, falling back to rectangular collapse otherwise so older clients never miss collapsing tiles. Exterior ocean tiles stay `#` under coastline collapse. Each collapsed cell becomes impassable, stops blasts and loses any bomb on it. Any player still on that cell is knocked out. The server resolves all eliminations for the tick before deciding the result.

#### Values and resolution

| Setting | Value |
|---|---|
| Arena | 100 × 100 tiles with solid and breakable walls. Each spawn has at least two adjacent floor tiles. Read dimensions and the initial grid from `match_start.map`. |
| Bomb fuse | 2000 ms (40 ticks), or 1200 ms (24 ticks) with [Fast Fuse](power-ups.md#kinds) (#320) |
| Blast reach | Up to 1 tile in each cardinal direction at the start, plus the origin, and up to 4 with [power-ups](power-ups.md). An unobstructed range-1 blast covers 5 tiles. |
| Active bombs per player | 1, up to 4 with power-ups |
| Health | 3 hearts at spawn, 1 heart lost per damaging tick |
| Invulnerability after surviving a hit | 1000 ms (20 ticks) |
| Explosion display | 650 ms (13 ticks) |

- Each tick resolves movement and bomb placement before detonations. Process placement attempts in ascending `playerId` order for both humans and bots. A floor tile can hold one active bomb, so the eligible player with the lowest `playerId` gets the tile. Assign increasing `bombId` values within the match as placements succeed. A bomb releases its owner's slot when it detonates.
- Players already on a tile when a bomb is placed can move off it. An active bomb blocks all movement into its tile, including a return by a player who left it. A blocked step updates `facing` and uses the usual movement cooldown, as with a wall. Players can enter the tile starting on the tick after detonation, subject to normal movement rules.
- A bomb placed on tick `T` starts with `fuseDurationMs` and `fuseRemainingMs` set to `2000` (40 ticks), or `1200` (24 ticks) when its placer holds Fast Fuse (#320), and counts down by 50 ms per tick. A chain reaction, Remote or an erupting volcanic vent can trigger it sooner. Otherwise the last bomb snapshot is on `T + 39` (or `T + 23` for Fast Fuse) with 50 ms left, and it detonates on `T + 40` (or `T + 24`). A bomb that detonates on its placement tick appears only as an explosion. An explosion starts with `remainingMs: 650` on detonation tick `D`, has 50 ms left on `D + 12` and is absent from `D + 13` onward.
- A solid wall stops a blast before its tile. A breakable wall is included in the blast and stops it there. Any bomb reached detonates immediately in the same tick. All blasts in that tick use the same pre-detonation walls. Destroyed walls become floor before the next tick.
- Damage happens on the detonation tick. Each bomb keeps the player who placed it as its owner, including when kicked or triggered by another bomb. Each blast can damage its own bomb's owner and opponents. Other members of that owner's squad are immune. A living player can take damage again when `elapsedMs >= invulnerableUntilMs`. A dropped connection leaves the player vulnerable for up to 10 seconds, as described in the [ghost rules](ghost-rules.md#disconnects-and-intentional-exits). Bombs they already placed still detonate.
- Everyone who reaches 0 hearts on the same tick is knocked out together. If several bombs can damage a player that tick, the lowest `bombId` among them supplies the cause. Record the resolved bomb ID as `knockout.bombId` and the credited attacker's player and squad IDs as `knockout.ownerPlayerId` and `knockout.ownerSquadId`. If a player moved that bomb by kicking it, the last successful kicker is the attacker. Otherwise the placer is the attacker. For example, if A's Bomb 1 triggers B's Bomb 2 and only Bomb 2 hits C, check C's immunity against B's squad. If that blast knocks C out, record Bomb 2 and B's player and squad IDs. If D had kicked Bomb 2 and moved it before the blast, record D's IDs instead.

### Errors

For `error.code`, the initial shared values are `INVALID_MESSAGE`, `UNSUPPORTED_VERSION`, `INVALID_NAME`, `ROOM_NOT_FOUND`, `ROOM_FULL`, `SQUAD_FULL`, `MATCH_ALREADY_STARTED`, `INVALID_ACTION` and `INTERNAL_ERROR`. On `join_room`, clients treat `SQUAD_FULL` and `ROOM_FULL` identically as a retryable capacity error. A valid code for a running match returns `MATCH_ALREADY_STARTED` regardless of room occupancy. A valid code for a lobby with every seat taken (`seatCount` equal to `maxSeats`) returns `ROOM_FULL`. Older servers that admitted one squad per room returned `SQUAD_FULL` instead. `switch_squad` to a full squad also returns `SQUAD_FULL`, without `requestId`; the player stays in their squad. The server may add codes later; an unknown code displays a generic failure message and still obeys `fatal`.

`INVALID_MESSAGE`, `INVALID_NAME`, `ROOM_NOT_FOUND`, `ROOM_FULL`, `SQUAD_FULL`, `MATCH_ALREADY_STARTED` and `INVALID_ACTION` are non-fatal (`fatal: false`); keep the connection open so the user can retry. After field validation, wrong-phase actions return `INVALID_ACTION`: this includes `client_ready` before joining or after match start, `create_room`/`join_room`/`find_match` on a connection that is already queued or has a seat, `resume_match` while queued or already in a room, and `cancel_matchmaking` when not queued. The exception is valid pre-match `input`, which is ignored as specified above. `UNSUPPORTED_VERSION` and `INTERNAL_ERROR` are fatal (`fatal: true`): send the error, then close the WebSocket. A client receiving a fatal error stops automatic reconnection for that connection, including reconnect logic introduced by #96; restarting requires explicit user action (and a compatible build for `UNSUPPORTED_VERSION`).

## Validation

Validate incoming client messages in this order, without coercion (transport/resource limits below apply first):

1. Require a text message containing valid JSON with a top-level object. Binary application messages, invalid JSON and non-object values (`[]`, `null`, numbers) return non-fatal `INVALID_MESSAGE`. WebSocket control frames are handled by the transport, not this validator. Invalid UTF-8 is a transport failure: close with code `1007`, without requiring a JSON error, as specified by [RFC 6455](https://www.rfc-editor.org/rfc/rfc6455#section-8.1).
2. Require `v` to be a non-negative safe integer. Missing `v`, `"0"`, fractions, booleans, negative or out-of-range values return non-fatal `INVALID_MESSAGE`. A valid integer `v` other than `0` returns fatal `UNSUPPORTED_VERSION` before checking `type` or message-specific fields; the error itself uses `v: 0`.
3. Require a known string `type`, all its required fields and their declared types/bounds. Missing or wrongly typed fields (including non-string `displayName`/`inviteCode`) return non-fatal `INVALID_MESSAGE`. All integer fields require safe integer values; fractions, out-of-range values and numeric strings are invalid.
4. Validate string contents as below, then phase and room/squad availability. Valid pre-match `input` is ignored only after the structural checks; malformed input still receives `INVALID_MESSAGE`.

Trim surrounding whitespace from `displayName`, then require 1–24 Unicode code points and no control characters (U+0000–U+001F or U+007F–U+009F). For Node.js, count code points with `Array.from(displayName).length`, not UTF-16 string `.length`. Invalid string contents return `INVALID_NAME`; broadcast the normalized name. When a player enters a room whose current members already use that `displayName` (case-insensitively)—including when entering a `play_again` lobby—the server disambiguates the new seat by appending ` (2)`, ` (3)`, and so on (trimming the base name from the right as needed to stay within 24 Unicode code points) until unique within that room; bots also avoid all human names. Trim surrounding whitespace from `inviteCode`, uppercase ASCII letters, then require exactly six ASCII letters or digits (`[A-Z0-9]{6}`); malformed or unknown codes return `ROOM_NOT_FOUND`. The server generates and returns codes in that canonical form.

For #103, Godot’s `JSON.parse_string()` represents JSON numbers as floats. After checking numeric fields are integral and within bounds, cast IDs, coordinates and counters with `int()`, especially before using `playerId` as a `Dictionary` key. Do not reject valid JSON numbers merely because Godot decoded them as floats.

The server must bound inbound message bytes and sustained per-connection message rate, including invalid messages and failed joins. Rate limiting must allow bursts caused by buffered TCP delivery after a short network stall (for example, use a token bucket with a burst allowance); receiving multiple inputs in one tick is not itself a violation. Close oversized messages with WebSocket code `1009` and sustained rate-limit violations with `1008`; no JSON error is required. Concrete limits belong to the server implementation and must accommodate ordinary key changes, held-input heartbeats and short network stalls. When a client falls behind, the server may step down that connection's snapshot rate (down to 5 Hz) without dropping map changes, `bomb_hits` or knockouts; if its outgoing send buffer still overflows, close with code `4002` so the client reconnects and resumes instead of stopping permanently (#445).

Godot's [default WebSocket receive buffer](https://docs.godotengine.org/en/stable/classes/class_websocketpeer.html#class-websocketpeer-property-inbound-buffer-size) is 65,535 bytes. The 99-seat test arena sends roughly 8 KiB per snapshot at 20 Hz. The Godot client sets a 4 MiB inbound buffer before connecting. A hidden web tab can queue an entire room’s worth of join and ready updates ahead of `match_start` and the first snapshots. The buffer covers a typical 99-player fill but cannot guarantee delivery during an indefinite pause. Remeasure `match_start` and snapshots when the map or player state grows, and verify delivery in the Web export.

Do not put internal errors, IP addresses or reconnect tokens into messages or logs shown to users.

### Play again and connection reuse (#147)

A knocked-out player in a running match (`hp == 0`), or any player in a finished match, can send `play_again` with a fresh `requestId` to leave the current room without waiting for its match to end and enter a new play-again lobby on the same WebSocket connection:

- The server invalidates any binary `resumeToken` for the old match, fades an active ghost out to `spectating` for remaining players in the old match, and removes the connection from the old room. Other players in the old match continue unaffected; the old room is discarded only when no connected or resumable members remain.
- The server seats the player in an open play-again lobby that has a free seat and is not already on its start tick, or creates a new one. Players from the same previous room and squad keep the same squad in the new lobby while it has a free seat.
- The server resets input sequence tracking (`highestSeq` and `ackSeq` return to `0`) and match snapshot state for the connection, then replies with `joined` (echoing `requestId`) for the new lobby. The client resets its local input `seq` to `0`, opens the new lobby and sends `client_ready: true` as usual.
- Unlike an ordinary lobby that waits for `maxSeats` players before starting an automatic countdown, a play-again lobby starts its countdown (default 5 seconds) as soon as every member in the lobby is ready, even when the lobby is not full. When the countdown finishes (or the host sends `start_match`), bots fill the remaining seats according to the server's bot-fill settings (up to 99 players by default) and the new match starts with `tick: 0` and `ackSeq: 0`.
- Reconnection behaviour belongs to #96 (2.3). A fresh `join_room` after a match begins still returns `MATCH_ALREADY_STARTED`.

### Shared playtest lobby (#417)

For organised playtests, opening the web build with `?room=playtest` (for example `https://cs778.gaoharry.com/dev/?room=playtest`) sends `join_playtest` automatically using the player's saved or random display name and character:

- **On-demand creation and sharing.** The first player to send `join_playtest` creates the playtest lobby (`playtest: true`); subsequent `join_playtest` requests join that same lobby. Because it is created on demand, the fixed link keeps working after any server restart or redeploy. `join_room` with a six-character invite code never admits players into a playtest room (`ROOM_NOT_FOUND`).
- **Capacity and running-match refusal.** The playtest lobby uses the same `maxSeats` (`roomCapacity`) limit as `create_room`. When it is full, `join_playtest` returns non-fatal `ROOM_FULL` (echoing `requestId`). While a playtest match is running (`phase === "playing"`), fresh `join_playtest` requests (without `squadId`) return non-fatal `MATCH_ALREADY_STARTED` (echoing `requestId`), even if knocked-out players have already entered the waiting lobby for the next match. Lobby reconnects (carrying `squadId`) bypass that refusal so players waiting in the next playtest lobby after **Play again** can rejoin if their connection drops while the previous match is still running.
- **Admin-only start.** Nobody in the playtest lobby is host (`lobby_state.hostPlayerId` is `null` and `lobby_state.playtest` is `true`). `start_match` from any player returns non-fatal `INVALID_ACTION`, and no automatic countdown ever starts (`countdownMs` stays `null`), even when the lobby is full and everyone is ready. Only an admin starting the room through `POST /admin/api/match/start` begins the match.
- **Playtest URL.** `joined` includes `playtest: true` and an `inviteUrl` with `?room=playtest`. The web client builds the shareable link from its current page by setting `room=playtest` and clearing any `invite` query parameter or fragment.
- **Play again.** When a knocked-out or finished player in a playtest match sends `play_again`, the server places them into the shared playtest lobby (joining an existing open playtest lobby or creating one, keeping former squadmates together while a seat is free) instead of an auto-starting `play_again` lobby. The playtest lobby waits for an admin to start the next match. If the playtest lobby is already at `maxSeats`, `play_again` returns non-fatal `ROOM_FULL` (echoing `requestId`).

```json
{"v":0,"type":"join_playtest","requestId":1,"displayName":"Boni","character":"knight"}
```

```json
{"v":0,"type":"joined","requestId":1,"roomId":"room-9","inviteCode":"PT12AB","inviteUrl":"https://cs778.gaoharry.com/dev/?room=playtest","playerId":1,"squadId":4,"tickRateHz":20,"playtest":true}
```

```json
{"v":0,"type":"lobby_state","roomId":"room-9","phase":"lobby","seatCount":1,"maxSeats":27,"countdownMs":null,"hostPlayerId":null,"playtest":true,"squadId":4,"squadMembers":[{"playerId":1,"displayName":"Boni","ready":true,"character":"knight"}],"squads":[{"squadId":4,"members":[{"playerId":1,"displayName":"Boni","ready":true,"character":"knight"}]}]}
```

### Matchmaking queue (#369)

See [Matchmaking rules](matchmaking-rules.md) for the wait cap, bot filling, squad seating and lobby behavior implemented by #372 (server) and #373 (client).

- **Joining the queue.** A not-yet-admitted connection sends `find_match` with `requestId`, `displayName` and optional `character`. Validation matches `create_room` (`INVALID_MESSAGE` for structural errors, `INVALID_NAME` for bad display names, unknown `character` ignored so the server assigns a random one at match start). Sending `find_match`, `create_room` or `join_room` while already queued or already in a room returns non-fatal `INVALID_ACTION` (echoing `requestId`). Sending `resume_match` while queued also returns non-fatal `INVALID_ACTION` (without `requestId`).
- **Admission timeout.** Entering the matchmaking queue satisfies the pre-admission deadline so waiting in the queue never triggers WebSocket close code `1008`. If the player later cancels without closing the socket, the server re-arms the admission deadline until the connection queues or joins a room.
- **Queue progress (`queue_status`).** While a connection remains waiting in the queue, the server sends `queue_status` on queue entry and sends updates (coalesced to at most once per tick) whenever `queuedCount` changes or the displayed wait second (`ceil(remainingMs / 1000)`) changes. Each queued connection receives its own `find_match` `requestId` in `queue_status` (built per recipient rather than sharing one payload). `queuedCount` is capped to the current batch size (`1` to `targetCount`); `targetCount` equals `roomCapacity` (`99` by default); `maxWaitMs` is the configured wait cap (`15000` by default); and `remainingMs` is the remaining whole milliseconds rounded up until the current batch launches. When a batch launches—either on timer expiry or when the `roomCapacity`-th player triggers an immediate launch—the server goes straight to `joined` + `lobby_state`; a final `queue_status` with `remainingMs: 0` is not required, so the `roomCapacity`-th player may receive `joined` directly with no intermediate `queue_status`.
- **Cancelling or disconnecting.** Sending `cancel_matchmaking` while queued removes the connection from the queue immediately, replies with `matchmaking_cancelled` (echoing the cancelled `find_match` `requestId`), recalculates the batch deadline from the oldest remaining queued player, and updates remaining queued players. Sending `cancel_matchmaking` when not queued (including if a match just formed) returns non-fatal `INVALID_ACTION`. Closing or dropping the WebSocket while queued removes the player from the queue immediately without sending `matchmaking_cancelled`; on a drop before `joined`, the client (#373) returns to the start screen with a retryable error rather than silently re-queueing (and never auto-reconnects on close codes `1007`, `1008` or `1009`).
- **Match found (`joined` + `lobby_state`).** When the queue reaches `roomCapacity` humans or the oldest queued player has waited `maxWaitMs`, the server places the batch (up to `roomCapacity` players in FIFO order) into a matchmade lobby (separate from `play_again` lobbies, logging `match_start` with `reason: "matchmaking"`), assigns squads of 3 in arrival order, and sends each player the standard `joined` (echoing their `find_match` `requestId`) followed by `lobby_state`. No new lobby message type is introduced; clients enter the lobby screen and send `client_ready: true` as usual. The matchmade lobby starts a fixed 5-second countdown immediately on creation and starts the match unconditionally when it expires (even if some seats are not ready); departures, `join_room` reconnects/joins (accepted while `phase === "lobby"` and `seatCount < maxSeats`) and `client_ready: false` do not pause or reset the countdown. The host can still send `start_match` early once every member in the lobby is ready.
- **Backward compatibility.** These messages are additive in JSON v0. An older server that does not implement matchmaking replies to `find_match` with non-fatal `INVALID_MESSAGE` and omits `requestId` (since older `server/src/protocol.js` only echoes `requestId` for `create_room`, `join_room` and `play_again`). Clients (#373) should therefore handle an unmatched `INVALID_MESSAGE` while a `find_match` request is pending, report the error on the start screen and keep **Create Room** and **Join Room** available.

```json
{"v":0,"type":"find_match","requestId":1,"displayName":"Boni","character":"knight"}
```

```json
{"v":0,"type":"queue_status","requestId":1,"queuedCount":4,"targetCount":99,"remainingMs":12000,"maxWaitMs":15000}
```

```json
{"v":0,"type":"cancel_matchmaking"}
```

```json
{"v":0,"type":"matchmaking_cancelled","requestId":1}
```

## Original walking-skeleton example (before #99)

This historical example predates 99-seat filling and the host's `start_match`. The messages show one room, two players and a three-tile test map. The lobby messages use the current fields, and `squads` lists all nine squads of this example room configured for 27 people. The server sends `joined` to each client, and `lobby_state`/`match_start`/`snapshot` to both; one recipient is shown for those repeated messages. For illustration, the example server allows one tile step in the first 50 ms tick; actual movement speed is a separate game setting.

Client A creates a room; client B joins the returned invite code:

```json
{"v":0,"type":"create_room","requestId":1,"displayName":"Boni"}
```

```json
{"v":0,"type":"joined","requestId":1,"roomId":"room-7","inviteCode":"AB12CD","inviteUrl":"https://cs778.gaoharry.com/dev/?invite=AB12CD","playerId":12,"squadId":4,"tickRateHz":20}
```

```json
{"v":0,"type":"join_room","requestId":1,"inviteCode":"AB12CD","displayName":"Harry"}
```

```json
{"v":0,"type":"joined","requestId":1,"roomId":"room-7","inviteCode":"AB12CD","inviteUrl":"https://cs778.gaoharry.com/dev/?invite=AB12CD","playerId":13,"squadId":4,"tickRateHz":20}
```

```json
{"v":0,"type":"lobby_state","roomId":"room-7","phase":"lobby","seatCount":2,"maxSeats":27,"countdownMs":null,"hostPlayerId":12,"squadId":4,"squadMembers":[{"playerId":12,"displayName":"Boni","ready":false},{"playerId":13,"displayName":"Harry","ready":false}],"squads":[{"squadId":4,"members":[{"playerId":12,"displayName":"Boni","ready":false},{"playerId":13,"displayName":"Harry","ready":false}]},{"squadId":9,"members":[]},{"squadId":15,"members":[]},{"squadId":21,"members":[]},{"squadId":26,"members":[]},{"squadId":30,"members":[]},{"squadId":38,"members":[]},{"squadId":41,"members":[]},{"squadId":47,"members":[]}]}
```

Each client sends `{"v":0,"type":"client_ready","ready":true}`. Intermediate readiness updates use `lobby_state` (omitted here). On the final ready input, this example server starts immediately and skips the final ready-state `lobby_state`:

```json
{"v":0,"type":"match_start","matchId":"match-1","tick":0,"map":{"width":3,"height":1,"tiles":"..."},"roster":[{"playerId":12,"squadId":4,"displayName":"Boni","character":"knight"},{"playerId":13,"squadId":4,"displayName":"Harry","character":"mask_frog"}]}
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
