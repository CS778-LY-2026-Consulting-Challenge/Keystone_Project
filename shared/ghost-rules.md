# Ghost rules after knockout (#111)

## After a knockout

The server records the knockout and stops the player's movement and bomb placement.
If ghosts are enabled and the final collapse warning has not started, the player can
choose to become a ghost, spectate, or leave the match. Until they choose, they can
watch the match. Before the final collapse warning, a spectator can choose
**Return as a ghost**. The player returns at their own last tile, with their
existing bomb cooldown. The spectator camera can follow any living player,
including rivals. It starts on a living squadmate when available.

When ghosts are disabled or the final warning has started, a knocked-out player goes
straight to spectating. **Leave match** exits to the home screen. It closes the
connection with code `4001`, releases the resume seat, and ends the player's
participation in that match. The ghost controls are tracked in #112.

| Event | State after the event |
|---|---|
| A living human is knocked out with ghost controls enabled, before the final warning | Choosing |
| A living human is knocked out without ghost controls, or during the final warning | Spectating |
| A player chooses Ghost while eligible | Ghost |
| A player chooses Spectate while choosing or playing as a ghost | Spectating. An existing ghost fades out. |
| An eligible spectator chooses Return as a ghost before the final warning | Ghost. Previous bomb cooldown still applies. |
| A player chooses Leave match | Out of the match. Their resume token is invalidated. |
| A living or choosing player disconnects before the final warning, with ghosts enabled and a resumable seat | Ghost. A living player first loses their remaining hearts. |
| A player already playing as a ghost disconnects | Keeps their ghost state and cooldowns while the seat can be resumed. |
| A spectator disconnects, ghosts are disabled, or the final warning has started | Spectating. A living player first loses their remaining hearts. |
| The final warning starts, or the match ends | Ghosts and players who are still choosing become spectators. |

The server processes movement and bomb placement only for living players and
active ghosts. Input sent while choosing is discarded when the player makes a
choice. Bots stop participating when knocked out.

## Disconnects

Disconnecting immediately knocks out a living player. A player with a binary
resume seat automatically becomes a ghost if ghosts are enabled and the final
warning has yet to start. This also applies to a player who was still choosing.
An existing ghost keeps its bomb and movement cooldowns. A player who already
chose to spectate resumes as a spectator and may return as a ghost if still eligible.

The server clears queued inputs and held movement when the connection goes away.
A disconnected ghost cannot move or place bombs until it reconnects with ghost
controls. The resume window is 30 seconds. A client that resumes without ghost
controls becomes a spectator, as does a ghost whose resume seat expires or whose
match reaches the final warning before they reconnect. Replacing a connection
the server still considers open follows the same rule.

If multiple squads lose their last living player on the same server tick, the
rank tie-break uses their hearts before that tick's disconnects and combat.

## Playing as a ghost

Ghosts stay in their squad and move at 80% of normal speed, with the normal
collision rules. If the floor under a ghost collapses, or a player becomes a
ghost after a collapse knockout, the server moves them to the nearest open floor.
It uses Manhattan distance and breaks ties by map order. If there is no open floor,
they spectate instead.

Ghosts have zero hearts. They do not take damage, count as alive or keep their
squad in contention. Their bombs use normal placement, blast, damage and wall
rules. The placement cooldown is at least 10 seconds of simulation time. A failed
placement does not start a cooldown. A room takes its ghost settings when the match
starts and keeps them for that match.

The first ghost bomb can be placed as soon as the tile and the owner's one-bomb
slot are free. A bomb placed before knockout still occupies that slot until it
is removed. For example, a successful ghost placement at 35.0 seconds with a
10-second cooldown allows the next placement at 45.0 seconds, provided the usual
placement checks pass.

Godot shows a translucent ghost, the bomb cooldown, and **Spectate** and
**Leave match** while in ghost mode. Use the usual movement keys and Space.
While spectating, the player cannot move or place bombs. Bombs already on the
map still resolve normally and their cooldown continues in simulation time.

## Final collapse

At `finalStageAtMs`, the start of the final collapse warning, ghosts and players
still choosing switch to spectating before movement and bomb placement are processed.
An early match result also ends ghost play. Bombs already placed remain subject to
the normal fuse, chain reaction and tile collapse rules.
With the default schedule on a 100 × 100 map, the warning starts at 175 seconds
and the final wave removes tiles at 180 seconds. The client uses the transition
to spectating to fade a ghost out.

See [Protocol v0](protocol-v0.md#ghost-play-111) for the messages.
