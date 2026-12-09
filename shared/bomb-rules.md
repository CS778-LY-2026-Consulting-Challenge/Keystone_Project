# Bomb rules (#101)

See [Protocol v0](protocol-v0.md#combat-fields-101) for the message fields and current client–server contract. [Power-ups](power-ups.md) (#145) add bombs, range, speed, kicking, shields and hearts on top of these rules.

## Arena and placement

- The map is 100 × 100 tiles, with solid and breakable walls. The `arena` map has two-tile-wide passages; the `island` map has one-tile corridors between pillars, and wider roads (#121). Each spawn has at least two adjacent floor tiles.
- Press Space to request a bomb. The server attempts to place it on the player's floor tile after movement. Each request is used once, even if placement fails.
- Each player can have one active bomb, or more with bomb power-ups. Each floor tile can hold one bomb. If several players request the same tile on the same tick, the eligible player with the lowest player ID gets it. Successful placements receive increasing bomb IDs within the match.
- Detonation frees one of the owner's slots. Placement is evaluated before detonation, so a player whose bomb detonates this tick can place another from the next tick onward.

## Bomb collision

- When a bomb is placed, any player already on its tile can leave. An active bomb blocks entry to its tile, including re-entry, except for living players holding [Bomb Pass](power-ups.md#kinds) (`w`, #318), who can walk onto tiles containing active bombs (ghosts cannot). When a living player holds both Kick (`k`) and Bomb Pass (`w`), Bomb Pass takes precedence over [kicking](power-ups.md#kicking) so walking into a bomb enters its tile instead of kicking it.
- A step blocked by a bomb updates the player's facing and uses the normal movement cooldown, as with a wall.
- Players can enter the tile starting on the tick after detonation, subject to normal movement rules.

## Detonation and walls

- A bomb detonates after 2 seconds (40 ticks), or 1.2 seconds (24 ticks) if its owner held [Fast Fuse](power-ups.md#kinds) (`f`, #320) when placing it. A bomb keeps the fuse duration its owner had when placing it. Remote or an erupting volcanic vent can trigger it sooner. Any bomb hit by a blast detonates in the same tick and can trigger further bombs. Each bomb detonates once. A bomb can be triggered on the tick it is placed.
- A blast includes its origin and extends one tile up, down, left and right within the map, or up to four with range power-ups. A bomb keeps the range its owner had when placing it. With no obstruction and range 1, it covers five tiles.
- A solid wall blocks the blast before its tile. A breakable wall is included in the blast, which stops there. All blasts in the same tick, including chain reactions, use the walls that existed before detonation. The server turns destroyed walls into floor, or into the power-up they hid, after calculating the blasts and reports each changed tile once in that tick's `tileChanges`. Players can enter those tiles starting on the next tick.

## Damage and knockout

- Players start with three hearts. A bomb can damage its owner and players on opposing squads. The owner's other squadmates are immune. The placer determines immunity even if someone kicks the bomb or triggers it in a chain. Damage and kill credit goes to the last player who successfully moved the bomb with a kick, or to the placer if it has never moved. Each heart lost by another player counts as damage for the credited player, including a squadmate who can take damage from the bomb. The hit removing the last heart also awards one kill. Self-hits and deaths from the map or a disconnect award no personal credit.
- Damage is applied only on the detonation tick. A player takes at most one hit per tick and loses one heart. Explosions display for 650 ms (13 ticks). Walking into a lingering visual effect causes no damage.
- A player who survives a hit is invulnerable for one second (20 ticks). The player can take damage again on the tick when the invulnerability expires.
- Players who reach zero hearts on the same tick are knocked out together. Knocked-out players stop moving and placing bombs until they choose to play as a [ghost](ghost-rules.md), when available. If more than one bomb could damage a player on the knockout tick, the lowest eligible bomb ID determines the recorded bomb, player and squad.
- A healing tile gives a living player one heart back on the tick they step onto it, up to three, then rests for 20 seconds. See [Protocol v0](protocol-v0.md#healing-tiles-144).
- Bombs already placed remain in play after their owner is knocked out or disconnects. A player with a dropped connection stays vulnerable during the [10-second grace period](ghost-rules.md#disconnects-and-intentional-exits).

## Server tick and snapshots

The server ticks every 50 ms (20 Hz).

1. Apply player movement using the active bombs and walls at the start of the tick.
2. Move sliding bombs and pick up power-ups ([Power-ups](power-ups.md#tick-order)).
3. Process placement requests in ascending player ID order.
4. Apply collapse waves, then healing for players who stepped onto a ready healing tile.
5. Resolve timed detonations and chain reactions. Keep track of the bomb behind each hit for squad immunity and knockout attribution.
6. Apply wall changes and resolve damage and knockouts.
7. Broadcast the resulting snapshot.

The server sends bomb positions, fuse times and preview cells in `bombs`, actual blast cells and display times in `explosions`, and wall updates in `tileChanges`. With combat enabled, every player state includes `hp` and `invulnerableUntilMs`. It includes `knockout` once the player reaches zero hearts. The client draws the cells the server sends and applies wall changes from every snapshot in delivery order.
