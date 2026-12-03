# Asset register

Every file in `assets/` is listed here with where it came from and whether we may use it (#120).

| File | Source | Licence | Changes | AI-generated |
|---|---|---|---|---|
| `map/map_tiles.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: floor from `TilesetFloor.png`, solid wall from `TilesetRelief.png`, crate from `TilesetElement.png` (#118) | CC0 1.0 | Cut to single 16 px tiles. Floor (alternate shade) recoloured to the palette's `#FFBC75` for the checker pattern. Solid wall given a 1 px `#1B1826` outline on all sides. Crate outline recoloured to `#1B1826` and placed on the floor tile. Two wall colours not in the pack's palette moved to the nearest palette colour (#119). Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `map/collapse_stages.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: floor from `TilesetFloor.png`, cracks from `TilesetFloorDetail.png`, hole from `TilesetHole.png` (#118) | CC0 1.0 | Cracks recoloured to two browns from the palette (`#D3865F` light, `#965340` deep) and placed on the floor tile. The deep crack combines two crack details. The hole joins the left half of one hole piece to the right half of another, so it stands on its own, and sits on the floor tile. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `player/player_local.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Actor/Character/NinjaGreen/SpriteSheet.png` (#119) | CC0 1.0 | The 4 walk frames (first 4 rows), with the facing columns reordered to down, left, right, up. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `player/player_remote.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Actor/Character/NinjaBlue/SpriteSheet.png` (#119) | CC0 1.0 | Same as `player_local.png`. | No |
| `sprites/bonihe/player.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by Pixel-Boy and AAA: `Actor/Character/NinjaMasked/SpriteSheet.png` (#122) | CC0 1.0 | Cropped four walk rows and reordered the facings to down, left, right, up. Recoloured the mask ivory and coral, the clothing slate and teal, and the outline `#1B1826`. | No |
| `sprites/bonihe/ghost.png` | Same pack: `Actor/Monster/Spirit/SpriteSheet.png` (#122) | CC0 1.0 | Reordered the facing columns to match the player sheet, removed the horizontal marker under each frame and recoloured the ghost pale lavender with the shared outline. | No |
| `sprites/bonihe/bomb.png` | Same pack: `Items/Projectile/Bomb.png` (#122) | CC0 1.0 | Centred the 12×13 original in a 16×16 frame and recoloured the shell slate blue, with a gold fuse and the shared outline. | No |
| `sprites/bonihe/explosion.png` | Same pack: `FX/Elemental/Flam/SpriteSheet.png` (#122) | CC0 1.0 | Reduced eight 25×30 frames to 14×14 with nearest-neighbour sampling and centred them in 16×16 cells. Recoloured the flame and added a burgundy outline. Frames play left to right on each affected tile. | No |
| `sprites/bonihe/heart.png` | Same pack: `Ui/Receptacle/Heart.png` (#122) | CC0 1.0 | Took the full and empty frames in that order. Recoloured the full heart pink and coral and gave the empty heart a muted rose rim. Both use the shared outline. | No |
| `sounds/bomb_place.ogg` | `plop_01.ogg` from [100 CC0 SFX](https://opengameart.org/content/100-cc0-sfx) by rubberduck (OpenGameArt, 2018-06-29). | CC0 1.0 | Renamed to `bomb_place.ogg` | No |
| `sounds/bomb_explode.ogg` | `explosion_02.ogg` from [50 CC0 Sci-Fi SFX](https://opengameart.org/content/50-cc0-sci-fi-sfx) by rubberduck (OpenGameArt, 2018-07-17). | CC0 1.0 | Renamed to `bomb_explode.ogg` | No |
| `sounds/warning.ogg` | `beep_01.ogg` from [50 CC0 Sci-Fi SFX](https://opengameart.org/content/50-cc0-sci-fi-sfx) by rubberduck (OpenGameArt, 2018-07-17). | CC0 1.0 | Renamed to `warning.ogg` | No |

The #118 and #119 map and player sheets are built by [`tools/sprites/make_sprites.gd`](../tools/sprites/make_sprites.gd). Their source art is kept beside that script. The #122 sheets in `sprites/bonihe/` use the source files listed above. Their pixels were cropped, recoloured and scaled from the CC0 pack.

**Player sprites are a stand-in:** `player_local.png` and `player_remote.png` are Ninja Adventure characters cut and reordered, not our own art. They will be replaced by the player sprite from #122, which changes an open-source asset or is drawn from scratch.

**Shared size and palette (#119):** every file here is 16 px art scaled up 6 times and uses only the Ninja Adventure palette plus `#1B1826`. [`tools/sprites/check_sprites.gd`](../tools/sprites/check_sprites.gd) checks this.
