# Server

Node.js game service with [JSON v0 control messages](../shared/protocol-v0.md), [binary match snapshots and recovery](../shared/binary-snapshots.md), invite squads, server-owned movement and [bomb combat](../shared/bomb-rules.md) at 20 Hz. Connections without binary negotiation receive JSON snapshots.

Island matches with `collapseShape=1&symmetricFinal=1` on every human connection use a centered 196-tile octagon for the last wave. See the [collapse rules](../shared/protocol-v0.md#collapse-and-results-107) for older clients.

The island's coastline masks, and the tiles each standard wave sinks, are built once per server process, on the first island match, and every match after that shares them, so neither a match start nor a collapse wave rebuilds them (#446). A wave at any other inset still scans the whole map.

## Run locally

For playtest analysis, see [what the event log collects and how to download it](ADMIN.md#playtest-events-116). The local default is `server/data/playtest.jsonl`.

Requires Node.js 22 or newer. From the repository root:

```sh
npm ci
npm start --workspace=server
npm test --workspace=server
```

Use `npm run smoke --workspace=server` for the [automated invite and bot match check](../TESTING.md#automated-smoke-test).

The server listens on `127.0.0.1:3000`: WebSocket at `/ws`, HTTP health check at `/health` and the [admin API](ADMIN.md) under `/admin/api/` with its [admin page](ADMIN.md#the-admin-page-75) at `/admin`. `HOST` and `PORT` configure the listener; an empty `HOST` uses `127.0.0.1`. `ADMIN_TOKEN` or a complete GitHub admin login configuration turns on the admin API. Caddy handles TLS for the deployed URL `wss://cs778.gaoharry.com/ws`.

`MOVEMENT_SPEED=5` is the **agreed local integration default; the production value still needs team agreement**, in tiles/second (allowed values: 1, 2, 4, 5, 10, 20; each gives a whole-tick movement interval). Snapshot rate remains 20 Hz. Movement uses a cooldown shared by all directions, so changing directions, tapping/releasing keys or sending bursts cannot increase speed. Players can overlap. Each match starts with its own copy of the arena.

## Free movement (#361)

New matches use [free movement](../shared/protocol-v0.md#free-movement-360) by default (`MOVEMENT_MODE=free`): players move continuously along tile lanes and `match_start` carries `movement`. Set `MOVEMENT_MODE=grid` to start new matches on the grid instead. Each match keeps the movement it started with. `POST /admin/api/config` with `movement` changes it for the next match: `null` or `{ "mode": "grid" }` for the grid, or `{ "mode": "free" }` with any of the fields below.

These optional variables tune free movement and do nothing on the grid. A value out of range stops the server at start-up with an error that names the setting.

| Variable | `movement` field | Default | Meaning |
|---|---|---|---|
| `MOVE_MAX_UNITS_PER_TICK` | `maxUnitsPerTick` | `144` | Speed cap per tick, `1` to `239` units (a tile is 240) |
| `MOVE_COLLIDER_RADIUS` | `colliderRadius` | `90` | Half-width of the player's square movement collider, `1` to `120` units (`90` = `0.75 × 0.75` tile) |
| `MOVE_NUDGE_REACH` | `nudgeReach` | `90` | Maximum sideways corner-assist distance into an adjacent opening, `0` to `120` units (`0` disables it) |
| `MOVE2_FALLBACK` | `move2Fallback` | `true` | `true` or `false`: whether a blocked direction falls back to the other held key |
| `HURT_RADIUS` | `hurtRadius` | `12` | Half-width of the blast and vent hurtbox, `0` to `120` units. `0` hits the centre tile only |

For example, `MOVE_COLLIDER_RADIUS=84 MOVE_NUDGE_REACH=100 npm start --workspace=server`. Free movement needs a map at most 273 tiles wide and high, because binary snapshots send positions as 16-bit units. Larger maps play on the grid only: the server refuses to start or to switch to free movement on them.

- [`src/free-movement.js`](src/free-movement.js) has one tick of movement (`stepPlayer`) and the settings, [`src/geometry.js`](src/geometry.js) the position helpers that combat shares, and [`src/input-queue.js`](src/input-queue.js) the queue that files each input under its tick ([Input timing](../shared/protocol-v0.md#input-timing)). `Game.stepFree()` moves one player: humans in ascending playerId order, then bots, before bombs slide or are placed.
- Every player has `px` and `py` in units and `x` and `y`, the centre tile. Place a player with `setPlayerTile()`, or change `px` and `py` and call `syncTile()`; combat trusts `x` and `y` when they disagree. On the grid each tick derives `px` and `py` from `x` and `y`.
- Bots keep their grid logic: a bot picks a direction only on a tile centre, holds it to the next centre and stops exactly there, then considers a bomb. Smarter free movement for bots is #368.
- JSON snapshots add `px`, `py`, `moving` and `pushing` to each player. Binary clients that add `freeMove=1` to the version 7 options get version 8, or version 9 with the `freeMove` flag.

## Maps (#121)

`MAP_NAME` picks the map: `island` (the default) or `arena`. To play the arena on a local server, run `MAP_NAME=arena npm start --workspace=server`. To switch the live server, change the default in `compose.yaml`.

- Maps are listed in [`src/maps.js`](src/maps.js). The island's files in `src/maps/` are written by [`make_island.gd`](../client/tools/sprites/make_island.gd), together with the client's picture of it, so change the script and not the files.
- `match_start.map` carries the map's optional `name` and `terrain`, as [Protocol v0](../shared/protocol-v0.md) describes.
- **Healing tiles (#144)** are `h` in `terrain`: nine on each map. `Game.heal()` gives a heart to players who stepped onto a ready one this tick and `HEAL_COOLDOWN_MS` (20 s) rests it; `room.healReadyAtMs` keeps the cooldowns and snapshots send them as `healCooldowns`. Binary clients get them in version 6 with `powerUps=1&heal=1` ([binary snapshots](../shared/binary-snapshots.md)).
- **Ice tiles (#274)** are `i` in `terrain` (70 tiles in the island's Snowfield biome). `Game.ticksPerStep(x, y, speed, combat)` reduces the step interval when stepping away from an intact ice tile to `max(1, round(base * 2 / 3))` whole ticks — 3, 2, or 1 tick instead of 4, 3, or 2 at the default speed of 5 tiles/s across speed power-ups 0–2. It applies to living players, bots and ghosts (before `GHOST_MOVEMENT_FACTOR`). Collapsed ice tiles (`~`) are impassable and no longer apply the boost.
- **Mud and quicksand tiles (#288)** are `m` (263 tiles in Swamp) and `q` (126 tiles in Desert) in `terrain`. `Game.ticksPerStep(x, y, speed, combat)` increases the step interval when stepping away from an intact tile to `max(base + 1, round(base * 4 / 3))` whole ticks on mud and `max(base + 2, round(base * 3 / 2))` whole ticks on quicksand — 5, 4, or 3 ticks on mud and 6, 5, or 4 ticks on quicksand at the default speed of 5 tiles/s across speed power-ups 0–2. It applies to living players, bots and ghosts (before `GHOST_MOVEMENT_FACTOR`). Collapsed mud and quicksand tiles (`~`) are impassable and no longer apply the slowdown.
- **Cover tiles (#289)** are `g` in `terrain` (185 tiles on the island map). `Game.isInCover(x, y, combat)` and `Game.isConcealedFromSquad(target, observerSquadId, room)` determine whether a living player on an intact cover tile is concealed from an opposing squad beyond Manhattan distance `2` (`COVER_REVEAL_DISTANCE`); bot bomb targeting uses this check, while snapshots still send all players and the client handles visual hiding. Knocked-out players, active ghosts and collapsed cover tiles (`~`) are not concealed.
- **Volcanic vents (#290)** are `v` in `terrain` (16 tiles in the island's Volcano biome). Vents follow a deterministic 12 s cycle from `elapsedMs` (`8 s` calm → `2 s` warning → `2 s` erupting). While erupting, intact vents immediately detonate bombs resting on them and damage living non-invulnerable players on them (1 heart, or shield break, with 1 s invulnerability). `forecastDanger()` includes warned and erupting vents so bots avoid or escape them. Collapsed vents (`~`) stop erupting.
- **Terrain helpers.** `Game.terrainAt(x, y)` gives the ground under a tile, and `Game.ticksPerStep(x, y, speed, combat)` is the one place that decides how long a step takes.

### Locked zones (#388)

Both built-in maps use [zone layouts](src/zones.js). On the `island` map, the outer board is partitioned into 9 sectors across three concentric rings plus the locked center arena; teammates spawn in distinct outer sectors (11 players from 11 squads per sector at full capacity). Early farming expands before collapse begins: the middle ring opens at `0:25` (20 seconds before Wave 1 at `0:45`), the inner ring opens and sectors merge into 3 symmetric mid-game super-regions (3 sectors each) at `1:19` (5 seconds before Wave 4 at `1:24`), and the remaining dividers plus center arena open at `1:58` (5 seconds before Wave 7 at `2:03`). The `arena` map keeps three outer zones opening at `0:45` and a center opening at `1:30`. Clients get the [optional warning schedule](../shared/protocol-v0.md#locked-zones-388) at match start, and the ordinary map and tile updates enforce every stage even for clients that ignore the schedule.

Island matches run 3 minutes (`180 s`) with a 45-second collapse-free early phase followed by 9 regular coastline collapse waves every 13 seconds (`0:45` through `2:29`), progressive power-up loot (`15%` basic start, unlocking Kick/Shield/Heal/Fast Fuse/Skull at `0:25` and Rare offensive power-ups at `1:19`, plus 6 mid-game and 4 center golden supply caches), organic biome-matched cover props, and a 37-tile irregular final arena (`src/maps/island_final_layout.json`, baked into `island.txt` and `ground.png` by `make_island.gd`) with healing disabled and heightened bomb lethality from `2:29` (`3` damage sudden death from `2:39`).

For local tests, `createGameServer` and `Game` accept `zonesEnabled`, `zoneWarningMs`, `outerZoneOpenMs` and `centerZoneOpenMs`. Equal opening times remove barriers together. Disabling zones starts all barrier tiles as floor. Custom maps without zone data keep the original spawn and movement rules.

## Deployment

The [Deploy server](../.github/workflows/deploy-server.yml) workflow runs when a merge to `main` changes `server/`, a workspace manifest, the root lockfile or the workflow. It installs and tests from the repository root, then copies the server build files to `/srv/keystone` on the VPS and rebuilds the container with `server/compose.yaml`. To build the image locally, run `docker compose -f server/compose.yaml build` from the repository root. The deployed server uses the default `MOVEMENT_SPEED`.

- To deploy by hand, open Actions → Deploy server → Run workflow.
- To roll back, re-run the last good run of that workflow, or revert the PR.
- Each deploy restarts the server, which ends any match in progress.
- Do not edit files in `/srv/keystone` by hand. The next deploy replaces them.

What to do when a deploy fails is in the [deployment guide](../DEPLOYMENT.md).

## Admin API (#74) and admin page (#75)

The admin API under `/admin/api/` lets the team check the server during playtests and load tests. Requests need either a GitHub admin session or `Authorization: Bearer $ADMIN_TOKEN`. Without either configured authentication method, the API answers `503`. [ADMIN.md](ADMIN.md) lists the endpoints, the response fields and where the live token is kept.

The admin page at `/admin` uses the same API from a browser: sign in with GitHub (or use a token when GitHub login is not configured), then watch the rooms, start, reset or end matches, change the ghost and bot fill settings and download the log. [ADMIN.md](ADMIN.md#the-admin-page-75) describes it. Its files are in [`src/admin-page/`](src/admin-page/).

The server's HTTP routes use [Express](https://expressjs.com/) 5: [`src/http-app.js`](src/http-app.js) has `/health`, the admin page files and the JSON answers for unknown paths and errors. WebSocket traffic on `/ws` goes to `ws` and does not pass through Express. Add admin endpoints to `adminRouter` in [`src/admin.js`](src/admin.js): its first middleware uses the shared authorizer from [`src/admin-auth.js`](src/admin-auth.js) and sets `Cache-Control: no-store`. Session-authenticated writes require an exact Origin and CSRF token. `/admin/auth/` handles GitHub sign-in, session discovery and sign-out. See [GitHub setup](ADMIN.md#github-sign-in) for the application credentials and member allowlist.

## Invites and countdown (#99)

`INVITE_BASE_URL` sets the absolute HTTP(S) fallback page for `joined.inviteUrl`. It defaults to `https://cs778.gaoharry.com/dev/`. The server appends the room code as `?invite=CODE`, or `?room=playtest` for the shared playtest room (#417). The Godot Web client builds its link from the current page so a link shared from `/play/` opens `/play/`.

A room accepts up to 99 people via its invite link (`ROOM_CAPACITY` in `src/game.js`). The room has 33 squads of three. Each joiner takes the first squad with a free seat, and in the lobby a player can move to any squad with a free seat with `switch_squad`. If a joiner's `displayName` matches someone already in the room (case-insensitively, including in `play_again` lobbies), the server disambiguates it with ` (2)`, ` (3)`, and so on while staying within 24 Unicode code points (`uniqueDisplayName` in `src/roster.js`). All squads with players play in the same match. The host can start once everyone in the room is ready, however many people there are. A 10-second countdown starts by itself only when the room is full and everyone is ready. If the host leaves, the earliest remaining member becomes host. A departure or readiness withdrawal cancels the automatic countdown. For organised playtests (#417), `join_playtest` puts everyone into one shared playtest lobby using the same `roomCapacity` setting: nobody is host (`hostPlayerId: null`), no player can start the match and no automatic countdown runs, `join_playtest` returns `MATCH_ALREADY_STARTED` while a playtest match is running and `ROOM_FULL` when the lobby is full, an admin starts the match from `/admin`, and `play_again` from a playtest match returns to the waiting playtest lobby. At match start, the server completes each squad in the room with bots and fills the rest of the 99 seats with bot squads of three (or fewer when bot filling is switched off or capped through the [admin API](ADMIN.md#post-adminapiconfig)). A running room is released after its last connection leaves and any disconnect grace periods and binary resume seats expire.

When every human in the room connected with `startCountdown=1`, the match then holds tick 0 for `START_COUNTDOWN_MS` (4 seconds) after `match_start`, while the clients show 3, 2, 1, GO!. Nothing moves, bots included, and no snapshots go out until it ends; input during it keeps only the held direction. The match time starts at tick 1 as usual. `createGameServer({ startCountdownMs })` sets the length, and `0` turns it off. See [Start countdown](../shared/protocol-v0.md#start-countdown).

## Matchmaking queue (#372)

Players who send `find_match` join one server-wide FIFO queue (`Game.matchmakingQueue`) following the [matchmaking rules](../shared/matchmaking-rules.md) and [JSON v0 queue messages](../shared/protocol-v0.md#matchmaking-queue-369):

- **Queue launch:** A batch of up to `roomCapacity` human players launches immediately when the queue reaches `roomCapacity` (`ROOM_CAPACITY`), or when the earliest remaining queued player has waited `MATCHMAKING_WAIT_MS` (15 seconds by default; configurable via `MATCHMAKING_WAIT_MS` or `createGameServer({ matchmakingWaitMs })`). Cancelling (`cancel_matchmaking`) or disconnecting removes the player immediately and recalculates the deadline from the next oldest queued player.
- **Progress and admission timeout:** Queued players receive `queue_status` on entry and coalesced updates at most once per tick whenever `queuedCount` or the displayed wait second (`ceil(remainingMs / 1000)`) changes. Entering the queue clears the pre-admission timeout; cancelling without closing the socket re-arms it.
- **Matchmade lobby:** Launched players enter a dedicated matchmade lobby (isolated from private and `play_again` lobbies), seated into squads of three in arrival order, with a fixed `MATCHMAKING_LOBBY_COUNTDOWN_MS` (5 seconds by default; configurable via `MATCHMAKING_LOBBY_COUNTDOWN_MS` or `createGameServer({ matchmakingLobbyCountdownMs })`) countdown that starts on creation and cannot be paused or reset by departures, joins/reconnects or `client_ready: false`. The host may still send `start_match` early once everyone is ready. At match start, bots fill empty seats according to the server's bot-fill and admin settings, and `match_start` is logged with `reason: "matchmaking"`.

## Bot difficulty

Each match randomly picks 5 to 10 advanced bots, inclusive (capped to the match's bot count), and randomly splits the remaining bot seats between beginner and regular bots. Either of those two tiers can have zero bots. The server shuffles the assignments among its bots (by default `99 - human players`, or fewer when bot filling is disabled or capped in the [admin API](ADMIN.md#post-adminapiconfig)) and stores difficulty for the match. The roster and snapshots use the same fields for all players.

The admin API can replace this split for the next match with a share of bots for each tier, and change the tiers of bots in a running match. See [bot controls](ADMIN.md#bot-controls-285).

- **Advanced bots** predict chain reactions and warned collapses. They bomb opponents or breakable walls when they can find an escape route, and seek useful power-ups within five safe steps.
- **Regular bots** react to nearby blasts and collapses in the last five ticks (0.25 seconds) and look for escape routes up to two steps long. They bomb opponents or breakable walls and pick up power-ups they happen to walk over.
- **Beginner bots** roam randomly and place bombs at random intervals, including on empty tiles. Power-ups they happen to walk over still apply.

Each bot can pick up one speed power-up per match. It leaves any further speed power-ups on the floor for other players.

### Bot ghosts (#376)

[Ghost decisions](src/ghost-bots.js) use the current bot difficulty, squad visibility and the combat engine's blast tiles. Beginners patrol, regular ghosts search up to two moves ahead and advanced ghosts up to five. Patrols remember the last six tiles and can turn back at dead ends. Once eligible to bomb, a ghost waits up to 39 ticks for a target before considering open ground. It can wait longer while approaching an opponent or protecting an ally's exit.

In **Admin → Bots**, living bots and ghosts share one roster and one difficulty per bot. The Ghost badge indicates a change of state. A knockout preserves the bot’s current difficulty. The same page provides per-bot edits, a match-wide tier, redistribution by count and default percentages for new matches.

The [ghost rules](../shared/ghost-rules.md#bot-ghosts-376) describe knockout, targeting and cooldowns. Run `node --test server/test/bots.test.js server/test/ghosts.test.js` from the repository root to check both bot and player ghosts.

## Bomb rules (#101)

### Personal combat stats (#260)

[`Combat.advance()`](src/combat.js) resolves each bomb hit and its credited attacker. [`Game.tick()`](src/game.js) adds hearts the attacker takes from any other player to their damage total. The hit that takes the victim's last heart also gives the attacker one kill. Earlier hits keep their own damage credit. A blast can score multiple kills if it knocks out several players on the same tick.

The match stores totals by `playerId`, so combat credit survives reconnecting, spectating and becoming a ghost. Bot targets count toward human totals. A teammate counts if the blast can actually hurt them, such as when you kick another squad's bomb. Shield and invulnerability blocks, self-hits, collapse and disconnect knockouts do not add to the totals. Each bomb credits the last player whose kick moved it, or the placer if it never moved. Overlapping and chained blasts use the attribution of the bomb that dealt the damage.

For a client that requests stats, the server sends one cumulative update before the snapshot on a scoring tick. It also sends the current totals at match start, resume and snapshot sync. Stats from the last tick go out before the final snapshot. Spectators who opt in get the changed totals table for all players, including bots. The live table is only sent while they spectate. Personal updates include the optional `kickedBombs` breakdown after scoring with a bomb placed by someone else that you kicked. Those points are already in the totals and the breakdown stays with the player on resume. Human seats accumulate player damage dealt and received in separate ledgers. The server includes both in final personal stats and in sync or resume of a finished match. Spectator tables still contain aggregate stats. See the [wire format](../shared/protocol-v0.md#personal-combat-stats) and [regression tests](test/combat-stats.test.js).

Both maps are 100×100 tiles with solid and breakable walls. Every spawn has at least two adjacent floor tiles. Bombs have a 2-second fuse (or 1.2 seconds when placed by a player holding Fast Fuse, #320) and reach 1 tile in each cardinal direction. Each player can have one active bomb and gains 1 second of invulnerability after surviving a hit.

- The server applies movement, attempts placements in ascending `playerId` order, then resolves explosions. Successful placements receive increasing `bombId` values. A floor tile can hold one active bomb, so the eligible player with the lowest `playerId` gets the tile when several players request it in the same tick.
- Any players already on a tile when a bomb is placed can leave. An active bomb blocks entry to that tile, including re-entry, except for living players holding [Bomb Pass](../shared/power-ups.md#kinds) (`w`, #318), who walk onto the bomb tile instead (taking precedence over [Kick](../shared/power-ups.md#kicking); ghosts cannot pass through bombs). Bumping into a bomb follows the same facing and movement cooldown rules as bumping into a wall. Players can enter the tile starting on the tick after detonation.
- A blast reaches its own tile and extends in four cardinal directions. A solid wall stops it before the wall. A breakable wall stops it at the wall and becomes floor for the next tick. Bombs in the blast detonate in the same tick, and all blasts in that tick see the same walls.
- A bomb can damage its owner and opponents. Other squadmates are immune. A player loses at most one heart per tick and is invulnerable for one second after a surviving hit. Damage happens on the detonation tick and the explosion is visible for 650 ms.
- All players reduced to zero hearts on the same tick are knocked out together. If multiple eligible bombs hit a player that tick, the bomb with the lowest ID supplies that player's knockout cause. The cause records the attacker credited for that bomb and the attacker's squad. Players remain vulnerable during the 10-second disconnect grace period (#146). Already placed bombs can still detonate.

The [v0 protocol](../shared/protocol-v0.md#combat-fields-101) defines the snapshot fields, including the wall changes. Knockout presentation is tracked in #109.

## Power-ups (#145)

Each breakable wall has an 80% chance to hide a power-up, such as an extra bomb, a longer blast, speed, kick, a shield, a heart or a fast fuse (`f`, #320, shortening the fuse of bombs placed by its holder from 2,000 ms to 1,200 ms). A remote detonator, blasts that pierce crates, the throw glove (`t`, #319), and bomb pass boots (`w`, #318) are rarer, and a **Mischief Skull** (`c`, #322) hides at low weight as a cursed trap. Throw Glove is disabled by default and can be enabled for upcoming matches in the admin Power-ups tab. Blowing up the wall leaves the pickup on the floor for an eligible player to pick up. See the [power-up rules](../shared/power-ups.md) and the [drop weights and limits](src/power-ups.js).

Each player's class has a skill on Q (#430): Hothead's Self-destruct, Nugget's Head throw, Pot's Lid down, Mushy's Parasite and Magnet's Catch. [`src/skills.js`](src/skills.js) runs them each tick and decides when bots use theirs; [`src/combat.js`](src/combat.js) calls its hooks for the blasts a skill adds and the hits it blocks. The values can be changed for the next match in the admin Skills tab. See the [skill rules](../shared/skill-rules.md).

- **Mischief Skull curses (#322):** Picking up `c` applies a random 8-second curse (`reverse`, `slow` +2 ticks/step, `no_bomb`, or `auto_bomb`). A cursed living player sharing a tile with or orthogonally adjacent to an uncursed living eligible player (with free movement, within one tile centre to centre: `dx² + dy² <= 240²`) passes the remaining curse with a 1-second transfer cooldown so it does not ping-pong. Curses clear on expiry or knockout, blasts burn uncovered skulls on the floor, and bots avoid `c` tiles when possible, never seek them, and account for `reverse` when issuing movement commands.
- **Drops (#270):** `Game.takePowerUps()` takes the power-ups a knocked-out player has above the start, once per match (`player.droppedPowerUps`), and puts the player, and so their ghost, back to the start values (already-placed bombs keep their range, pierce and fuse duration). A disconnect knockout calls it at once; `Game.dropPowerUps()` calls it at the end of each tick for every other knockout and then places the queued drops (`room.pendingDrops`) in playerId order. `Combat.drop()` places them on the nearest plain floor within `DROP_RADIUS` (2) tiles, skipping bombs and active explosions, and returns the tile changes. The [drop rule](../shared/power-ups.md#dropping-on-knockout-270) has the order.
- `POWER_UP_SHARE` sets the chance for a wall to hide a power-up, from `0` to `1` (default `0.8`). `POWER_UP_SHARE=0 npm start --workspace=server` plays without them.
- A client sees power-ups only if it asks with `powerUps=1` in the `/ws` query, negotiates Bomb Pass (`w` tiles and flag bit 4, #318) with `bombPass=1` and Fast Fuse (`f` tiles and flag bit 6, #320) with `fastFuse=1` independently alongside `powerUps=1`, and opts into Mischief Skulls and curses (`c` tiles and `curse`, #322, binary snapshot version 7 or JSON) with `curses=1`, as the Godot client and `loadtest/fake-players.js` do. Clients without `powerUps=1` see power-up tiles as floor and no `powerUps` field; clients without `bombPass=1` or `fastFuse=1` see `w` or `f` as floor, omit those flags (and omit `powerUps` when all visible fields match the starting values), and their human players leave `w` or `f` on the floor. Clients without `curses=1` see `c` as floor, receive no `curse` field, leave `c` on the floor, cannot receive curses via contact transfer, and clear any active curse on legacy resume (bots and opted-in players still participate). Every client still receives each bomb's per-bomb `fuseDurationMs` and `fuseRemainingMs`.

## Browser smoke check

For a local Godot Web check, export the Web preset and serve `build/web` at `http://127.0.0.1:8000/`. In the generated `build/web/index.html`, set the `GODOT_CONFIG` field `args` to `["--server-url=ws://127.0.0.1:3000/ws"]`.

1. Start the server and open the Godot Web build. Click **Create Room**, then open the invite link from the lobby header in four other browser windows. Each one opens the invite code card with the code filled in: click **Join room**. Check that every window shows the five names as Squad 1 (the first three) and Squad 2 (the last two). Press **Join** on Squad 3 in one window and check that every window moves that player.
2. Click **Start Match** in the first window. All five players should enter the same match with 99 players, in the three squads from the lobby. A new join then returns `MATCH_ALREADY_STARTED`.
3. To test movement against the local server without a Godot export, open `server/test/smoke.html` from disk in two browser windows. Create a room and join with its six-character code. Both become ready automatically. Click **Start game** as the host, then use arrows or WASD. Confirm both windows show the same positions, walls block movement and ticks increase about 20 times per second.
4. Hold a direction and switch focus. The player stops. If input ceases without a release, the server clears the held direction after two seconds.
5. Start a match by yourself and leave the controls idle. Check that other players move and place bombs. Some should move away from blast areas early, some should react late, and some may walk into a blast. Look for players heading toward exposed power-ups. Check that names and player markers use the usual display.

## Validation and resource settings

- Safe integers, version-before-type validation, normalized names/codes and request correlation follow v0. Positions supplied by clients are ignored.
- Pending input uses one object per connection; movement takes the latest value, bomb presses fold with OR, and `ackSeq` advances only when the tick consumes input.
- Maximum inbound message: 4 KiB. Token bucket: 60 messages/second with a 240-message burst allowance, including invalid requests. Oversize closes with 1009, sustained rate violations with 1008; UTF-8 failures are handled by `ws` with 1007.
- Admission deadline: 30 seconds; ping interval/pong deadline: 30 seconds. Admission expiry closes with 1008. Fatal version errors are sent before closing with 1008. Clients must not automatically reconnect on 1007/1008/1009.
- Slow receivers first step down from 20 Hz to 10 Hz and 5 Hz when their send buffer reaches 32 KiB or binary ACKs fall further behind for 1 s, stepping back up one level after 3 s of keeping up (#445). Connections still exceeding 256 KiB of queued outgoing data close with code `4002` so clients automatically reconnect and resume. These local-test limits need measurement before 99-player deployment; they are not load-test results.
- Disconnected match participants remain in the roster until the room is discarded. Binary clients can resume their seat within 30 seconds. A player who resumes within the first 10 seconds and is still alive keeps playing. An intentional exit knocks out a living player immediately and releases the seat.

Ghost play is disabled by default. When enabled, knocked-out bots automatically become ghosts while ghost play is open. They use the same movement, Kick, placement checks, cooldown and deadline as human ghosts. Enable it for new matches through the [admin API](ADMIN.md#post-adminapiconfig). Clients that support ghost controls can choose to play as a ghost after a normal knockout or resume as an automatically activated ghost if knocked out while disconnected. With current clients, ghost play ends one minute before the time limit. If an older ghost-capable client joins before the match starts, the whole room uses the final collapse warning as the ghost deadline. The default time between successful ghost bomb placements is five seconds. A room with an older client uses at least ten seconds for that match. The [shared ghost rules](../shared/ghost-rules.md) describe eligibility, movement and bomb cooldowns.

The automated tests use Node's test runner, deterministic simulation steps and actual loopback WebSockets. They cover invite capacity, countdown cancellation and restart, 99-seat filling, distinct floor spawns, authoritative movement, 20 Hz delivery, burst folding, stale sequences, timeout, walls, lobby cleanup, version/type errors, retrying on the same connection, admission/rate/size limits, invalid UTF-8, missing pongs in both lobby and match phases, readiness withdrawal, empty/control-character names, version-error precedence, idempotent disconnect cleanup and mixed-case keyboard releases. They do not establish Godot Web compatibility, live deployment or 99-player performance; those require integration and load tests.

Backpressure regression tests inject the server socket's reported `bufferedAmount` while retaining real WebSocket sends/closes. They cover the threshold, close code 4002 (and client reconnect), adaptive snapshot throttling, deferred lobby cleanup ordering and stopping a match player; they do not reproduce a genuinely slow TCP receiver.

The diagnostic page was rechecked in two isolated Chrome instances after the case-handling fix. Eleven browser checks passed, including lowercase keydown followed by uppercase keyup and uppercase WASD; no page/console/WebSocket errors were observed. This is not a Godot Web or VPS test.

The 50 ms scheduler ([`src/tick-scheduler.js`](src/tick-scheduler.js), #265) targets an average 20 Hz rate using a drift-corrected monotonic loop driven by `performance.now()` with `setTimeout` for positive sleeps and cancelable `setImmediate` yields when the next tick is already due or overdue. Tracking the next scheduled tick timestamp prevents OS timer quantization (such as Windows' 15.625 ms quantum) and tick duration from accumulating drift, even when tick work approaches the 50 ms budget. Catch-up after stalls is bounded to at most five ticks per wakeup (`DEFAULT_MAX_CATCH_UP_TICKS`), yields back to the event loop when tick work reaches a full interval, and discards unrecoverable lag after severe stalls or sustained overruns to avoid a catch-up spiral. `elapsedMs` remains tick-derived simulation time as specified by v0, not wall-clock time.

Lobby changes are coalesced to at most one `lobby_state` broadcast per room per tick; unchanged readiness is ignored. Departing lobby members release their seats immediately, and the next tick rechecks readiness. Each member receives the updated membership before match start. HTTP/WebSocket server errors are logged without an unhandled error event; a failed bind still rejects `listen()`.

## Server metrics (#115)

`createGameServer().metrics` is the in-memory object that [`GET /admin/api/state`](ADMIN.md) reports (#115, #152). CPU, memory and outbound throughput update about once per second using the actual time between samples; memory is also sampled once at server startup.

The [admin Overview](ADMIN.md#the-admin-page-75) charts the last five minutes of tick p95 and outbound throughput (#158). `metrics.history` provides the samples for `metricHistory` in the state response.

| Field | Meaning |
|---|---|
| `tickDurationMs` | Time spent inside the most recent game tick across all rooms, including snapshot generation and queuing sends. |
| `cpuPercent` | CPU use by the Node.js process. A value of 100 represents one logical CPU fully busy during the sampling interval. |
| `outgoingBytesPerSecond` | Throughput on the server's TCP sockets, including HTTP responses and WebSocket frames. Excludes data still in Node's write buffer. |
| `memoryRssBytes` | Resident set size (RSS) of the Node.js process in bytes (`process.memoryUsage().rss`). |
| `memoryHeapUsedBytes` | V8 JavaScript heap currently in use in bytes (`process.memoryUsage().heapUsed`). |
| `connections` | Current WebSocket connection count. |
| `reconnects` | Cumulative count of successful match reconnects (`resume_match`) since the server started. |
