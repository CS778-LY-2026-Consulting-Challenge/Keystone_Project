# Binary match snapshots (#113)

The Godot client and the load tool (`loadtest/fake-players.js`) request [version 9](#version-9-only-what-is-near-each-player-366) with `?snapshot=binary-v2&squadRank=1&standings=1&collapseShape=1&symmetricFinal=1&powerUps=1&heal=1&bombPass=1&fastFuse=1&curses=1&aoi=1` on `/ws`. Without `aoi=1` the same options select version 7.

In a [free movement match](protocol-v0.md#free-movement-360), adding `freeMove=1` to the version 7 options selects [version 8](#version-8-free-movement-360). With both `aoi=1` and `freeMove=1`, the server sends version 9 with the `freeMove` flag and version 8 player records. In a grid match or without `freeMove=1`, each player record carries the centre tile as before.

Both `aoi=1` and `freeMove=1` need `curses=1`. Without `curses=1` (Mischief Skull tiles and active curses, #322) the server sends version 6, without `heal=1` (healing tile cooldowns, #144) version 5, and without `powerUps=1` ([power-ups](power-ups.md), #145) version 4. `bombPass=1` (tile `w` and flag bit 4, #318) and `fastFuse=1` (tile `f` and flag bit 6, #320) both need `powerUps=1`. On the island map, `collapseShape=1` opts into coastline-shaped collapse and `symmetricFinal=1` into its centered final octagon.

Older servers ignore unknown query parameters. Clients can request version 3 with `?snapshot=binary-v2&squadRank=1`, version 2 with rectangular collapse with `?snapshot=binary-v2`, or version 1 with `?snapshot=binary`. A connection without either snapshot option uses the JSON snapshot format in [Protocol v0](protocol-v0.md). Control messages, including input and `match_start`, remain JSON v0.

For a binary connection, `match_start` includes the current tick, ordered roster, `map.width`, `map.height` and a private `resumeToken`. The first binary snapshot carries the map tiles. The roster order is fixed for the match, and the snapshot identifies players by their zero-based index in that roster. Godot takes `matchId` from `match_start` and calculates `elapsedMs` using the tick rate from `joined`.

## Frame layout

Integers are unsigned, little-endian and packed without padding.

| Section | Fields |
|---|---|
| Header (14 bytes) | `version: u8` (1 to 8; version 9 [differs](#version-9-only-what-is-near-each-player-366)), `tick: u32`, `ackSeq: u64`, `playerCount: u8` |
| Players (6 bytes each) | `rosterIndex: u8`, `x: u16`, `y: u16`, `facing: u8` (`0` up, `1` down, `2` left, `3` right). Version 8 sends `px`, `py` and `flags` in the same bytes, as described [below](#version-8-free-movement-360). |
| Map header (9 bytes) | `mode: u8` (`0` delta, `1` full), `baseTick: u32`, `tileCount: u32` |
| Map data | A full map stores one row-major ASCII byte (`.`, `#`, `+`, plus `~` since version 2, plus the power-up tiles `b`, `r`, `s`, `k`, `p`, `h`, `d`, `x` and `t` since version 5, `w` with `bombPass=1`, `f` with `fastFuse=1`, and Mischief Skull `c` since version 7) per cell. A delta stores `index: u32, tile: u8` per changed cell and assigns the cell's current value. |
| Combat (at least 6 bytes) | Bomb, explosion and player combat state sections described below. |
| Match state (11 bytes since version 2) | `remainingMs: u32`, `currentInset: u16`, `nextInset: u16`, `finalStage: u8`, `resultReason: u8`, `winnerRosterIndex: u8`. |
| Rank (1 byte since version 3) | `squadRank: u8`. Zero while playing, then the recipient's squad rank. |
| Standings (since version 4) | `standingCount` entries of `(rosterIndex: u8, rank: u8)`, then trailing `standingCount: u8`. `standingCount` is zero while playing; on the final snapshot `standings` lists every squad in rank order. |
| Power-ups (since version 5) | `powerUpCount` entries of `(rosterIndex: u8, bombs: u8, range: u8, speed: u8, flags: u8)`, then trailing `powerUpCount: u8`. `flags` bit 0 (`0x01`) is kick, bit 1 (`0x02`) shield, bit 2 (`0x04`) remote, bit 3 (`0x08`) pierce, bit 4 (`0x10`) bomb pass (sent only with `bombPass=1`, #318), bit 5 (`0x20`) throw glove (#319) and bit 6 (`0x40`) fast fuse (sent only with `fastFuse=1`, #320). Players absent from this list have the starting power-ups: 1 bomb, range 1, speed 0, no kick, shield, remote, pierce, bomb pass, throw glove or fast fuse. Each snapshot replaces them all. |
| Healing tiles (since version 6) | `healCount` entries of `(x: u16, y: u16, remainingMs: u16)`, then trailing `healCount: u16`. These are the snapshot's `healCooldowns` (#144): healing tiles that are resting, in row order. `remainingMs` is at least 1. Ready tiles are left out, so `healCount` is usually 0. |
| Curses (since version 7) | `curseCount` entries of `(rosterIndex: u8, curseType: u8, remainingMs: u16)`, then trailing `curseCount: u8`. `curseType` is `1` for `reverse`, `2` for `slow`, `3` for `no_bomb` and `4` for `auto_bomb`. `remainingMs` is at least 1. Players absent from this list have no active curse. Each snapshot replaces them all. |

The combat section has three consecutive lists. Each starts with a `u16` count.

- **Bombs and explosions.** Each entry contains `id: u32, x: u16, y: u16, remainingMs: u16, durationMs: u16, cellCount: u8`, then `cellCount` pairs of `x: u16, y: u16`. Bomb entries describe the fuse and preview cells. Explosion entries describe the display duration and actual blast cells.
- **Player combat state.** Each entry contains `rosterIndex: u8, hp: u8, invulnerableUntilMs: u64`. An entry with zero HP also carries `knockoutTick: u32, bombId: u32, ownerRosterIndex: u8`. The credited attacker's player and squad IDs come from the roster. The index identifies the last player to move the bomb with a kick, or the placer if it was never moved. Players absent from this list have three hearts and an invulnerability deadline of zero. Each snapshot replaces all combat state.

Versions 2 and later use `~` for holes in full maps and deltas. In a collapse knockout, `bombId` is 0 and `ownerRosterIndex` is 255. Version 1 clients receive holes as solid walls and skip players eliminated by collapse. Clients below version 5 receive power-up tiles as floor. Clients on version 5 or later filter `w`/bit 4 (`bombPass=1`) and `f`/bit 6 (`fastFuse=1`) independently: without `bombPass=1` they receive `w` as floor and never bit 4, without `fastFuse=1` they receive `f` as floor and never bit 6, and players whose visible power-ups all match the starting values are omitted. Clients below version 7 receive Mischief Skull tiles (`c`) as floor and omit the curse section. Each bomb entry carries its own `durationMs` (2,000 ms normally or 1,200 ms for Fast Fuse bombs) and `remainingMs` across all snapshot versions.

In the match state section, `nextInset = 0` means there is no collapse warning. Otherwise `currentInset` and `nextInset` describe the collapsing warning band as in Protocol v0 (rectangular inset by default, or connectivity-pruned coastline collapse when `match_start.collapseShape` is `"coastline"`). The optional JSON `match_start.symmetricFinal` changes the final mask as specified in [Protocol v0](protocol-v0.md#collapse-and-results-107) without changing the binary fields. `finalStage` is 0 or 1. The result reason is 0 while playing, 1 for last squad, 2 for all eliminated, or 3 for time limit. The winner roster index identifies a player in the winning squad. It is 255 for draws and active matches. Version 2 only carries a winner for the last-squad result.

The player section replaces the previous state. `ackSeq` confirms processed player input. The client sends a separate `{"v":0,"type":"snapshot_ack","tick":n}` at least five times per second while applying snapshots. It sends the first full-map ACK immediately. A delta is usable once the client has applied a map at `baseTick` or later. A recipient's full map establishes a new baseline on its ordered WebSocket, so an ACK crossing that frame does not trigger another full map. For ordinary deltas, the server resends each cell changed after the acknowledged baseline with its latest value.

## Version 8: free movement (#360)

Version 8 has the same sections, in the same order, as version 7. Only the player record changes, and it is still 6 bytes:

| Field | Type | Meaning |
|---|---|---|
| `rosterIndex` | `u8` | As in version 7. |
| `px` | `u16` | Horizontal position in 1/240 tile units, from `0` to `(width - 1) * 240`. |
| `py` | `u16` | Vertical position in 1/240 tile units, from `0` to `(height - 1) * 240`. |
| `flags` | `u8` | Bits 0–1 (`0x03`): facing, `0` up, `1` down, `2` left, `3` right, as in earlier versions. Bit 2 (`0x04`): `moving`, the position changed this tick. Bit 3 (`0x08`): `pushing`, the player pressed into `#`, `+` or the map edge without moving this tick. Bits 4–7 are `0`. |

- Tile `(x, y)` has its centre at `(x * 240, y * 240)`, and a player's centre tile is `(floor((px + 120) / 240), floor((py + 120) / 240))`. [Free movement](protocol-v0.md#free-movement-360) defines the units, `moving` and `pushing`.
- A `u16` holds positions on maps up to 273 tiles wide and high (`272 * 240 = 65,280`). The server does not run free movement on a larger map.
- A decoder rejects a frame with a position outside the map ranges above or a reserved bit set. Any integer `(px, py)` inside `[0, (width - 1) * 240] × [0, (height - 1) * 240]` is valid, including off-lane positions such as four-tile intersections.
- Bomb, explosion, heal and tile positions stay in whole tiles.

## Version 9: only what is near each player (#366)

Version 9 carries the players, bombs, explosions and healing tiles near the recipient's focal point, and leaves out what the client already has. It has the same sections in the same order as version 7, and the same match state, rank, standings, power-up, healing and curse layouts. The sections differ as follows. Integers are little-endian, as before.

| Section | Version 9 |
|---|---|
| Header (15 bytes) | `version: u8` (9), `tick: u32`, `ackSeq: u64`, `flags: u8`, `playerCount: u8`. `playerCount >= 1` and the recipient’s own record is mandatory. `flags` bit 0 is `fullEntityState`; bit 1 is `hasResult` and must agree with the match state. Bit 2 (`0x04`) is `freeMove`. Bit 3 (`0x08`) is `skills`: the frame ends with the class skills section below, sent only to clients with `skills=1` (#430). Bits 4 to 7 are `0`. |
| Alive mask | `ceil(rosterLength / 8)` bytes, 13 for 99 players. Bit `i % 8` of byte `floor(i / 8)` is `1` when the player at roster index `i` has `hp > 0`. Bits past the roster are `0`. Clients count the living players and list the ones they can watch from the mask, including those the frame leaves out. |
| Players (6 bytes each) | Every player in the frame uses the [version 8 record](#version-8-free-movement-360) when `freeMove` is set, otherwise the version 7 record. A carried player has 3 hearts when the mask lists them alive and 0 otherwise, unless a combat state says more. |
| Map header | `mode: u8`, `baseTick: u32`, `tileCount: u16` (7 bytes). On a map of more than 65,535 cells `tileCount` is a `u32` (9 bytes). |
| Map data | A full map as in version 7. A delta entry is `index: u16, tile: u8` (3 bytes), or `index: u32, tile: u8` on a map of more than 65,535 cells. |
| Bombs | `count: u16`, then 13 bytes for each bomb near the focal point: `bombId: u32, x: u16, y: u16, fuseRemainingMs: u16, fuseDurationMs: u16, rangeAndFlags: u8`. Bits 0 to 5 of `rangeAndFlags` are the blast range, bit 6 is set for a pierce bomb and bit 7 is `0`. There are no blast cells: the client works them out from its map, the range and the pierce flag, with the [bomb rules](bomb-rules.md). |
| Explosions | `count: u16`, then each explosion this frame carries: `explosionId: u32, x: u16, y: u16, remainingMs: u16, durationMs: u16, cellCount: u8`, then `cellCount` pairs of `dx: i8, dy: i8`, each cell relative to `(x, y)`. |
| Player combat state | `count: u16`, then an entry for each carried living player with fewer than 3 hearts or still invulnerable: `rosterIndex: u8, hp: u8, invulnerableMs: u16`, the invulnerability left at this tick. A client that needs the deadline adds `invulnerableMs` to the tick's `elapsedMs`. A carried knocked-out player has an entry with `hp: 0`, `invulnerableMs: 0` and the version 7 knockout record (`knockoutTick: u32, bombId: u32, ownerRosterIndex: u8`) only until the client acknowledges a tick at or after the first frame with that record. After that the client fills in the record it kept. Entries with `hp > 0` are for players the mask lists alive, and entries with `hp: 0` for players it does not. |
| Power-ups, curses | As in version 7, for the carried players only. |
| Class skills (only with the `skills` flag, #430) | After the curses: `skillCount` entries of 8 bytes, then trailing `skillCount: u8`. Entry: `rosterIndex: u8`, `state: u8`, `readyInMs: u16`, `stateMs: u16`, `a: u8`, `b: u8`. Bits 0 to 6 of `state` are `0` (none), `1` armed, `2` flying, `3` hidden, `4` riding or `5` holding; bit 7 (`0x80`) is the shield from a squadmate's Mushy. For `riding`, `a` is the host's roster index; for `holding`, `a` is the number of bombs; for `flying`, `a` and `b` are where the head lands, as signed bytes from the player's tile. Otherwise both are `0`. Carried players absent from the list have their skill ready and idle; a player who is not carried has no skill state. The fields mean the same as the JSON [`skill`](protocol-v0.md#class-skills-430). |
| Healing tiles | As in version 7, for the tiles near the focal point only. |

**The focal point** is the recipient's player while they are alive, playing as a ghost or choosing a knockout action (`choosing`). Once the server confirms `spectating`, the focus follows the player selected by the JSON [`spectate_target`](protocol-v0.md#client--server) message for as long as that player is alive. If no living target is selected, the focus is the living squadmate with the lowest `playerId`, then the living player with the lowest `playerId`, as the spectator view picks by default. The server centers the 30 × 18 tile camera on that player and clamps its center to the map limits (x from 15 to width − 16, y from 9 to height − 10). On an axis no larger than the viewport it uses half the map size rounded down. "Near" means within 24 tiles horizontally and 16 vertically of this center for players, or 28 and 20 for bombs, explosions and healing tiles.

**Players in a frame:**

- The recipient's own player, even after knockout.
- Every living player and active ghost near the focal point.
- Squadmates, living or ghosts, wherever they are, on ticks that are a multiple of 5 (4 Hz), for the minimap and the squad markers.
- Knocked-out players who are not ghosts stay where they fell, so the client keeps them. Each one is in the frames from when it comes near the focal point, or from its knockout if it is the recipient's own, a squadmate's or one credited to the recipient, until the client acknowledges a tick at or after the first of those frames. The recipient's own knocked-out player always comes in a frame with `fullEntityState`.

**Explosions in a frame:** those near the focal point that started after the latest acknowledged tick or newer full-map baseline. A client keeps each explosion and counts its `remainingMs` down until it ends, instead of removing it when a frame leaves it out.

**`fullEntityState`** is set on the first frame of a match for this connection, after a resume or `snapshot_sync`, and when the focal player changes. The frame then has every player and explosion near the focal point, every knocked-out player near it and every squadmate, with every knockout record. The client drops the knocked-out players, knockout records and explosions it kept and starts again from this frame.

**The frame with the result** (`hasResult`) is the last one of the match, so it is not limited to the focal point. It has `fullEntityState` and carries every player, living, ghost or knocked out, with every knockout record, and every bomb, explosion and healing tile on the map, like version 7. The results screen can then watch any survivor, however far away, without another frame. A resume or `snapshot_sync` of a finished match gets the same frame again.

A client keeps, between frames: knocked-out players who are not ghosts; squadmates, living or ghosts, while the mask lists them alive or they are ghosts; every knockout record; and explosions until they end. Other players are only there while frames carry them. `keepAoiEntities` in `snapshot-reader.js` and `SnapshotCodec.keep_aoi_entities()` in the Godot client follow these rules.

## Pause and recovery

- **Adaptive snapshot rate (#445).** When a connection falls behind — either its outgoing send buffer reaches 32 KiB or its binary ACKs lag at least 8 ticks and keep growing (or stay at least 20 ticks behind) for 1 second — the server steps that connection's snapshot rate down from 20 Hz to 10 Hz (every 2 ticks), and down to 5 Hz (every 4 ticks) at minimum, with a 1-second cooldown between step-downs. Once the send buffer drains to 8 KiB or below and ACKs keep up for 3 consecutive seconds, the server steps back up one level at a time (5 → 10 → 20 Hz). Initial tick-0 snapshots, `snapshot_sync` replies, resumed full snapshots and final match-result snapshots are never skipped; map deltas still cover every changed cell since the client's baseline, `ghost_state` and combat stats send whenever their revision is ahead, and `bomb_hits` from skipped ticks are merged and flushed before the next sent snapshot. Other players in the match keep receiving 20 Hz snapshots.
- After 1 second without ACK progress, the server pauses snapshots to that connection. Other clients and the simulation continue. During a [start countdown](protocol-v0.md#start-countdown) there is nothing new to acknowledge, so the server starts this second again when the countdown ends. A foreground client sends `{"v":0,"type":"snapshot_sync","tick":n}` with its last applied tick. Use `-1` when there is no usable map. The server replies immediately with current entities and the required tiles, with a 250 ms cooldown between sync responses. If the reported tick does not advance the ACK, the client must apply and acknowledge the reply to restart the regular stream. The server keeps up to 100 ticks of map history and sends a full map when the baseline is older.
- After a dropped connection (including an overloaded send buffer closed with code `4002`, #445), the client opens a new binary connection and sends `{"v":0,"type":"resume_match","token":"<resumeToken>"}`. The server reattaches the player and replies with `match_start` and a full snapshot. A player who is still alive and resumes within the 10-second grace period continues playing. After a knockout, the [ghost rules](ghost-rules.md#disconnects-and-intentional-exits) determine which mode the player resumes in. Input sequence numbers restart on this socket. If the old socket was still open, it closes with code `4000` and stops reconnecting. After 30 seconds disconnected, the seat expires. The token is private and must stay out of UI and logs.

Clients using `ghosts=1` with `snapshot=binary-v2` (including version 6 with healing, version 7 with curses and version 9) receive [ghost state](protocol-v0.md#ghost-play-111) as separate JSON messages before their snapshots. Ghost mode is carried by the JSON message. Like a collapse knockout, a disconnect knockout uses `bombId = 0` and `ownerRosterIndex = 255` in versions 2 and later and is omitted from version 1 frames. The JSON ghost state identifies the disconnect cause for clients with ghost controls.

Clients using `hits=1` receive [`bomb_hits`](protocol-v0.md#bomb-hit-feedback-238) the same way, as separate JSON messages before the snapshot of the tick they describe (#238).

An intentional exit uses the WebSocket close code `4001` (Leave match). The server releases the seat and invalidates its token. A later resume with that token receives `MATCH_RESUME_EXPIRED`.

## Size check

The server test `binary-snapshots.test.js` measures application payloads with 99 players and a 100×100 map. For version 1, a frame with no tile changes is **623 bytes**, a frame with one changed tile is **628 bytes**, and a full-map frame is **10,623 bytes**. Version 2 adds the 11-byte match state section (**634**, **639**, and **10,634 bytes** respectively). A version 8 frame is the same size as the version 7 frame for the same match state: free movement adds no bytes. These sizes exclude WebSocket framing and assume no active bombs, explosions or non-default player combat state.

A version 9 frame with no tile changes, no bombs or explosions and only the recipient's player is **64 bytes** for 99 players, plus 6 bytes for each other player near the focal point. Setting `freeMove` adds no bytes to the header or player records. In a 99-player island match with bots, version 9 frames averaged about 12% of the version 7 frames for the same match.

When a delta would take at least as many bytes as the full map, one byte a cell, the server sends the full map instead, in every version.
