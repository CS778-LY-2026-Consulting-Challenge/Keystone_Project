# Asset register

Every file in `assets/` is listed here with where it came from, whether we may use it, and what we changed (#120). [`check_sprites.gd`](../tools/sprites/check_sprites.gd) fails if a file in `assets/` is missing from the table below or its row has an empty cell, so add a full row in the same PR as the file.

| File | Source | Licence | Changes | AI-generated |
|---|---|---|---|---|
| `map/map_tiles.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: floor from `TilesetFloor.png`, solid wall from `TilesetRelief.png`, crate from `TilesetElement.png` (#118) | CC0 1.0 | Cut to single 16 px tiles. Floor (alternate shade) recoloured to the palette's `#FFBC75` for the checker pattern. Solid wall given a 1 px `#1B1826` outline on all sides. Crate outline recoloured to `#1B1826` and placed on the floor tile. Two wall colours not in the pack's palette moved to the nearest palette colour (#119). Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `map/collapse_stages.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: floor from `TilesetFloor.png`, cracks from `TilesetFloorDetail.png`, hole from `TilesetHole.png` (#118) | CC0 1.0 | Cracks recoloured to two browns from the palette (`#D3865F` light, `#965340` deep) and placed on the floor tile. The deep crack combines two crack details. The hole joins the left half of one hole piece to the right half of another, so it stands on its own, and sits on the floor tile. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `map/island/ground.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: trees, rocks, ruins, palms, ponds, ice, crystals and bamboo from `TilesetNature.png`, `TilesetDesert.png`, `TilesetVillageAbandoned.png` and `TilesetWater.png` (#121) | CC0 1.0 | Put together by [`make_island.gd`](../tools/sprites/make_island.gd), some recoloured or outlined. The same script draws the ground, compass, bridges, special ground, cacti, big mushrooms, volcanoes and reeds. | No |
| `map/island/overhang.png` | `map/island/ground.png` (#121) | CC0 1.0 | The parts of its objects that players walk behind, on a clear background. | No |
| `map/island/map_tiles.png` | `map/map_tiles.png` (#121) | CC0 1.0 | The floor around the crate is cleared. | No |
| `player/player_local.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Actor/Character/NinjaGreen/SpriteSheet.png` (#119) | CC0 1.0 | The 4 walk frames (first 4 rows), with the facing columns reordered to down, left, right, up. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `player/player_remote.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Actor/Character/NinjaBlue/SpriteSheet.png` (#119) | CC0 1.0 | Same as `player_local.png`. | No |
| `bomb/bomb.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: bomb from `Items/Projectile/Bomb.png`, fuse spark from `FX/Particle/Spark.png` (#121) | CC0 1.0 | Bomb placed in a 16 px tile. Spark recoloured from blue to fire colours and placed on the fuse, small and big. Two more frames with the body recoloured red for the last second. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `bomb/explosion.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `FX/Elemental/Explosion/SpriteSheet.png` (#121) | CC0 1.0 | 16 px tiles cut from the middle of 4 of its frames. Wavy edge with a 1 px `#E46D3A` outline added on the sides where the blast ends, one version for each mix of neighbouring blast tiles. Colours not in the pack's palette moved to the nearest palette colour. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `sprites/bonihe/player.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by Pixel-Boy and AAA: `Actor/Character/NinjaMasked/SpriteSheet.png` (#122) | CC0 1.0 | Cropped four walk rows and reordered the facings to down, left, right, up. Recoloured the mask ivory and coral, the clothing slate and teal, and the outline `#1B1826`. | No |
| `sprites/bonihe/ghost.png` | Same pack: `Actor/Monster/Spirit/SpriteSheet.png` (#122) | CC0 1.0 | Reordered the facing columns to match the player sheet, removed the horizontal marker under each frame and recoloured the ghost pale lavender with the shared outline. | No |
| `sprites/bonihe/bomb.png` | Same pack: `Items/Projectile/Bomb.png` (#122) | CC0 1.0 | Centred the 12×13 original in a 16×16 frame and recoloured the shell slate blue, with a gold fuse and the shared outline. | No |
| `sprites/bonihe/explosion.png` | Same pack: `FX/Elemental/Flam/SpriteSheet.png` (#122) | CC0 1.0 | Reduced eight 25×30 frames to 14×14 with nearest-neighbour sampling and centred them in 16×16 cells. Recoloured the flame and added a burgundy outline. Frames play left to right on each affected tile. | No |
| `sprites/bonihe/heart.png` | Same pack: `Ui/Receptacle/Heart.png` (#122) | CC0 1.0 | Took the full and empty frames in that order. Recoloured the full heart pink and coral and gave the empty heart a muted rose rim. Both use the shared outline. | No |
| `sounds/bomb_place.ogg` | `plop_01.ogg` from [100 CC0 SFX](https://opengameart.org/content/100-cc0-sfx) by rubberduck (OpenGameArt, 2018-06-29), recorded by the author | CC0 1.0 | Renamed to `bomb_place.ogg`. | No |
| `sounds/bomb_explode.ogg` | `explosion_02.ogg` from [50 CC0 Sci-Fi SFX](https://opengameart.org/content/50-cc0-sci-fi-sfx) by rubberduck (OpenGameArt, 2018-07-17) | CC0 1.0 | Renamed to `bomb_explode.ogg`. | No |
| `sounds/warning.ogg` | `beep_01.ogg` from [50 CC0 Sci-Fi SFX](https://opengameart.org/content/50-cc0-sci-fi-sfx) by rubberduck (OpenGameArt, 2018-07-17) | CC0 1.0 | Renamed to `warning.ogg`. | No |

The #118 and #119 map and player sheets are built by [`tools/sprites/make_sprites.gd`](../tools/sprites/make_sprites.gd). Their source art is kept beside that script. The #122 sheets in `sprites/bonihe/` use the source files listed above. Their pixels were cropped, recoloured and scaled from the CC0 pack.

**Player sprites are a stand-in:** `player_local.png` and `player_remote.png` are Ninja Adventure characters cut and reordered, not our own art. They will be replaced by the player sprite from #122, which changes an open-source asset or is drawn from scratch.

**Shared size and palette (#119):** every PNG here is 16 px art scaled up 6 times and uses only the Ninja Adventure palette plus `#1B1826`, except `map/island/ground.png` and `overhang.png`: they are pictures of the whole map at 16 px per tile, with colours outside the palette. [`tools/sprites/check_sprites.gd`](../tools/sprites/check_sprites.gd) checks this.

## From Godot, not in `assets/`

The game also shows art that comes with Godot 4.7 itself. It is not in this folder, so it is listed here.

| What | Where it shows | Source | Licence | What the licence asks |
|---|---|---|---|---|
| Open Sans SemiBold | Every text in the game that has no font of its own: names, timer, countdowns, buttons | Godot's default theme font, `thirdparty/fonts/OpenSans_SemiBold.woff2`, by The Open Sans Project Authors | [SIL OFL 1.1](https://openfontlicense.org/open-font-license-official-text/) | Every copy we ship must carry the copyright notice, "Copyright 2020 The Open Sans Project Authors", and the OFL 1.1 text. Godot's MIT licence does not cover it. |
| Godot logo, web icons | The browser tab icon (`index.icon.png`, 128 px) and the Apple touch icon (`index.apple-touch-icon.png`, 180 px) of the web build, because the project sets no `application/config/icon` | Godot's `editor/icons/DefaultProjectIcon.svg`, from the Godot logo by Andrea Calabró | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | A credit: "Godot Engine logo by Andrea Calabró, CC BY 4.0". Or replace it with our own icon. |
| Godot logo, boot splash | The picture on the game canvas while the engine starts, because the project sets no `application/boot_splash/image` | Godot's `main/splash.png`, from the same logo | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | The same credit, or our own splash. |

**Where the notices are (#222):** Deploy web writes `licences.txt` next to the web build, such as https://cs778.gaoharry.com/dev/licences.txt, with [`tools/web/write_licences.gd`](../tools/web/write_licences.gd). It holds the logo credit, the Open Sans copyright notice and the OFL 1.1 text, and Godot's other notices. The loading page credits the logo at the bottom and links to the file.

## Drawn in code

These have no file: the HUD hearts and timer, bomb countdowns and blast previews, squad rings, the arrow above your player, overlap badges, the minimap, the collapse warning's border and wall cracks, the reconnecting icon, the menus' panels and the map frame. They are shapes and text drawn by our scripts.

## How we know nothing is AI-generated

- Every image above is cut from the Ninja Adventure pack. `make_sprites.gd` and `make_island.gd` only move, recolour and outline its pixels, and `make_island.gd` also draws simple shapes such as the ground and bridges. The #122 sheets in `sprites/bonihe/` were cropped, recoloured and scaled from the same pack. The pack's [itch.io page](https://pixel-boy.itch.io/ninja-adventure-asset-pack) says "No generative AI was used". Pixel-Boy and AAA made it with Aseprite.
- The sounds come from two packs that rubberduck uploaded in 2018, before AI sound generators were in common use. The first says it was recorded with a phone; for the second, rubberduck writes that they created the sounds.
- The git history shows who added each file and from which source: `git log --follow client/assets/<file>`.
- AI coding assistants helped write scripts such as `make_sprites.gd`. No image, sound or text generation model made any asset.
