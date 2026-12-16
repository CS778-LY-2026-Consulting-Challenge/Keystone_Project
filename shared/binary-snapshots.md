# Binary match snapshots (#113)

The Godot client and the load tool (`loadtest/fake-players.js`) request version 7 with `?snapshot=binary-v2&squadRank=1&standings=1&collapseShape=1&symmetricFinal=1&powerUps=1&heal=1&bombPass=1&fastFuse=1&curses=1` on `/ws` (`collapseShape=1` opts into coastline-shaped collapse on the `island` map, `symmetricFinal=1` into its centered final octagon, `powerUps=1` into [power-ups](power-ups.md), #145, `heal=1` into healing tile cooldowns, #144, which needs `powerUps=1`, `bombPass=1` into Bomb Pass tile `w` and flag bit 4, #318, `fastFuse=1` into Fast Fuse tile `f` and flag bit 6, #320, both also needing `powerUps=1`, and `curses=1` into Mischief Skull tiles `c` and active player curses, #322, which needs `heal=1`). Without `curses=1` the server serves version 6, without `heal=1` version 5, and without `powerUps=1` version 4. Older servers ignore unknown query parameters and serve version 6, 5, 4 or 3 (`?snapshot=binary-v2&squadRank=1`) or version 2 with rectangular collapse (`?snapshot=binary-v2`). Clients can request version 1 with `?snapshot=binary`. Adding `freeMove=1` to the version 7 options selects [version 8](#version-8-free-movement-360) for [free movement](protocol-v0.md#free-movement-360) (#360). In a free movement match, a client without `freeMove=1` gets its usual version with each player's centre tile. A connection without either snapshot option uses the JSON snapshot format in [Protocol v0](protocol-v0.md). Control messages, including input and `match_start`, remain JSON v0.

For a binary connection, `match_start` includes the current tick, ordered roster, `map.width`, `map.height` and a private `resumeToken`. The first binary snapshot carries the map tiles. The roster order is fixed for the match, and the snapshot identifies players by their zero-based index in that roster. Godot takes `matchId` from `match_start` and calculates `elapsedMs` using the tick rate from `joined`.

## Frame layout

Integers are unsigned, little-endian and packed without padding.

| Section | Fields |
|---|---|
| Header (14 bytes) | `version: u8` (1 to 8), `tick: u32`, `ackSeq: u64`, `playerCount: u8` |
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

Versions 2 and later use `~` for holes in full maps and deltas. In a collapse knockout, `bombId` is 0 and `ownerRosterIndex` is 255. Version 1 clients receive holes as solid walls and skip players eliminated by collapse. Clients below version 5 receive power-up tiles as floor. Version 5, 6 and 7 clients filter `w`/bit 4 (`bombPass=1`) and `f`/bit 6 (`fastFuse=1`) independently: without `bombPass=1` they receive `w` as floor and never bit 4, without `fastFuse=1` they receive `f` as floor and never bit 6, and players whose visible power-ups all match the starting values are omitted. Clients below version 7 receive Mischief Skull tiles (`c`) as floor and omit the curse section. Each bomb entry carries its own `durationMs` (2,000 ms normally or 1,200 ms for Fast Fuse bombs) and `remainingMs` across all snapshot versions.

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
- A decoder rejects a frame with a position outside the map ranges above or a reserved bit set, as it rejects unknown power-up flags.
- Bomb, explosion, heal and tile positions stay in whole tiles.

## Pause and recovery

- **Adaptive snapshot rate (#445).** When a connection falls behind — either its outgoing send buffer reaches 32 KiB or its binary ACKs lag at least 8 ticks and keep growing (or stay at least 20 ticks behind) for 1 second — the server steps that connection's snapshot rate down from 20 Hz to 10 Hz (every 2 ticks), and down to 5 Hz (every 4 ticks) at minimum, with a 1-second cooldown between step-downs. Once the send buffer drains to 8 KiB or below and ACKs keep up for 3 consecutive seconds, the server steps back up one level at a time (5 → 10 → 20 Hz). Initial tick-0 snapshots, `snapshot_sync` replies, resumed full snapshots and final match-result snapshots are never skipped; map deltas still cover every changed cell since the client's baseline, `ghost_state` and combat stats send whenever their revision is ahead, and `bomb_hits` from skipped ticks are merged and flushed before the next sent snapshot. Other players in the match keep receiving 20 Hz snapshots.
- After 1 second without ACK progress, the server pauses snapshots to that connection. Other clients and the simulation continue. During a [start countdown](protocol-v0.md#start-countdown) there is nothing new to acknowledge, so the server starts this second again when the countdown ends. A foreground client sends `{"v":0,"type":"snapshot_sync","tick":n}` with its last applied tick. Use `-1` when there is no usable map. The server replies immediately with current entities and the required tiles, with a 250 ms cooldown between sync responses. If the reported tick does not advance the ACK, the client must apply and acknowledge the reply to restart the regular stream. The server keeps up to 100 ticks of map history and sends a full map when the baseline is older.
- After a dropped connection (including an overloaded send buffer closed with code `4002`, #445), the client opens a new binary connection and sends `{"v":0,"type":"resume_match","token":"<resumeToken>"}`. The server reattaches the player and replies with `match_start` and a full snapshot. A player who is still alive and resumes within the 10-second grace period continues playing. After a knockout, the [ghost rules](ghost-rules.md#disconnects-and-intentional-exits) determine which mode the player resumes in. Input sequence numbers restart on this socket. If the old socket was still open, it closes with code `4000` and stops reconnecting. After 30 seconds disconnected, the seat expires. The token is private and must stay out of UI and logs.

Clients using `ghosts=1` with `snapshot=binary-v2` (including version 6 with healing and version 7 with curses) receive [ghost state](protocol-v0.md#ghost-play-111) as separate JSON messages before their snapshots. Ghost mode is carried by the JSON message. Like a collapse knockout, a disconnect knockout uses `bombId = 0` and `ownerRosterIndex = 255` in versions 2 and later and is omitted from version 1 frames. The JSON ghost state identifies the disconnect cause for clients with ghost controls.

Clients using `hits=1` receive [`bomb_hits`](protocol-v0.md#bomb-hit-feedback-238) the same way, as separate JSON messages before the snapshot of the tick they describe (#238).

An intentional exit uses the WebSocket close code `4001` (Leave match). The server releases the seat and invalidates its token. A later resume with that token receives `MATCH_RESUME_EXPIRED`.

## Size check

The server test `binary-snapshots.test.js` measures application payloads with 99 players and a 100×100 map. For version 1, a frame with no tile changes is **623 bytes**, a frame with one changed tile is **628 bytes**, and a full-map frame is **10,623 bytes**. Version 2 adds the 11-byte match state section (**634**, **639**, and **10,634 bytes** respectively). A version 8 frame is the same size as the version 7 frame for the same match state: free movement adds no bytes. These sizes exclude WebSocket framing and assume no active bombs, explosions or non-default player combat state.
