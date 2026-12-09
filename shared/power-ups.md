# Power-ups (#145)

Power-ups hide inside breakable walls. Blowing up the wall leaves the power-up on the floor for a player to pick up. See [Bomb rules](bomb-rules.md) for the rest of combat, and [Protocol v0](protocol-v0.md#power-ups-145) and [Binary snapshots](binary-snapshots.md) for how snapshots carry them.

## Kinds

Each kind is one lowercase tile character, next to `.`, `#`, `+` and `~`.

| Tile | Kind | Effect | Limit |
|---|---|---|---|
| `b` | Bomb | One more bomb out at a time. | 4 bombs |
| `r` | Range | The blast reaches one more tile in each direction. | 4 tiles, so 3 pick-ups from the start of 1 |
| `s` | Speed | Steps take fewer ticks: 4, then 3, then 2 at the default speed of 5 tiles a second. A step takes `max(1, round(moveInterval × 3 / (3 + speed)))` ticks. | Speed 2 for humans, speed 1 for bots |
| `k` | Kick | Walking into a bomb sends it sliding. | Once |
| `p` | Shield | The next hit costs no heart, and the player is invulnerable for one second as after a hit. The shield is then gone. | One at a time |
| `h` | Heal | One heart back. A player with all three hearts leaves it on the floor. | 3 hearts |
| `d` | Remote (rare) | The detonate key sets off all of the player's bombs on that tick. Fuses still run, so bombs also go off on their own. | Once |
| `x` | Pierce (rare) | The player's blasts go through breakable walls and break every one they reach. Solid walls still stop them. A bomb keeps the pierce its owner had when placing it. | Once |
| `w` | Bomb Pass (rare) | Lets living players walk onto tiles containing bombs instead of being blocked by them (#318). When held alongside Kick (`k`), Bomb Pass takes precedence so walking into a bomb steps onto it rather than kicking it. Placing a second bomb on top of an existing bomb is still disallowed. | Once |

A player starts with 1 bomb, range 1, speed 0, and no kick, shield, remote, pierce or bomb pass. Picking up a kind at its limit uses it up and does nothing. A full-health player leaves a heal on the floor, and a bot that has already picked up a speed power-up leaves further speed power-ups on the floor.

## Hiding and uncovering

- When a match starts, each breakable wall has an 80% chance to hide a power-up (the server's `POWER_UP_SHARE`). The kind is drawn at random with these weights: bomb 24, range 24, speed 14, kick 10, shield 12, heal 16, remote 4, pierce 4, bomb pass 4. About one power-up in 9 is rare (remote, pierce or bomb pass). The client draws them with a coloured outline. Nobody can see a hidden power-up.
- A blast that breaks a wall turns it into its power-up, or into floor if it hid none. The tile change says which.
- A blast burns the power-ups already lying in it: they become floor. A power-up uncovered by a blast in the same tick is not burned.
- A tile that collapses takes its power-up, hidden or not, with it.
- A power-up tile is floor in every other way: players walk on it, bombs can be placed and slide on it, and blasts pass over it.

## Picking up

After movement and sliding bombs each tick, every living player standing on a power-up can pick it up subject to the limits above. A successful pickup changes the tile to floor in that tick's tile changes. Human players on clients that did not negotiate `bombPass=1` (#318) leave `w` on the floor so their movement prediction and Kick behavior stay consistent with what their client displays.

## Kicking

- A player with kick who tries to step into a tile with a bomb sends that bomb sliding in the direction of the step, unless the player also holds Bomb Pass (`w`), which takes precedence so a living player walks onto the bomb tile instead (#318). The player stays where they are. A bomb that is already sliding cannot be kicked again until it stops.
- A sliding bomb moves one tile every 2 ticks (10 tiles a second). It stops before a blocked tile, another bomb or a living player. Both cells of a living player's step block the bomb until the step ends. A bomb under a living player stays in that tile. Sliding bombs pass through ghosts. A stopped bomb keeps its fuse, owner and range and can be kicked again once the path clears.
- Sliding bombs move after players and before placement requests, in ascending bomb ID order.

## Tick order

These steps join the [bomb rules](bomb-rules.md#server-tick-and-snapshots) order between movement and placement:

1. Apply player movement. A kick starts here.
2. Move sliding bombs.
3. Pick up power-ups.
4. Process placement requests, then detonate-key presses from players with the remote, then timed detonations, wall changes and damage as before.
