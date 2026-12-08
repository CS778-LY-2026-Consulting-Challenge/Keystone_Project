# Client

The Godot game client, exported to the web.

## Getting started

1. Install [Godot 4.7](https://godotengine.org/download/) (the standard version, not the .NET one). Everyone on the team uses 4.7, because a different version can rewrite many project files when it opens them.
2. In the Godot Project Manager, choose **Import** and pick `client/project.godot`.

## Folder layout

Each part of the game has its own folder. The folder holds the part's scenes (`.tscn`), scripts (`.gd`) and anything that only this part uses.

| Folder | What goes there |
|---|---|
| `main/` | The first scene that runs when the game starts. Its script switches between the screens and shows the match connection notices (#114, #148). |
| `screens/start/` | The start screen: the game's name over a living island, the player's name and character, and Create Room, Join Room, Find Match, How to Play, Settings and Quit. See [Start screen](#start-screen-266). |
| `screens/ui/` | What every menu screen shares: the palette, the theme, pixel boxes, buttons, icons, the volume control and the living island. See [Menu style](#menu-style). |
| `network/` | The connection to the server (#96) and reading its messages (#103). Scripts only, no scenes. They run as autoloads, so they keep running when the screen changes. |
| `audio/` | Sound effects player (#143). Scripts only, no scenes; runs as an autoload so any screen or match part can trigger sounds. |
| `screens/lobby/` | The lobby (#100): the invite code, a card for each squad with the players' characters, the countdown, Start Match and Settings. See [Lobby](#lobby-100). |
| `screens/results/` | Knockout notice, spectating controls and squad results (#109) |
| `match/` | The match view, which holds the parts below (#97), the keyboard controls (#98), the Esc menu (#241) and the art style values (#117) |
| `match/map/` | The tiles (#97), and the flash before a tile collapses (#108) |
| `match/player/` | One player, used for you and for everyone else (#97, #104) |
| `match/bomb/` | Bombs, fuses and blasts (#105) |
| `match/hud/` | Hearts, the match timer and the final stage notice (#106) |
| `match/knockout/` | The burst where a player your bomb knocks out falls (#238), and the power-ups a knocked-out player drops spilling out (#270) |
| `assets/` | Art, fonts and sounds (#83). Log every file in the [asset register](assets/README.md) (#120). |
| `sandbox/` | Practice scenes (#95) and experiments. Put yours in `sandbox/<your-github-name>/`, in lowercase, for example `sandbox/huiyugao26/`. This folder is not part of the game, so the web build leaves it out. |
| `tools/` | Scripts that build files for the game, run by hand. `tools/sprites/` builds and checks the map tiles, player, bomb, explosion and power-up sprites (#118, #119, #121, #145). `tools/web/` writes the web build's licence notices (#222). `tools/preview/` saves a picture of a scene as the editor shows it or as it runs. `tools/checks/` checks the start screen, the menu style's palette and theme, the lobby's squad board, how the match view shows players (#104), local movement prediction and remote snapshot interpolation (#252), the HUD (#106), the in-match Esc menu (#241), collapse warnings (#108), the reconnecting notice (#114), the island map (#121), volcanic vents (#290), power-ups (#145), ghosts (#112), the feedback for your bomb hits (#238) and dropped power-ups (#270). Each tool folder has a `.gdignore`, so Godot doesn't import it and the web build leaves it out. |
| `web/` | The page around the web build, with the loading screen (#92). See [Web build](#web-build-92). |

If your work needs a folder that is not listed here, add the folder and a row in this table in the same PR.

## Scene owners

Git cannot merge Godot scene files (`.tscn`) well. So each scene has one owner, and only the owner edits it.

| Scene | Issue | Owner |
|---|---|---|
| `main/main.tscn` | #90 | HuiyuGao26 |
| `main/reconnecting_notice.tscn` | #114 | HuiyuGao26 |
| `screens/start/start.tscn` | #266 | HuiyuGao26 |
| `screens/start/join_panel.tscn` | #266 | HuiyuGao26 |
| `screens/start/status_banner.tscn` | #266 | HuiyuGao26 |
| `screens/start/character_panel.tscn` | #266 | HuiyuGao26 |
| `screens/start/settings_panel.tscn` | #266 | HuiyuGao26 |
| `screens/start/game_rules_panel.tscn` | #276 | BoniHe |
| `screens/ui/ui_theme.tres` | #266 | HuiyuGao26 |
| `screens/ui/ui_palette.tres` | #266 | HuiyuGao26 |
| `screens/ui/volume_control.tscn` | #327 | HuiyuGao26 |
| `screens/lobby/lobby.tscn` | #100 | chenjunxi424 |
| `screens/lobby/squad_card.tscn` | #100 | HuiyuGao26 |
| `screens/lobby/seat.tscn` | #100 | HuiyuGao26 |
| `screens/squad_theme.tres` | #100 | chenjunxi424 |
| `screens/results/results.tscn` | #109 | chenjunxi424 |
| `screens/results/match_results.tscn` | #109 follow-up | BoniHe |
| `screens/results/match_results_theme.tres` | #109 follow-up | BoniHe |
| `screens/results/result_standing_row.tscn` | #109 follow-up | BoniHe |
| `screens/results/result_member_portrait.tscn` | #109 follow-up | BoniHe |
| `screens/results/combat_report.tscn` | #260 follow-up | BoniHe |
| `screens/results/ghost_dock.tscn` | #306 | BoniHe |
| `screens/results/ghost_cutoff_notice.tscn` | #308 | BoniHe |
| `match/match.tscn` | #97 | chenjunxi424 |
| `match/match_menu.tscn` | #241 | HuiyuGao26 |
| `match/map/map.tscn` | #97 | chenjunxi424 |
| `match/map/map_tiles.tres` | #97 | chenjunxi424 |
| `match/map/collapse_warning.tscn` | #108 | wwan509 |
| `match/player/player.tscn` | #97 | chenjunxi424 |
| `match/bomb/bomb.tscn` | #105 | wwan509 |
| `match/bomb/explosion.tscn` | #105 | wwan509 |
| `match/hud/hud.tscn` | #106 | HuiyuGao26 |

- **Taking a scene.** When you assign yourself an issue, you own the scenes it makes. Put your GitHub name in the Owner column in your PR for that issue. Until that PR is merged, the column still shows "—", so before you start on a scene, also check who is assigned to its issue. If two people share an issue, each puts their name on the scenes they make.
- **Adding a scene.** Add its row in the same PR that adds the scene. The scenes above are a plan, so rename or split them if your issue needs something different.
- **Putting your scene inside another scene.** Do not drag it into someone else's scene in the editor. Add it from that scene's script instead, for example with `add_child(preload("res://match/hud/hud.tscn").instantiate())` in `match.gd`.
- **Changing someone else's scene.** Ask the owner first. They can make the change for you, or hand the scene over to you. To hand it over, change the Owner column in your PR and ask the old owner to review it.
- **Changing art.** Scenes use art from `assets/`. To change a picture, replace its file in `assets/` and keep the file name. Every scene that uses it updates, and no scene needs editing (#121).
- **Resource files (`.tres`)**, such as a TileSet or a Theme, are as hard to merge as scenes. If more than one scene uses one, give it a row in this table too.
- **Files without an owner.** Scripts (`.gd`) are plain text and merge well, so they have no owner. Scenes in your own `sandbox/` folder need no row.
- **`project.godot`** holds settings that many issues need, such as the input keys (#98). Anyone can change it. Use **Project > Project Settings**, change only what your issue needs, and check the diff before you commit.

## Working with Godot

- **Check what you commit.** Godot sometimes rewrites a scene or `project.godot` when you only open it. Before each commit, run `git status` and undo changes you did not mean to make with `git restore <file>`.
- **Move, rename and delete files in Godot's FileSystem panel**, not in Finder, Explorer or your code editor. Godot then fixes the links to the file and moves the `.uid` and `.import` files that go with it.
- **Commit the `.uid` and `.import` files** that Godot makes next to your files. They hold each file's ID and import settings, so links and imported art stay the same on every machine. The `.godot/` folder is a cache and is already ignored.
- **Name files and folders in snake_case**, for example `ghost_bomb.tscn`. The web build treats `Player.tscn` and `player.tscn` as different files, but Windows and macOS do not. A wrong capital letter can work on your machine and break online.
- **Try your own scene with Run Current Scene** (F6, or Cmd+R on macOS). Do not change the main scene in Project Settings just to try a scene.
- **Keep scenes small.** Make each part its own scene. Add things there are many of, such as players and bombs, from a script. Then fewer people need to edit the same scene.
- **Lay out screens in their scene.** Everything a player sees on a screen before anything happens is a node in its `.tscn`, with its place, size and text, and its look comes from a theme (`.tres`) that the scene uses. Then the editor shows the screen when you open the scene, and anyone can move or restyle a part of it there. Scripts connect the signals and change what changes while the game runs. They add nodes only for things there are many of or that come from the server, such as players, bombs and list rows. A card or window that opens later is a scene of its own, which the screen's scene keeps hidden, so you can open it by itself to look at it. The [start screen](#start-screen-266) and the [lobby](#lobby-100) work this way.
- **Controls that draw themselves** with `_draw()` need `@tool` on the first line of their script, or the editor shows nothing there. With `@tool`, `_ready()` and `_process()` run in the editor too, so keep the game's own work, such as signals, animations and timers, behind `if not Engine.is_editor_hint()`. Have the script set only what follows from its exported values, such as its minimum size: the editor saves whatever the script sets into the scene.
- **Check it in the editor.** Open the scene and look: the checks and F6 run your scripts, so they cannot show that the editor opens an empty scene. If you ever need a picture of that view without the editor, [`tools/preview/screenshot.gd`](tools/preview/screenshot.gd) with `--editor` saves one. It opens a window while it draws, so it is not part of the usual checks.
- **Screen size.** The game is laid out at 1920×1080 and scales to fit the browser window, with the same view for every player. Build screens and the HUD at that size.

## Web build (#92)

| Address | What runs there | When it changes |
|---|---|---|
| https://cs778.gaoharry.com/dev/ | The latest `main` | A few minutes after each merge that changes `client/` |
| https://cs778.gaoharry.com/play/ | The demo build | Only when someone publishes it by hand |

- **Which version is live.** `/dev/version.txt` and `/play/version.txt` name the commit each one was built from. Each build is a run of Actions → Deploy web.
- **Publishing the demo.** Open Actions → Deploy web → Run workflow. Under "Use workflow from", pick the branch or tag to build, then choose `play`.
- **Trying it yourself.** Click **Run in Browser** at the top right of the editor. Or export with **Project > Export > Web**: the files go to `build/web/` at the repo root, which git ignores. A browser cannot run them from disk, so serve the folder, for example with `python3 -m http.server -d build/web`.
- **The loading page** is [`web/loading_page.html`](web/loading_page.html). It shows the game's name and how much has downloaded, and at the bottom it credits the Godot logo and links to the licence notices. Godot fills in its `$GODOT_...` placeholders when it exports.
- **Licence notices (#222).** The build ships Godot, with its Open Sans font (OFL 1.1) and its logo as the page icon and start-up picture (CC BY 4.0), so it needs their notices. After each export, Deploy web runs [`tools/web/write_licences.gd`](tools/web/write_licences.gd), which writes `licences.txt` next to the build from the list Godot keeps of itself and its parts. See it at https://cs778.gaoharry.com/dev/licences.txt. If you export by hand, run the command in the script's first lines to add it.
- **Caching.** Browsers keep the files and ask the server whether each one changed before using it, so a second visit downloads only what changed. The engine (`index.wasm`, about 7 MB compressed) changes only when we move to a new Godot version, so after a merge players usually download just the game data.
- **Export settings** are in `export_presets.cfg`. Change them in **Project > Export** and check the diff. The build has thread support turned off, so it needs no special server headers and runs in every current browser.
- **Rolling back, and what to do when a deploy fails,** are in the [deployment guide](../DEPLOYMENT.md).

## Match view (#97)

Open [`match_preview.tscn`](sandbox/chenjunxi424/match_preview.tscn) and press F6 for a local smoke test. The preview plays timed simulated snapshots on a small map: two players walk a loop, and 18 more stand in groups on three tiles to show overlapping players. The preview does not read the keyboard; see [Keyboard controls (#98)](#keyboard-controls-98) for match input. Check that the three tile types are distinct and players slide from tile to tile. The small map fits on screen, so the camera stays still. On the large map (below), the camera follows the green player once they walk out of the middle of the screen, and stops at the edges of the map. To check frame time at real sizes without editing the scene, press **L** while the preview is running (or pass `-- --large-map` on the command line) to toggle a 100×100 map with 40 players and an on-screen FPS overlay.

To integrate the view, add an instance of [`match.tscn`](match/match.tscn) to the tree. Pass the validated `match_start` dictionary and `joined.playerId` to `start_match(match_start, local_player_id)`, then call `apply_snapshot(snapshot)` with each validated full snapshot. The map reads `map.tiles` in row-major order using the [Protocol v0](../shared/protocol-v0.md) characters `.` for floor, `#` for solid walls and `+` for breakable walls. Each snapshot updates player positions, facing, hearts and knockouts.

- **Knocked out and hit.** A player whose `hp` reaches 0 leaves a grey marker on their tile at once, even mid-step. It uses `KNOCKED_OUT_OPACITY` with no ring, arrow or name. The marker draws under the living and never counts on an overlap badge. It disappears when its tile collapses, the final warning begins, or the match ends early. On entering ghost mode (#112), the player can move again and their sprite turns blue and translucent. After losing a heart, a player blinks until the snapshot's `invulnerableUntilMs` (`BLINK_PERIOD`, `BLINK_OPACITY`). A player hidden on a shared tile blinks on their overlap marker instead. The values are in [`art_style.gd`](match/art_style.gd). To check all this without a server, run [`check_match_players.gd`](tools/checks/check_match_players.gd) as its first lines explain.
- **Moving.** Each frame, match.gd works out where every player should be drawn and moves their sprite there. [`server_clock.gd`](match/server_clock.gd) estimates the server's tick from when snapshots arrive. For your own player, [`local_predictor.gd`](match/local_predictor.gd) takes the server's state from the latest snapshot and replays the inputs the server has not used yet (from `ackSeq`) with the server's own movement rules in [`movement_sim.gd`](match/movement_sim.gd). A key press moves you on the next frame, and each step slides in time with the server's steps. While you hold a direction, each step starts at its own tick, not on the frame after it, so you walk the same distance every frame instead of pausing briefly on each tile. Everyone else is drawn a little behind the server by [`remote_interpolator.gd`](match/remote_interpolator.gd): by the measured jitter plus a margin, between 0.6 and 4 ticks, so players walk evenly when snapshots arrive unevenly. [`grid_follower.gd`](match/grid_follower.gd) moves each sprite to that point along the lines between tile centres, at up to 2.5 times walking speed. A correction or a late snapshot therefore never cuts across a wall corner. Only a correction of more than 2.5 tiles, as after a long stall in snapshots, jumps there instead. A spawn, a knockout, a switch to or from ghost mode, or a jump of more than one tile puts the player on their tile at once. [`player.gd`](match/player/player.gd) plays `walk_<direction>` while the sprite moves, and keeps it going for `WALK_HOLD` seconds after, so a player who keeps walking does not stop between tiles. Then `idle_<facing>` plays (#119). To check prediction and interpolation without a server, including an even walk frame by frame and simulated matches over localhost and over Wi-Fi with jitter, run [`check_prediction.gd`](tools/checks/check_prediction.gd) as its first lines explain.
- **Camera.** It follows your player only once they walk out of the middle of the screen (`CAMERA_DRAG_MARGIN`, 20% of half the screen each way), and stops half a tile past the edges of the map. On an axis where the map is smaller than the screen, it stays on the middle of the map.

**The island map (#121).** When `match_start.map.name` is `island`, [`map.gd`](match/map/map.gd) shows `assets/map/island/ground.png` under the tiles and draws only what differs from it: crates, and walls that change during the match. Standing objects, such as trees and columns, are solid only at the bottom. `overhang.png` holds their upper parts, drawn over players (`OVERHANG_Z_INDEX`). An object turns see-through only while a player, knocked out or not, is behind it (`fade_overhangs()`). Any other name shows the default tiles. [`island.gd`](match/map/island.gd) holds the area names. `MapView.terrain_at(tile)` gives the special ground, used by healing tiles (#144), cover stealth (#289: living teammates in `g` cover draw translucent while distant rivals in `g` cover stay hidden from view, overlap badges and overhang fading until within Manhattan distance 2 of your squad or watched target), and by movement prediction/interpolation (`movement_sim.gd`, `local_predictor.gd`, `remote_interpolator.gd`) to match the server's ice-tile speed boost (#274) and mud/quicksand slowdowns (#288). [`map_overlay.gd`](match/map/map_overlay.gd) shows the minimap, with you and your squadmates who are still in, and the name of each area you walk into. On maps without a picture the minimap has one pixel per tile and follows `MapView.tiles_changed`, so blown-up crates leave it. The server's map and the picture come from one script, [`make_island.gd`](tools/sprites/make_island.gd). To check them, run [`check_island.gd`](tools/checks/check_island.gd) as its first lines explain.

**Healing tiles (#144).** Each `h` tile in `match_start.map.terrain` gets a little spring with a heart in it, drawn in code in palette colours by [`healing_tiles.gd`](match/map/healing_tiles.gd), which `map.gd` adds over the tiles without editing `map.tscn`. A ready spring is full, with a red bobbing heart. After it heals someone the water drains and the heart turns grey; the water rises back over `match_start.healCooldownMs`, using the snapshot's `healCooldowns`. A collapsed spring is not drawn. The server decides who heals, as [Protocol v0](../shared/protocol-v0.md#healing-tiles-144) explains; the client only shows it. The island's nine springs are placed by `make_island.gd` and the arena's by `server/src/game.js`. To check this without a server, run [`check_healing.gd`](tools/checks/check_healing.gd) as its first lines explain.

**Volcanic vents (#290).** Each `v` tile in `match_start.map.terrain` gets a volcanic vent overlay drawn in code by [`volcanic_vents.gd`](match/map/volcanic_vents.gd), which `map.gd` adds without editing `map.tscn`. It follows the server's deterministic 12-second cycle from `elapsedMs` (`8 s` calm → `2 s` orange warning pulse → `2 s` fiery eruption plume) and hides once a vent collapses (`~`). To check this without a server, run [`check_volcanic_vents.gd`](tools/checks/check_volcanic_vents.gd) as its first lines explain.

**Power-ups (#145).** The client asks for them with `powerUps=1`. Power-up fields came in [binary snapshot version 5](../shared/binary-snapshots.md), and version 6, which the client now asks for with `heal=1` (#144), still carries them. A power-up tile (`b`, `r`, `s`, `k`, `p`, `h`, or the rare `d` and `x`, see [Power-ups](../shared/power-ups.md)) is floor with an icon from `assets/power_ups/power_ups.png` on it, in a `PowerUps` layer that [`map.gd`](match/map/map.gd) adds over the tiles; `MapView.power_ups()` lists them, and rare ones pulse. The HUD shows your own power-ups under your hearts once you have picked one up: bombs, range, speed, kick, shield, remote and pierce. Hovering an icon says what it does. Each pick-up pops a word over your player, such as "+1 Bomb"; kick, remote and pierce say how they work, such as "Kick: walk into a bomb". Words stay inside the screen when you stand by the edge of the map. While you hold kick, remote or pierce, the controls hint in the bottom-left corner gets a row for it under Move, Place bomb and Menu (#246). The camera shakes when you are hit or your shield breaks. With the remote, **E** sends `detonate` to set off all your bombs (a physical key in [`input_handler.gd`](match/input_handler.gd), so `project.godot` keeps its input map). Kicked bombs slide from tile to tile like any bomb that changes tile. To check all this without a server, run [`check_power_ups.gd`](tools/checks/check_power_ups.gd) as its first lines explain.

The map is a `TileMapLayer` that uses [`map_tiles.tres`](match/map/map_tiles.tres), and each player is an `AnimatedSprite2D`. The art is in `assets/`. The map tiles (#118), the players (#119) and the bomb and explosion (#121) come from Ninja Adventure. To replace a file, keep its name, size and frame order:

| File | Size | Frames, left to right |
|---|---|---|
| `assets/map/map_tiles.png` | 384×96, four 96×96 tiles | floor, floor (alternate shade), solid wall, breakable wall |
| `assets/map/collapse_stages.png` | 288×96, three 96×96 tiles | crack, deep crack, hole. Used for falling floor tiles on plain maps |
| `assets/bomb/bomb.png` | 384×96, four 96×96 tiles | small spark, big spark, then the same two in red for the last second |
| `assets/bomb/explosion.png` | 1536×384, 16×4 tiles of 96×96 | columns: which neighbours are also in the blast (1 up + 2 right + 4 down + 8 left). Rows: white-hot, yellow, orange, embers |
| `assets/player/player_local.png` | 384×384, 4×4 frames of 96×96 | columns: facing down, left, right, up. Rows: the 4 walk frames; row 0 is also the standing pose |
| `assets/player/player_remote.png` | 384×384, 4×4 frames of 96×96 | same as `player_local.png` |
| `assets/player/characters/<name>.png` | 384×384, 4×4 frames of 96×96 | same as `player_local.png` (#236) |
| `assets/power_ups/power_ups.png` | 768×96, eight 96×96 tiles | extra bomb, longer blast, speed, kick, shield, heal, remote, pierce (the order of the tiles `b`, `r`, `s`, `k`, `p`, `h`, `d`, `x`). The last two are rare and have a rainbow edge |

**Player animations.** Each character has its own SpriteFrames: [`me_frames.tres`](match/player/me_frames.tres) for you and [`others_frames.tres`](match/player/others_frames.tres) for everyone else, set as **Me** and **Others** on the `Player` node. **Is Me** picks which one a player uses; in a match, `configure()` sets it. Both have the same eight animations, `idle_down`, `idle_left`, `idle_right`, `idle_up` and the four matching `walk_` ones, and `player.gd` plays them by name. Which frames they use, how many and how fast (8 per second) is set in the SpriteFrames, not in code. In the editor, `player.tscn` plays `walk_down`: untick **Is Me** to watch the others' walk. To watch another animation, select `Body` and pick it in the **SpriteFrames** panel at the bottom of the editor. They cut the player sheets in the table above, so a new sheet with the same size and frame order needs no change. A character with a different sheet gets its own SpriteFrames with the same eight names.

**Random characters (#236).** Each player's character is the one they picked on the [start screen](#start-screen-266), or a random one for bots and older clients. When a `match_start` roster entry has a `character` (see [Protocol v0](../shared/protocol-v0.md#player-characters-236)), `match.gd` calls `set_character()` and `player.gd` draws that player from `assets/player/characters/<name>.png` instead of **Me** or **Others**, building the same eight animations in code (`CHARACTER_FPS`, 8 per second). Players with the same character share one SpriteFrames. A missing or unknown name keeps **Me** or **Others**. You, your squad and enemies are told apart by the ring, the arrow and the name colour, not the character, and a knocked-out character turns grey as before.

All these sprites are 16 px art scaled up 6 times with no smoothing, so they fit the 96 px TileSet, and they use one shared palette (#119). Don't edit them in `assets/`. Change [`tools/sprites/make_sprites.gd`](tools/sprites/make_sprites.gd) and run it again, as its [README](tools/sprites/README.md) explains. Before committing any new art, run [`check_sprites.gd`](tools/sprites/check_sprites.gd) from the same folder: it fails if a file in `assets/` breaks the size or palette rules. Pull requests that change `assets/` run it too.

## Art style (#117)

Our art base is the [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) pack by pixel-boy (CC0), so the values below fit its 16 px art. They live in [`match/art_style.gd`](match/art_style.gd). Change a value there, not in a scene.

- **Tile size** is 16 px. The camera zooms by a whole number, 4, so one tile shows as 64 px at 1920×1080. Only whole-number zoom keeps every pixel the same size. Playtests can try 3 or 5 by changing `CAMERA_ZOOM`, with no new art.
- **The camera works out its zoom from the TileSet**, so a tile always shows at 64 px. The map tiles are 16 px art scaled up 6 times to fit the 96 px TileSet (#118), and at this zoom each art pixel shows as exactly 4×4 screen pixels, the same as 16 px tiles at zoom 4.
- **Pixels stay sharp.** The project uses Nearest texture filtering and snaps 2D transforms to whole pixels.
- **Your side is shown by a ring under the feet.** Players keep their own sprite colours.

| Who | Ring colour | Extra |
|---|---|---|
| You | `#FFD84A` yellow | An arrow above your head |
| Your squad | `#2E9BFF` blue | |
| Every other squad | `#F0426B` red | |

There are 33 squads, too many to tell apart by colour, so every other squad shares one colour. The ring and arrow have a 1 px `#1B1826` outline, so they stay readable on light and dark floors. The squads come from `roster[].squadId` in `match_start`.

- **Ghosts (#112)** use a light blue tint at 68% opacity and have no squad ring. The tint is defined in [`art_style.gd`](match/art_style.gd).

**Swapping in new 16 px art (#121).** Add it to [`make_sprites.gd`](tools/sprites/make_sprites.gd), which scales it up 6 times with no smoothing, moves it onto the shared palette and replaces the files in the table above. Keep the sizes in the table. No scene or TileSet needs to change. Changing the TileSet tile size in `map_tiles.tres` to 16×16 and using unscaled files also works, but it is optional, and the owner of `map_tiles.tres` has to make that change. Either way, the camera zoom, rings and names adjust on their own. The ring and arrow sizes in [`player.gd`](match/player/player.gd) are in pixels of 16 px art and scale with the tile size. Ninja Adventure character sheets put the facings in the order down, up, left, right; `make_sprites.gd` reorders them to down, left, right, up, the order the player SpriteFrames read them in.

## Server connection (#96)

[`network/connection.gd`](network/connection.gd) runs as the autoload `Connection`. It is the only code that talks to the server.

- **Joining.** When the player enters the lobby, call `Connection.create_room(name)` or `Connection.join_room(code, name)`. This opens the connection and sends the request. Do not connect earlier: the server closes a connection that has not joined a room within 30 seconds.
- **Receiving.** `Connection` validates recognized JSON v0 messages and converts their integer fields before emitting `message_received(message)` (#103). Binary snapshots use the [binary snapshot codec](../shared/binary-snapshots.md).
- **Sending.** `Connection.send(message)` adds `v` and sends the message. For keys, use `Connection.send_input(move, place_bomb)`, which numbers `seq` for you (#98).
- **Status.** The `status_changed(status)` signal reports `CONNECTING`, `ONLINE`, `RECONNECTING` and `OFFLINE`. When the status becomes `OFFLINE`, `Connection.stop_reason` says why, and `Connection.error_code` holds the server's error code if there was one.
- **Stalls in a match.** `match_stalled_changed(stalled)` reports `true` when no message has arrived for `STALL_NOTICE_MSEC` (1 second) during a match, and `false` when one arrives again or the match is left. A hidden browser tab never counts as stalled, because it ignores snapshots on purpose. Meanwhile [`main.gd`](main/main.gd) shows [`reconnecting_notice.tscn`](main/reconnecting_notice.tscn) at the top of the screen, below the HUD timer and clear of your player: a panel in the [menu style](#menu-style) with a Wi-Fi sign whose arcs light up one by one, drawn in code like the hearts by [`wifi_sign.gd`](main/wifi_sign.gd), next to **Connection lost. Reconnecting…** (#114). To check it without a server, run [`check_reconnecting.gd`](tools/checks/check_reconnecting.gd) as its first lines explain.
- **Catching up in a match (#148).** The same notice says **Resyncing** when you return to the browser tab during a binary match or the server confirms a match reconnect. Both paths discard buffered binary packets, request a full map, and clear the notice only after the view applies a full-map snapshot (showing for at least 250 ms on a fast recovery). If no recovery arrives for 1 second, **Connection lost. Reconnecting…** takes over. Leaving the match or hiding the tab clears the notice immediately. `check_reconnecting.gd` covers both recovery paths.
- `Connection.player_id` and `Connection.invite_code` come from the latest `joined` message. On the web, `Connection.invite_url` uses the current page and room code, and `Connection.invite_code_from_page()` reads the code from an invite URL. Native builds use the server-provided invite URL.

If the connection drops:

| When | What the client does |
|---|---|
| In the lobby | Reconnects after 1, 2, 4 and 8 seconds, then every 10 seconds, and joins the same room again. The player gets a new `playerId`. If the room no longer exists, for example because the server restarted or nobody else was in it, the client stops with `REJOIN_FAILED`. |
| During a match | Shows **Connection lost. Reconnecting…** once no message has arrived for 1 second (#114). When the connection closes, or after 10 seconds without a message, it reconnects at once and then with the delays above, and gets back into the match with its resume token (#113). If it is not back within 30 seconds, it stops with `LOST_IN_MATCH`. |

When the server detects a dropped connection, the character stays still and can be hit for up to 10 seconds (#146). A player who resumes before that deadline and is still alive can keep playing. If the player is knocked out while disconnected, the [ghost rules](../shared/ghost-rules.md#disconnects-and-intentional-exits) determine how they return.
| The server closes with code 1007, 1008 or 1009, or sends a fatal error | Stops and waits for the player to try again, as protocol v0 requires. |

**Using a local server.** The client connects to `wss://cs778.gaoharry.com/ws`. To use a server on your own machine, start it as described in [server/README.md](../server/README.md) and pass `--server-url=ws://127.0.0.1:3000/ws`. In the editor, open **Debug > Customize Run Instances...**, turn on **Enable Multiple Instances**, and put the argument under **Launch Arguments** for each instance. With two instances you can play both sides of a room. Do not use **Main Run Args**, because it is saved in `project.godot`. The full steps are in [TESTING.md](../TESTING.md).

The knockout panel's **Leave match** action opens the match menu's confirmation during play. Confirming takes the player back to the start screen and sends WebSocket close code `4001` so the server can release the seat. **Play again** (#147) is available after knockout and on the results screen; it sends `play_again` on the existing connection, moves straight into an auto-starting play-again lobby without waiting for the current match to end, and fills any empty seats with bots when the short countdown finishes.

### Ghosts (#112)

Enable ghosts for the next match through the [server admin API](../server/ADMIN.md#post-adminapiconfig). After a knockout, the panel explains what ghosts can do and offers **Become a ghost**, **Spectate**, **Play again** and **Leave match** while ghost play is available. Ghosts appear blue and translucent with a gentle hover, move and animate at 80% speed, show in light blue on the minimap, and use Space to place bombs. While you control a ghost, a compact bar along the bottom shows the Space key, bomb readiness and a thin progress bar driven by `match_start.ghostBombCooldownMs`. The same bar keeps **Spectate**, **Play again** and **Leave** available, with room above it for the brief return confirmation. If ghost play is unavailable, the client follows a surviving player and keeps the knockout reason visible.

The spectator dock sits at the lower left so the centre of the map stays in view. The title names the player you follow. The camera starts on a living squadmate when available. Use **Show players** or the arrow keys to switch to any living player. Squadmates are green, other players are neutral, and the rival whose bomb knocked you out is marked in red while still alive.

A brief notice confirms a manual switch and names the player who was eliminated when the camera switches automatically. The notice clears after four seconds. The watched player's name and survivor count stay visible. If everyone else is out, the dock says there are no living players to watch.

The dock shows the **Return as a ghost** deadline while you spectate. Returning lands you beside the watched player if an adjacent floor tile is open. If the target is out or the adjacent tiles are blocked, you return at or near your previous position. The dock confirms when the server restores ghost controls. The bomb cooldown carries across spectating, returning and reconnecting.

Your own ghost stays visible through an explosion. With current clients, ghosts immediately disappear from the arena and minimap when the timer reaches 1:00 remaining. Rooms that started with an older ghost-capable client use the final collapse warning as the deadline for everyone. Starting ten seconds before the cutoff, a notice under the match timer counts down for anyone who can still play as a ghost. At the cutoff it confirms the switch to spectating for four seconds. The become and return actions disappear at the cutoff. The final results label your original knockout separately if you played as a ghost. See the [ghost rules](../shared/ghost-rules.md) for landing order, reconnect behavior and the exact cutoff.

To check this without a server, run [`check_ghosts.gd`](tools/checks/check_ghosts.gd) and [`check_results.gd`](tools/checks/check_results.gd) as their first lines explain. For a local smoke check by eye, open [`ghost_preview.tscn`](sandbox/wwan509/ghost_preview.tscn) and press **F6**. Press **K** to knock yourself out, choose **Become a ghost** to move at 80% speed and drop bombs with **Space**, **C** to cycle the cooldown (5 s / 10 s / 15 s), **F** to jump to the final warning and see the ghost disappear as the camera starts spectating, and **R** to restart.

## Keyboard controls (#98)

[`match/input_handler.gd`](match/input_handler.gd) reads keyboard input during a match and sends it to the server via `Connection.send_input()`.

| Action | Keys | Input Map action |
|---|---|---|
| Move up | W / ↑ | `move_up` |
| Move down | S / ↓ | `move_down` |
| Move left | A / ← | `move_left` |
| Move right | D / → | `move_right` |
| Place bomb | Space | `place_bomb` |
| Match menu | Esc | *(handled in `match.gd`, #241)* |

The input actions are defined in `project.godot` using `physical_keycode` for keyboard layout independence.

When several direction keys are held, the last one pressed that is still held wins. While a direction is held, it is resent every second so the server does not time it out. When the window loses focus, the held keys are cleared and `"none"` is sent.

`InputHandler` is created as a child of `MatchView` in `match.gd`, and `MatchView.start_match()` calls its `start()`, so other code does not need to. Call `suspend()` to immediately send `"none"` and pause input while an overlay such as the in-match menu (#241) is open, then call `start()` to resume. Call `stop()` when the match ends but `MatchView` stays on screen, for example behind the results screen (#109). If `MatchView` is freed, the handler is freed with it.

## Menu style

The start screen, lobby, match menu and results share the menu style in [`screens/ui/`](screens/ui). The match [HUD](#hud-106) and the reconnecting notice use it too.

- **Colours.** [`ui_palette.tres`](screens/ui/ui_palette.tres) holds every colour by name: `ink`, `text`, `yellow`, `panel` and so on. Open it in the Inspector and change one, and every screen follows at once, in the editor too. Pictures keep their own colours: the logo, the island and the characters.
- **Styles.** [`ui_theme.tres`](screens/ui/ui_theme.tres) holds the fonts, text sizes and the styles of buttons, cards and fields, as types such as `PrimaryButton`, `IconButton`, `MenuItem` and `NameCard`. A node picks one with **Theme Type Variation** in the Inspector, and a change to a type changes every node that uses it. Change sizes, margins and fonts in the theme editor, but not colours: the theme takes them from the palette. Its `colors` list says which palette colour each text colour uses.
- **Boxes.** The chunky cards and buttons are [`pixel_box.gd`](screens/ui/pixel_box.gd), a StyleBox with an outline, cut corners and a raised side. Its `fill`, `edge` and `outline` are palette names, picked from a list, and `opacity` makes a card see-through. A box is filled with its outline colour under the face, so a faded face shows that colour; turn on `see_through` as well to let what is under the box show, as the HUD's controls hint does.
- **Drawn in code.** Icons, arrows and the like come from [`ui_art.gd`](screens/ui/ui_art.gd), which reads the palette too, as in `UiArt.palette.yellow`. Read colours there rather than writing a colour into a script.
- **Shared parts.** [`action_button.gd`](screens/ui/action_button.gd) is a button that can show a pixel icon, [`pixel_icon.gd`](screens/ui/pixel_icon.gd) one icon on its own, [`code_boxes.gd`](screens/ui/code_boxes.gd) an invite code in letter boxes, [`pixel_slider.gd`](screens/ui/pixel_slider.gd) a slider with a raised knob, [`volume_control.tscn`](screens/ui/volume_control.tscn) the speaker button and volume slider that Settings and the match menu show (see [Sound effects](#sound-effects-143)), and [`island_background.gd`](screens/ui/island_background.gd) the living island behind the menus.

To check that every colour in the theme comes from the palette, run [`check_menu_style.gd`](tools/checks/check_menu_style.gd) as its first lines explain.

## Start screen (#266)

[`screens/start/start.tscn`](screens/start/start.tscn) is the first screen. [`main.gd`](main/main.gd) shows it when the game opens and whenever the player leaves a lobby or a match. The menu runs down the left, and your character and name are on the right. The old home form it replaced is in `sandbox/chenjunxi424/old_home/`, for reference only.

- **The name.** The first time the game opens, [`profile.gd`](screens/start/profile.gd) picks a random name, such as `BraveOtter42`, and keeps it in `user://profile.cfg` (IndexedDB in the web build). The player can click the name or the pencil to type another one, or roll the dice for a new random one. Every change is saved. An empty name goes back to the last one, and names follow the server's rules: 1 to 24 characters, no control characters.
- **The character.** The first time the game opens, the player also gets a random character, kept in the same file. The arrows on either side of it step through every sheet in `assets/player/characters/`. Clicking the character, or the button next to its name, opens [`character_panel.gd`](screens/start/character_panel.gd), a window with all of them, where the one under the mouse walks on the spot and the dice picks one at random. The character goes to the server with Create Room and Join Room, and the player plays as it in every match from that room on, including after **Play again** (see [Protocol v0](../shared/protocol-v0.md#player-characters-236)).
- **Create Room** sends `create_room` with the name and character, and opens the lobby for 27 players in 9 squads.
- **Join Room** opens a card with six boxes for the invite code. Letters become uppercase, and anything that is not a letter or a digit is dropped. On the web, opening an invite URL (`?invite=CODE`) opens the card with the code filled in. If the server cannot find the room, the error shows on the card.
- **How to Play** opens a guide before joining a room. The first page shows controls and four tips about winning, bombs, terrain and knockouts. Open **Items** and pick an icon to watch a short, looping demonstration. **Back** or **Esc** returns from Items to the first page. **Esc** on the first page closes the guide and returns focus to its menu entry. The written [player guide](../shared/game-rules.md) covers the full rules, item effects and bot difficulty.
- **Find Match** is locked and says it is coming soon. **Settings** opens a window with two tabs: Sound, with the [volume control](#sound-effects-143), which it opens on, and Controls, a placeholder for key bindings. **Quit** closes the desktop build. The web build has no Quit, because a page cannot close its own tab.
- **Keys.** W A S D move between buttons like the arrow keys, as in the match menu (#241), in the menu, the invite code card, Settings and the character list. Enter or Space presses the chosen button and Esc shuts a card or window. On the volume slider, A and D turn the volume down and up, as the arrow keys do. Left and right do nothing in the menu, so A or D cannot jump into the name field. While the name or the invite code is being typed, the keys are letters.
- **Connecting.** While the client connects, the buttons, the name and the character lock, and a strip at the bottom says **Connecting…** with a Cancel button. If it fails, the strip says why.
- **The background.** [`island_background.gd`](screens/ui/island_background.gd) drifts slowly over the island map. Random characters walk its paths, drop bombs and set them off, and pixel clouds float over it. It uses the match art, and the logo, the icons and the clouds are drawn in code. Nothing in it talks to the server.
- **Where things are.** [`start.tscn`](screens/start/start.tscn) lays out the screen. The invite code card, the status strip and the windows are scenes of their own next to it, `join_panel.tscn`, `status_banner.tscn`, `character_panel.tscn`, `settings_panel.tscn` and `game_rules_panel.tscn` (How to Play), and `start.tscn` keeps them hidden until they open. Its look comes from the shared [menu style](#menu-style). The logo, your character, the island, the invite code boxes, the icons and the How to Play item demo draw themselves in `@tool` scripts, so the editor shows them standing still. The character list fills itself the first time it opens, so its grid is empty in the editor.

To check it without a server, run [`check_start.gd`](tools/checks/check_start.gd) as its first lines explain. To look at it, open `start.tscn` or one of its cards and windows in the editor, and press **F6** to see it move.

## Lobby (#100)

The [start screen](#start-screen-266) creates and joins rooms; this section is about the lobby they lead to.

The lobby fills the screen over the living island, in the shared [menu style](#menu-style). The header shows the invite code in letter boxes and the shareable invite link, and the gear in the top-right corner opens the same Settings window as the start screen, with the volume. The lobby keeps the focus off its own buttons while it is open, and leaving the lobby shuts it. Below it, a 3×3 board shows the room's nine squads from `lobby_state.squads`, one [`SquadCard`](screens/lobby/squad_card.gd) each. Each card stands its three seats side by side: a player's character on a ring, with their name, HOST and YOU badges and a tick once they are ready, or an empty spot for an open seat. Your squad's card has a yellow outline, and your ring and name are yellow. A player whose `lobby_state` member has no `character` shows an empty ring. Every other squad with a free seat has a **Join** button, which sends `switch_squad`; if the squad filled up first, the server answers `SQUAD_FULL` and the lobby says so. Join is disabled once the match is starting. Older servers send no `squads`, so the board shows only your own squad from `squadMembers`. The footer shows the room-wide seat count out of the room capacity and the countdown. To check the board without a server, run [`check_lobby.gd`](tools/checks/check_lobby.gd) as its first lines explain. Players can copy either the code or the link, with automatic fallback for manual copying if clipboard access is unavailable.

[`lobby.tscn`](screens/lobby/lobby.tscn) lays out the screen, [`squad_card.tscn`](screens/lobby/squad_card.tscn) one squad and [`seat.tscn`](screens/lobby/seat.tscn) one seat; open them in the editor to see and change them. The board itself is empty in the editor, because the cards come from the server's squads. While the lobby is hidden, as during a match, nothing in it runs.

The room's host (`lobby_state.hostPlayerId`) sees **Start Match**, which is enabled once everyone in the room is ready, however many people there are. Clicking it sends `start_match` to start immediately; if the server rejects it with `INVALID_ACTION` (for example, because another player joined or unreadied before the start tick), the button unlocks so the host can retry once everyone is ready. When the room is full and everyone is ready, the server starts its 10-second countdown automatically.

Each `lobby_state.countdownMs` update replaces the displayed duration (rounded up to whole seconds). An absent or `null` value displays **Waiting**. At zero, the lobby displays **Starting…** until `match_start`.

For a smoke check, create a room in one client and join from a second with its invite code or URL. Check the same names, squads and seat count on both clients. Press **Join** on another squad in the second client and check that both boards move that player. Verify that only the host sees **Start Match**, and confirm that starting enters the 99-player match on both clients. Try an invalid code and leave a lobby to confirm the start screen is usable again.

## Bombs and explosions (#105)

[`match/bomb/bomb.tscn`](match/bomb/bomb.tscn) (`BombView`) renders each planted bomb, its live fuse countdown (numeric seconds plus countdown bar, shifting to urgent colours in the final second) and its telegraphed blast area. [`match/bomb/explosion.tscn`](match/bomb/explosion.tscn) (`ExplosionView`) renders active explosion blast tiles. Both scale from `ArtStyle.TILE_SIZE` and the match camera zoom, so they stay consistent across the 96 px TileSet and 16 px art (#117). The bomb uses `assets/bomb/bomb.png` and the blast `assets/bomb/explosion.png` (#121); the countdown and the blast preview are drawn in code. The bomb swells and shrinks once a second, like a slow heartbeat. The blast goes through the rows of `explosion.png` over its duration and fades out.

`MatchView` creates its `Bombs` and `Explosions` layers from [`match.gd`](match/match.gd) (without editing `match.tscn`). Inside `BombView`, `BlastPreview` renders below players (`z_index = 0`) while the bomb body (`z_index = 4`) and upper-tile countdown badge (`z_index = 5`) render above all players (other `0`, squad `1`, self `2`) and clear of the squad ring and name label; active explosions render above both (`z_index = 6`). On every `apply_snapshot()`, `MatchView` synchronises `bombs` and `explosions` (treating omitted keys as empty arrays so v0 snapshots keep working and cleared bombs/explosions never linger), and clears all views on `start_match()`. Each bomb accepts `{bombId, x, y, fuseRemainingMs}` with optional `fuseDurationMs` and either explicit `blastCells` or `blastRange` (resolved against solid `#` and breakable `+` walls via `MapView.compute_blast_cells()`). Each explosion accepts `{explosionId}` with `cells` (or `blastCells`), or `{x, y, blastRange}`, plus optional `remainingMs` and `durationMs`.

For a local smoke check, open [`bomb_display_preview.tscn`](sandbox/wwan509/bomb_display_preview.tscn) and press **F6**. Verify that bombs appear on the match map, fuse countdowns tick down smoothly, wall-blocked blast previews match solid and breakable walls, and detonations (including the right-hand chain explosion) switch cleanly to active blasts. Press **B** or **Space** to drop an extra bomb, **P** to pause, and **R** to restart the cycle.

## Sound effects (#143)

[`audio/sound_effects.gd`](audio/sound_effects.gd) runs as the autoload `SoundEffects`. It plays open-source CC0 sounds from `assets/sounds/` (logged in the [asset register](assets/README.md)) using a pool of `AudioStreamPlayer` nodes (`PLAYBACK_TYPE_STREAM`) routed through a dedicated `SFX` bus with an `AudioEffectLimiter`, unity max gain (`0 dB`), and per-sound cooldowns so overlapping chain explosions or collapse warnings do not clip on desktop or Web builds.

- **Bomb sounds.** [`match.gd`](match/match.gd) triggers `SoundEffects.play_bomb_place()` when a new bomb spawns and `SoundEffects.play_bomb_explode()` when a new explosion appears on screen or within two tiles of the viewport edge, so distant combat across the 100×100 arena does not drown out local danger.
- **Warning sound.** [`match.gd`](match/match.gd) plays `SoundEffects.play_warning()` when a new collapse warning starts or the final-stage notice appears. If both begin on the same snapshot, the sound plays once (#204).
- **Power-up, heal, hit and knockout sounds.** [`match.gd`](match/match.gd) plays `SoundEffects.play_power_up()` when you pick up a power-up, `SoundEffects.play_heal()` when you get a heart back (a heal power-up or a healing tile), `SoundEffects.play_hit()` when you lose a heart or your shield breaks, and `SoundEffects.play_knockout()` only when your own bomb knocks out another player (#238). Knockouts between other players, your own knockout and a player first seen already knocked out, as after a reconnect, play no knockout sound. The power-up sound also plays when power-ups spill out of a player your bomb knocked out, or out of you (#270).
- **Music.** `SoundEffects.play_music()` starts the looping match track when a match starts. When the final stage starts (the last collapse is under way and the island stops shrinking after it), `SoundEffects.play_final_stage_music()` fades it out and starts the final-stage track. `SoundEffects.stop_music()` fades the music out when the result arrives. It plays on its own `Music` bus at -14 dB, under the sound effects, with the louder match track turned down 4 dB more. Muting pauses it.
- **Lobby music.** [`main.gd`](main/main.gd) calls `SoundEffects.play_lobby_music()` when the game opens, when the lobby opens and when you go back to the start screen. A match fades it out and starts the match track. When the match screen closes, `SoundEffects.stop_match_music()` fades the match track out but leaves the lobby track playing.
- **Volume.** [`volume_control.tscn`](screens/ui/volume_control.tscn) is a speaker button, a volume slider and the volume in per cent. It is in the Sound tab of Settings, on the start screen and behind the gear in the lobby, and in the [match menu](#hud-106) (Esc). The speaker shows a cross when muted, and the slider fades. The button and the M key mute and unmute on every screen, unless a text field takes the M first; M does nothing while Ctrl, Alt or Cmd is held. Dragging the slider up from muted unmutes. `SoundEffects` keeps the volume and mute in `user://audio.cfg` (IndexedDB in the web build) and emits `volume_changed` and `muted_changed`, so every copy of the control shows the same setting. Headless runs start from full volume and keep no settings.
- **Controls.** `SoundEffects.set_muted(muted)`, `SoundEffects.toggle_mute()`, `SoundEffects.set_volume(volume)` (0 to 1, saved), `SoundEffects.set_volume_db(db)` and `SoundEffects.stop_all()` control playback; `muted_changed(is_muted)` and `volume_changed(volume)` notify UI controls.

Open [`sound_effects_preview.tscn`](sandbox/wwan509/sound_effects_preview.tscn) and press F6 for a local smoke test. Use the buttons or keys `1`, `2`, `3`, `4` (chain explosion), `M` (mute) and `S` (stop all) to verify every sound.

## HUD (#106)

[`match/hud/hud.tscn`](match/hud/hud.tscn) shows your hearts at the top left, the match timer at the top centre and a **FINAL STAGE** notice. `MatchView` adds it from `match.gd`. It is a `CanvasLayer` (layer 10), so it stays put while the camera moves.

The HUD is laid out in `hud.tscn` in the shared [menu style](#menu-style): the timer, the counters, the controls hint, the knockout banner and the final stage notice are nodes there, so the editor shows them, and their look comes from types in `ui_theme.tres`: `HudTimer` (and `HudTimerFinal` in the final stage), `HudCount`, `KillsChip` and `DamageChip`, `HudNotice`, `ControlsHint` with `HudKeyCap` and `HudKeyAction`, `BannerTitle` and `FinalStageText`. [`hud.gd`](match/hud/hud.gd) adds only what comes from the server: power-up icons, the combat stats, the hit notices and the power-up rows of the controls hint. The collapse warning under the area name uses `MatchStatus`.

- **Hearts.** Your `hp` from each snapshot, out of 3. A snapshot without `hp` counts as 3. A heart you lose, or get back from a healing tile, flashes for `LOSS_FLASH_TIME`. [`hearts.gd`](match/hud/hearts.gd) draws them in code at the map's pixel size (one art pixel is 4 screen pixels), so they need no image file.
- **Controls.** A bottom-left panel shows **W A S D — Move**, **Space — Place bomb** and **Esc — Menu** while you are alive or playing as a ghost. The panel is half see-through, so the map shows under it, while the keys stay solid and the words have a dark outline. It hides while choosing, spectating or viewing the final results and does not capture mouse clicks or keyboard focus.
- **In-match menu (#241).** Pressing **Esc** during an active match opens [`match/match_menu.tscn`](match/match_menu.tscn) over the match view and suspends movement/bomb input until closed. It is laid out in its scene in the shared [menu style](#menu-style), with the volume control above **Resume** and **Leave match**. Use the mouse or movement keys (**W A S D** / arrow keys) and **Enter** to navigate; on the volume slider, left and right turn the volume down and up; **Space** is ignored while the menu is open so an in-flight bomb press cannot trigger a button. Choosing **Leave match** asks for confirmation and warns that you will not be able to rejoin the match; confirming leaves the connection and returns to the start screen. Pressing **Esc** closes the menu (or backs out of the confirmation step), and the menu closes automatically when the match ends. To check it without a server, run [`check_match_menu.gd`](tools/checks/check_match_menu.gd) as its first lines explain.
- **Players.** The top-right **Alive N / Total** counter counts living players from each snapshot against the starting roster size. Humans and bots are counted together; knocked-out players are excluded even while they remain in the roster.
- **Combat stats (#260).** Compact **Kills** and **Damage** badges sit beside the alive count. They show your own totals, including while playing as a ghost or following someone else. The [final results screen](screens/results/match_results.tscn) uses the same pixel-art island, character display and menu palette as the start screen. Outcome, placement and squad standings are on the left, with a gold **Winner** badge when there is a single winner. Your character and combat stats are on the right. Blast and heart icons identify kills and hearts of damage. When several squads survive to the time limit, the banner shows your squad’s placement. A surviving squad sees **First place** and its own row at #1, followed by the other surviving squads in alphabetical order by member names. The squad rows show member portraits in name-list order, with a yellow border around your own portrait. Hover a portrait to see the member’s name. **Find my squad** scrolls to your highlighted row. The **Play again** and **Spectate** actions sit under the personal stats. **Show combat details** switches from squad standings to a scrollable personal report. **Damage dealt** lists the players you hit, how many hearts you removed and who you knocked out. **Damage taken** lists the players who hit you, how many hearts each removed and who knocked you out. The report shows the views with data and orders each view by damage, with knockouts first when damage is tied.
- **Timer.** It reads the snapshot's `elapsedMs`, the server's match time. If `match_start` has `matchDurationMs`, it counts down to 0:00, rounded up to whole seconds. Otherwise it counts up from 0:00.
- **Final stage.** If `match_start` has `finalStageAtMs`, the notice pops up when `elapsedMs` reaches it and fades out `FINAL_STAGE_NOTICE_TIME` (3 s) later, and the timer turns red. A client that arrives late shows only what is left of those 3 seconds.
- **Your hits and knockouts (#238).** The client asks for [`bomb_hits`](../shared/protocol-v0.md#bomb-hit-feedback-238) with `hits=1`. When your bomb takes a heart from someone, "You hit Name" shows in the top-right corner, under the combat stats and the alive count; when it knocks someone out, which the client reads from `knockout.ownerPlayerId` in the snapshot, the knockout is celebrated: [`knockout_effect.gd`](match/knockout/knockout_effect.gd) bursts gold rays, a ring and sparks where the player fell and slams a "KO!" over them, the camera punches in and shakes, and a big gold "KNOCKOUT!" banner with the name pops in above your player, clear of the notices at the top and of the knockout and ghost docks at the bottom. Players knocked out while it is up, such as two in one blast, add their names to it (up to three, then "+N"); a name too long for the banner or a notice ends in "…". Knockouts less than `STREAK_WINDOW_MSEC` (4 s) apart build a streak: DOUBLE, TRIPLE, QUAD, then "KNOCKOUT ×N!". The **Kills** badge from the combat stats (#260) bumps each time your kills go up, so there is no second knockout count. Bots and humans look the same. Up to `FEEDBACK_MAX` (3) hit notices stack, right-aligned, newest at the bottom, and each fades after `FEEDBACK_TIME` (2.5 s). Your own bomb on you shows nothing. To check this without a server, run [`check_hit_feedback.gd`](tools/checks/check_hit_feedback.gd) as its first lines explain.
- **Dropped power-ups (#270).** A knocked-out player's power-ups [drop on the floor](../shared/power-ups.md#dropping-on-knockout-270) as ordinary power-up tiles. [`map.gd`](match/map/map.gd) counts a power-up that appears on a tile that was plain floor as a drop, because a broken crate uncovers its power-up from `+`. [`match.gd`](match/match.gd) gives each drop to the nearest player knocked out in the same snapshot within 2 steps and plays [`power_up_drop_effect.gd`](match/knockout/power_up_drop_effect.gd) there for every knockout, not only yours: a gold ring at the body, "LOOT xN" under its feet, and each icon arcing to its tile with a shadow, then landing with a bounce and a sparkle. The map's icon on that tile stays hidden until its icon lands. A drop with no fallen player near it, such as one whose player was out of view, pops up on its own tile. To check this without a server, run [`check_power_up_drops.gd`](tools/checks/check_power_up_drops.gd) as its first lines explain.

`matchDurationMs` and `finalStageAtMs` are proposed in [Protocol v0](../shared/protocol-v0.md#match-timer-and-final-stage-106-107) for the collapse schedule (#107). Until the server sends them, the live build counts the time up and shows no notice.

To check all this without a server, run [`check_hud.gd`](tools/checks/check_hud.gd) as its first lines explain. For a local smoke check by eye, open [`hud_preview.tscn`](sandbox/huiyugao26/hud_preview.tscn) and press **F6**. It plays a 30-second match with the final stage at 0:10 left. You lose a heart every 5 seconds, and it starts again 3 seconds after time runs out. Press **H** to lose a heart, **F** to jump to 2 seconds before the final stage, **T** to turn the timer fields off (the timer then counts up) or back on, **R** to restart and **P** to pause.

### Verify personal combat stats

1. Connect Godot to a [local server](../TESTING.md#local-client-local-server) and start a match. Both badges should start at zero.
2. Hit an opponent on another squad. **Damage** should rise by the hearts lost, and **Kills** should rise when that hit eliminates the opponent. After your own knockout, change spectator targets and confirm that the badges still show your totals.
3. Finish the match and check the cards under the squad rank, including any hit from the final tick. The counters return to zero in a new match.

[`connection.gd`](network/connection.gd) requests the [personal stats message](../shared/protocol-v0.md#personal-combat-stats) and attaches its validated totals to the matching snapshot. [`match.gd`](match/match.gd) updates the badges before processing the result, so the last tick can update both views. Resuming fills the totals from the server again. An older server leaves the badges and cards hidden.

## Collapse warnings (#108)

[`match/map/collapse_warning.tscn`](match/map/collapse_warning.tscn) (`CollapseWarningView`) flashes every tile in the next collapsing perimeter band during the 5-second warning before the tiles fall. `MapView` instantiates it from [`map.gd`](match/map/map.gd) (without editing `map.tscn`) so it draws above floor and wall tiles and below players, bombs and explosions.

- **Visual cue.** When a snapshot carries `collapseWarning: {currentInset, nextInset}`, each non-hole tile in the collapsing band flashes with an accelerating high-contrast warning tint and subtle inner highlight, accompanied by varied 16×16 pixel-art fractures in the shared `#1B1826` ink (keeping every island biome readable underneath) and a flashing border along the inner safe zone. When the server enables coastline collapse on the `island` map (`?collapseShape=1` negotiated and `match_start.collapseShape == "coastline"`), both the server collapse waves and client warning/minimap bands follow the island's organic coastline inward toward the central Compass Arena (skipping exterior ocean tiles and folding disconnected pockets into the same wave); rooms with older clients fall back to rectangular collapse automatically. Collapsing island tiles fall using their actual slice of `assets/map/island/ground.png` and biome-matched debris. [`map_overlay.gd`](match/map/map_overlay.gd) flashes the same band on the minimap.
- **Timing and resyncs.** Progress tracks `elapsedMs` across the 5-second window (falling back to local frame time if `elapsedMs` is omitted), ramps into faster urgent flashes and subtle tile tremors in the final two seconds, and preserves its progress across mid-warning full-map resyncs. When `collapseWarning` becomes `null` or a new match starts, the overlay hides and the flash stops.
- **Coastline preparation.** The client prepares the standard safe-land masks, contours and minimap textures across the opening frames. The Web client draws a small offscreen sample of the first warning once the band is ready so WebGL can prepare the shader before it appears in the match. The warning uses the server's insets and builds a band on demand if it is needed before preparation finishes. Ordinary full-map resyncs reuse the same coastline geometry.
- **Falling tiles.** The map applies the server's tile changes immediately and spreads the start of dense fall animations over more frames. The visible falling tiles share an animation clock, and each tile's transform and fade are calculated once per frame for its ground, cracks and debris. The minimap paints consecutive changed tiles of the same color as strips.

To check this without a server, run [`check_collapse_warning.gd`](tools/checks/check_collapse_warning.gd) as its first lines explain. For a local smoke check by eye, open [`collapse_warning_preview.tscn`](sandbox/wwan509/collapse_warning_preview.tscn) and press **F6**. Press **M** to switch between the island map and the plain arena, **W** to jump straight to the next 5-second warning, **P** to pause, and **R** to restart.
