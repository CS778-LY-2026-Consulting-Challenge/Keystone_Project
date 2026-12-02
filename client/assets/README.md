# Asset register

Every file in `assets/` is listed here with where it came from and whether we may use it (#120).

| File | Source | Licence | Changes | AI-generated |
|---|---|---|---|---|
| `map/map_tiles.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: floor from `TilesetFloor.png`, solid wall from `TilesetRelief.png`, crate from `TilesetElement.png` (#118) | CC0 1.0 | Cut to single 16 px tiles. Floor (alternate shade) darkened 6% for the checker pattern. Solid wall given a 1 px `#1B1826` outline on all sides. Crate outline recoloured to `#1B1826` and placed on the floor tile. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `map/collapse_stages.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: floor from `TilesetFloor.png`, cracks from `TilesetFloorDetail.png`, hole from `TilesetHole.png` (#118) | CC0 1.0 | Cracks recoloured to two browns (`#C4844A` light, `#7A4530` deep) and placed on the floor tile. The deep crack combines two crack details. The hole joins the left half of one hole piece to the right half of another, so it stands on its own, and sits on the floor tile. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `player/player_local.png` | Placeholder made for #97. It renders the player design from PR #166 with Godot draw calls (circles, an arc and a triangle). | Our own work | — | No (scripted placeholder, see note) |
| `player/player_remote.png` | Placeholder made for #97, drawn the same way as `player_local.png` in a different colour. | Our own work | — | No (scripted placeholder, see note) |

**Note:** The player placeholders were rendered via Godot draw calls written with an AI coding assistant; no image-generation model was used. Confirmed acceptable as temporary placeholders under #120; #121 will replace them with final art.

**Note:** The map tile edits (cutting, recolouring, outlines, scaling) are made by [`tools/map_tiles/make_tiles.gd`](../tools/map_tiles/make_tiles.gd), a Godot script written with an AI coding assistant. The source tilesets are kept beside it. Every pixel comes from the Ninja Adventure tiles or the colours listed above; no image-generation model was used.
