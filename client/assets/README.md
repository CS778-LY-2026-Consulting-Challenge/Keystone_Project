# Asset register

Every file in `assets/` is listed here with where it came from and whether we may use it (#120).

| File | Source | Licence | Changes | AI-generated |
|---|---|---|---|---|
| `map/map_tiles.png` | Placeholder made for #97. It renders the board design from PR #166 with Godot draw calls (rectangles and a line). | Our own work | — | No (scripted placeholder, see note) |
| `player/player_local.png` | Placeholder made for #97. It renders the player design from PR #166 with Godot draw calls (circles, an arc and a triangle). | Our own work | — | No (scripted placeholder, see note) |
| `player/player_remote.png` | Placeholder made for #97, drawn the same way as `player_local.png` in a different colour. | Our own work | — | No (scripted placeholder, see note) |
| `sounds/bomb_place.ogg` | `plop_01.ogg` from [100 CC0 SFX](https://opengameart.org/content/100-cc0-sfx) by rubberduck (OpenGameArt, 2018-06-29). | CC0 1.0 | Renamed to `bomb_place.ogg` | No |
| `sounds/bomb_explode.ogg` | `explosion_02.ogg` from [50 CC0 Sci-Fi SFX](https://opengameart.org/content/50-cc0-sci-fi-sfx) by rubberduck (OpenGameArt, 2018-07-17). | CC0 1.0 | Renamed to `bomb_explode.ogg` | No |
| `sounds/warning.ogg` | `beep_01.ogg` from [50 CC0 Sci-Fi SFX](https://opengameart.org/content/50-cc0-sci-fi-sfx) by rubberduck (OpenGameArt, 2018-07-17). | CC0 1.0 | Renamed to `warning.ogg` | No |

**Note:** These temporary geometric placeholders were rendered via Godot draw calls written with an AI coding assistant; no image-generation model was used. Confirmed acceptable as temporary placeholders under #120; #121 will replace them with final art.
