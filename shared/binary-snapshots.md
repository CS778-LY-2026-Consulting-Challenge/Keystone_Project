# Binary match snapshots (#113)

The Godot client and load tool request this format with `?snapshot=binary` on `/ws`. A connection without that option uses the JSON snapshot format in [Protocol v0](protocol-v0.md). This keeps older web builds working during rollout. Control messages, including input and `match_start`, remain JSON v0.

For a binary connection, `match_start` includes the current tick, ordered roster, `map.width`, `map.height` and a private `resumeToken`. The first binary snapshot carries the map tiles. The roster order is fixed for the match, and the snapshot identifies players by their zero-based index in that roster. Godot takes `matchId` from `match_start` and calculates `elapsedMs` using the tick rate from `joined`.

## Frame layout

Integers are unsigned, little-endian and packed without padding.

| Section | Fields |
|---|---|
| Header (14 bytes) | `version: u8 = 1`, `tick: u32`, `ackSeq: u64`, `playerCount: u8` |
| Players (6 bytes each) | `rosterIndex: u8`, `x: u16`, `y: u16`, `facing: u8` (`0` up, `1` down, `2` left, `3` right) |
| Map header (9 bytes) | `mode: u8` (`0` delta, `1` full), `baseTick: u32`, `tileCount: u32` |
| Map data | A full map stores one row-major ASCII byte (`.`, `#`, `+`) per cell. A delta stores `index: u32, tile: u8` per changed cell and assigns the cell's current value. |
| Other entity counts (6 bytes) | `bombCount: u16`, `flameCount: u16`, `effectCount: u16`. All are zero in the current simulation. Gameplay changes that create these entities must define their binary records. |

The player section replaces the previous state. `ackSeq` confirms processed player input. The client sends a separate `{"v":0,"type":"snapshot_ack","tick":n}` at least five times per second while applying snapshots. It sends the first full-map ACK immediately. A delta is usable once the client has applied a map at `baseTick` or later. A recipient's full map establishes a new baseline on its ordered WebSocket, so an ACK crossing that frame does not trigger another full map. For ordinary deltas, the server resends each cell changed after the acknowledged baseline with its latest value.

## Pause and recovery

- After 1 second without ACK progress, the server pauses snapshots to that connection. Other clients and the simulation continue. A foreground client sends `{"v":0,"type":"snapshot_sync","tick":n}` with its last applied tick. Use `-1` when there is no usable map. The server replies immediately with current entities and the required tiles, with a 250 ms cooldown between sync responses. If the reported tick does not advance the ACK, the client must apply and acknowledge the reply to restart the regular stream. The server keeps up to 100 ticks of map history and sends a full map when the baseline is older.
- After a dropped connection, the client opens a new binary connection and sends `{"v":0,"type":"resume_match","token":"<resumeToken>"}`. The server reattaches that player and replies with `match_start` and a full snapshot on the new connection. Input sequence numbers restart on this socket. If the old socket was still open, it closes with code `4000` and stops reconnecting. After 30 seconds disconnected, the seat expires. The token is private and must stay out of UI and logs.

## Size check

The server test `binary-snapshots.test.js` measures application payloads with 99 players and a 100×100 map. A frame with no tile changes is **623 bytes**. A frame with one changed tile is **628 bytes**. A full-map frame is **10,623 bytes**. These sizes exclude WebSocket framing and any future combat records.
