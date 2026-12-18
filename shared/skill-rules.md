# Class skills (#430)

Five characters are classes (a player's `character`, see [Player characters](protocol-v0.md#player-characters-236)), and each class has one skill, used with **Q**. Other characters have none: Q does nothing for them. [Five classes](../docs/design/five-classes.md) describes the design; this page is the rules the server runs and the client shows. The server decides everything: the client sends a press and draws what snapshots say.

The values below are the defaults. The admin page and `POST /admin/api/config` change them for the next match ([ADMIN.md](../server/ADMIN.md#post-adminapiconfig)); a match keeps the values it started with. Times are in ms, distances in tiles.

## Using a skill

- A press is the optional `skill: true` in an `input` message. Presses in a burst fold together like `placeBomb`. During the start countdown, and for a ghost or a knocked-out player, a press does nothing.
- A skill can be used when its cooldown is over and it is not already busy. Most cooldowns start at the press; Lid down's and Parasite's start when they end.
- A second press while a skill is busy ends it early: Pot comes out, Mushy gets off, Magnet throws.
- Presses are handled each tick after bombs are placed and before blasts go off, in `playerId` order.
- A knockout ends whatever a skill was doing (a rider gets off, held bombs drop, an armed Hothead does not go off).

## The skills

| Class | Skill | What it does | Defaults |
|---|---|---|---|
| `hothead` | Self-destruct | Arms; after the delay Hothead blows up where they stand, wherever they have run to. | delay 500, range 3, costs 1 heart, cooldown 10,000 |
| `nugget` | Head throw | The head flies over anything to a tile ahead; Nugget lands there when the flight ends. | distance 3, flight 200, cooldown 8,000 |
| `pot` | Lid down | Pot hides and takes no damage. The first blast that hits the pot bounces out. | 2,000 in the pot, bounce range 4, cooldown 8,000 after blocking a hit or 3,000 when nothing hit |
| `mushy` | Parasite | Mushy rides the nearest player in reach. | reach 2, rides until the host is hurt (`parasiteMs` 0, no time limit), cooldown 10,000, a rival sees 1 tile around them (`parasiteViewTiles` 1) |
| `magnet` | Catch | Magnet takes the nearest bombs in reach off the map and holds them, then throws them. | reach 4, up to 2 bombs, holds 3,000, cooldown 6,000 |

### Self-destruct

- The blast covers every tile up to `selfDestructRange` steps away: up, down, left and right steps for the `diamond` shape (the default), diagonal steps too for `square`. `spread` is a diamond that goes off ring by ring, 80 ms apart.
- Walls and holes stop it. A crate is hit (it breaks as in a bomb blast) and stops it. Power-up tiles burn as in a bomb blast, and bombs in the blast go off.
- It hits like a bomb owned by Hothead: one heart from each rival in it, and none from Hothead's squadmates. A shield, Lid down and invulnerability work as against a bomb.
- It costs Hothead `selfDestructHearts` (1) at once. That is not a hit: shields and invulnerability don't stop it, and on its last heart it knocks Hothead out, credited to Hothead (cause `bomb`).

### Head throw

- The head lands on the first open floor tile (no wall, crate, hole or bomb) at `headThrowDistance` tiles in the facing direction, else up to twice as far, else nearer, down to 1 tile. With nowhere to land the press does nothing and costs no cooldown.
- While the head flies Nugget can't move or place bombs. Nugget can be hit where they stand until they land.

### Lid down

- Pot can't move, place, throw or detonate bombs while hidden, and takes no damage from blasts or volcanic vents. A collapse still knocks Pot out.
- The first blast to reach the pot in each hide bounces out `lidBounceRange` tiles from Pot in four directions. It hits like a bomb owned by Pot, so it can't hurt Pot or Pot's squadmates. Pot's own bombs bounce too.
- Pot comes out after `lidDownMs` or on a second press. The cooldown is `lidDownCooldownMs` if a blast hit the pot, `lidDownMissCooldownMs` if not.

### Parasite

- Mushy jumps onto the nearest living player within `parasiteReach` tiles (centre to centre) who is not a ghost and not riding or ridden. With nobody in reach the press does nothing.
- The rider moves with the host and can't steer, and blasts and vents can't hurt it. It can still place bombs, on the host's tile.
- On a squadmate, the host gets a shield (`skill.shield` in snapshots). It blocks the next blast that hits the host and gives 1 s of invulnerability.
- The rider drops off when the host is hurt: a blast or a vent that costs the host a heart, or that the host's shield (the squadmate shield or a Shield power-up) takes. A blast Lid down blocks does not drop it. So do a second press and the host being knocked out. A ride has no time limit unless an admin sets `parasiteMs` (0, the default, is none; up to 30,000). A rider who drops off gets 1 s of invulnerability.
- In snapshots, `skill.stateMs` is 0 while riding with no time limit. Bots get off after 4 s of riding, so a bot never rides one host for the rest of the match.
- **The rival's view is blocked.** The design left this open, as it goes against the 12 December decision of no view blocking in Sprint 3; #430 turned it on, as the design has it. `parasiteViewTiles` (default 1, 0 to 5) is how far the rival can still see: `match_start` carries it, and while a rival's Mushy rides a `skills=1` player, their client darkens everything farther than that many tiles from their own tile. A squadmate's Mushy never does. Only the client draws it: the server sends the same snapshots either way. An admin can set it to 0 to leave the view alone, and then the rival sees only the rider on their head and a notice.

### Catch

- Magnet takes up to `catchMax` bombs within `catchReach` tiles (centre to centre, walls or not), nearest first, any owner's, not ones that are sliding. Only presses with a bomb in reach count.
- Held bombs are off the map and their fuses stop. They don't count against their owner's bomb limit while held, and count against Magnet's once thrown or dropped.
- A second press throws them one at a time, 4 ticks apart, from the tile ahead of Magnet in the facing direction, sliding like a kicked bomb. After `catchHoldMs` they drop instead, on Magnet's tile or a free tile next to it.
- A thrown or dropped bomb becomes Magnet's, keeps the fuse it had left, and can't hurt Magnet.

## Bots

Bots of every class use their skill: Pot hides, Nugget throws its head clear and Mushy rides someone when a blast is about to reach them; Magnet catches a rival's bomb about to go off near it and throws it at once; Hothead arms with a heart to spare and two rivals within 2 tiles, or one on their last heart. Bots run from an armed Hothead's blast as from a bomb's.

## What clients see

Clients that send `skills=1` on `/ws` get each player's skill state in snapshots and a `skill_hit` message when a rival's skill hurts them ([Protocol v0](protocol-v0.md#class-skills-430), [binary version 9](binary-snapshots.md#version-9-only-what-is-near-each-player-366)). Other clients can't use skills (they never send `skill`), and see the results only: players who stop, a big blast, bombs that vanish.
