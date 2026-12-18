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

## Ghost skill proposal (#374)

The default loadout for #374 is **J Fear**, **K Scare** and **Passive
Chill**. Ghost skills replace planting and kicking ordinary bombs.
Administrators can change the active skills, adjust Scare's area and
enable or disable Chill for future matches. The skill catalogue and
configuration are defined here for implementation in #375. The rest
of this document describes the existing rules.
[Issue #374](https://github.com/CS778-LY-2026-Consulting-Challenge/Keystone_Project/issues/374)
[15 December decision log](https://github.com/HuiyuGao26/KeyStoneOwnRepo/blob/main/product/decision-log.md)

### Ghost actions

- Human and bot ghosts default to 120% of a living player's starting
  speed, before terrain modifiers. On plain floor, that is 6 tiles per
  second for a ghost and 5 for a living player at starting speed.
  The knockout still removes
  power-ups. Ghosts cannot collect pickups or use healing tiles.
- An active ghost can cast the skills assigned to its two active slots.
  Ghosts cannot place, kick, throw or remotely detonate ordinary bombs.
  Bombs placed before knockout keep their owner, fuse and range. They
  can still go off normally.
- The existing ghost window and limits on how many bots become ghosts
  apply. Bots keep the difficulty they had before knockout and follow
  the same casting rules as human ghosts.

### Targeting

Squadmates, ghosts and spectators are ineligible for control. Fear and
Stun each target at most one living opponent along a straight line.
Use the caster's facing and centre tile, with two tiles of reach by
default. Solid walls, breakable walls and holes stop the search before
their tile.
Bombs do not block the search. Start at the caster's centre tile, then
check the tiles in front in order. Skip living allies, protected targets
and opponents hidden by the existing squad visibility rules. Select the
lowest player ID when multiple eligible opponents share the first
eligible tile. The caster can aim with normal movement controls. Use
the facing already in effect when the server accepts the cast request.

For example, a ghost at `(5, 5)` facing east checks `(5, 5)`,
`(6, 5)` and `(7, 5)`. A squadmate on `(6, 5)` leaves an
opponent on `(7, 5)` eligible. A wall on `(6, 5)` prevents that cast.
An opponent on `(6, 6)` is outside this line, even though they are
two steps away.

Scare targets every eligible opponent in a fixed area centred on the
ghost's starting tile. It includes the centre tile and works in every
direction. The default is a **square extending three tiles from the
centre in each direction**. The unobstructed footprint is **7 × 7
tiles**, including corners three rows and three columns from the centre.
An administrator can choose Diamond and use the same radius. Diamond
uses the sum of the row and column offsets to set its boundary. See
[Scare shape comparison](#scare-shape-comparison).

For the square, a tile is reachable when at least one shortest
orthogonal path from the origin to the tile stays inside the square
and crosses no solid walls, breakable walls or holes. For the diamond,
use reachable tiles within the configured number of orthogonal steps.
Bombs leave both areas intact. At resolution, apply the normal vision
and protection rules separately to each living opponent.

Fake Bomb targets the caster's starting floor tile, including when
that tile is empty of players. Placement requires a legal floor tile
with no bomb or decoy.

### Warning before the skill lands

An accepted request starts a **500 ms warning** (ten ticks at 20 Hz).
Store the starting tile, marked cells and, for line skills, the facing.
Show the active skill's icon and area to players who can see it,
including opponents sharing the starting tile. Distinguish the warning
from the caster's ready indicator and an ordinary bomb warning.

During the warning, the ghost can keep moving and turning. The warning
stays on its original tiles. Opponents can dodge a control effect by
stepping out of the marked area. Leaving ghost mode, reaching
the ghost deadline or ending the match cancels the cast. Use this
order on the resolution tick:

1. Apply normal movement, including any restrictions already in effect.
2. Resolve bombs and collapse, apply damage and knockouts, and check
   whether the match has ended.
3. If the match is still running, confirm that the caster is still
   eligible to play as a ghost. Resolve the cast using the original
   marked cells and the settled map. Recheck target eligibility for
   a control skill or tile eligibility for Fake Bomb.

An opponent can dodge by leaving the area on the resolution tick.
Knockouts take precedence over skill hits. When a result is set on
that tick, clear pending warnings with the match state. A successful
cast controls movement starting on the following tick. Use only cells
from the original warning so a wall destroyed on the resolution tick
cannot extend the cast. A new obstacle can make marked tiles
unreachable. A cast with no eligible hit or legal placement starts the
retry delay.

### Effects

Fear, Scare and Stun affect movement. Hit players can still place or
use bombs and take damage under the normal combat rules. Ghost skills
deal no direct damage and grant no damage immunity.

During Stun, Fear or Scare, **Q** can still activate a character ability with
no movement component. The server rejects an ability that would move
the controlled player, such as a dash, leap or teleport. Treat an
ability that combines movement with another effect as a single
request, so rejecting its movement also prevents its other effects.
This rejection leaves the character ability's cooldown ready if it
was ready before the request. The player can press Q again once
movement is restored.

| Skill | Server behaviour |
|---|---|
| **Fear** | Disable one opponent's WASD, arrow-key or touch movement input for five seconds by default. |
| **Scare** | Reverse each hit opponent's movement input for two seconds. Up becomes down and left becomes right. Reverse both components of diagonal input. |
| **Fake Bomb** | Place a decoy on the marked tile when the warning resolves. The decoy displays a two-second fuse, then vanishes. It consumes no ordinary bomb slot, blocks no movement and creates no blast, damage or chain reaction. |
| **Stun** | Hold one opponent in place for one second by default. |

The server keeps receiving each controlled player's movement input.
Scare uses the latest held directions every tick and never forces a
stationary player to move. An existing reverse curse and Scare count
as one reversal while they overlap. When Scare ends, any remaining
curse determines how input is interpreted. Fear and Stun use the
latest held input when ordinary movement resumes on the next movement
tick. Released directions stay released.

Each hit player gets a separate effect and protection timer. A
protected player inside Scare's area does not keep another eligible
opponent from being hit.

### Timing and protection

- Each ghost can have one pending skill. Pressing both skill keys on
  the same tick uses the latest accepted request. Additional requests
  during the warning are ignored. After it resolves, one or more hits
  or a successful decoy placement start a single **shared 5-second
  cooldown** for both slots. When a warning
  ends in a miss, a blocked cast or a cancellation, both skills become
  available again after a **1-second retry delay**. Measure it from the
  tick the warning ends. Requests rejected before a warning starts
  leave existing timers in place.
- Affected targets cannot receive another ghost control effect during
  the effect or for **3 seconds after it expires**. Fear, Scare, Stun
  and Chill share this protection and cannot refresh, stack or replace
  one another. Ordinary combat follows its own rules.
- Resolve warnings due this tick in ascending caster player ID order
  after movement, bomb combat and collapse. Recheck eligibility after each hit
  so a later cast cannot apply a second effect to the same target on
  that tick. Resolve Chill contact after active casts. Measure
  protection from the first tick after control ends.
- Switching to spectator or reconnecting preserves the cooldown,
  retry delay and protection. A pending warning ends if ghost
  controls are suspended.
  Knockout clears a movement effect on the target. The ghost deadline
  cancels pending warnings and prevents new casts. An effect already
  applied follows its normal end conditions. A match result clears
  warnings, effects and timers.

At default settings, a warning starts on tick 110 and resolves on
tick 120 after movement and combat. A hit with Stun controls movement
on ticks 121 through 140. The target can move normally on tick 141
and can receive another ghost skill from tick 201. A hit allows the
original caster to use either skill again at tick 220. A miss on tick
120 allows a retry at tick 140. A Scare hit on tick 120 reverses input
on ticks 121 through 160, and the target is eligible again on tick 221.
A Fear hit on tick 120 suppresses
movement on ticks 121 through 220. The target regains movement on tick
221 and can receive another skill from tick 281.

### Skill controls and HUD

Use a short, non-blocking message near the centre of the game view the
first time a player becomes a ghost in each match. Show both bindings
and their effects there. Then keep the two shortcuts visible in a
bottom-centre skill bar, inside the safe area of the game viewport.
The bar stays visible on cooldown and when the player is ready to cast.
Use a solid or translucent dark backing to keep the labels readable
over the arena. Stack the two labels on narrow screens and leave room
for other match controls and touch targets.

| Default binding | In-game description |
|---|---|
| **J** | **Fear** · Disable an opponent's movement controls for 5 seconds. |
| **K** | **Scare** · Reverse opponents' movement for 2 seconds in a square that extends 3 tiles from you in each direction. |

Reserve **Q** for the selected character's ability while alive. **Space**
remains the living bomb key. Activate the ghost skill bindings after the
server confirms ghost mode. Require a fresh press after knockout, a
ghost return or menu dismissal. Use the same binding labels in the
central prompt and the skill bar, including any configured overrides.
On touch layouts, the two labelled skill buttons send the same requests
as the keyboard.
Hide the bar on spectating or match end. Localize the action names and
descriptions. Use readable text for the labels and cooldown in addition
to any animation or colour.

#### On-screen control hints

On the first successful transition to ghost mode, show a short prompt
near the centre for four seconds. The player can move and cast while the
tip is visible. Read the skill names, areas, durations and shared
cooldown from the room's configuration. If Chill is enabled, include
a short contact hint.

> **Ghost controls**
>
> **WASD / Arrow keys** · Move.
>
> **J Fear** · Face an opponent within 2 tiles to disable movement for 5 seconds.
>
> **K Scare** · Reverse movement for 2 seconds in a square extending 3 tiles from you in each direction.
>
> **Chill** · Pass through an opponent to slow them.
>
> Use one skill every 5 seconds.

In skill mode, the bottom-centre bar also serves as the ghost's key
legend. Keep the status in the same spot across ready, cast and
cooldown states.

| Situation | Suggested text |
|---|---|
| Skills ready | **J Fear · K Scare** for the default loadout. |
| No eligible target | **No target in range · Try again in 1 s.** Once ready, show the aiming hint again. |
| A warning is active | Show the selected skill's name over its marked tiles, with an outline distinct from bomb warnings. |
| Either skill is pressed during cooldown | **Shared cooldown · 4 s** with one live countdown for both skills. |
| A living player is affected | Show the effect and its time remaining, such as **Scared · Directions reversed** or **Chilled · Movement slowed**. |
| The local player's movement resumes | **Movement restored · Control protection 3 s**, followed by the protection countdown. |
| Player wants to read the instructions again | Show **Ghost controls** with the current bindings in the in-match help. |

Use the same neutral hint for an empty area and an ineligible target
so that missed casts reveal no hidden players. Replace the previous
message in the bar on each status change. On touch layouts, show the
labelled movement and skill controls in place of keyboard shortcuts.

### Feedback and recovery

While the ghost's skills are ready, lightly outline their areas using
the same reach rules as the server. Include the tile under the ghost.
Use distinct previews for the line and Scare's area. Empty and
occupied tiles look the same. Keep previews subdued so players can
still see bomb warnings. Clear them when a cast starts, ghost controls
close or either shared timer is active.

| Event | What the players see |
|---|---|
| Cast warning starts | Mark the fixed area and show the skill's icon. Opponents can step out of a control area up to and including the resolution tick's movement phase. |
| Both skills ready | Show both bindings with a single **Skills ready** status and highlight their respective areas. |
| Stun lands | The target sees a short **Stunned** label and a remaining-time indicator near their character. The caster's skill bar starts the shared countdown. |
| Fear lands | The target sees **Movement disabled** with the remaining duration. The caster's skill bar starts the shared countdown. |
| Scare lands | Each hit player sees **Directions reversed**, a confusion icon above their character and an effect countdown. |
| Fake Bomb is placed | The decoy displays its fuse and disappears when the fuse expires. The caster's skill bar starts the shared countdown. |
| A control effect ends | Clear the control label and show **Movement restored** once near the bottom-centre HUD. For Chill, show **Speed restored**. |
| Control protection is active | Only the protected player sees **Control protection** and its remaining seconds. Regular bomb damage follows its own rules. |
| No eligible target | Show a neutral miss and the retry delay. A hidden opponent and an empty area give the same response. |
| Cooldown or unavailable controls | Show one countdown next to both skills, such as **Shared cooldown · 4 s**. Both become ready together. A cast request expires on its resolution tick. It does not wait for the player to become eligible. |
| Reconnect or full sync | Restore active effects, their end times and the local ghost's active cooldown or retry delay from the server using the match clock. A reconnect alone does not replay a cast. |

The server confirms each applied effect. Client prediction uses the
confirmed effect and keeps the latest held direction ready for when
it ends. Start the protection countdown from the server-confirmed
end of the effect. Keep the timer visible after the short **Movement
restored** message fades. On reconnect or full sync, restore any
remaining effect and protection from the match clock. If knockout or
the match result ends the effect, clear its indicators and show the
corresponding screen.

#### Countdown updates

Send authoritative updates when a warning starts, lands, is cancelled
or misses, and when an applied effect ends. The caster's cooldown or
retry deadline is private to the caster. The target's protection
deadline is private to the target.

Each client draws the countdown from the relevant deadline and its
synchronized match clock. The server decides when casts and movement
are allowed. A full sync or reconnect restores any current warnings,
effects and local deadlines.

### Bot skill choices

Bot ghosts use the same aiming, visibility, cooldown and protection
checks as human ghosts. Difficulty changes how a bot chooses a cast.
It does not change skill reach or duration.

- **Beginner** continues its patrol and can use an equipped line skill
  when an eligible opponent crosses the direction it already faces.
- **Regular** can turn toward a visible opponent in range. It prefers
  Fear when the opponent is moving toward a nearby living squadmate.
  It can use Scare on opponents already inside its area.
- **Advanced** can use its existing short route search to find a
  casting position. It can prefer Scare when several opponents are in
  range or use an equipped line skill to stop a single opponent.

Bot choices are limited to the skills equipped in the room. When Fake
Bomb is equipped, a bot may use it at a legal tile as a distraction
when a visible opponent is nearby. Chill triggers by contact for
both bots and human ghosts.

Bots resume patrol while their shared cooldown or retry delay is
running. Existing limits on bot ghosts in the final stage still apply.

### Room compatibility

Enable the ghost skill rules at match start only if the room is set to
use them and every human player in the match has negotiated support
for the warnings, active effects and end-of-effect feedback. Otherwise
start the room with the existing ghost configuration. The same rules
apply to every human and bot in the room, including players who are
alive when it starts and become ghosts later.

Freeze that choice for the match. A reconnecting client must support
the room's selected rules to resume an active seat. In a skills match,
an older client receives an update-required message and can resume
within the usual reconnect window with a compatible build. A compatible
client receives the current warnings and effects before resuming input.

### Acceptance scenarios

| Scenario | Expected result |
|---|---|
| An opponent is two tiles ahead and a second one is three tiles ahead. | Default Fear can hit the nearer opponent. Default Scare includes both. |
| Scare starts at `(5, 5)` in open space. | The default square includes `(8, 8)` and excludes `(9, 5)`. Diamond at the same radius excludes `(8, 8)`. |
| Two opponents remain in the Scare area, one under control protection. | Only the eligible opponent is affected. The cast starts one shared cooldown. |
| Fake Bomb resolves on a free floor tile. | A two-second decoy appears and consumes no ordinary bomb slot. It vanishes without a blast. |
| A ghost and a living player with no speed upgrades move across plain floor. | At the default settings, the ghost covers six tiles in the same time the living player covers five. Run the check with both a human ghost and a bot ghost. |
| A living opponent shares the ghost's tile when the cast starts. | The ready outline and the cast warning both include that tile. The opponent is eligible if still inside the marked area at resolution. |
| A breakable wall stands between the caster and the opponent. | The wall stops targeting. It takes no damage. If the warning ends with no hit, the one-second retry delay applies. |
| A wall bounds the casting lane or a hidden opponent stands inside it. | The preview ends before the wall. Hidden occupants and empty tiles look the same. |
| One opponent is hidden in cover and another is visible farther down the same lane. | The visible opponent is eligible. A miss never reveals the hidden player. |
| One ghost presses both skills on the same tick. | Start one warning. A successful cast starts the cooldown for both skills. |
| A target steps out of the marked area on the resolution tick. | The movement phase finishes first, so the target avoids the effect. If no eligible opponent remains in the area, the caster can retry one second later. |
| A target stays in the marked area and survives the resolution tick. | The skill lands after movement and combat. The first controlled movement tick is the following tick. |
| A bomb or collapse knocks out the only target on the resolution tick. | The warning ends as a miss and starts the retry delay if the match continues. The knocked-out player receives no skill hit or control indicators. |
| The last living opponent is knocked out and the match ends on the resolution tick. | Clear the warning and show the match result. No skill hit is applied. |
| A ghost repeatedly presses both skill keys during the retry delay. | The same timer gates both skills. No new warning starts until the first eligible tick. |
| A wall breaks after the warning starts. | The cast stays within the tiles that were shown. |
| The caster walks to another tile or turns during the warning. | The warning stays on the original tiles and a line skill keeps its stored facing. |
| The caster hits the ghost deadline during the warning. | The warning disappears and the cast applies no effect. |
| A ghost casts Fear, then tries Scare before its shared cooldown ends. | Scare is unavailable during the shared cooldown. |
| A ghost casts successfully at tick 120 with the default settings. | Both skill prompts show one shared countdown. A new cast is available at tick 220, exactly five seconds later. |
| Two ghosts cast on the same opponent on the same tick with no other eligible target. | The lower-ID ghost applies its effect. The other cast fails and starts its retry delay. |
| Several ghosts attempt to take turns controlling one target. | During the first effect and the three seconds of protection that follow, the target receives no second effect. Test a cast one tick before protection ends and one on the first eligible tick. |
| Stun expires while the target is alive. | The target sees **Movement restored** once, followed by a three-second protection countdown. Other players receive no private protection timer. |
| The caster switches to spectator and returns during cooldown. | The remaining cooldown follows the seat. A new cast cannot skip it. |
| An stunned player releases movement and presses the bomb key. | The player remains in place during Stun. Normal bomb checks still apply. The released movement does not resume when Stun expires. |
| A feared player tries WASD, arrow keys or touch movement on open ground. | The target stays on the same tile for five seconds, can place a bomb, and sees their movement countdown. The latest movement input applies when control returns. |
| A feared player is next to a wall or bomb. | The same five-second movement lock applies. At expiry the HUD shows **Movement restored** and the protection timer starts. |
| A scared player presses Up or Up + Right and then releases input. | Input is read as Down or Down + Left during reversal. Releasing input stops movement. |
| The protected player reconnects two seconds into protection. | The HUD shows the remaining one second from the match clock. Reconnecting does not replay **Movement restored** or restart protection. |
| A cooldown or protection timer runs for several ticks without a state change. | The HUD counts down from the server deadline using the match clock. The server sends the deadline on the transition and on sync. |
| The cutoff arrives on the same tick as a new request. | The request fails. Effects applied earlier expire on schedule unless the target is knocked out or the match ends. |
| A bomb placed while alive is still on the field when its owner becomes a ghost. | The bomb keeps its original values and can detonate normally. The ghost uses skill controls. |
| A player holds Space, Q, J or K through knockout and becomes a ghost. | The central prompt shows J and K. Held keys trigger no action on transition. A fresh J or K press casts the corresponding skill when ready. |
| A player with a selected character is alive. | Q activates their character ability when available and Space places a bomb. The ghost skill bindings do not cast either ghost skill. |
| A player under Stun, Fear or Scare presses Q. | An ability that leaves the player in place can activate under its usual rules. A movement ability is rejected and can be requested again after control ends. |
| A player casts during the first ghost prompt. | A valid cast works without dismissing the prompt. They can look up both bindings in the match after it fades. |
| The game runs in a narrow browser window. | Both labelled controls and the shared cooldown remain readable in the bottom-centre bar. |
| An administrator selects Diamond, equips Fake Bomb instead of Fear and turns Chill off. | The next match uses Diamond Scare and Fake Bomb as its active skills. Contact produces no slow. Running matches retain their existing configuration. |
| The room is configured for skills and one player starts on an older client. | Every player starts under the existing ghost configuration for that match. |
| Everyone starts with skill support and a player reconnects on an older client. | The running match keeps its skill rules. The client receives an update-required message before it can resume the seat. |

### Admin Settings

Add a **Ghost skills** section to the room's admin Settings. Show the
effective loadout and the selected Scare shape before the match starts.

| Setting | Default | Available values |
|---|---|---|
| J active slot | Fear | Fear, Scare, Fake Bomb, Stun |
| K active slot | Scare | Fear, Scare, Fake Bomb, Stun |
| Scare shape | Square | Square, Diamond |
| Scare radius | 3 tiles | 2 or 3 whole tiles |
| Chill passive | On | On, Off |
| Ghost speed relative to living starting speed | 120% | 105% to 130% |
| Fear and Stun line reach | 2 tiles each | 1 to 3 whole tiles each |
| Fear duration | 5 seconds | 1 to 5 seconds |
| Stun duration | 1 second | 0.5 to 1.5 seconds |
| Shared active cooldown | 5 seconds | 5 to 20 whole seconds |

J and K must have distinct skills. An active skill is enabled when
assigned to either slot. Fake Bomb and Stun are available to assign and
start unequipped. Chill has its own switch and never occupies an active
slot. Present each shape's footprint at the selected radius alongside
the Scare settings to make the difference visible.

Validate saved values on the server. Freeze the configuration when the
match starts, and apply later admin changes to future matches. Use the
same effective configuration for humans and bots. Send it at match
start and on reconnect so the skill bar, controls and previews match the
server. Round configured durations to simulation ticks.

### Scare shape comparison

The counts below include the caster's tile and assume empty floor.
Walls, holes and map edges can reduce the marked area.

| Shape | Boundary | Radius 2 | Radius 3 |
|---|---|---:|---:|
| Square | At most the radius along each axis, including all reachable corners. | 5 × 5, 25 tiles | 7 × 7, 49 tiles |
| Diamond | At most the radius in orthogonal steps from the centre. | 13 tiles | 25 tiles |

Square covers more tiles and reaches the diagonal corners. Diamond
leaves more routes out of the warning near those corners. Both use the
same 500 ms warning, two-second reversal and shared active cooldown.

The earlier forced-drop concept made a survivor place one ordinary
bomb using their available bomb slot, fuse, range and ownership. The
active skill catalogue includes Fake Bomb as the decoy described above.
Scare uses direction reversal.

### Passive Chill

Chill is an automatic contact effect. It applies a **40% speed
reduction for two seconds**, with a **10-second cooldown per ghost**
after a successful application. Apply the multiplier to the target's
ordinary speed after terrain and power-up modifiers. Chill can affect
one eligible living opponent per trigger. If several opponents are
eligible on the same tick, use the lowest player ID.

Trigger immediately on first contact, including when the ghost and the
opponent swap adjacent tiles in the same movement tick. Evaluate contact
after movement and combat. An opponent already in contact when the
cooldown ends must separate and make contact again. Show a slowdown cue
on the hit player as soon as contact triggers the effect. When the
effect ends, restore ordinary movement speed and start the existing
three-second control protection. Active ghost skills and Chill share
that target-side protection. Chill has its own cooldown.

The alternative version of Chill temporarily disables Kick and Throw
Glove for two seconds on the same contact rules. In that design, the
player keeps their power-ups and regains access when the effect ends.
The current configuration uses movement slowdown.

### Follow-up for #375

- Use the same server validation for human inputs, bot choices and admin
  settings. Define capability negotiation, optional skill input and
  authoritative state updates in protocol v0 before rollout.
- Send the marked cells and resolution tick at cast start. On success,
  send the applied tick and expiry for each hit or decoy. Restore effects,
  cooldowns and private protection deadlines on reconnect. Update the
  client, fake players and smoke page together.
- Use the 500 ms active warning, one-second retry delay and three-second
  target protection specified above. Emit the skill's visual cue when a
  warning starts and the Chill cue when contact applies the slowdown.
  Use a distinct sound with a visual cue that also works when muted.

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
