# How to play Keystone

Stay on the island until your squad is the last one standing. Use **WASD** or the **arrow keys** to move and **Space** to place a bomb. **Esc** opens the match menu. A gold arrow follows your character. You start with three hearts, one bomb slot and a blast that reaches one tile in each direction.

Each match starts with a **3, 2, 1** countdown over the island, so you can see where you and everyone else start. Nobody moves until **GO!**, bots included. Hold a direction during the countdown and you set off at GO.

Bombs explode **2 seconds** after you plant them (or **1.2 seconds** with **Fast Fuse**). A chain reaction or Remote can set them off sooner.

- [Classes and skills](#classes-and-skills)
- [Free movement](#free-movement)
- [Winning and ranking](#winning-and-ranking)
- [Island terrain](#island-terrain)
- [Finding and picking up items](#finding-and-picking-up-items)
- [What each item does](#what-each-item-does)
- [Ghosts and spectating](#ghosts-and-spectating)
- [Bot difficulty](#bot-difficulty)

## Classes and skills

The first five characters on the start screen are classes, and each class has one skill. Press **Q** to use it. The other characters have no skill. The button at the bottom of the screen shows your skill, whether it is ready and what to press next. [Full skill rules](skill-rules.md)

| Class | Skill | What happens |
|---|---|---|
| **Hothead** | Self-destruct | Half a second after you press Q you blow up wherever you are, 3 tiles out. Rivals in it lose a heart; your squad is safe. It costs you **1 heart**, so on your last heart it knocks you out. Cooldown 10 s. |
| **Nugget** | Head throw | Your head flies 3 tiles ahead, over walls and bombs, and you land there. Cooldown 8 s. |
| **Pot** | Lid down | You hide in your pot for 2 s and nothing can hurt you. The first blast that hits the pot bounces out 4 tiles. You can't move while hidden; press Q again to come out. Cooldown 8 s, or 3 s if nothing hit you. |
| **Mushy** | Parasite | You jump onto the head of the nearest player within 2 tiles and ride along until they get hurt, safe from blasts. On a rival, they can only see 1 tile around them while you ride. On a squadmate you give them a shield. When they are hurt, or their shield takes a hit, you drop off. Press Q again to get off. Cooldown 10 s. |
| **Magnet** | Catch | You grab up to 2 bombs within 4 tiles, anyone's. Their fuses stop while you hold them. Press Q again to throw them ahead; after 3 s they drop at your feet. Bombs you throw or drop are yours and can't hurt you. Cooldown 6 s. |

## Free movement

Players move freely in 2D space instead of jumping tile by tile or locking to tile lanes.

- **Coordinates and collider model.** Positions use fixed-point integer units with `UNITS_PER_TILE = 240`. Tile `(tx, ty)` has its center at `(tx * 240, ty * 240)` and occupies `[tx - 0.5, tx + 0.5) × [ty - 0.5, ty + 0.5)`. A player's center tile is `centerTile(px, py) = (floor((px + 120) / 240), floor((py + 120) / 240))`, so an exact halfway boundary (`.5`) rounds deterministically toward `+x` or `+y`. Positions are not locked to tile lanes: you can walk anywhere across open floor and stop at any `(px, py)`, including four-tile intersections. Each player has a square movement collider of half-width `colliderRadius` (default `90` units, a `0.75 × 0.75` tile box) and players do not collide with each other. Movement sweeps every tile the collider would newly cover and clamps flush against the first impassable tile, so a player never overlaps a wall at any configured speed cap.
- **Four directions only.** You can move `up`, `down`, `left`, `right` or stop (`none`)—there is no diagonal movement and no diagonal speed gain, and turning never snaps you back to a tile centre line.
- **Holding two direction keys.** The primary direction `move` follows Last-Key-Wins (the most recently pressed key that is still held; releasing it falls back to the previously held key). With `move2Fallback` enabled (default `true`, configured in `match_start.movement`), if `move` is blocked with zero displacement and a perpendicular direction key `move2` is also held, the character spends the tick's budget moving along `move2` and faces `move2`—so holding right and pressing up slides along a north wall until the next opening. **Kick takes priority over corner assist and `move2` fallback**: pressing `move` directly into a stationary (non-sliding) kickable bomb ahead of your `centerTile` (with Kick and without Bomb Pass) kicks the bomb instead of sliding past it. If the blocking bomb is already sliding, Kick does not trigger and corner assist or `move2` fallback still applies. When `move2Fallback` is `false`, a blocked `move` stops in place.
- **Corner assist.** Enabled by default with `nudgeReach = 90` units (`0.375` tile, configurable `0–120` via `match_start.movement`). Only when moving forward clips a single corner tile while the adjacent tile is open and clearing the corner takes at most `nudgeReach` units, the character slides sideways just enough to clear the corner and continue into the opening—never snapping further to a tile centre.
- **Pushing into a wall.** Holding a direction into a solid wall (`#`), breakable wall (`+`) or map edge with zero displacement still updates your facing and shows visible wall-push feedback: a sustained slower walk animation, a subtle forward lean, procedural foot dust and a bump sound on initial contact.
- **Placing a bomb between two tiles.** A bomb is always placed on the player's `centerTile(px, py)` (the tile covering the player's centre, rounding exact `.5` toward `+x` / `+y`). If that tile already holds a bomb, placement fails and never falls back to an adjacent tile. Same-tick ties go to ascending `playerId`.
- **Walking off a newly placed bomb.** Bomb blocking uses a stateless overlap rule: `overlaps(p, T)` is true iff `|px - T.x * 240| < 120 + colliderRadius` and `|py - T.y * 240| < 120 + colliderRadius` (`< 210` units by default). An active bomb blocks entry unless you currently overlap it (or are alive with Bomb Pass). Anyone overlapping a newly placed bomb—the placer, other living players or ghosts—can walk off in any open direction and even turn back while still overlapping. Once completely separated (`overlaps == false`), the bomb becomes permanently solid for that player.
- **Hit detection and shared geometry primitives.** Bomb blasts and erupting volcanic vents check a shrunken square hurtbox centered on `(px, py)` with half-width `hurtRadius` (default `12` units / `0.05` tile; a `0.10 × 0.10` tile box, configurable on the server). When `hurtRadius > 0`, a blast or vent tile `(cx, cy)` hits a player iff `|px - cx * 240| < 120 + hurtRadius` and `|py - cy * 240| < 120 + hurtRadius` (`< 132` units / `0.55` tile at default `hurtRadius = 12`). When `hurtRadius == 0` (center-tile mode), a tile hits iff `centerTile(px, py) == (cx, cy)`, so an exact halfway midpoint (such as `px = 1320`, which resolves to column 6) hits column 6 rather than missing both adjacent tiles. With `hurtRadius > 0`, a player straddling two or four tiles can have their hurtbox span multiple tiles, so a blast on any overlapped hurt tile hits them (still at most one heart lost per tick, credited to the lowest qualifying `bombId`). All combat, terrain and future final-stage hazard or boss checks share three geometry primitives: `centerTile`, `hurtTiles(hurtRadius)` and `colliderTiles(colliderRadius)` (the 1, 2 or 4 tiles overlapped by the movement collider).
- **Speed and terrain cap.** Per-tick speed uses the existing `ticksPerStep()` at the player's `centerTile` at the start of the tick: `unitsPerTick = clamp(floor(240 * num / (den * ticksPerStep)), 1, maxUnitsPerTick)`, with `num/den = 1/1` for living players and `4/5` for ghosts. The default cap `maxUnitsPerTick = 144` (`12.0` tiles/s at 20 Hz) preserves the Speed 2 + ice boost while keeping high-speed movement controllable; the server can set another cap for a match in `match_start.movement`.

## Winning and ranking

Your squad is alive while any member has at least one heart. A living bot on your squad counts the same as a human. A ghost can still help with bombs while ghost play is available. Ghosts and spectators have no hearts and do not keep a squad in contention. Damage counts the hearts you take from other players. Whoever takes a player's last heart gets one kill and credit for that heart of damage. Self-inflicted damage, the island and disconnects give no score. The results also show how many of those kills and hearts came from kicking bombs placed by other players, if you scored with any. After the match, **Show combat details** lists damage you dealt and damage you took from other players. It also shows who you knocked out and which player, if any, knocked you out. Squad placement follows the survival rules below.

| How the match ends | What you see in the results |
|---|---|
| **Exactly one squad is still alive** | In a multi-squad match, the match ends immediately with that squad in first place. One survivor on one heart is enough. A match that starts with only one squad (for example, when an admin turns bot filling off) keeps running until that squad is eliminated or time runs out. |
| **Two or more squads survive to the five-minute limit** | Every surviving squad earns first place. Your results banner shows your squad's placement. If your squad survived, the banner reads **First place** and your squad appears at #1. The other surviving squads are listed alphabetically by member names, with consecutive list numbers. They also earn first place. |
| **The last squads all go out at once** | Rank those squads by the total hearts they had immediately before they went out. The squad with the most hearts wins if it ranks first alone. A tie for first is a draw. If a match starts with only one squad and it is eliminated, there is no winner. |

The game settles all eliminations at the same instant before judging the winner. For example, if a bomb and the collapse take the last survivor from each of the two remaining squads at the same instant, both squads count as eliminated.

Surviving squads always place ahead of eliminated squads. Among eliminated squads, the one that lasted longer places higher. If two squads go out at the same instant, compare their total hearts just before the eliminations. If those totals are equal, the squads share the place. The next rank skips the spots taken by the tie.

- **Multiple squads survive the timer.** When the timer reaches 0:00 after five minutes, squad A has one survivor with one heart and squad B has two survivors with three hearts between them. Both finish first. The most recent squad to go out finishes third.
- **Two squads go out together.** The same collapse wave takes the last members of squads A and B. A had three hearts across its members just before the wave and B had two. A places above B. If those were the last two squads, A wins.
- **Different elimination times.** A squad knocked out with three hearts left at 2:10 places below a squad knocked out with one heart left at 2:11. The earlier hearts only matter when the elimination times match.

On the `island` map, each squad's three players start in distinct outer sectors (9 outer sectors, 11 players from 11 squads per sector at full capacity). Early farming expands before collapse begins: the middle ring opens at 0:25 (20 seconds before Wave 1 at 0:45), the inner ring opens and sectors merge into 3 mid-game regions (3 sectors each) at 1:19 (5 seconds before Wave 4 at 1:24), and the center arena plus the last dividers open at 1:58 (5 seconds before Wave 7 at 2:03). On `arena`, squads start in one of three outer zones opening at 0:45 with the center opening at 1:30. Barriers block movement, kicks, throws and blasts until they open.

On the default 3-minute island schedule, the first 45 seconds stay collapse-free before nine regular coastline collapse waves run every 13 seconds from 0:45 to 2:29 (each warned five seconds early). Power-up drops ramp across the match (`15%` basic at start, unlocking Kick and Fast Fuse at 0:25 and rare offensive power-ups at 1:19, alongside 6 mid-game and 4 center golden supply caches). From the final collapse at 2:29, healing tiles and heal pickups are disabled, bombs use fast fuse with minimum range 3 and deal 2 damage (3 damage sudden death from 2:39), and the final centered octagon of 196 tiles contains 37 irregular cover wall tiles. Survivors continue playing on the remaining island until the match ends. [Exact timing and standings rules](protocol-v0.md#collapse-and-results-107)

## Island terrain

| Tile | What to expect |
|---|---|
| **Ice** | Increases your movement speed while your `centerTile` is on an intact ice tile (no sliding inertia; capped at `12.0` tiles/s). |
| **Mud and quicksand** | Slow your movement while your `centerTile` is on either tile. Quicksand slows you more than mud. |
| **Cover** | Living players whose `centerTile` is on an intact cover tile are hidden from distant rivals. A nearby rival or active rival ghost can reveal you within two tiles. Bombs and explosions stay visible. |
| **Healing tile** | Move your `centerTile` onto a ready tile while missing a heart to heal one heart. The tile recharges after 20 seconds. |
| **Volcanic vent** | Cycles through calm, warning and erupting phases. Erupting vents detonate bombs on them and damage living players whose hurtbox overlaps the vent tile (the match's `hurtRadius`, default `12`). |
| **Collapsing ground** | Eliminates living players whose `centerTile` collapses. Survivors overlapping an adjacent newly collapsed tile are never pulled into the hole and can always retreat toward their safe `centerTile`. |

[Terrain rules](protocol-v0.md#ice-tiles-274)

## Finding and picking up items

1. **Bomb a breakable wall.** When the match starts, each breakable wall has an 80% chance to hide one item. It is invisible until the wall breaks. The item appears exactly where the wall stood. An empty wall leaves ordinary floor.
2. **Walk onto the item.** A living player collects it automatically. Most items are used up even when their effect is already at the cap. A full-health player leaves Heal on the ground. A bot that already has one Speed upgrade also leaves any additional Speed items.
3. **Knock out a rival.** A knocked-out player, bot or human, drops every item they picked up onto the floor where they fell and the nearest empty floor up to two tiles away. Three bombs drop two Bomb items. Drops never land in a blast that is still showing, so they usually appear just outside it. Items that find no room are lost.
4. **Watch for the next blast.** An explosion burns exposed items it reaches. An item survives the explosions happening at the instant it is revealed, including a chain of bombs that go off together. A later blast can destroy it. If the ground collapses, any item there is lost, even if it was still hidden in a wall.

An exposed item sits on ordinary floor. Players and sliding bombs can pass over it, and you can place a bomb on that tile. Ghosts have no upgrades: everything a player picked up drops on the floor at the knockout. Picking up a new item or using a healing tile requires a living player. [Full item rules](power-ups.md)

## What each item does

Choose **Items** in the in-game **How to Play** guide to see an animated example for each pickup.

A coloured outline on the item identifies Remote, Pierce, Throw Glove and Bomb Pass. Throw Glove is disabled by default. When all power-ups are enabled, the four rare kinds account for about one hidden item in eight. The 80% chance applies to finding any item in a wall.

| Item | What happens | Limit or example |
|---|---|---|
| **Bomb** | Adds one slot for a bomb you can have active at the same time. A bomb frees the slot when it goes off or is removed. | Start with one slot and build up to four. With two slots, you can place a second bomb while the first fuse is still running. |
| **Range** | Adds one tile to the reach of later bombs in each of the four directions. The blast also covers the tile where the bomb sits. | Start with one tile of reach and build up to four. With two tiles of reach and nothing in the way, the blast covers nine tiles altogether. |
| **Speed** | Increases continuous movement speed via `ticksPerStep()`: on ordinary floor at default settings, a human moves at `5.0` tiles/s (`60` units/tick) at the start, `6.67` tiles/s (`80` units/tick) after one upgrade and `10.0` tiles/s (`120` units/tick) after two (capped at `12.0` tiles/s / `144` units/tick on ice). | Humans can gain two Speed upgrades. Bots can gain one. |
| **Kick** | Press toward a resting bomb that blocks all forward motion in your row or column to send it sliding. You can be off-centre. You stay put. Kick takes priority over `move2` fallback for stationary (non-sliding) bombs, while an already sliding bomb allows `move2` fallback instead; sideways corner nudging never triggers Kick. The bomb stops before a living player, another bomb, a wall or a gap. It slides past ghosts. | One pickup unlocks Kick for living players. Ghosts can kick without the pickup. Every tile overlapped by a living player's movement collider (up to four tiles) blocks a sliding bomb. If a bomb is already overlapped by a living player, it stays put. The fuse and blast reach stay the same. A blast can set off a sliding bomb. If you are the last player to move the bomb with a kick, its hits on other players count toward your damage and kills. |
| **Shield** | Absorbs the next damaging blast, saves your heart and gives one second of blast protection. The shield is used up. | You can hold one shield. A collapsing tile can still knock you out. |
| **Heal** | Restores one heart on pickup. | At two hearts, it brings you to three. At three hearts, it stays on the ground for someone else. |
| **Remote** | Press **E** to trigger all the active bombs you placed. Normal fuses and chain reactions still apply. | One pickup unlocks Remote. A bomb can still explode before you press **E**. |
| **Pierce** | Your later bombs blast through breakable walls and break every one they can reach. Solid walls and collapsed ground stop the blast. | One pickup unlocks Pierce. A bomb you placed earlier retains its original reach and pierce setting. |
| **Throw Glove** | Press **F** while standing on a bomb or facing an adjacent resting bomb to lob it 3 tiles forward over walls, bombs and players. If the landing tile is blocked, the bomb bounces forward one tile at a time until it finds open floor, stopping safely before collapsed ground or the map edge. | One pickup unlocks Throw Glove (living players only). A thrown bomb keeps its fuse, owner, reach and pierce setting. |
| **Bomb Pass** | Lets you walk right through active bombs instead of being blocked by them. | One pickup unlocks Bomb Pass (living players only). If you also hold Kick, walking into a bomb steps onto it rather than kicking it. You still cannot place a second bomb on top of an existing one. |
| **Fast Fuse** | Your later bombs detonate in **1.2 seconds** instead of 2 seconds. | One pickup unlocks Fast Fuse. Bombs you placed earlier keep their original fuse duration. |
| **Mischief Skull** | Applies a random 8-second curse: reversed movement, slowed movement, no bomb placement, or automatic bomb drops. Come within `1.0` tile center-to-center (`dx² + dy² <= 240²`) of another living uncursed player to pass the remaining curse. | Not held or dropped on knockout. Clears on expiry or knockout, and blasts burn skulls on the floor. |

## Ghosts and spectating

### After you are knocked out

While ghost play is available, the knockout panel gives you four choices.

| Choose | What happens |
|---|---|
| **Become a ghost** | Return to the island with zero hearts. You can move and use bombs to help your squad. |
| **Spectate** | Watch the rest of the match through another player's camera. You can return as a ghost while ghost play is available. |
| **Play again** | Go to a new lobby without waiting for the current match to end. |
| **Leave match** | Confirm to leave this match and return to the start screen. |

When ghost play is disabled or the ghost deadline has passed, you can spectate, play again, or leave. If the connection drops, your living character stays on the map for up to ten seconds and can still take damage. Reconnecting in time while alive lets you keep playing. If you are knocked out while disconnected, a recoverable seat becomes a ghost automatically while ghost play is available. The server keeps a disconnected seat available to resume for up to thirty seconds.

### Playing as a ghost

While ghost play is available, knocked-out bots automatically become ghosts. They can move, kick bombs and place bombs under the same rules as you.

- Move freely with **WASD** or the arrow keys at 80% (`4/5`) of starting speed (`4.0` tiles/s on plain floor), subject to ice, mud and quicksand multipliers, corner nudging and `move2` fallback. Walls, holes and un-overlapped active bombs still block you, while newly placed bombs you overlap allow you to walk off. If the ground under your `centerTile` collapses while you are an active ghost, the game moves you to the center of the nearest available floor. If there is no space to land, you spectate. Explosions cannot damage ghosts.
- Use **Space** to plant a bomb. Ghost bombs can damage enemies, break walls and trigger other bombs. Your blasts spare squadmates. A ghost has one bomb slot and range 1, because your upgrades dropped when you were knocked out. Bombs you placed while alive still use the range they had. Damage to enemies and enemy knockouts count toward your personal combat stats.
- Ghost bombs have a **5-second cooldown** by default. A room with an older client uses at least **10 seconds**. The ghost panel shows the countdown for your match.

### Watching another player and returning

Select **Show players** to open the list. You can watch any living player, including rivals and bots. Green names are squadmates. The rival who knocked you out is marked red while they are still alive. A cyan frame stays on the player you’re watching. If they go out, the camera and frame move to another survivor.

While the dock says **Possessing**, your camera follows the selected player. They still control their own character. Choose **Return as a ghost** to land beside them if an adjacent floor tile is free of bombs. If the target has been knocked out or their adjacent tiles are blocked, the game tries your last position and then the nearest open floor. You keep the same bomb cooldown.

### When ghosts disappear

With current clients, ghost play ends when the timer reaches **1:00 remaining**. In a five-minute match, that’s four minutes after the start. Rooms that started with an older ghost-capable client use the final collapse warning as the deadline. Every ghost immediately disappears from the arena and minimap. Players who were ghosts or still choosing switch to spectating, and **Return as a ghost** goes away. The island’s collapse follows its own schedule.

Bombs already on the island follow their normal fuse, chain reaction and collapse rules. They can still hit players after a ghost has disappeared. If the match finishes earlier, the results end ghost play right away.

[Detailed ghost rules](ghost-rules.md)

## Bot difficulty

By default, the server fills empty squad places with bots and makes additional bot squads up to a 99-player match. For example, with two humans in the same squad, a bot fills their third place. During playtests, an admin can switch bot filling off or cap the number of bots for new matches, so a match can start with fewer than 99 players or no bots at all. The server randomly assigns 5 to 10 bots (capped to the match's bot count) to Advanced and divides the other bots between Beginner and Regular. A particular match can have zero bots in either of those two tiers. A bot keeps its assigned difficulty for the whole match. With [free movement](#free-movement), bots still go from one tile centre to the next and choose a new direction only on a centre.

| Difficulty | Movement and danger | Bombs | Items |
|---|---|---|---|
| **Beginner** | Roams without planning an escape from upcoming blasts. | Places bombs at random intervals, including on empty tiles. | Collects items it happens to walk over. |
| **Regular** | Reacts to nearby blasts and collapses in the last quarter-second. Looks for an escape up to two steps away. | Looks for opportunities near an enemy or breakable wall. | Collects items it happens to walk over. |
| **Advanced** | Predicts bomb chains and warned collapse tiles. Plans an escape before committing to a bomb. | Attacks enemies or breaks walls when it can find a safe way out. | Goes out of its way to collect useful items up to five safe steps away. |

For example, if two bombs can trigger each other, an Advanced bot can avoid the second bomb's blast before its fuse would normally expire. A Regular bot may wait until danger is closer, and a Beginner may keep walking into it. All tiers can gain one Speed upgrade. A knocked-out bot stops playing.

[Server bot reference](../server/README.md#bot-difficulty) · [Bomb and damage rules](bomb-rules.md)
