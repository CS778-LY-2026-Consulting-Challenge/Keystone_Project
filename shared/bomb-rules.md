# Bomb rules (#101)

Team review draft. See [Protocol v0](protocol-v0.md#combat-fields-101) for the message fields and current client–server contract.

## Arena and placement

- The arena is 100 × 100 tiles, with solid walls, breakable walls and two-tile-wide passages. Each spawn has at least two adjacent floor tiles.
- Press Space to request a bomb. The server attempts to place it on the player's floor tile after movement. Each request is used once, even if placement fails.
- Each player can have one active bomb. Each floor tile can hold one bomb. If several players request the same tile on the same tick, the eligible player with the lowest player ID gets it. Successful placements receive increasing bomb IDs within the match.
- Detonation frees the owner's slot. Placement is evaluated before detonation, so a player whose bomb detonates this tick can place another from the next tick onward.

## Bomb collision

The current #187 implementation allows players to walk through bombs.

**Proposed for team approval.** When a bomb is placed, any player already on its tile can leave. Once a player leaves, the bomb blocks that player's movement back into the tile. The bomb also blocks entry by players who were elsewhere when it was placed. The tile becomes available again when the bomb detonates, subject to normal movement rules.

## Detonation and walls

- A bomb detonates after 3 seconds (60 ticks). Any bomb hit by a blast detonates in the same tick and can trigger further bombs. Each bomb detonates once. A bomb can be triggered on the tick it is placed.
- A blast includes its origin and extends one tile up, down, left and right within the map. With no obstruction, it covers five tiles.
- A solid wall blocks the blast before its tile. A breakable wall is included in the blast, which stops there. All blasts in the same tick, including chain reactions, use the walls that existed before detonation. The server turns destroyed walls into floor after calculating the blasts and reports each changed tile once in that tick's `tileChanges`. Players can enter those tiles starting on the next tick.

## Damage and knockout

- Players start with three hearts. A bomb can damage its owner and players on opposing squads. The owner's other squadmates are immune. A bomb keeps its original owner and squad during a chain reaction.
- Damage is applied only on the detonation tick. A player takes at most one hit per tick and loses one heart. Explosions display for 650 ms (13 ticks). Walking into a lingering visual effect causes no damage.
- A player who survives a hit is invulnerable for one second (20 ticks). The player can take damage again on the tick when the invulnerability expires.
- Players who reach zero hearts on the same tick are knocked out together. Knocked-out players stop moving and placing bombs. If more than one bomb could damage a player on the knockout tick, the lowest eligible bomb ID determines the recorded bomb, player and squad.
- Bombs already placed remain in play after their owner is knocked out or disconnects. A disconnected player who remains on the map can still take damage.

## Server tick and snapshots

The server ticks every 50 ms (20 Hz).

1. Apply player movement. If the collision proposal is approved, enforce entry restrictions during movement and remove each player's permission to pass through a bomb once they leave its tile.
2. Process placement requests in ascending player ID order.
3. Resolve timed detonations and chain reactions. Keep track of the bomb behind each hit for squad immunity and knockout attribution.
4. Apply wall changes and resolve damage and knockouts.
5. Broadcast the resulting snapshot.

The server sends bomb positions, fuse times and preview cells in `bombs`, actual blast cells and display times in `explosions`, and wall updates in `tileChanges`. With combat enabled, every player state includes `hp` and `invulnerableUntilMs`. It includes `knockout` once the player reaches zero hearts. The client draws the cells the server sends and applies wall changes from every snapshot in delivery order.
