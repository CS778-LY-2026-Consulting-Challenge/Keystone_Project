# Ghost rules after knockout (#111)

For a walkthrough of the player choices, bomb timer and ghost deadline, see [Ghosts and spectating](game-rules.md#ghosts-and-spectating).

## Knockout and state changes

A knockout leaves the player at zero hearts and stops their movement and bomb
input. A ghost stays in their squad for bomb ownership and friendly fire.
Only players with hearts count as alive for squad standings or the match result.

| Starting state or event | What the player can do next |
|---|---|
| Knocked out while ghost play is available | Choose **Become a ghost**, **Spectate**, **Play again**, or **Leave match**. Movement and bomb input are disabled until a choice takes effect. |
| Knocked out with ghost play unavailable | Spectate, **Play again**, or leave. |
| Playing as a ghost | Move, use bombs, choose **Spectate**, **Play again**, or leave. The ghost fades out when it switches to spectating or plays again. |
| Spectating before the ghost deadline, with ghosts enabled | Follow a living player, choose **Return as a ghost**, **Play again**, or leave. A player can switch between ghost and spectator more than once. |
| Spectating after the ghost deadline | Follow a living player, **Play again**, or leave. When the match ends, the results are available. |
| Playing again (#147) | Leave the current match without waiting for it to end and enter an auto-starting play-again lobby on the same connection. |
| Leaving intentionally | Return to Home. The connection closes with code `4001` and the player's resume token is invalidated. |

Ghost choices require a playing match with ghosts enabled, a client that supports
ghost controls, and a simulation time below `ghostPlayEndsAtMs`. The server clears
held movement and queued inputs on a mode change. Godot waits for the server's
mode update and requires fresh key presses when it restores ghost controls.

## Bot ghosts (#376)

While ghost play is open before the final stage, every fourth knocked-out bot in
the match automatically becomes a ghost after combat resolves; the other knocked-out
bots spectate. Bot ghosts use the same landing, movement speed, Kick, bomb
capacity, cooldown and deadline as player ghosts. They can act from the next tick
and do not count as survivors. Without a valid landing, they spectate. Bots
knocked out when ghost play is unavailable stay inactive.

Once the final stage starts (`elapsedMs >= finalStageAtMs`) while ghost play is
still open, no new bot ghosts are created and at most 5 active bot ghosts—chosen
at random—remain on the field; any excess bot ghosts switch to spectating. Human
players can still become and remain ghosts under the normal ghost play rules.

A bot retains its current difficulty when it becomes a ghost. Changing its
difficulty during a match affects the next decision and preserves its timers.

All three tiers patrol during cooldown, prefer new routes at junctions and
can kick a stationary bomb when trapped. They ignore blast danger and pickups.
Once a bomb is available, regular ghosts look up to two moves ahead and
advanced ghosts up to five for a tile from which they can hit a visible living
opponent. Beginners keep roaming. Squad vision applies to opponents in cover.
All tiers may bomb a breakable wall or an opponent already in range, or place
on open ground after a short random delay.

Bot ghosts avoid planting on a living squadmate or blocking their last open
exit. A squadmate with Bomb Pass can still cross a bomb. The server checks
exits in player ID order as bombs are placed, including bombs placed earlier
in the same tick. Only successful placements start the ghost cooldown.

## Spectating and possession

**Show players** lists living squadmates first, followed by other living players,
including bots. Squadmate names are green. The rival whose bomb knocked you out
has a red name and an **eliminated you** label while they are still alive.
The camera starts on a living squadmate when available. You can select anyone
in the list or cycle with the arrow keys. If the player you follow is knocked
out, the camera picks the first available survivor in the list. The dock
names the current target and briefly explains manual and automatic switches.
It shows when there are no living targets.

While a return is available, **Possessing** means the camera follows the selected
player. That player's movement, health, inventory and controls are unaffected.
A ghost cannot move or place bombs while possessing someone. **Return as a ghost**
ends possession and restores control of your own ghost. The spectator dock
shows the return deadline. When the server confirms the return, the dock
confirms that ghost controls are active and shows the remaining bomb cooldown.

1. The client sends the watched player's ID with the return request. The server
   waits for the next simulation tick to settle movement, collapse, explosions
   and the match result.
2. If the target is alive in the same match and reachable under the [zone locks](zone-plan.md#barrier-and-server-rules-for-388), the server checks the tile above,
   to the left, to the right and below the target's `centerTile`, in that order.
   The ghost lands at the exact integer tile center `(tx * 240, ty * 240)` of the
   first in-bounds floor tile with no bomb. Exposed power-ups and other
   players on that tile do not block landing. The ghost appears immediately
   at the server's tile center.
3. If the target is absent, knocked out, in a sealed-off zone, or surrounded by blocked tiles,
   the ghost returns at the center of its previous `centerTile` if it still has
   floor. This is also how **Become a ghost** places a player after the initial
   knockout. If that floor has collapsed, the server uses the center of the
   nearest open floor in a reachable zone by Manhattan distance. Ties go to the topmost tile, then
   to the leftmost. If no floor is available, the player spectates.
4. If the ghost deadline is reached or the match ends on that tick, the server
   rejects the return. The spectator's tile and ghost history stay as they were.

For example, if a survivor moves right to `(75, 60)` on the return tick and
their upper and left tiles are blocked, a ghost can land at `(76, 60)` if it
is open. The landing uses the survivor's updated location and the ghost keeps
its previous bomb cooldown.

## Disconnects and intentional exits

When the server detects a dropped connection, it clears held and queued input
and any pending possession return. A living player stays at their current
position for up to 10 seconds of real time and can still be hit by bombs or
knocked out by the collapse. If they are still alive at the deadline, the server
knocks them out for disconnecting. A knockout during the grace period keeps its
combat cause.

A binary resume token reattaches to the same player for up to 30 seconds after
the drop. A player who resumes while still alive and before the 10-second deadline
continues with their current hearts and position. Replacing a socket the server
still considers open also preserves a living player. The replacement owns the
seat before the server closes the old socket and starts a fresh input sequence.

Before the ghost deadline, a disconnected player who is knocked out or still
choosing automatically becomes a ghost if the match enables ghosts and the
player has a binary resume seat. Ghost controls require a resumed connection
that supports them. An existing ghost keeps its mode, bomb cooldown and position. Players who chose
to spectate keep that choice and can return as a ghost while eligible. The ghost
deadline and match results end ghost play.

During play, **Leave match** opens a confirmation. Confirming releases the
seat immediately and knocks out a living player. If multiple squads lose their last living player
on the same tick, the rank tie-break uses hearts from before that tick's
disconnects and combat.

## Movement, power-ups and bombs

- A ghost appears translucent and uses the same free 2D movement model
  as living players (`UNITS_PER_TILE = 240`, four cardinal directions, default
  `colliderRadius = 90` and `nudgeReach = 90`, and `move2Fallback` with
  Kick priority) at `4/5` (`80%`) of base speed:
  `unitsPerTick = clamp(floor(240 * 4 / (5 * ticksPerStep)), 1, 144)` (`48`
  units/tick = `4.0` tiles/s on plain floor; speed upgrades dropped with the
  rest at the knockout). Ice (`i`), mud (`m`) and quicksand (`q`) multipliers at
  `centerTile` apply through `ticksPerStep()`.
- Walls (`#`, `+`), holes (`~`) and un-overlapped active bombs still block entry
  (ghosts cannot hold Bomb Pass). Ghosts follow the stateless bomb overlap rule
  (`overlaps(p, T)`), so a ghost can walk off a bomb it just placed—or a sliding
  bomb that stops on it—and cannot re-enter once separated. Sliding bombs pass
  through active ghosts. If a ghost's `centerTile` collapses, the server moves
  the ghost to the exact integer tile center `(tx * 240, ty * 240)` of the
  nearest available open floor using the same fallback search.
- Ghosts have zero hearts and take no damage from their own or other players’
  bombs. A knockout [drops every power-up on the floor](power-ups.md#dropping-on-knockout-270).
  Ghosts have the starting bomb capacity and range, and retain innate Kick
  without the Kick pickup: when a resting bomb in the ghost’s row (horizontal move)
  or column (vertical move) blocks all forward motion, Kick needs no exact
  alignment and takes priority over corner assist and
  `move2` fallback; if the blocking bomb is already sliding (not kickable
  again), Kick does not trigger and `move2` fallback is allowed (sideways corner
  nudging never triggers Kick). Only living players can
  collect a power-up or use a healing tile. A ghost can walk or land on a
  healing tile without putting it on cooldown.
- Use **WASD** or the arrow keys to move and **Space** to place a bomb on
  `centerTile(px, py)` (with no adjacent-tile fallback if occupied). The same
  bomb capacity, fuse, blast hit detection, friendly fire,
  wall destruction and chain reaction rules apply. Blasts use the match's
  `hurtRadius` from `match_start.movement` (default `12`). A bomb placed before knockout
  still occupies a slot until it is removed. The first ghost placement is
  eligible immediately if the normal placement checks pass.
- The server records the simulation time of each successful ghost placement.
  The HUD rounds the remaining cooldown up to whole seconds. A placement
  blocked by capacity, an occupied tile, or the cooldown leaves the timer
  unchanged. Switching to spectator, returning beside a target and
  reconnecting preserve the last placement time.
- **Esc** opens the match menu and suspends ghost controls. Closing it
  restores controls if the player is still an active ghost. The cooldown
  continues in match time while the menu is open or the player spectates.

See [Bomb rules](bomb-rules.md) and [Power-ups](power-ups.md) for combat details.

## Final collapse and match configuration

At `ghostPlayEndsAtMs`, active ghosts
and players still choosing switch to spectating before the server processes
movement, bomb placement or remote detonation for that tick. Ghosts disappear
from the arena and minimap on that snapshot or on an earlier result.
Grey knockout markers disappear when their tile collapses, at the final warning,
or when the match ends early. A warning under the match timer counts down
the last ten seconds of ghost play for players who are still choosing,
playing as a ghost, or able to return while spectating. At the cutoff it
confirms the switch to spectating for four seconds.

With current clients, ghost play ends at **1:00 remaining**, which is 240
seconds into a five-minute match. The final collapse warning still starts at
175 seconds and the last wave removes tiles at 180 seconds. If the starting
lobby includes an older client with ghost controls, every player in the room
uses the final collapse warning as the ghost deadline. The server freezes
that choice at match start. An older build that later resumes a room with a
different deadline can continue while alive and spectate after knockout.
Ghost play is unavailable in matches with a time limit of one minute or less.

A bomb that knocks out a living player can finish the whole match by
leaving only one squad standing, even when the blast also covers a ghost.
Bombs left by ghosts follow the normal fuse, chain reaction and collapse rules
while the match is still running.

The [startup config](../server/src/ghost-config.json) disables ghosts by
default and sets a 5-second cooldown. [POST /admin/api/config](../server/ADMIN.md#post-adminapiconfig)
accepts `ghostsEnabled` and `ghostBombCooldownMs`. The server rejects a cooldown
below 5,000 milliseconds. Rooms take the current settings at the transition
from lobby to playing, then keep them through the result and any reconnect.
The `match_start` message sends both settings to clients. A room with an older client that
requires a 10-second cooldown uses at least 10 seconds for everyone in that match.
This does not change the configured defaults for later rooms.

See [Protocol v0](protocol-v0.md#ghost-play-111) for the messages and
[the client guide](../client/README.md#ghosts-112) for the Godot controls.
