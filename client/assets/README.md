# Asset register

Every file in `assets/` is listed here with where it came from, whether we may use it, and what we changed (#120). [`check_sprites.gd`](../tools/sprites/check_sprites.gd) fails if a file in `assets/` is missing from the table below, so add a row in the same PR as the file.

| File | Source | Licence | Changes | AI-generated |
|---|---|---|---|---|
| `map/map_tiles.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: floor from `TilesetFloor.png`, solid wall from `TilesetRelief.png`, crate from `TilesetElement.png` (#118) | CC0 1.0 | Cut to single 16 px tiles. Floor (alternate shade) recoloured to the palette's `#FFBC75` for the checker pattern. Solid wall given a 1 px `#1B1826` outline on all sides. Crate outline recoloured to `#1B1826` and placed on the floor tile. Two wall colours not in the pack's palette moved to the nearest palette colour (#119). Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `map/collapse_stages.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: floor from `TilesetFloor.png`, cracks from `TilesetFloorDetail.png`, hole from `TilesetHole.png` (#118) | CC0 1.0 | Cracks recoloured to two browns from the palette (`#D3865F` light, `#965340` deep) and placed on the floor tile. The deep crack combines two crack details. The hole joins the left half of one hole piece to the right half of another, so it stands on its own, and sits on the floor tile. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `player/player_local.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Actor/Character/NinjaGreen/SpriteSheet.png` (#119) | CC0 1.0 | The 4 walk frames (first 4 rows), with the facing columns reordered to down, left, right, up. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `player/player_remote.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Actor/Character/NinjaBlue/SpriteSheet.png` (#119) | CC0 1.0 | Same as `player_local.png`. | No |
| `sounds/bomb_place.ogg` | `plop_01.ogg` from [100 CC0 SFX](https://opengameart.org/content/100-cc0-sfx) by rubberduck (OpenGameArt, 2018-06-29), recorded by the author | CC0 1.0 | Renamed to `bomb_place.ogg`. | No |
| `sounds/bomb_explode.ogg` | `explosion_02.ogg` from [50 CC0 Sci-Fi SFX](https://opengameart.org/content/50-cc0-sci-fi-sfx) by rubberduck (OpenGameArt, 2018-07-17) | CC0 1.0 | Renamed to `bomb_explode.ogg`. | No |
| `sounds/warning.ogg` | `beep_01.ogg` from [50 CC0 Sci-Fi SFX](https://opengameart.org/content/50-cc0-sci-fi-sfx) by rubberduck (OpenGameArt, 2018-07-17) | CC0 1.0 | Renamed to `warning.ogg`. | No |

**Note:** The edits above (cutting, recolouring, outlines, moving colours onto the palette, scaling) are made by [`tools/sprites/make_sprites.gd`](../tools/sprites/make_sprites.gd), a Godot script written with an AI coding assistant. The source art is kept beside it. Every pixel comes from the Ninja Adventure art, its palette (`Palette.png` in the pack) or `#1B1826`; no image-generation model was used.

**Player sprites are a stand-in:** `player_local.png` and `player_remote.png` are Ninja Adventure characters cut and reordered, not our own art. They will be replaced by the player sprite from #122, which changes an open-source asset or is drawn from scratch.

**Shared size and palette (#119):** every file here is 16 px art scaled up 6 times and uses only the Ninja Adventure palette plus `#1B1826`. [`tools/sprites/check_sprites.gd`](../tools/sprites/check_sprites.gd) checks this.

## From Godot, not in `assets/`

The game also shows art that comes with Godot 4.7 itself. It is not in this folder, so it is listed here.

| What | Where it shows | Source | Licence | Credit needed |
|---|---|---|---|---|
| Open Sans SemiBold | Every text in the game that has no font of its own: names, timer, countdowns, buttons | Godot's default theme font, `thirdparty/fonts/OpenSans_SemiBold.woff2`, by The Open Sans Project Authors | [SIL OFL 1.1](https://openfontlicense.org/open-font-license-official-text/) | No, as long as it ships with the engine |
| Godot logo | The browser tab icon of the web build, and the boot splash, because the project sets neither `application/config/icon` nor `application/boot_splash/image` | Godot's `main/app_icon.png` and `main/splash.png`, from the Godot logo by Andrea Calabró | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | **Yes**: "Godot Engine logo by Andrea Calabró, CC BY 4.0", or replace both with our own art |

## Drawn in code

These have no file: the HUD hearts and timer, bomb countdowns and blast previews, squad rings, the arrow above your player, overlap badges, the menus' panels and the map frame. They are shapes and text drawn by our scripts.

## How we know nothing is AI-generated

- Every image above is cut from the Ninja Adventure pack and changed by `make_sprites.gd`, which only moves and recolours its pixels. The pack's [itch.io page](https://pixel-boy.itch.io/ninja-adventure-asset-pack) says "No generative AI was used". Pixel-Boy and AAA made it with Aseprite.
- The sounds come from two packs that rubberduck uploaded in 2018, before AI sound generators were in common use. The first says it was recorded with a phone; for the second, rubberduck writes that they created the sounds.
- The git history shows who added each file and from which source: `git log --follow client/assets/<file>`.
- AI coding assistants helped write scripts such as `make_sprites.gd`. No image, sound or text generation model made any asset.
