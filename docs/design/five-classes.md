# Five classes (#377)

Five of the characters a player can pick are classes. A class has its own colour, so players are easier to tell apart in a 99-player match, and its own skill, on **Q**. Everything else is the same for every class: 3 hearts, the same speed, the same bombs and power-ups. The other characters stay in the game with no skill.

![The five classes, their colours and skills](five-classes.png)

The skills were tried in a playable web prototype and changed after the 15 December playtest review. The numbers below are the prototype's defaults and still need playtesting. Class sprites in four directions are #378; building the skills into the game is 4.9 (#430).

## The classes

| Class | Role | Colour | Skill (Q) | Cooldown |
|---|---|---|---|---|
| **Hothead** | Demolisher | Red `#E0394C` | **Self-destruct** | 10 s |
| **Nugget** | Runner | Yellow `#F1C471` | **Head throw** | 8 s |
| **Pot** | Guardian | Blue `#79B8CE` | **Lid down** | 8 s (3 s if nothing hit) |
| **Mushy** | Shaman | Purple `#A5608B` | **Parasite** | 10 s |
| **Magnet** | Engineer | Silver green `#ABC2BC` | **Catch** | 6 s |

The colours come from the main colour of each class sprite, all in the game's palette. Hothead's red also shows on Nugget's comb and on Magnet's magnet, so the body colour, not the red, is what tells them apart.

### Hothead: Self-destruct

Press Q to arm. After 0.5 s Hothead blows up where they stand: a blast 3 tiles out in every direction. Hothead can keep running while it is armed, so the idea is to run into a crowd first. The blast costs Hothead 2 hearts, so it knocks out a Hothead on 2 hearts or fewer.

- Walls stop the blast. A crate breaks and stops it.
- Players see the armed area in red before it goes off.
- Blast shape is still open, as the 15 December review left it: a diamond (the default), a square (9×9 at 4 tiles), or a diamond that spreads out from Hothead ring by ring.

### Nugget: Head throw

Nugget throws their own head 3 tiles ahead, over walls, crates and bombs, and the body runs after it at once. A yellow ring shows where the head will land. It is for getting out of a trap or getting close to a rival, not for damage. The throw fails if there is nowhere to land.

### Pot: Lid down

Pot hides in the pot for up to 2 s. A blast that hits the pot bounces out 4 tiles in all four directions, and that includes Pot's own bomb. A red ring under Pot means a blast is coming. Press Q again to come out early. If nothing hits the pot, the cooldown is only 3 s.

### Mushy: Parasite

Mushy jumps onto the head of a player up to 2 tiles away and rides along for up to 6 s. Mushy can't steer them. Press Q again to get off.

- **On a rival:** the rival can only see 1 tile around them, and Mushy can put bombs right under them. When the rival is hit once, Mushy drops off unhurt.
- **On a squadmate:** the squadmate gets a shield. When the shield takes a hit, Mushy drops off.
- The cooldown starts when Mushy gets off.

**Open question:** blocking the rival's view goes against the 12 December decision of no view blocking in Sprint 3. Whoever builds the skill in 4.9 (#430) decides.

### Magnet: Catch

Magnet catches up to 2 bombs within 4 tiles, including rivals' bombs and bombs behind a wall, and can hold them for 3 s. Press Q again to throw them in a straight line. Magnet's own thrown bombs can't hurt Magnet. Hold them too long and they drop at Magnet's feet, still ticking.

## Ideas from the 15 December review that we did not take

- **A bomb on your head.** The review described the head throw as putting a bomb on your head and throwing it, which can easily hit yourself. We kept Nugget's head throw as a way to move, as the prototype has it.
- **Chicken.** Throws droppings forward; a player who is hit can't see or is slowed, and it spreads to players next to them. We kept the five classes above. It can come back as a later class.

## Art

The sprites on the sheet above were recoloured from the Ninja Adventure pack for the proposal. The walk sprites in the game (#378) follow proposal 2 instead, the 16 px designs an AI coding assistant drew for #377, redrawn to match the other characters: each class has the pack's Villager body and walk cycle in its colours, under a head with its feature, Hothead's flame, Pot's pot, Mushy's cap and Magnet's magnet, and Nugget's chicken head drawn to match. The heads are drawn in `client/tools/sprites/make_sprites.gd`, and the [asset register](../../client/assets/README.md) marks them as AI-generated.
