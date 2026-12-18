# Power-ups (#145)

Power-ups hide inside breakable walls. Blowing up the wall leaves the power-up on the floor for a player to pick up. See [Bomb rules](bomb-rules.md) for the rest of combat, and [Protocol v0](protocol-v0.md#power-ups-145) and [Binary snapshots](binary-snapshots.md) for how snapshots carry them.

## Kinds

Each kind is one lowercase tile character, next to `.`, `#`, `+` and `~`.

| Tile | Kind | Effect | Limit |
|---|---|---|---|
| `b` | Bomb | One more bomb out at a time. | 4 bombs |
| `r` | Range | The blast reaches one more tile in each direction. | 4 tiles, so 3 pick-ups from the start of 1 |
| `s` | Speed | Increases continuous movement speed: `unitsPerTick = clamp(floor(240 * num / (den * ticksPerStep)), 1, 144)` (`UNITS_PER_TILE = 240`), where `ticksPerStep` starts from `max(1, round(moveInterval × 3 / (3 + speed)))`. On ordinary floor at 5 tiles/s (`moveInterval = 4`), `ticksPerStep` is 4, 3, then 2, giving `60` (`5.0` t/s), `80` (`6.67` t/s), and `120` (`10.0` t/s) units/tick (capped at `144` units/tick = `12.0` t/s on ice). | Speed 2 for humans, speed 1 for bots |
| `k` | Kick | Walking into a bomb sends it sliding. | Once |
| `p` | Shield | The next hit costs no heart, and the player is invulnerable for one second as after a hit. The shield is then gone. | One at a time |
| `h` | Heal | One heart back. A player with all three hearts leaves it on the floor. | 3 hearts |
| `d` | Remote (rare) | The detonate key sets off all of the player's bombs on that tick. Fuses still run, so bombs also go off on their own. | Once |
| `x` | Pierce (rare) | The player's blasts go through breakable walls and break every one they reach. Solid walls still stop them. A bomb keeps the pierce its owner had when placing it. | Once |
| `t` | Throw Glove (rare) | Press the throw key (**F**) while standing on a bomb or facing an adjacent resting bomb to lob it 3 tiles forward over walls, bombs and players. | Once |
| `w` | Bomb Pass (rare) | Lets living players walk onto tiles containing bombs instead of being blocked by them (#318). When held alongside Kick (`k`), Bomb Pass takes precedence so walking into a bomb steps onto it rather than kicking it. Placing a second bomb on top of an existing bomb is still disallowed. | Once |
| `f` | Fast Fuse | The player's bombs detonate after 1.2 seconds (24 ticks) instead of 2 seconds (40 ticks). A bomb keeps the fuse duration its owner had when placing it (#320). | Once |
| `c` | Mischief Skull (cursed) | Applies a random temporary curse (`8000 ms`) from `reverse`, `slow`, `no_bomb`, or `auto_bomb`. Transfers on contact to another living uncursed player. | Temporary; picking up another skull replaces the curse and resets its timer |

A player starts with 1 bomb, range 1, speed 0, and no kick, shield, remote, pierce, throw glove, bomb pass or fast fuse. Picking up a kind at its limit uses it up and does nothing. A full-health player leaves a heal on the floor, a bot that has already picked up a speed power-up leaves further speed power-ups on the floor, any human client without `bombPass=1` leaves `w` on the floor, and any human client without `fastFuse=1` leaves `f` on the floor.

## Hiding and uncovering

- When a match starts, each breakable wall has a 15% base chance to hide a power-up (the server's `POWER_UP_SHARE`). On the `island` map, crates instead roll progressive loot as they break: `15%` basic (`b`, `r`, `s`) before `0:25`, `32%` adding tactical/defense/curse drops (`k`, `p`, `h`, `f`, `c`) at `0:25`, `40%` adding rare offensive power-ups (`d`, `x`, `t`, `w`) at `1:19`, and `45%` from `1:58` (excluding `h` once the final stage starts at `2:29`), alongside 6 mid-game and 4 center golden supply caches. The kind is drawn at random from the enabled power-ups (Throw Glove is disabled by default; admins can toggle individual kinds for upcoming matches via `enabledPowerUps` in [`POST /admin/api/config`](../server/ADMIN.md#post-adminapiconfig) or the admin page's **Power-ups** tab) with these relative weights: bomb 24, range 24, speed 14, kick 10, shield 12, heal 16, remote 4, pierce 4, throw glove 4, bomb pass 4, fast fuse 8, skull 6. When all kinds are disabled, no power-ups drop. The client draws rare items with a coloured outline and the Mischief Skull with a purple aura. Nobody can see a hidden power-up.
- A blast that breaks a wall turns it into its power-up, or into floor if it hid none. The tile change says which.
- A blast burns the power-ups already lying in it, including Mischief Skulls: they become floor. A power-up uncovered by a blast in the same tick is not burned.
- A tile that collapses takes its power-up, hidden or not, with it.
- A power-up tile is floor in every other way: players walk on it, bombs can be placed and slide on it, and blasts pass over it.

## Dropping on knockout (#270)

A player knocked out by a bomb, a collapse, a vent or a disconnect drops every power-up they had above the start, bots included. Each pick-up becomes one power-up tile: a player with 3 bombs drops two `b`, one with range 3 drops two `r`, and kick, shield, remote, pierce, throw glove, bomb pass and fast fuse drop one tile each. Heal and Mischief Skull are never held as items, so they never drop. Active curses clear on knockout.

- The server places the drops at the end of the knockout tick, after collapse, blasts and vents, in ascending `playerId` order when several players fall together. A disconnect knockout between ticks, such as a leave or a resume at the end of the grace period, takes the power-ups from the player at once, where they are, and places them at the end of the next tick. Each tile is sent in that tick's `tileChanges` like any other power-up tile.
- The drops go in the order `b`, `r`, `s`, `k`, `p`, `d`, `x`, `t`, `w`, `f`, first onto the tile where the player fell, then onto the tiles within 2 steps (Manhattan distance): nearest first, and among tiles at the same distance, top to bottom and then left to right. Walls are not in the way of a drop.
- A drop only lands on plain floor: never on a wall, a crate, a collapsed tile, a tile that already holds a power-up, a bomb, or a tile in an explosion that is still showing. A bomb knockout therefore usually puts the drops just outside the blast. Drops that find no room within 2 steps are lost.
- A player drops once per match. Afterwards they are back to the start values, so a ghost has no power-ups, as the [ghost rules](ghost-rules.md#movement-power-ups-and-bombs) say. Bombs placed before the knockout keep the range, pierce and fuse duration they were placed with.
- Dropped power-ups are ordinary power-up tiles: anyone alive can pick them up with the usual limits, blasts burn them and collapses take them.

## Picking up

After movement and sliding bombs each tick, every living player whose `centerTile(px, py)` is on a power-up tile picks it up subject to the limits above (using `centerTile` ensures there is never multi-pickup ambiguity when straddling two tiles). A successful pickup changes the tile to floor in that tick's tile changes. Human players on clients that did not negotiate `bombPass=1` (#318) leave `w` on the floor so their movement prediction and Kick behavior stay consistent with what their client displays, human players on clients that did not negotiate `fastFuse=1` (#320) leave `f` on the floor, and human players on clients that did not negotiate `curses=1` (#322) leave `c` on the floor and cannot receive curses by contact transfer so older clients are never cursed without visual feedback.

## Kicking

- A ghost or living player with Kick sends a resting bomb sliding when it blocks all forward movement in the centre lane (`tileOf(py)` for horizontal moves, `tileOf(px)` for vertical moves). Exact alignment is unnecessary. An overlapping bomb does not block movement, and Bomb Pass (`w`) takes precedence for living players (#318). The player stays put. **Kick takes priority over `move2` fallback**: pressing `move` into a stationary (non-sliding) kickable bomb kicks it rather than sliding past it via `move2`. If the blocking bomb is already sliding (and therefore not kickable again), Kick does not trigger and `move2` fallback is allowed. Sideways corner nudging never triggers Kick. A bomb that is already sliding cannot be kicked again until it stops.
- A sliding bomb first moves two ticks after the kick, after player movement, then one tile every two ticks (10 tiles a second). It stops before a blocked tile, another bomb or any tile in `occupiedTiles()`—the union of `colliderTiles` (up to four tiles per living player, with a default reach of 210 units on each axis). A bomb already overlapped by a living player stays in that tile. Sliding bombs pass through ghosts. A stopped bomb keeps its fuse, owner and range and can be kicked again once the path clears.
- Damage and knockouts against other players go to the last player whose kick moved the bomb at least one tile. A blocked kick or a bomb that goes off before its first slide step gives no credit to the new kicker. The original placer still controls remote detonation and determines which teammates are immune.
- Sliding bombs move after players and bots and before placement requests, in ascending bomb ID order.

## Throwing (#319)

- A living player with the throw glove who presses the throw key (`input.throwBomb: true`, bound to **F**) while their `centerTile` holds a resting bomb—or, if not, while facing an adjacent resting bomb at `centerTile + facing`—lobs that bomb in the player's facing direction. Ghosts cannot throw bombs, and a bomb that is already sliding cannot be thrown until it stops.
- The server lobs the bomb 3 tiles ahead (`THROW_DISTANCE`), passing over breakable walls, solid walls, other bombs and players.
- If the landing tile is blocked (wall, bomb or any tile in `occupiedTiles()`, the union of living players' `colliderTiles`), the bomb bounces forward 1 tile at a time until it finds open, unoccupied floor. A thrown bomb never crosses map bounds, a locked zone boundary or collapsed `~` tiles; if bouncing forward reaches the boundary or a collapsed tile without finding open floor, it drops safely on the furthest open, unoccupied floor tile before the boundary (or stays put if none exists).
- The thrown bomb keeps its `bombId`, remaining fuse, owner, squad, blast range and pierce properties. Throws resolve after placement requests and before remote detonations, in ascending `playerId` order.

## Mischief Skull curses (#322)

Picking up a Mischief Skull (`c`) applies one random curse for `8000 ms` (160 ticks at 20 Hz):

| Curse | Effect |
|---|---|
| `reverse` | Movement directions (`move` and `move2`) are inverted (`up` ↔ `down`, `left` ↔ `right`), including facing and bomb kicks. |
| `slow` | Adds `+2` to `ticksPerStep()` (on top of speed upgrades and terrain modifiers) before computing continuous `unitsPerTick`. |
| `no_bomb` | The player cannot place bombs while cursed. Already placed bombs still detonate normally. |
| `auto_bomb` | The player automatically attempts to place a bomb on `centerTile` every tick while on open floor with bomb capacity left. |

- **Contact transfer:** When a cursed living player whose transfer cooldown has elapsed is within `1.0` tile center-to-center of another living uncursed eligible player (continuous integer distance `dx² + dy² <= 240²`, where `dx = px1 - px2` and `dy = py1 - py2`; eligible means a bot or a human whose client negotiated `curses=1`), the remaining curse transfers to that player. Using continuous distance prevents ~2-tile cross-tile jumps across tile boundaries. Ties prefer smaller `dx² + dy²` and then ascending `playerId`. The receiver gets a `1000 ms` transfer cooldown so the curse cannot ping-pong back on the same tick or immediately while separating.
- **Clearing:** Curses clear automatically when their timer expires or when the affected player is knocked out (by a bomb, collapse, vent, or disconnect). Ghosts cannot pick up or carry curses.
- **Bots:** Bots never seek `c` tiles, avoid stepping onto them while roaming, seeking power-ups, or escaping danger whenever an alternative safe route exists, and account for `reverse` when issuing movement commands so their planned and actual directions match.

## Tick order

These steps join the [bomb rules](bomb-rules.md#server-tick-and-snapshots) order:

1. Expire finished curses (`expiresAtMs <= elapsedMs`).
2. Apply player free movement (`stepPlayer` + Kick; `reverse` inverts direction, `slow` adds `+2` to `ticksPerStep()`).
3. Apply bot movement.
4. Move sliding bombs (blocked by `occupiedTiles()`).
5. Transfer eligible active curses on contact (`dx² + dy² <= 240²` to an uncursed living player).
6. Pick up power-ups on `centerTile` (including `c`, which rolls a new `8000 ms` curse).
7. Process placement requests on `centerTile` (including automatic attempts from `auto_bomb` and blocking `no_bomb`), then throw-key presses from living players with the throw glove, then detonate-key presses from players with the remote.
8. Apply collapse waves (`centerTile`), healing (`centerTile` changed onto a ready spring), erupting vent bomb triggers, timed detonations and chain reactions, wall changes, bomb and vent damage via `hurtbox` (the match's `hurtRadius` from `match_start.movement`, default `12`), then clear curses on newly knocked-out players and drop held power-ups.
