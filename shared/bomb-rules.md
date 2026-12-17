# Bomb rules (#101)

See [Protocol v0](protocol-v0.md#combat-fields-101) for the message fields and current client–server contract. [Power-ups](power-ups.md) (#145) add bombs, range, speed, kicking, shields and hearts on top of these rules.

## Arena and placement

- The map is 100 × 100 tiles, with solid and breakable walls. The `arena` map has two-tile-wide passages; the `island` map has one-tile corridors between pillars, and wider roads (#121). Each spawn has at least two adjacent floor tiles.
- Press Space to request a bomb. After movement, the server attempts to place it on the player's `centerTile(px, py)`, where `tx = floor((px + 120) / 240)` and `ty = floor((py + 120) / 240)` in fixed-point units (`UNITS_PER_TILE = 240`; exact `.5` boundaries round toward `+x` / `+y`). Each request is used once, even if placement fails.
- Each player can have one active bomb, or more with bomb power-ups. Each floor tile can hold one bomb. If `centerTile` already has a bomb, placement fails and never falls back to an adjacent tile. If several players request the same tile on the same tick, the eligible player with the lowest player ID gets it. Successful placements receive increasing bomb IDs within the match.
- Detonation frees one of the owner's slots. Placement is evaluated before detonation, so a player whose bomb detonates this tick can place another from the next tick onward.

## Bomb collision

- Bomb blocking uses a stateless overlap rule: a player at `(px, py)` overlaps bomb tile `T = (tx, ty)` iff `|px - tx * 240| < 120 + colliderRadius` and `|py - ty * 240| < 120 + colliderRadius`. With the default radius of 90, both distances must be strictly below 210 units.
- An active bomb blocks entry to its tile unless the player currently satisfies `overlaps(p, T)` or is a living player holding [Bomb Pass](power-ups.md#kinds) (`w`, #318; ghosts cannot hold Bomb Pass). Anyone overlapping a newly placed bomb—including the placer, other living players and ghosts—can walk off in any open direction and may turn back while still overlapping. Once completely separated (`overlaps(p, T) == false`), the bomb becomes permanently solid for that player.
- When a living player holds both Kick (`k`) and Bomb Pass (`w`), Bomb Pass takes precedence over [kicking](power-ups.md#kicking) so walking into a bomb enters its tile instead of kicking it. If a resting bomb in the centre lane (the player’s row for horizontal movement or column for vertical movement) blocks all forward displacement on `move`, an eligible player kicks it before corner assist or `move2` fallback. Exact alignment is unnecessary. If the blocking bomb is already sliding (and therefore not kickable again), Kick does not trigger and `move2` fallback is allowed. Sideways corner nudging never triggers Kick.
- A movement attempt blocked by a bomb, wall or map edge still updates `facing`. Pushing into `#`, `+` or a map edge with zero displacement triggers wall-push feedback.
- Players can enter a detonated bomb's tile starting on the tick after detonation, subject to normal movement rules.

## Detonation and walls

- A bomb detonates after 2 seconds (40 ticks), or 1.2 seconds (24 ticks) if its owner held [Fast Fuse](power-ups.md#kinds) (`f`, #320) when placing it. A bomb keeps the fuse duration its owner had when placing it. Remote or an erupting volcanic vent can trigger it sooner. Any bomb hit by a blast detonates in the same tick and can trigger further bombs. Each bomb detonates once. A bomb can be triggered on the tick it is placed.
- A blast includes its origin and extends one tile up, down, left and right within the map, or up to four with range power-ups. A bomb keeps the range its owner had when placing it. With no obstruction and range 1, it covers five tiles.
- A solid wall blocks the blast before its tile. A breakable wall is included in the blast, which stops there. All blasts in the same tick, including chain reactions, use the walls that existed before detonation. The server turns destroyed walls into floor, or into the power-up they hid, after calculating the blasts and reports each changed tile once in that tick's `tileChanges`. Players can enter those tiles starting on the next tick.

## Damage and knockout

- Players start with three hearts. A bomb can damage its owner and players on opposing squads. The owner's other squadmates are immune. The placer determines immunity even if someone kicks the bomb or triggers it in a chain. Damage and kill credit goes to the last player who successfully moved the bomb with a kick, or to the placer if it has never moved. Each heart lost by another player counts as damage for the credited player, including a squadmate who can take damage from the bomb. The hit removing the last heart also awards one kill. Self-hits and deaths from the map or a disconnect award no personal credit.
- Damage is applied only on the detonation tick using a shrunken square hurtbox centered on `(px, py)` with half-width `hurtRadius` (default `12` units / `0.05` tile, a `0.10 × 0.10` tile box). When `hurtRadius > 0`, a blast tile `(cx, cy)` hits a player iff `|px - cx * 240| < 120 + hurtRadius` and `|py - cy * 240| < 120 + hurtRadius` (`< 132` units / `0.55` tile at default `hurtRadius = 12`). When `hurtRadius == 0` (center-tile mode), a blast tile hits iff `centerTile(px, py) == (cx, cy)`, so an exact halfway midpoint (such as `px = 1320`, which resolves to column 6) hits column 6 and misses column 5 rather than missing both tiles. With `hurtRadius > 0`, the hurtbox can overlap up to four tiles, and a blast on any of those tiles hits. A player still takes at most one hit per tick and loses one heart; if multiple qualifying bombs hit on the same tick, the lowest qualifying `bombId` wins credit. Explosions display for 650 ms (13 ticks). Walking into a lingering visual effect causes no damage.
- Erupting volcanic vents (`v`) use the same `hurtRadius` hurtbox rule (including the `hurtRadius == 0` `centerTile` rule). Collapse waves (`~`) eliminate living players whose `centerTile` collapses; survivors overlapping an adjacent newly collapsed tile are never pulled into `~` and can retreat toward their safe `centerTile`.
- Combat, terrain and future final-stage hazards or bosses share three geometry primitives derived from `(px, py)`: `centerTile`, `hurtTiles(hurtRadius)` and `colliderTiles` (the 1, 2 or 4 tiles overlapped by the square movement collider, `0.75 × 0.75` tile by default).
- A player who survives a hit is invulnerable for one second (20 ticks). The player can take damage again on the tick when the invulnerability expires.
- Players who reach zero hearts on the same tick are knocked out together. Knocked-out players stop moving and placing bombs until they choose to play as a [ghost](ghost-rules.md), when available. If more than one bomb could damage a player on the knockout tick, the lowest eligible bomb ID determines the recorded bomb, player and squad.
- A healing tile gives a living player one heart back on the tick their `centerTile` changes onto a ready healing tile, up to three, then rests for 20 seconds. See [Protocol v0](protocol-v0.md#healing-tiles-144).
- Bombs already placed remain in play after their owner is knocked out or disconnects. A player with a dropped connection stays vulnerable during the [10-second grace period](ghost-rules.md#disconnects-and-intentional-exits).

## Server tick and snapshots

The server ticks every 50 ms (20 Hz).

1. Expire finished curses (`expiresAtMs <= elapsedMs`).
2. Open any [zone barriers](zone-plan.md#barrier-and-server-rules-for-388) due this tick. Locked barriers block movement, kicks and all blasts including piercing blasts. Apply player free movement (`stepPlayer` + Kick) in ascending `playerId` order using the active bombs and walls at the start of the tick.
3. Apply bot movement.
4. Move sliding bombs (blocked by `occupiedTiles()`, the union of living players' `colliderTiles`), transfer eligible curses on contact (`dx² + dy² <= 240²`), and pick up power-ups on `centerTile` ([Power-ups](power-ups.md#tick-order)).
5. Process bomb placement requests on `centerTile` in ascending `playerId` order, then Throw Glove throws, then Remote detonations.
6. Apply collapse waves (`centerTile`), then healing for living players whose `centerTile` changed onto a ready healing tile, then erupting volcanic vent bomb triggers.
7. Resolve timed detonations and chain reactions, apply wall changes, resolve bomb damage via `hurtbox` (the match's `hurtRadius`, default `12`), resolve erupting volcanic vent damage via the same `hurtbox`, clear curses on newly knocked-out players, and place knockout power-up drops.
8. Broadcast the resulting snapshot.

The server sends bomb positions, fuse times and preview cells in `bombs`, actual blast cells and display times in `explosions`, and wall updates in `tileChanges`. With combat enabled, every player state includes `hp` and `invulnerableUntilMs`. It includes `knockout` once the player reaches zero hearts. The client draws the cells the server sends and applies wall changes from every snapshot in delivery order.
