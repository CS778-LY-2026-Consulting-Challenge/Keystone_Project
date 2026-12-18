# Five classes (#377)

Five of the characters a player can pick are classes. A class has its own colour, so players are easier to tell apart in a 99-player match, and its own skill, on **Q**. Everything else is the same for every class: 3 hearts, the same speed, the same bombs and power-ups. The other characters stay in the game with no skill.

![The five classes, their colours and skills](five-classes.png)

The skills were tried in a playable web prototype and changed after the 15 December playtest review. The numbers below are the defaults and still need playtesting; the admin page can change them. Class sprites in four directions are #378. The skills are in the game since #430: [Skill rules](../../shared/skill-rules.md) has the exact rules, which settle the questions this page left open.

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

Press Q to arm. After 0.5 s Hothead blows up where they stand: a blast 3 tiles out in every direction. Hothead can keep running while it is armed, so the idea is to run into a crowd first. The blast costs Hothead 1 heart (changed from 2 after play-testing in #430), so it knocks out a Hothead on its last heart.

- Walls stop the blast. A crate breaks and stops it.
- It hits rivals like a bomb: one heart each. Hothead's squadmates are safe. The heart it costs Hothead is not a hit, so a shield doesn't stop them.
- Players see a red ring pulsing around Hothead before it goes off.
- Blast shape is still open, as the 15 December review left it: a diamond (the default), a square (9×9 at 4 tiles), or a diamond that spreads out from Hothead ring by ring. The admin page can pick any of the three.

### Nugget: Head throw

Nugget throws their own head 3 tiles ahead, over walls, crates and bombs, and the body runs after it at once. A yellow ring shows where the head will land. It is for getting out of a trap or getting close to a rival, not for damage. The throw fails if there is nowhere to land.

### Pot: Lid down

Pot hides in the pot for up to 2 s. Pot can't move or place bombs while hidden, and nothing hurts it for the whole time, not only the first hit. The first blast that hits the pot bounces out 4 tiles in all four directions, once per hide, and that includes Pot's own bomb. Press Q again to come out early. If nothing hits the pot, the cooldown is only 3 s.

### Mushy: Parasite

Mushy jumps onto the head of a player up to 2 tiles away and rides along until that player is hurt (changed from a 6 s limit after play-testing in #430). Mushy can't steer them. Press Q again to get off.

- **On a rival:** the rival can only see 1 tile around them, and Mushy can put bombs right under them. When the rival is hit once, Mushy drops off unhurt.
- **On a squadmate:** the squadmate gets a shield. When the shield takes a hit, Mushy drops off.
- The cooldown starts when Mushy gets off.

**Decided in #430:** Parasite blocks the rival's view, as designed, so the rival sees only 1 tile around them while Mushy rides them. This goes against the 12 December decision of no view blocking in Sprint 3. An admin can change how far the rival sees in the Skills tab, or set it to 0 to leave the view alone; the rival then sees Mushy on their head and a notice instead.

### Magnet: Catch

Magnet catches up to 2 bombs within 4 tiles, including rivals' bombs and bombs behind a wall, and can hold them for 3 s. Their fuses stop while Magnet holds them. Press Q again to throw them in a straight line. Thrown bombs become Magnet's and can't hurt Magnet. Hold them too long and they drop at Magnet's feet, ticking again from where they stopped.

## Ideas from the 15 December review that we did not take

- **A bomb on your head.** The review described the head throw as putting a bomb on your head and throwing it, which can easily hit yourself. We kept Nugget's head throw as a way to move, as the prototype has it.
- **Chicken.** Throws droppings forward; a player who is hit can't see or is slowed, and it spreads to players next to them. We kept the five classes above. It can come back as a later class.

## Art

The sprites on the sheet above were recoloured from the Ninja Adventure pack for the proposal. The walk sprites in the game (#378) follow proposal 2 instead, the 16 px designs an AI coding assistant drew for #377, redrawn to match the other characters: each class has the pack's Villager body and walk cycle in its colours, under a head with its feature, Hothead's flame, Pot's pot, Mushy's cap and Magnet's magnet, and Nugget's chicken head drawn to match. The heads are drawn in `client/tools/sprites/make_sprites.gd`, and the [asset register](../../client/assets/README.md) marks them as AI-generated.
